# Design

Each rule exists because self-hosted backups usually fail quietly, in ways nobody sees until a restore is needed.

| Common failure | What the kit does |
|---|---|
| A crashed run leaves a stale lock, so old backups are never pruned | Clears stale locks before each run; a failed job sends an alert |
| A script is updated in Git but the server keeps running an old copy | One installer updates everything; `box doctor` checks results (backup age), not configuration |
| Backups run for months but were never restored | A weekly drill restores and boots them; `doctor` fails without a recent pass |
| The backup password is lost together with the server | `doctor` fails until `box key-saved` confirms a copy elsewhere |
| The SQLite file is copied while in use | A checked `.backup` dump is stored instead |
| Moving hosts is a separate procedure nobody has practised | Move and recovery share `install.sh --restore` |
| CI builds on the Git server use up its memory | The runner belongs on another machine |
| vCPU counts mislead: performance per core varies widely between plans | Benchmark your own workload before paying ahead |

## Choices

- **SQLite, one server.** Fits a person or a small team. No high availability: expect minutes of downtime to recover.
- **At most a day of data loss.** Run the backup timer more often if that is too much.
- **The drill runs on the server itself**, so it needs no extra account. It cannot prove that a *different* machine
  can recover using only what you saved offline. Do that by hand once: install with `--restore` on a rented server with
  `TUNNEL_TOKEN` left empty. Mirrors, webhooks and scheduled jobs are live in that copy, so delete it promptly.
- **The server's storage key can delete backups**, because pruning needs it. Someone with root could destroy them.
  Turn on bucket versioning or object lock, or keep a second copy elsewhere.
- **Images are pinned by digest.** Update `compose.yaml` on purpose, after a backup. Forgejo cannot be downgraded
  over data that a newer major version has migrated.

## Packaging options considered

| Option | Verdict |
|---|---|
| **Shell installer + Compose** | Chosen: works on any host, small enough to read in full |
| Terraform per provider | Later, as an optional layer that only creates the VPS, bucket and tunnel |
| Ansible | More to install for one server |
| Prebuilt VM image | Ties users to a provider and goes stale |

## Status: 0.1

Tested end to end in local VMs, with backups on local disk and on Backblaze B2 (`test/vm-test.sh`).
**Not yet tested by this project's own test: the Cloudflare Tunnel step.** Reports are welcome.

Next: run the VM test in CI, automate updates for the pinned images. Possible later: an off-site drill on an hourly
server, extra app data in the backup, cloud-init templates.
