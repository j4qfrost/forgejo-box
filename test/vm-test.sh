#!/usr/bin/env bash
# End-to-end test in throwaway local VMs (needs qemu + KVM, no cloud account, no secrets):
#   VM A: install -> data -> CI job -> backup -> drill -> failure alert -> retire
#   VM B: a fresh machine, given only the kit, the backups and the password -> install --restore
set -euo pipefail
here=$(cd "$(dirname "$0")/.." && pwd); W=${WORK:-$HOME/.cache/forgejo-box-test}; mkdir -p "$W"; cd "$W"
IMG=noble-server-cloudimg-amd64.img; base=https://cloud-images.ubuntu.com/noble/current
[[ -f $IMG ]] || { curl -fsSLO $base/$IMG; curl -fsS $base/SHA256SUMS | grep " \*$IMG\$" | sha256sum -c; }
[[ -f key ]] || ssh-keygen -q -t ed25519 -N '' -f key
pass() { echo "PASS  $*"; }; fail() { echo "FAILED  $*" >&2; exit 1; }
cleanup() { for p in a b seed; do [[ -f $p.pid ]] && kill "$(cat $p.pid)" 2>/dev/null; rm -f $p.pid; done; rm -f a.qcow2 b.qcow2; }
trap '[[ -n ${KEEP:-} ]] || cleanup' EXIT; cleanup || true
mkdir -p seed; echo "instance-id: $(date +%s)" > seed/meta-data; : > seed/vendor-data
printf '#cloud-config\nssh_authorized_keys:\n  - %s\n' "$(cat key.pub)" > seed/user-data
python3 -m http.server 8399 --bind 127.0.0.1 -d seed >/dev/null 2>&1 & echo $! > seed.pid
qimg() { if command -v qemu-img >/dev/null; then qemu-img "$@"; else
  docker run --rm -v "$W:$W" -w "$W" alpine:3 sh -c 'apk add -q qemu-img && qemu-img "$@" && chown '"$(id -u):$(id -g)"' ./*.qcow2' _ "$@"; fi; }
boot() { # name port
  qimg create -q -f qcow2 -b $IMG -F qcow2 "$1.qcow2" 20G
  qemu-system-x86_64 -enable-kvm -cpu host -smp 2 -m 3072 -display none -daemonize -pidfile "$1.pid" \
    -drive file="$1.qcow2",if=virtio -nic user,model=virtio,hostfwd=tcp:127.0.0.1:"$2"-:22 \
    -smbios type=1,serial='ds=nocloud;s=http://10.0.2.2:8399/' -serial file:"$1.console"
  for _ in $(seq 60); do vm "$2" true 2>/dev/null && return; sleep 3; done; fail "VM $1 did not boot"; }
vm() { local p=$1; shift; ssh -q -i key -p "$p" -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o ConnectTimeout=5 ubuntu@127.0.0.1 "$@"; }
kit() { tar -C "$here" --exclude=.git --exclude=.env --exclude=runner/data -czf - . | vm "$1" 'mkdir -p kit && tar -xzf - -C kit'; }
conf() { printf 'DOMAIN=git.test\nADMIN_USER=owner\nADMIN_EMAIL=o@git.test\nTUNNEL_TOKEN=\nRESTIC_REPOSITORY=/var/backups/box\nRESTIC_PASSWORD=%s\nALERT_WEBHOOK=http://127.0.0.1:9999/\nHEARTBEAT_URL=\n' "$1" |
  if [[ -n ${TEST_ENV_FILE:-} ]]; then grep -v ^RESTIC_REPOSITORY=; cat "$TEST_ENV_FILE"; else cat; fi; }

echo "== VM A: new install"; boot a 2291; kit 2291; conf '' | vm 2291 'cat > kit/.env'
vm 2291 'cd kit && sudo ./install.sh' > a-install.log 2>&1 || { tail -30 a-install.log; fail install; }
vm 2291 'sudo ss -ltnH' | awk '{print $4}' | grep -vE '^(127\.|\[::1\]|.*:22$)' && fail "a port is exposed" || pass "nothing but ssh is exposed"
vm 2291 'cd kit && sudo ./install.sh' >/dev/null 2>&1 && pass "install is repeatable" || fail "second install"
vm 2291 'bash -s' <<'S' || fail "seed data"
set -e
T=$(sudo docker exec -u git forgejo forgejo admin user generate-access-token --username owner --token-name t --scopes all --raw | tail -1); echo "$T" > tok
sudo docker exec -u git forgejo forgejo admin user change-password --username owner --password 'Test-only-pw-1' --must-change-password=false >/dev/null
api() { curl -fsS -H "Authorization: token $T" -H 'Content-Type: application/json' "$@"; }
api -X POST localhost:3000/api/v1/user/repos -d '{"name":"demo","private":true,"auto_init":true,"default_branch":"main"}' >/dev/null
api -X POST localhost:3000/api/v1/repos/owner/demo/issues -d '{"title":"survives recovery"}' >/dev/null
sudo docker pull -q alpine:3 >/dev/null
cd kit/runner; sudo box runner-token | sudo ./register.sh http://localhost:3000 >register.log 2>&1 || { cat register.log; exit 1; }
W=$(printf 'on: push\njobs:\n  t:\n    runs-on: docker\n    container:\n      image: alpine:3\n    steps:\n      - run: echo hello\n        shell: sh\n' | base64 -w0)
api -X POST localhost:3000/api/v1/repos/owner/demo/contents/.forgejo/workflows/ci.yml -d "{\"branch\":\"main\",\"message\":\"ci\",\"content\":\"$W\"}" >/dev/null
for i in $(seq 40); do s=$(api localhost:3000/api/v1/repos/owner/demo/actions/tasks | python3 -c 'import json,sys; r=json.load(sys.stdin)["workflow_runs"]; print(r[0]["status"] if r else "none")'); [ "$s" = success ] && exit 0; sleep 3; done; echo "ci status: $s"; exit 1
S
pass "repo, issue and a CI job"
vm 2291 'sudo systemctl start forgejo-box-backup.service' && pass "backup" || { vm 2291 'sudo journalctl -u forgejo-box-backup -n 30 --no-pager'; fail backup; }
vm 2291 'sudo box drill' | tee drill.log | grep -q 'DRILL PASSED' && pass "drill" || { cat drill.log; fail drill; }
# a failing backup must raise an alert
vm 2291 'cat > hook.py <<P
import http.server
class H(http.server.BaseHTTPRequestHandler):
    def do_POST(s): open("alert.txt","wb").write(s.rfile.read(int(s.headers["Content-Length"]))); s.send_response(200); s.end_headers()
http.server.HTTPServer(("127.0.0.1",9999),H).handle_request()
P
nohup python3 hook.py >/dev/null 2>&1 & sleep 1; sudo cp -p /etc/forgejo-box/env env.good; sudo sed -i s,^RESTIC_REPOSITORY=.*,RESTIC_REPOSITORY=/proc/nope, /etc/forgejo-box/env; sudo systemctl start forgejo-box-backup.service; sleep 5; sudo mv env.good /etc/forgejo-box/env; grep -q "backup.service FAILED" alert.txt' 2>/dev/null && pass "a failed backup sends an alert" || fail "no alert"
HEAD=$(vm 2291 'curl -fsS -H "Authorization: token $(cat tok)" localhost:3000/api/v1/repos/owner/demo/branches/main | python3 -c "import json,sys; print(json.load(sys.stdin)[\"commit\"][\"id\"])"')
vm 2291 'sudo box retire' > retire.log 2>&1 && pass "retire" || { tail retire.log; fail retire; }
PW=$(vm 2291 'sudo sed -n s/^RESTIC_PASSWORD=//p /etc/forgejo-box/env')
[[ -n ${TEST_ENV_FILE:-} ]] || vm 2291 'sudo tar -C /var/backups -czf - box' > repo.tgz; kill "$(cat a.pid)"; rm -f a.pid

echo "== VM B: replacement server"; boot b 2292; kit 2292; conf "$PW" | vm 2292 'cat > kit/.env'
[[ -n ${TEST_ENV_FILE:-} ]] || { vm 2292 'sudo mkdir -p /var/backups && sudo tar -C /var/backups -xzf -' < repo.tgz; rm repo.tgz; }
s=$(date +%s); vm 2292 'cd kit && sudo ./install.sh --restore' > b-install.log 2>&1 || { tail -30 b-install.log; fail "restore"; }
echo "      bare server to running Forgejo: $(( $(date +%s)-s ))s"
vm 2291 true 2>/dev/null && fail "old VM still up"
got=$(vm 2292 'curl -fsS -u "owner:Test-only-pw-1" localhost:3000/api/v1/repos/owner/demo/branches/main | python3 -c "import json,sys; print(json.load(sys.stdin)[\"commit\"][\"id\"])"')  # gitleaks:allow
[[ $got == "$HEAD" ]] && pass "same commit, and the old password works" || fail "head $got != $HEAD"
vm 2292 'curl -fsS -u "owner:Test-only-pw-1" localhost:3000/api/v1/repos/owner/demo/issues | grep -q "survives recovery"' && pass "issue recovered" || fail issue  # gitleaks:allow
vm 2292 'sudo box restore latest' >/dev/null 2>&1 && fail "restore overwrote live data without --force" || pass "restore refuses to overwrite live data"
vm 2292 'sudo reboot' || true; sleep 15; for _ in $(seq 40); do vm 2292 'curl -fsS localhost:3000/api/healthz' >/dev/null 2>&1 && break; sleep 3; done
vm 2292 'curl -fsS localhost:3000/api/healthz' | grep -q pass && pass "comes back after a reboot" || fail reboot
vm 2292 'sudo box doctor' | sed 's/^/      /' || true
echo "ALL PASSED"
