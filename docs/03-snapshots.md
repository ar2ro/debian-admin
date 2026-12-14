# 03 · Snapshots and rollback (step `snapshots`)

Installs snapper, keeps its snapshots in their own subvolume (`@snapshots`), makes one snapshot of `/` before every `apt` change (keeping the last two) and installs the rollback script.

## 1. Install snapper and create its configuration

```bash
sudo apt install snapper
sudo snapper -c root create-config /       # skip if /etc/snapper/configs/root already exists
```

## 2. Move snapshot storage to `@snapshots`

`create-config` makes a `/.snapshots` subvolume inside `@rootfs`. A rollback would replace it, so replace it with a separate subvolume.

```bash
TOP=/run/btrfs-top
DEV=$(findmnt -no SOURCE / | sed 's/\[.*//')
sudo mkdir -p "$TOP"
sudo mount -o subvolid=5 "$DEV" "$TOP"
sudo btrfs subvolume create "$TOP/@snapshots"
sudo btrfs subvolume delete /.snapshots
sudo mkdir -p /.snapshots
findmnt -no UUID /                         # note the UUID
sudo cp /etc/fstab /etc/fstab.backup
```

Add this line to `/etc/fstab` (`sudoedit /etc/fstab`):

```
UUID=<UUID> /.snapshots           btrfs subvol=@snapshots,compress=zstd:1 0 0
```

```bash
sudo findmnt --verify
sudo systemctl daemon-reload
sudo mount /.snapshots
sudo chmod 750 /.snapshots
sudo umount "$TOP"
```

## 3. No automatic snapshots, keep two

```bash
sudo snapper -c root set-config \
  TIMELINE_CREATE=no \
  TIMELINE_LIMIT_HOURLY=0 TIMELINE_LIMIT_DAILY=0 TIMELINE_LIMIT_WEEKLY=0 \
  TIMELINE_LIMIT_MONTHLY=0 TIMELINE_LIMIT_YEARLY=0 \
  NUMBER_CLEANUP=yes NUMBER_LIMIT=2 NUMBER_LIMIT_IMPORTANT=2 NUMBER_MIN_AGE=0
sudo systemctl mask --now snapper-timeline.timer snapper-boot.timer
sudo systemctl enable --now snapper-cleanup.timer
systemctl list-timers 'snapper*'
```

## 4. Turn off Debian's own apt hook

In `/etc/default/snapper` the line `DISABLE_APT_SNAPSHOT` must be `"yes"`. Change it if it exists, or add it:

```bash
grep DISABLE_APT_SNAPSHOT /etc/default/snapper
# if it exists:
sudo sed -i 's/^DISABLE_APT_SNAPSHOT=.*/DISABLE_APT_SNAPSHOT="yes"/' /etc/default/snapper
# if it does not:
echo 'DISABLE_APT_SNAPSHOT="yes"' | sudo tee -a /etc/default/snapper
```

## 5. Our own apt hook

This script is called by apt just before dpkg changes anything. The folder `/data/admin` is outside the rollbacks, so the hook survives them.

```bash
sudo mkdir -p /data/admin
sudo tee /data/admin/apt-snapper.sh <<'EOS'
#!/bin/bash
# Called by apt just before dpkg changes anything. Takes one snapshot of /
# named after the apt command line. It must never stop apt: it always exits 0.
# "apt update" never reaches dpkg, so apt never calls this script for it.

# Verbs that must NOT create a snapshot (add your own, separated by |):
SKIP='update|clean|autoclean|download|source|changelog|policy|show|search|list'

# Find the apt command that started us by walking up the process tree.
pid=$$
cmd=""
apt_pid=""
while [[ -n $pid && $pid -gt 1 ]]; do
  comm=$(cat "/proc/$pid/comm" 2>/dev/null) || break
  case $comm in
    apt|apt-get|aptitude)
      apt_pid=$pid
      cmd=$(tr '\0' ' ' < "/proc/$pid/cmdline")
      break ;;
  esac
  pid=$(awk '/^PPid:/{print $2}' "/proc/$pid/status" 2>/dev/null) || break
done

if [[ -z $cmd ]]; then
  desc="package change (Discover or another tool)"
else
  verb=$(awk '{ for (i = 2; i <= NF; i++) { if (skip) { skip = 0; continue }
                if ($i == "-o" || $i == "-c" || $i == "-t" || $i == "-a") { skip = 1; continue }
                if ($i !~ /^-/) { print $i; exit } } }' <<< "$cmd")
  [[ $verb =~ ^($SKIP)$ ]] && exit 0
  # apt may call dpkg more than once: one snapshot per apt run
  [[ $(cat /run/apt-snapper.last 2>/dev/null) == "$apt_pid" ]] && exit 0
  echo "$apt_pid" > /run/apt-snapper.last
  desc=$(tr -c '[:print:]' ' ' <<< "$cmd" | tr -s ' ' | sed 's/^ *//; s/ *$//' | cut -c1-200)
fi

snapper --no-dbus -c root create --type single --cleanup-algorithm number --description "$desc" >/dev/null 2>&1
snapper --no-dbus -c root cleanup number >/dev/null 2>&1
exit 0
EOS
sudo chmod 755 /data/admin/apt-snapper.sh
bash -n /data/admin/apt-snapper.sh
sudo tee /etc/apt/apt.conf.d/81snapper-command <<'EOS'
DPkg::Pre-Invoke { "[ -r /data/admin/apt-snapper.sh ] && bash /data/admin/apt-snapper.sh || true"; };
EOS
```

## 6. The rollback script

```bash
sudo tee /data/admin/rollback.sh <<'EOS'
#!/bin/bash
# Usage: sudo bash /data/admin/rollback.sh SNAPSHOT_NUMBER [BTRFS_DEVICE]
# BTRFS_DEVICE is only needed from a live USB, e.g. /dev/nvme0n1p3
set -euo pipefail
[[ $EUID -eq 0 ]] || { echo "Run with sudo"; exit 1; }
N=${1:-}
[[ $N =~ ^[0-9]+$ ]] || { echo "Give a snapshot number"; exit 1; }

ROOT_SV=@rootfs
TOP=/run/btrfs-top
DEV=${2:-$(findmnt -no SOURCE / | sed 's/\[.*//')}
[[ -b $DEV ]] || { echo "$DEV is not a block device"; exit 1; }
mkdir -p "$TOP"
mountpoint -q "$TOP" || mount -o subvolid=5 "$DEV" "$TOP"
trap 'umount "$TOP" 2>/dev/null || true' EXIT

SRC="$TOP/@snapshots/$N/snapshot"
[[ -d $SRC ]] || { echo "Snapshot $N not found"; exit 1; }
[[ -d $TOP/$ROOT_SV ]] || { echo "$ROOT_SV not found"; exit 1; }
read -rp "Replace the system with snapshot $N? (yes/no) " answer
[[ $answer == yes ]] || exit 0

OLD="$ROOT_SV.old-$(date +%Y%m%d-%H%M%S)"
mv "$TOP/$ROOT_SV" "$TOP/$OLD"
if ! btrfs subvolume snapshot "$SRC" "$TOP/$ROOT_SV"; then
    mv "$TOP/$OLD" "$TOP/$ROOT_SV"
    echo "Failed. Nothing changed."
    exit 1
fi
echo "Done. Previous system saved as $OLD"
echo "Kernels in this snapshot:"; ls "$TOP/$ROOT_SV/usr/lib/modules" || true
echo "Next: sudo reboot. Read debian-09-recovery.md."
EOS
sudo chmod +x /data/admin/rollback.sh
bash -n /data/admin/rollback.sh
```

## Using the rollback

```bash
sudo snapper -c root list                  # find the snapshot number
sudo bash /data/admin/rollback.sh NUMBER   # answer yes; note the printed "@rootfs.old-..." name
sudo reboot
```

From a live USB, give the Btrfs device as the second argument (for example `/dev/nvme0n1p3`). The previous system stays as `@rootfs.old-DATE` on the disk until you delete it.

## Check

```bash
findmnt -no FSROOT /.snapshots             # /@snapshots
ls /etc/apt/apt.conf.d | grep snapper      # 81snapper-command
sudo snapper -c root get-config | grep -E 'TIMELINE_CREATE|NUMBER_LIMIT'
```
