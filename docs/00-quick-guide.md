# Quick guide

`debian-setup.sh` takes a fresh Debian netinstall (installed on Btrfs, with the root in a subvolume called `@rootfs`) to a system with snapshots and one-command rollbacks, plus the parts you choose: KDE Plasma, Flatpak, Podman, Incus, VirtualBox. Every step the script does is also written out by hand in the numbered files next to this one.

## Run the script

On a new machine, after the first login:

```bash
wget https://raw.githubusercontent.com/ar2ro/debian-admin/main/debian-setup.sh
bash debian-setup.sh
```

- Run it as your normal user, in a terminal (over ssh: `ssh -t`). It asks for your sudo password.
- The first time, it shows a menu to choose what to install (next section).
- It reboots by itself when a step needs it. After each reboot, log in and run the same command again: it continues where it stopped. Once the step `mounts` is done, a copy of the script is kept in `/data/admin`, so you can also run `bash /data/admin/debian-setup.sh`.
- The log is in `~/debian-setup.log`.

## Choosing what to install

The base system (the Btrfs layout, snapshots and the rollback script) is always installed. Everything else is a *part* you choose:

```
What should be installed on this machine?
The base system (Btrfs layout, snapshots, rollback) is always installed.

  1) [x] KDE Plasma desktop
  2) [x] Flatpak (with Flathub)
  3) [x] Podman
  4) [x] Incus (with its web UI)
  5) [x] Trusted certificate for the Incus web UI (needs Incus)
  6) [x] VirtualBox (with its Extension Pack)

Number to toggle (several allowed, e.g. "1 4"), a = all, n = none, Enter = continue:
```

Type the numbers to switch parts on or off (for example `1 6` to turn off KDE and VirtualBox), `a` for all, `n` for none, and Enter when it looks right. The choice is saved, so the menu does not appear again.

You can also choose without the menu, for example on a headless Incus server:

```bash
bash debian-setup.sh --components incus
COMPONENTS=podman,flatpak bash debian-setup.sh      # same thing, as a variable
```

Names: `kde`, `flatpak`, `podman`, `incus`, `incus_cert`, `virtualbox`, `all`, `none`. The certificate (`incus_cert`) is left out if `incus` is not chosen.

To add or remove a part later, run `bash debian-setup.sh --select` (the menu, starting from the current choice) or `--components LIST`. Only the steps of parts that are chosen and not yet done run; nothing already finished is repeated. Removing a part does not uninstall it.

## Options

| Command | What it does |
|---|---|
| `bash debian-setup.sh` | Run, or resume where the last run stopped |
| `bash debian-setup.sh --select` | Show the menu again |
| `bash debian-setup.sh --components LIST` | Choose the parts without the menu |
| `bash debian-setup.sh --status` | Show the chosen parts and each step: done, pending or skipped |
| `bash debian-setup.sh --from STEP` | Mark STEP and every later step as not done, and run them (only those of chosen parts) |
| `bash debian-setup.sh --help` | Show the header of the script |
| `SKIP_SELFTEST=1 bash debian-setup.sh` | Skip the practice rollback (not advised) |
| `SKIP_UI_CERT=1 bash debian-setup.sh` | Never make browsers trust the Incus web UI |

## The steps

| Step | Part | Reboot after? | By hand |
|---|---|---|---|
| `base` | base system | yes | [01-base-system.md](01-base-system.md) |
| `subvolumes` | base system | yes | [02-subvolumes-and-mounts.md](02-subvolumes-and-mounts.md) |
| `mounts` | base system | no | [02-subvolumes-and-mounts.md](02-subvolumes-and-mounts.md) |
| `snapshots` | base system | no | [03-snapshots.md](03-snapshots.md) |
| `selftest_run` | base system | yes | [04-practice-rollback.md](04-practice-rollback.md) |
| `selftest_check` | base system | no | [04-practice-rollback.md](04-practice-rollback.md) |
| `system_config` | base system | no | [05-system-config.md](05-system-config.md) |
| `clean_snapshot` | base system | no | [06-clean-snapshot-and-kde.md](06-clean-snapshot-and-kde.md) |
| `kde_install` | `kde` | yes | [06-clean-snapshot-and-kde.md](06-clean-snapshot-and-kde.md) |
| `flatpak` | `flatpak` | no | [07-flatpak-and-podman.md](07-flatpak-and-podman.md) |
| `podman` | `podman` | no | [07-flatpak-and-podman.md](07-flatpak-and-podman.md) |
| `apps_check` | `flatpak` or `podman` | no | [07-flatpak-and-podman.md](07-flatpak-and-podman.md) |
| `final` | `kde` | no | [08-final-check-base-kde.md](08-final-check-base-kde.md) |
| `incus_install` | `incus` | yes | [09-incus.md](09-incus.md) |
| `incus_init` | `incus` | no | [09-incus.md](09-incus.md) |
| `incus_check` | `incus` | no | [09-incus.md](09-incus.md) |
| `incus_cert` | `incus_cert` | no | [10-incus-trusted-certificate.md](10-incus-trusted-certificate.md) |
| `virtualbox` | `virtualbox` | yes | [11-virtualbox.md](11-virtualbox.md) |
| `virtualbox_check` | `virtualbox` | no | [11-virtualbox.md](11-virtualbox.md) |
| `virtualbox_extpack` | `virtualbox` | no | [12-virtualbox-extension-pack.md](12-virtualbox-extension-pack.md) |

Steps run in this order, and the base system always comes first. All the Btrfs subvolumes (`@incus`, `@vbox`, `@flatpak` and so on) are created even for parts you did not choose; an empty subvolume costs nothing.

## How progress is remembered

The script keeps two lines in a small file, `/data/admin/setup-state` (outside any rollback; before `/data` exists it is `/var/lib/debian-setup/state`):

```
SELECTED=incus podman
DONE=base subvolumes mounts snapshots ...
```

- `SELECTED` is the chosen parts; `DONE` is the steps that have finished.
- Older versions of the script wrote one line, `STEP=<last finished step>`. It is converted automatically the first time the new version runs, and everything is then considered chosen.
- To redo steps, use `--from STEP` rather than editing the file. If you do edit `DONE` by hand, a misspelled name only means that step runs again.
- A machine reinstalled on top of an old `/data` finds the old state and thinks everything is done. Run `bash debian-setup.sh --from base` once to start over.

## Doing a step by hand

1. Open the file from the table above and follow it.
2. When you are done, tell the script that the step is finished. The easiest way is to have it continue from the next step. Example: you installed Incus by hand and want the script to carry on with the check:

   ```bash
   bash /data/admin/debian-setup.sh --from incus_check
   ```

   This marks `incus_check` and everything after it as not done. Steps before it that were not marked done stay pending and run first, so check with `--status`.
3. Do not use `--from` with an early step to "redo" something: `selftest_run` performs a real rollback and reboots.

## Common situations

- **The script stopped with ERROR.** Read the message, fix the cause and run it again: it resumes at the step that failed. Many messages end with "Stop and show me ...": that is the command whose output you need to look at.
- **Add a part to a machine that is already set up.** `bash /data/admin/debian-setup.sh --select`, switch the part on, Enter. Only its steps run.
- **VirtualBox was upgraded.** The Extension Pack must match its version: `bash /data/admin/debian-setup.sh --from virtualbox_extpack`.
- **Renewing the Incus web UI certificate.** Follow [10-incus-trusted-certificate.md](10-incus-trusted-certificate.md) by hand. `--from incus_cert` would also repeat every later step of the chosen parts.
- **Rolling back the system.** `sudo bash /data/admin/rollback.sh NUMBER` (number from `sudo snapper -c root list`), then reboot. See [03-snapshots.md](03-snapshots.md) and [04-practice-rollback.md](04-practice-rollback.md).

## What lives in `/data/admin`

| File | Where it comes from |
|---|---|
| `debian-setup.sh`, `README.md`, `docs/` | This repository |
| `setup-state` | Written by the script (choice and progress). Not in the repository |
| `apt-snapper.sh`, `rollback.sh` | Written by the step `snapshots`. Not in the repository, because the script recreates them |
| `incus-ui-cert/ca.crt` | Written by the step `incus_cert`. Not in the repository |
