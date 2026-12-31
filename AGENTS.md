# Agent guide: forgejo-box

A public kit that strangers run as root on the server holding their code. They have no team, will not read the source first, and will
discover a backup bug on their worst day. Prefer boring, visible and small over clever.

## Design

```
Cloudflare Tunnel ─► Forgejo + SQLite ─► nightly: DB dump ─► restic ─► off-site bucket
   (no open ports)        │                                              │
                     runner on ANOTHER machine          weekly: restore, fsck, boot with no network
                                                        new server: install.sh --restore
```

| Decision | Consequence for your change |
|---|---|
| Recovery and moving house are the same command | Any new state must be in the backup, `restore`, `drill` **and** the VM test, or it does not exist |
| The database is backed up as a checked dump, taken before the files | Keep that order: extra Git objects are harmless, missing ones are not |
| `box doctor` reports outcomes, such as backup age, not settings | A new feature that can fail quietly needs a doctor line |
| Failure must be loud | Units use `OnFailure`; the heartbeat covers a dead server |
| The password must exist off the server | Never weaken `key-saved` or make its warning optional |
| Installed files are copies, updated by one installer | `install.sh` must stay safe to run repeatedly on a live server |
| Configuration is one root-only file | New settings need a default, so old installs still work after an update |

Do not add: published ports, builds on the Git server, network access for the drill, `--force` defaults, automatic major upgrades, or anything
that prints storage keys. New dependencies and provider-specific features need a strong reason.

## Compatibility

Users update by pulling and running `sudo ./install.sh`, possibly from a much older version. So:

- Never rename or repurpose a setting, path, tag or unit without handling the old one. A changed restic tag orphans every backup.
- `restore` must accept snapshots made by earlier releases.
- Forgejo majors migrate data one way. Raise the major in its own release, say so first in the notes, and tell users to run `box backup` and
  `box drill` before updating.
- Pin images by digest, and update the version and digest together.

## Test

```bash
for f in install.sh bin/box runner/register.sh test/vm-test.sh; do bash -n $f; done
./test/vm-test.sh     # needs KVM and Docker, 5 to 15 minutes, must end in ALL PASSED
```

Run it for any change to a script, unit, Compose file or image. For backup or restore changes also run it with `TEST_ENV_FILE` pointing at a
scratch path in a real bucket, then delete that path. For compatibility changes, install the previous release first and update over it. The test
does not cover the tunnel or old-version updates: say which you did not check. Never test against someone's real backups.

## Release (maintainer)

There is no CI or branch protection, and GitHub mirrors `main` automatically, so **a merge is the release**.

1. Branch and pull request on the `forgejo` remote. Do not push to GitHub.
2. Update the README for changed commands and `docs/DESIGN.md` for changed reasoning. State what was tested.
3. Run `gitleaks detect --no-banner`, and read the diff and messages for real domains, addresses, private project names or anyone's unfixed weaknesses.
4. Merge when the owner asked for it, then clone from GitHub as a stranger would and check it.

A broken release cannot be recalled from servers that already installed it. Fix forward, keep the fix small, and state who is affected.
Never run `install.sh`, `box retire` or `box restore` on a real server unless its owner asked.
