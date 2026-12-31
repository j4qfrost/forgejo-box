# Agent guide: forgejo-box

A public starter kit that strangers run as root on servers holding their code. Keep it small enough to read in full.

## Changing it

- Update the README when a command or setting changes, and `docs/DESIGN.md` when a rule or its reason changes.
- Rules not to break: publish no port beyond loopback, never start a restored copy with network access in the drill,
  never overwrite data without `--force`, never print storage keys, and pin images by digest.
- Shell only, with no new dependencies unless there is no reasonable alternative.

## Test (needs KVM and Docker)

```bash
for f in install.sh bin/box runner/register.sh test/vm-test.sh; do bash -n $f; done
./test/vm-test.sh          # must end with ALL PASSED; 5 to 15 minutes
```

Run it for every change to a script, unit, `compose.yaml` or image version. If backup or restore code changed, repeat
it with `TEST_ENV_FILE` set to a scratch path in a real bucket, then delete that path. Never use a production backup
path. The Cloudflare Tunnel is not covered, so say so when you report results.

## Push (maintainer's setup)

- Push to the maintainer's Forgejo (`forgejo` remote). GitHub is an automatic mirror of `main`; do not push there.
- There is no CI and no branch protection yet: **a push to `main` is public immediately.** Use a branch and pull request,
  and merge only when the owner asked for it.
- Before every push, run `gitleaks detect --no-banner`, and read the diff and commit messages for real domains, addresses,
  account names, private project names and descriptions of anyone's current security gaps.

## Deploy

There is no hosted service. Users update by pulling and re-running `sudo ./install.sh`, so it must stay safe to repeat
on a live server. Never run it, `box retire` or `box restore` on a real server unless its owner asked.
