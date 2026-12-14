# 01 · Base system (step `base`)

Updates Debian, installs the base tools, sets up compressed swap in RAM (zram) and turns on compression for `/`. Ends with a reboot.

## 1. Update and install the base tools

```bash
sudo apt update
sudo apt full-upgrade
sudo apt install btrfs-progs git vim rsync curl gnupg ca-certificates systemd-zram-generator
```

## 2. Compressed swap in RAM

```bash
sudo tee /etc/systemd/zram-generator.conf <<'EOS'
[zram0]
zram-size = ram / 2
compression-algorithm = zstd
swap-priority = 100
EOS
```

## 3. Compression on `/`

Keep a backup, then edit `/etc/fstab`:

```bash
sudo cp /etc/fstab /etc/fstab.backup
sudoedit /etc/fstab
```

Find the line whose mount point is `/` and type is `btrfs`, and add `,compress=zstd:1` to its options (the fourth column):

```
UUID=xxxx  /  btrfs  subvol=@rootfs,compress=zstd:1  0  0
```

(The options on your line may differ; only add the compression option at the end.) Then check the file:

```bash
sudo findmnt --verify      # there must be no [E] lines
```

## 4. Reboot

```bash
sudo reboot
```

## Check

```bash
swapon --show              # a /dev/zram0 line
findmnt -no OPTIONS /      # contains compress=zstd:1
```
