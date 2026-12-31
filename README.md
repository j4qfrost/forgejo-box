# forgejo-box

Your own Git server with CI, on one small VPS, with backups that are **proven to restore**.

- **Forgejo** (Git hosting, issues, Actions) with SQLite
- **Cloudflare Tunnel** for HTTPS, so no web port is open to the internet
- **Nightly encrypted backups** with restic, to Backblaze B2, S3 or any restic backend
- **Weekly restore drill**: restores the latest backup, checks every repo, and boots it with no network
- **Failure alerts** to Discord or Slack, plus a heartbeat that also notices a dead server
- **One command** to rebuild on a new server. Moving hosts and disaster recovery are the same procedure.

## You need

- A VPS running Ubuntu 24.04 with 2 vCPU and 4 GB RAM (about $5 to $25 a month; benchmark before you commit)
- A domain on Cloudflare (the free plan is enough)
- A storage bucket, e.g. Backblaze B2, with an application key limited to that bucket

## Install

1. In Cloudflare Zero Trust, create a tunnel, copy its token, and route `git.example.com` to `http://forgejo:3000`.
2. On the server, as a sudo user:
   ```bash
   git clone https://github.com/j4qfrost/forgejo-box.git && cd forgejo-box
   cp .env.example .env && chmod 600 .env && nano .env
   sudo ./install.sh        # prints the admin password once
   sudo box key-saved       # do this now, see below
   sudo box drill
   sudo box doctor          # every line should say ok
   ```
3. Delete `.env`; the live copy is `/etc/forgejo-box/env`.

> **Save the backup password somewhere else.** Without it, nobody can read the backups. Keep it and the storage
> credentials on paper or in a password manager that does **not** depend on this server or on these backups.

Restrict SSH to keys, and to your own IP if you can. The kit does not change your firewall or SSH settings.

## Server died, or moving to another host

If the old server still runs, retire it first: `sudo box retire` stops writes and takes a final backup. Then on the
new one, fill in `.env` with the **same** values, including `RESTIC_PASSWORD` and `TUNNEL_TOKEN`, and run:

```bash
sudo ./install.sh --restore
```

DNS does not change, because the tunnel follows the token. **Never run two servers with the same token**: Cloudflare
splits traffic between them and their data diverges. If a dead server comes back, stop its tunnel at once.

## Everyday commands

| Command | Does |
|---|---|
| `sudo box doctor` | Checks everything recovery depends on |
| `sudo box backup` / `drill` | Run the nightly or weekly job now |
| `sudo box restore <id>` | Bring back a snapshot; `--force` replaces live data and keeps the old copy aside |
| `sudo ./install.sh` | Apply an updated copy of this kit |

## CI runner (optional)

Use a **different machine**; a desktop at home works, because the runner only makes outbound connections.
Run `sudo box runner-token` on the server, then on the runner `sudo runner/register.sh https://git.example.com`.
Workflows use `runs-on: docker`. Only run code you trust: this is container isolation, not a sandbox.

## Test it without a cloud account

`test/vm-test.sh` runs the whole life cycle in two local VMs (Linux, KVM, Docker): install, CI job, backup, drill,
failure alert, retire, then recovery on a blank machine and a reboot. Backups go to local disk by default; set
`TEST_ENV_FILE` to a file with `RESTIC_REPOSITORY` and storage keys to test a real bucket. The tunnel is not covered.

Version 0.1: read the scripts before trusting them with your data. Report security problems privately through GitHub's
"Report a vulnerability" button, not in an issue.

Why it works this way, and what is left out: [docs/DESIGN.md](docs/DESIGN.md).
