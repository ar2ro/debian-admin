# 05 · Backing up `@data` and `@home` (the `bak` command)

`snap` (docs 03 and 04) protects the **system** and lives on the same disk. `bak` protects your **personal data**: it takes Btrfs snapshots of `@data` (`/data`) and `@home` (`/home`) and copies them to places that are not this disk: an external Btrfs drive and other Linux machines over the network. If you wipe the disk or reinstall, you get the data back from there.

Not covered by `bak`: the system (`@rootfs`, use `snap`) and `@incus`, `@vbox`, `@containers`, `@flatpak`, `@log`. Those are deliberately left out for now (see section 7).

## 1. How it works

There are three places a snapshot can be:

| Place | What it is | Role |
|---|---|---|
| live volume | `/data`, `/home` | your files as they are now |
| local snapshots | `/.backups` (the `@backups` subvolume) | short-lived, they only exist to make the next copy fast |
| targets | an external drive, other machines | **the actual backup** |

`bak backup` does three things in a row: **snapshot** (instant, read-only) → **send** to the target (only what changed since the last one) → **tidy up** (apply the retention rules on the target, delete local snapshots that are no longer needed).

Every snapshot on a target is complete and independent. Deleting an older one never breaks a newer one, and each can be restored on its own. A snapshot can also be browsed as a normal read-only folder on the drive.

### Regular and pinned snapshots

| | Regular | Pinned |
|---|---|---|
| made with | `bak backup` | `bak backup -m "text"` |
| name | `data.20260111T103000` | `data-keep.20260111T103000` |
| removed automatically | yes, thinned out by the retention rules (section 4) | **never** |
| removed by hand | `bak delete` | `bak delete` (asks you to type `delete`) |

**A comment pins the snapshot.** No comment, regular. Use comments for the moments you want to be able to return to: "before reorganizing photos", "thesis submitted".

## 2. Setup

### 2.1 Install the command

`bak` needs `btrfs-progs` (already there) and, for network targets, an ssh client. Optional: `sudo apt install pv` shows a progress bar while sending.

Same pattern as `snap`. Run it as your normal user, not with `sudo`:

```bash
bash ./bak install
```

It copies the script to `/data/admin/bak`, links it as `~/.local/bin/bak` and adds tab completion. From then on type `bak ...`; it asks for sudo itself.

### 2.2 Create the local snapshot storage

```bash
bak init
```

This creates the `@backups` subvolume (so that local snapshots live outside any rollback and outside `@data`), shows the line it wants to add to `/etc/fstab`, asks before adding it (a copy is saved as `/etc/fstab.backup-bak`), mounts it at `/.backups`, and writes a sample config to `/data/admin/bak.conf`.

It needs `/data` and `/home` to be the `@data` and `@home` subvolumes from doc 02.

### 2.3 An external drive as a target

The drive must be Btrfs and must be a **different disk** than the system. `bak` refuses a folder on the same disk, because that would protect nothing.

**Check first that the drive is empty, or that you do not need what is on it.** In `lsblk -f`, a drive that already has files shows a used percentage and often a mount point under `/media`. Formatting erases the partition completely. If it holds files (for example your old rsync backup), either use another drive, or shrink its partition with GParted and create a second partition for Btrfs, and keep the old rsync backup until a `bak` restore test (section 6) has passed.

```bash
lsblk -f                                       # find the drive and its partition
# Replace DEVICE below with that partition (for example sdc1). Never paste it unchanged.
sudo umount /dev/DEVICE                        # if the desktop auto-mounted it
sudo mkfs.btrfs -L backup /dev/DEVICE          # ERASES everything on that partition
sudo mkdir -p /mnt/backup-drive
sudo mount /dev/DEVICE /mnt/backup-drive
sudo mkdir /mnt/backup-drive/bak               # bak requires this folder to exist
```

If `mkfs.btrfs` says it cannot probe the device or asks for `-f`, stop and re-check the device name with `lsblk -f`; do not add `-f` just to make the message go away.

Add it to `/data/admin/bak.conf`:

```
target disk /mnt/backup-drive/bak
```

Tips:

- For a drive that is not always plugged in, an fstab line like `LABEL=backup /mnt/backup-drive btrfs noauto,nofail,compress=zstd:3 0 0` lets you do `sudo mount /mnt/backup-drive` when needed. The `compress` option of the *target* decides whether the copies are stored compressed.
- Use a USB 3 port (usually blue) and the cable that came with the drive. To see how it connected: `sudo dmesg | grep -i 'new .*usb device' | tail -3`. "SuperSpeed" is USB 3; "high-speed" means USB 2, about 35 MB/s, so a first full copy of 180 GB takes around 1.5 hours instead of minutes.
- The first copy of a volume is a full copy and cannot resume if it fails: it starts again from zero. That is one more reason to use the fast port and to keep the computer awake (section 7).
- If the drive is encrypted (recommended for a drive that leaves the house), unlock and mount it first; `bak` only needs the mounted folder.
- When done: `sudo umount /mnt/backup-drive`. `bak` runs `sync` at the end of every send, but unmounting is what makes it safe to unplug.

### 2.4 Another Linux machine as a target

The other machine needs Btrfs (the destination folder must be on a Btrfs filesystem), `btrfs-progs`, and an ssh server.

```bash
bak keygen
```

creates a key in `/data/admin/bak-ssh/` and prints the public key plus the commands to run **on the other machine** (a dedicated user `bak`, its `authorized_keys`, and a sudoers file that lets that user run only `btrfs` as root). Then create the destination folder there, owned by that user, on a Btrfs filesystem:

```bash
# on the other machine, as root
install -d -o bak -g bak /srv/backups/mypc
```

and add the target on this machine:

```
target nas bak@192.168.1.20:/srv/backups/mypc
```

If ssh listens on another port, add `ssh_extra -p 2222`.

Security notes:

- Being allowed to run `btrfs` as root is powerful. Treat the key as "root-like on that machine". Use a machine and user dedicated to backups.
- You can lock the key down in the other machine's `authorized_keys` by prefixing the key with `restrict,from="IP-OF-THIS-MACHINE" `.
- The key lives in `/data/admin/bak-ssh/` and is therefore included in your `@data` backups. That is what makes a full restore possible without redoing the ssh setup, but it also means anyone who gets a backup of `@data` gets the key. If that bothers you, keep the key elsewhere (`ssh_key /path` in the config) and accept that you must recreate it after a wipe.

### 2.5 Check it

```bash
bak check            # config, mounts, targets, how old the last backups are
bak check --test     # also sends two tiny test snapshots (full + incremental) to every target
```

`--test` is the one that proves everything works (ssh, sudo, send/receive). It moves no real data and cleans up after itself.

### Config file reference (`/data/admin/bak.conf`)

| Setting | Default | Meaning |
|---|---|---|
| `target NAME PATH` | none | a drive: `/path`; another machine: `[user@]host:/path` |
| `keep_daily` | 7 | regular snapshots: one per day for this many days |
| `keep_weekly` | 4 | one per week for this many weeks |
| `keep_monthly` | 6 | one per month for this many months (counted as 31 days) |
| `warn_days` | 7 | `bak check` warns when the last backup to a target is older |
| `progress` | `yes` | `no` leaves the `pv` progress bar out of the transfer |
| `ssh_key` | `/data/admin/bak-ssh/id_ed25519` | key for network targets |
| `ssh_extra` | none | extra ssh options, e.g. `-p 2222` |
| `allow_same_fs` | `no` | `yes` allows a target on the same disk (not a backup; only for experiments) |

One setting per line, `#` starts a comment. Target names: letters, digits, `-`, `_`.

## 3. Everyday use

```bash
bak backup --to disk                                   # both volumes, regular
bak backup --vol data -m "before reorganizing" --to disk,nas
bak backup --vol home --to all
bak list
```

| Option | Meaning |
|---|---|
| `--vol data`, `--vol home`, `--vol data,home` | which volumes (default: both) |
| `--to NAME`, `--to disk,nas`, `--to all` | which targets. Optional when you have only one |
| `-m "text"` / `--comment` | pins the snapshot (never pruned) |
| `--dry-run` / `-n` | show what would happen, change nothing |

`--to all` skips targets that are not reachable (drive unplugged, machine off) and still succeeds if at least one worked. Naming a target explicitly makes it an error when that target is not reachable.

If a target is missing, nothing is lost: the new snapshot stays on this disk, and the next backup to that target sends everything it missed.

### `bak list`

```
Targets  disk (connected)  nas (not connected: last known list, marked *)

data  (@data, /data)
  data-keep.20261216T055622    pinned   "final regression"      local disk nas*
  data.20261216T055540         regular                          disk nas*
```

The last column shows where each snapshot exists (`local` = on this disk). A `*` means "from the last time that target was seen": the target is not connected right now. `bak list --cached` never contacts the targets. Copy snapshot names from here for `bak delete` and `bak restore`.

### What changed between backups

Every snapshot sent to a target gets a plain-text report next to it, `BASE/data/NAME.changes.txt` (the comment of a pinned one is in `NAME.comment`, same folder). It has the comment, totals, and one line per file: `DELETED`, `MOVED`, `MODIFIED`, `ADDED` or `METADATA` (permissions or owner only), compared with the snapshot before it on that target.

```bash
bak history thesis.odt        # every report line mentioning it, with the backup date
bak report                    # create reports for backups that have none
```

- A date means "first seen by this backup": the change happened between the previous backup and that one. A file created and deleted between two backups is never seen.
- The first report of a volume lists everything as `ADDED`.
- Reports are kept when a snapshot is pruned or deleted, so the history stays. File names remain readable in them; remove the `.changes.txt` by hand if that matters.
- "Modified" means a different size or modification time. Contents are not compared.
- Needs `python3` on this machine. For network targets, `bak report` can only fill in a report if the snapshots are still on this disk.

### Taking the steps separately

```bash
bak snap --vol data -m "before the move"     # snapshot only, nothing sent
bak send --to disk                           # later: send whatever the target is missing
bak prune                                    # apply retention now (no new snapshot)
```

### Deleting

```bash
bak delete data.20261215T200000 --from disk
bak delete data-keep.20261216T055245 --from all
```

`--from` is required (`local`, a target name, several separated by commas, or `all`). It shows what will go and asks first. Pinned snapshots need you to type `delete`.

## 4. What is kept, and where

### On the targets

Pinned snapshots are never touched. Regular snapshots are thinned out like this:

| Age | Kept |
|---|---|
| today and the last 7 days (`keep_daily`) | the newest snapshot of each day |
| up to 4 weeks (`keep_weekly`) | the newest of each week |
| up to 6 months (`keep_monthly`) | the newest of each month |
| older | deleted |

Always kept, whatever the rules say: the newest regular snapshot and the one that the next incremental send will start from.

So if you run `bak backup` five times today, one of today's regular snapshots stays (the last), and the other four are removed at the end of that run. Add a comment when you want one of them to survive.

### On this disk

Local snapshots exist only to make the next send incremental, so `bak` keeps very few:

- for each target, the newest snapshot that target has (the starting point of the next incremental send),
- pinned snapshots that some target still misses,
- snapshots that were never sent (newer than anything a target has), so that nothing exists only here by accident and gets deleted.

Everything else is deleted after a successful send. Right after a normal `bak backup` you will see one local snapshot per volume and target.

### Space

A snapshot costs nothing until files change. Deleted or changed files keep using space for as long as a snapshot references them, on the drive and on this disk. Pinned snapshots therefore cost space until you delete them. `bak check` warns at 90% full.

## 5. Restoring

### Which kind of restore?

| Situation | Use |
|---|---|
| deleted or damaged some files or folders | **files** mode |
| wiped `/data` (`rm -rf`) but the disk and system are fine | **files** mode, in place |
| want to look at an old version | **files** mode, side folder |
| new or wiped disk, fresh install | **volume** mode |
| want to install another system with the same data | **volume** mode |

You can pick any snapshot that still exists: regular, pinned, from the drive or from another machine.

```bash
bak restore
```

asks, in order: which volume, which source (local, `disk`, `nas`; only reachable ones with snapshots are offered), which snapshot (newest first, with date, kind and comment), and which mode. Everything can also be given as options for a non-interactive run:

```bash
bak restore --vol data --from disk --snap data.20261210T120000 --mode files --path docs/thesis --yes
```

### Files mode

By default files go into a **new folder** inside the volume: `/data/restore-SNAPSHOTNAME`. Look through it and move what you need. When the source is on this disk, the copy shares its disk space with the snapshot (it is instant and free until you change something).

| Option | Effect |
|---|---|
| `--path docs/thesis` | only this file or folder (relative to the volume; repeatable) |
| `--to-dir /some/folder` | copy there instead |
| `--in-place` | copy straight into the live volume. Files with the same path are **overwritten**; nothing is deleted |

Ownership, permissions, timestamps, hard links and extended attributes are preserved.

If the snapshot is on another machine, `bak` first copies it to this disk (incrementally when it can), restores the files and removes that temporary copy. `--path` makes the restore small, but the transfer itself is the whole snapshot (or its difference to a local one). Restoring from an external drive reads the files directly, with no temporary copy.

**You wiped `/data`:** `/data/admin/bak` and the config are gone too. Use the copies that `bak` keeps on every target:

```bash
sudo bash /mnt/backup-drive/bak/bak restore --conf /mnt/backup-drive/bak/bak.conf
```

(For a network-only setup the ssh key was in `/data` as well; see "volume mode" below, or restore from the drive first.)

### Volume mode (wiped disk, reinstall)

This replaces the whole `@data` (or `@home`) with the snapshot. The volume that was there is **not deleted**, it is renamed to `@data.old-DATE`.

Starting from a fresh Debian install:

1. Do the setup of doc 02 (create the subvolumes, fstab lines, mount points). `@data` and `@home` may be empty.
2. Plug in the drive and mount it, e.g. `sudo mount /dev/sdb1 /mnt/backup-drive`.
3. Create the local snapshot storage, using the script copy from the drive:
   ```bash
   sudo bash /mnt/backup-drive/bak/bak init
   ```
4. Restore `data` first (it contains `bak` itself, the config and the ssh key):
   ```bash
   sudo bash /mnt/backup-drive/bak/bak restore --conf /mnt/backup-drive/bak/bak.conf
   # choose: volume data, source disk, snapshot, mode volume
   ```
5. `sudo reboot` (or unmount and mount `/data` if nothing is using it).
6. Repeat step 4 for `home`, from a text console without your desktop session if possible, then reboot again.
7. Back in the normal system: `bash /data/admin/bak install`, then `bak check --test`, and `bak old` to see the previous volumes. Delete them with `bak old rm NAME` when you are sure.

Notes:

- Everything written to `/data` between the restore and the reboot ends up in the *old* volume. Reboot right away.
- Files are stored with numeric user IDs. A reinstalled system must give your user the same ID (normally 1000), otherwise ownership looks wrong. Check with `id`.
- The first `bak backup` after a restore is incremental again as long as a snapshot that the target also has still exists here.

### Restoring without `bak`

Every target has a `RESTORE.txt` with the plain commands for its own paths. Short version, as root, for one volume:

```bash
mkdir -p /run/btrfs-top && mount -o subvolid=5 /dev/DISK /run/btrfs-top
btrfs send /mnt/backup-drive/bak/data/NAME | btrfs receive /run/btrfs-top/
mv /run/btrfs-top/@data /run/btrfs-top/@data.old          # only if an @data exists
btrfs subvolume snapshot /run/btrfs-top/NAME /run/btrfs-top/@data
umount /run/btrfs-top
```

For a network target use `ssh user@host sudo btrfs send /path/data/NAME | btrfs receive ...`. And for a few files you do not need any of this: a snapshot on the drive is a normal folder, `cp -a /mnt/backup-drive/bak/data/NAME/docs/file .` works.

## 6. Test your backup

A backup you have never restored is a hope, not a backup. Do this once now and again after changing anything:

```bash
bak backup --to all -m "restore test"
bak list --vol data                                   # copy the name of that snapshot
bak restore --vol data --from disk --snap NAME --mode files --path docs --yes
sudo diff -r /data/restore-NAME/docs /data/docs && echo "IDENTICAL"   # if nothing changed since
sudo rm -rf /data/restore-NAME
```

Repeat with `--from nas` to prove the network copy as well.

Do one **volume** restore on a spare disk or a virtual machine before you rely on it for a real reinstall.

## 7. Limits and good habits

- **Snapshots are crash-consistent**, like pulling the power plug. Fine for documents and photos. Close programs that keep databases open (browsers, mail clients) when you back up `@home`, or accept that those files are restored as after a crash. Do not keep running VM disks in `/data`.
- **Incus, VirtualBox and containers are not included**, on purpose. Incus on a Btrfs pool keeps each container in nested subvolumes that a snapshot of `@incus` does not contain, and running VMs are not consistent without stopping them. When you want them, plan it separately.
- **The system is not included.** After a reinstall you run your setup script, then restore the data volumes.
- **Two copies are better than one, three better still.** The drive and the machine on the network are different failure domains; keep one of them in another place.
- **Run `sudo btrfs scrub start -B /mnt/backup-drive`** now and then (and on the other machine) to find silent corruption early.
- **Keep the computer awake while it runs.** A suspend in the middle of a transfer can break it. `bak backup`, `send`, `restore`, `prune` and `check` ask systemd not to suspend or idle the computer while they run (when systemd's inhibitor works on your system). If you stop `bak` or use another way of starting it, disable automatic suspend in your power settings for the first big copy.
- **Clock.** Retention uses the system clock. If the newest snapshot is dated in the future, `bak` refuses to prune and warns.
- **Automation is not set up.** `bak backup --to all` asks nothing and is safe to run from a timer. An optional example (not tested here), `/etc/systemd/system/bak.service` and `bak.timer`:
  ```ini
  # bak.service
  [Unit]
  Description=bak backup
  [Service]
  Type=oneshot
  ExecStart=/usr/bin/bash /data/admin/bak backup --to all

  # bak.timer
  [Timer]
  OnCalendar=daily
  Persistent=true
  [Install]
  WantedBy=timers.target
  ```
  then `sudo systemctl enable --now bak.timer`. Regular snapshots made this way are thinned by the retention rules; add comments by hand for the ones you want to keep.
- **Design note.** `bak` uses plain `btrfs send` and `btrfs receive` and no other backup program, so that the restore path works from `RESTORE.txt` on a bare system.

## 8. Command reference

| Command | What it does |
|---|---|
| `bak backup` | snapshot + send + tidy up |
| `bak snap` | snapshot only |
| `bak send` | send what targets are missing, then tidy up |
| `bak prune` | apply retention now |
| `bak list [--cached]` | what exists and where |
| `bak delete NAME... --from WHERE` | delete snapshots, including pinned |
| `bak restore` | guided restore (`--conf FILE` to use another config) |
| `bak history TEXT` | search the change reports |
| `bak report` | create missing change reports |
| `bak check [--test]` | health check; `--test` proves send/receive |
| `bak init` | one-time setup of `@backups` and sample config |
| `bak keygen` | ssh key for network targets |
| `bak old [list\|rm NAME]` | previous volumes left by a volume restore |
| `bak install` | link in `~/.local/bin` and tab completion |
| `bak help [COMMAND]` | built-in summary |

## 9. Where things are

| What | Where |
|---|---|
| the script | `/data/admin/bak` (linked from `~/.local/bin/bak`) |
| config | `/data/admin/bak.conf` |
| ssh key and known hosts | `/data/admin/bak-ssh/` |
| local snapshots | `/.backups/data/`, `/.backups/home/` (root only) |
| last known contents of each target | `/.backups/.cache/` |
| on a target | `BASE/data/NAME`, `BASE/home/NAME`, `NAME.comment` for pinned ones, `NAME.changes.txt` |
| also on each target | `BASE/RESTORE.txt`, `BASE/bak` (script copy), `BASE/bak.conf` |
| lock | `/run/bak.lock` (only one `bak` runs at a time) |

## 10. Troubleshooting

| Symptom | What to do |
|---|---|
| `... is not the @backups subvolume` | `bak init`, or `sudo mount /.backups` and check the fstab line |
| `... is on the same disk as your data` | the target folder must be on another disk. Mount the drive, and check `findmnt` |
| `does not exist (is the drive plugged in and mounted?)` | mount the drive, then `bak send` |
| `cannot log in over ssh: ... Permission denied` | the public key from `bak keygen` is not in the other user's `authorized_keys` |
| `'sudo btrfs' does not work on the remote machine` | the sudoers line is missing or the path of `btrfs` differs (`command -v btrfs` there) |
| `... is not on Btrfs on the remote machine` | the destination folder must be on a Btrfs filesystem |
| `ERROR: crc32 mismatch in command` while sending | the data stream was damaged between `btrfs send` and `btrfs receive`. Nothing is lost; `bak` removes the unfinished copy. Check, in this order: did the computer suspend (`journalctl -b \| grep -iE 'suspend\|sleep'`)? Is the drive on a USB 3 port with a good cable (`dmesg \| grep -iE 'usb.*reset'`)? Test the stream without the drive: `sudo bash -c 'btrfs send -q /.backups/data/SNAPSHOT \| pv -pterb \| btrfs receive --dump > /dev/null'`. If that also reports a crc32 error, the cause is the computer itself (memory test), not the drive. `progress no` in the config takes `pv` out of the path |
| `incremental send failed, trying a full copy` | harmless: the starting-point snapshot did not match; the full copy is slower |
| `unfinished copy of ...` | an earlier send was interrupted; the next `bak send` removes it and sends again |
| `another bak is running` | wait for it to finish (a timer run, or another terminal) |
| `No config at ...` after a wipe | `bak restore --conf /path/to/drive/bak/bak.conf` |
| a pinned snapshot you no longer want | `bak delete NAME --from all` |
| disk filling up | `bak list` (old pinned snapshots), `bak old` (previous volumes), `bak check` |

## Check

```bash
bak check --test
bak list
bak help
```
