# 02 · Subvolumes and mounts (steps `subvolumes` and `mounts`)

Creates separate Btrfs subvolumes for the things a rollback must not touch (home, data, Incus, VirtualBox, containers, Flatpak, logs), copies what already exists into them and mounts them through `/etc/fstab`. Ends with a reboot.

Before you start, confirm the layout:

```bash
findmnt -no FSTYPE /       # btrfs
findmnt -no FSROOT /       # /@rootfs
```

## 1. Mount the top level of the disk

```bash
TOP=/run/btrfs-top
DEV=$(findmnt -no SOURCE / | sed 's/\[.*//')
sudo mkdir -p "$TOP"
sudo mount -o subvolid=5 "$DEV" "$TOP"
```

## 2. Create the subvolumes

```bash
for sv in home data incus vbox containers flatpak log; do
  [ -d "$TOP/@$sv" ] || sudo btrfs subvolume create "$TOP/@$sv"
done
sudo chattr +C "$TOP/@vbox"      # only while @vbox is empty: no copy-on-write for VM disks
```

## 3. Copy what already exists into them

Do this once, before the reboot. Skip a line if its source folder does not exist.

```bash
sudo cp -a --reflink=auto /home/. "$TOP/@home/"
sudo cp -a --reflink=auto /var/log/. "$TOP/@log/"
sudo chmod --reference=/var/log "$TOP/@log"
sudo chown --reference=/var/log "$TOP/@log"
sudo cp -a --reflink=auto /var/lib/flatpak/. "$TOP/@flatpak/"
sudo cp -a --reflink=auto /var/lib/containers/. "$TOP/@containers/"
```

## 4. Create the mount points

```bash
sudo mkdir -p /data /vms/virtualbox /var/lib/incus /var/lib/containers /var/lib/flatpak
```

## 5. Add the mounts to `/etc/fstab`

```bash
findmnt -no UUID /                 # note the UUID
sudo cp /etc/fstab /etc/fstab.backup
sudoedit /etc/fstab
```

Append these seven lines, with your UUID:

```
UUID=<UUID> /home                 btrfs subvol=@home,compress=zstd:1 0 0
UUID=<UUID> /data                 btrfs subvol=@data,compress=zstd:1 0 0
UUID=<UUID> /var/lib/incus        btrfs subvol=@incus,compress=zstd:1 0 0
UUID=<UUID> /vms/virtualbox       btrfs subvol=@vbox,compress=zstd:1 0 0
UUID=<UUID> /var/lib/containers   btrfs subvol=@containers,compress=zstd:1 0 0
UUID=<UUID> /var/lib/flatpak      btrfs subvol=@flatpak,compress=zstd:1 0 0
UUID=<UUID> /var/log              btrfs subvol=@log,compress=zstd:1 0 0
```

```bash
sudo findmnt --verify              # no [E] lines
```

## 6. Unmount the top level and reboot

```bash
sudo umount /run/btrfs-top
sudo reboot
```

## Check (step `mounts`)

Each folder must come from its own subvolume:

```bash
for pair in /home:home /data:data /var/lib/incus:incus /vms/virtualbox:vbox \
            /var/lib/containers:containers /var/lib/flatpak:flatpak /var/log:log; do
  echo "${pair%%:*}  ->  $(findmnt -no FSROOT "${pair%%:*}")   (expected /@${pair##*:})"
done
```

Then give yourself the two folders and create the admin folder:

```bash
sudo chown "$USER:$USER" /data /vms/virtualbox
sudo mkdir -p /data/admin
```

The script also keeps its progress file in `/data/admin/setup-state` and a copy of itself in `/data/admin/debian-setup.sh` from here on. By hand you only need `/data/admin` to exist.
