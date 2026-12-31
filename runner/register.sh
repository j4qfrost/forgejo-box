#!/usr/bin/env bash
# One-time: runner/register.sh https://git.example.com
# Paste the token printed by `sudo box runner-token` on the Forgejo server.
set -euo pipefail
cd "$(dirname "$0")"; url=${1:?usage: register.sh <https://your-forgejo>}
[[ ! -f data/.runner ]] || { echo "already registered (data/.runner exists)"; exit 1; }
read -rsp "registration token: " tok || true; echo
tok=${tok//[[:space:]]/}; [[ -n $tok ]] || { echo "no token given" >&2; exit 1; }
mkdir -p data; [[ $(stat -c %u data) == 1000 ]] || chown 1000:1000 data
echo "DOCKER_GID=$(stat -c %g /var/run/docker.sock)" > .env
img=$(sed -n 's/^ *image: //p' compose.yaml)
docker run --rm --network host -u 1000:1000 -v "$PWD/data:/data" -w /data "$img" forgejo-runner register --no-interactive \
  --instance "$url" --token "$tok" --name "$(hostname)" --labels docker:docker://node:22-bookworm
chmod 600 data/.runner; docker compose up -d
