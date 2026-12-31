#!/usr/bin/env bash
# Install or update forgejo-box on Ubuntu 24.04 (idempotent).
#   sudo ./install.sh             new server, or update an existing one
#   sudo ./install.sh --restore   replacement server: install, restore the latest backup, then start
set -euo pipefail
[[ $EUID -eq 0 ]] || { echo "run with sudo" >&2; exit 1; }
here=$(cd "$(dirname "$0")" && pwd); mode=${1:-}
[[ -z $mode || $mode == --restore ]] || { echo "usage: install.sh [--restore]" >&2; exit 2; }
CONF=/etc/forgejo-box; ENVF=$CONF/env; OPT=/opt/forgejo-box; SRV=/srv/forgejo-box

if [[ ! -f $ENVF ]]; then
  [[ -f $here/.env ]] || { echo "copy .env.example to .env and fill it in first" >&2; exit 1; }
  get() { sed -n "s/^$1=//p" "$here/.env" | tail -1; }
  for k in DOMAIN ADMIN_USER ADMIN_EMAIL RESTIC_REPOSITORY; do [[ -n $(get $k) ]] || { echo "$k is empty in .env" >&2; exit 1; }; done
  [[ $mode != --restore || -n $(get RESTIC_PASSWORD) ]] || { echo "--restore needs the RESTIC_PASSWORD you saved offline" >&2; exit 1; }
  install -d -m 700 $CONF; install -m 600 "$here/.env" $ENVF
  if [[ -z $(get RESTIC_PASSWORD) ]]; then
    pw=$(od -An -N32 -tx1 /dev/urandom | tr -d ' \n'); sed -i "s/^RESTIC_PASSWORD=.*/RESTIC_PASSWORD=$pw/" $ENVF
  fi
elif [[ -f $here/.env ]]; then
  echo "note: keeping the existing $ENVF (edit that file, not .env)"
fi

export DEBIAN_FRONTEND=noninteractive
apt-get -o DPkg::Lock::Timeout=600 update -qq
pkgs=(restic sqlite3 git curl python3)
command -v docker >/dev/null || pkgs+=(docker.io)
docker compose version >/dev/null 2>&1 || pkgs+=(docker-compose-v2)
apt-get -o DPkg::Lock::Timeout=600 install -y -qq "${pkgs[@]}" >/dev/null

if [[ -z $(swapon --show --noheadings) ]]; then
  fallocate -l 2G /swapfile; chmod 600 /swapfile; mkswap /swapfile >/dev/null; swapon /swapfile
  grep -q '^/swapfile ' /etc/fstab || echo '/swapfile none swap sw 0 0' >> /etc/fstab
fi

install -d $OPT; install -d -o 1000 -g 1000 $SRV/data; install -d -m 700 $SRV/dump
install -m 644 "$here/compose.yaml" $OPT/compose.yaml
install -m 755 "$here/bin/box" /usr/local/sbin/box
install -m 644 "$here"/systemd/* /etc/systemd/system/
systemctl daemon-reload

if [[ $mode == --restore ]]; then
  box restore latest
else
  box up
  users=$(sqlite3 $SRV/data/gitea/gitea.db 'select count(*) from user where type=0')
  if [[ $users == 0 ]]; then
    . <(grep -E '^ADMIN_(USER|EMAIL)=' $ENVF)
    echo "--- admin account (the password is shown once) ---"
    docker exec -u git forgejo forgejo admin user create --admin --username "$ADMIN_USER" --email "$ADMIN_EMAIL" --random-password --must-change-password
  fi
fi
systemctl enable --now forgejo-box-backup.timer forgejo-box-drill.timer
[[ $mode == --restore ]] || systemctl start forgejo-box-backup.service
echo; box doctor || true
