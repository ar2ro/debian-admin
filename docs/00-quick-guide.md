# Quick guide

`debian-setup.sh` takes a fresh Debian netinstall (installed on Btrfs, with the root in a subvolume called `@rootfs`) to a working KDE Plasma desktop with snapshots, rollbacks, Podman, Flatpak, Incus and VirtualBox. Every step the script does is also written out by hand in the numbered files next to this one.

## Run the script

On a new machine, after the first login:

```bash
wget https://raw.githubusercontent.com/ar2ro/debian-admin/main/debian-setup.sh
bash debian-setup.sh
```

- Run it as your normal user, in a terminal (over ssh: `ssh -t`). It asks for your sudo password.
- It reboots by itself when a step needs it. After each reboot, log in and run the same command again: it continues from the last finished step. Once the step `mounts` is done, a copy of the script is kept in `/data/admin`, so you can also run `bash /data/admin/debian-setup.sh`.
- The log is in `~/debian-setup.log`.

| Command | What it does |
|---|---|
| `bash debian-setup.sh` | Run, or resume where the last run stopped |
| `bash debian-setup.sh --status` | Show the step list, the last finished step and the next one |
| `bash debian-setup.sh --from STEP` | Go back (or forward) to STEP and run from there **to the end**, not just that step |
| `bash debian-setup.sh --help` | Show the header of the script |
| `SKIP_SELFTEST=1 bash debian-setup.sh` | Skip the practice rollback (not advised) |
| `SKIP_UI_CERT=1 bash debian-setup.sh` | Skip the trusted certificate for the Incus web UI |

## The steps

| Step | Reboot after? | By hand |
|---|---|---|
| `base` | yes | [01-base-system.md](01-base-system.md) |
| `subvolumes` | yes | [02-subvolumes-and-mounts.md](02-subvolumes-and-mounts.md) |
| `mounts` | no | [02-subvolumes-and-mounts.md](02-subvolumes-and-mounts.md) |
| `snapshots` | no | [03-snapshots.md](03-snapshots.md) |
| `selftest_run` | yes | [04-practice-rollback.md](04-practice-rollback.md) |
| `selftest_check` | no | [04-practice-rollback.md](04-practice-rollback.md) |
| `system_config` | no | [05-system-config.md](05-system-config.md) |
| `clean_snapshot` | no | [06-clean-snapshot-and-kde.md](06-clean-snapshot-and-kde.md) |
| `kde_install` | yes | [06-clean-snapshot-and-kde.md](06-clean-snapshot-and-kde.md) |
| `apps_check` | no | [07-flatpak-podman-check.md](07-flatpak-podman-check.md) |
| `final` | no | [08-final-check-base-kde.md](08-final-check-base-kde.md) |
| `incus_install` | yes | [09-incus.md](09-incus.md) |
| `incus_init` | no | [09-incus.md](09-incus.md) |
| `incus_check` | no | [09-incus.md](09-incus.md) |
| `incus_cert` | no | [10-incus-trusted-certificate.md](10-incus-trusted-certificate.md) |
| `virtualbox` | yes | [11-virtualbox.md](11-virtualbox.md) |
| `virtualbox_check` | no | [11-virtualbox.md](11-virtualbox.md) |
| `virtualbox_extpack` | no | [12-virtualbox-extension-pack.md](12-virtualbox-extension-pack.md) |

The order matters: do them in this order, and do the reboots.

## How progress is remembered

The script keeps a small file with a line `STEP=<name of the last step that finished>`. It lives in `/data/admin/setup-state` (outside any rollback). Before `/data` exists it is `/var/lib/debian-setup/state`.

- To make a step run next, write the name of the step **before** it. `--from STEP` does this for you and checks the name; use it instead of editing the file.
- If you write a name that does not exist, the script treats it as "nothing done" and starts from the very first step.

## Doing a step by hand

1. Open the file from the table above and follow it.
2. When you are done, tell the script where to continue, using the name of the next step. Example: you installed Incus by hand and want the script to carry on with the check:

   ```bash
   bash /data/admin/debian-setup.sh --from incus_check
   ```

3. Do not use `--from` with an early step to "redo" something: `selftest_run` performs a real rollback and reboots.

## Common situations

- **The script stopped with ERROR.** Read the message, fix the cause and run it again: it resumes at the step that failed. Many messages end with "Stop and show me ...": that is the command whose output you need to look at.
- **Only VirtualBox is missing.** `bash /data/admin/debian-setup.sh --from virtualbox`.
- **VirtualBox was upgraded.** The Extension Pack must match its version: `bash /data/admin/debian-setup.sh --from virtualbox_extpack`.
- **Renewing the Incus web UI certificate.** Follow [10-incus-trusted-certificate.md](10-incus-trusted-certificate.md) by hand. `--from incus_cert` would continue on to the VirtualBox steps.
- **Rolling back the system.** `sudo bash /data/admin/rollback.sh NUMBER` (number from `sudo snapper -c root list`), then reboot. See [03-snapshots.md](03-snapshots.md) and [04-practice-rollback.md](04-practice-rollback.md).

## What lives in `/data/admin`

| File | Where it comes from |
|---|---|
| `debian-setup.sh`, `README.md`, `docs/` | This repository |
| `setup-state` | Written by the script (progress). Not in the repository |
| `apt-snapper.sh`, `rollback.sh` | Written by the step `snapshots`. Not in the repository, because the script recreates them |
| `incus-ui-cert/ca.crt` | Written by the step `incus_cert`. Not in the repository |
