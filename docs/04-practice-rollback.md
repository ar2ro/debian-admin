# 04 · Practice rollback (steps `selftest_run` and `selftest_check`)

Proves that the apt hook and the rollback really work, before you depend on them. The system reboots into the rolled-back state. The script skips all of this when you run it with `SKIP_SELFTEST=1`.

## Part 1: the hook and a real rollback (`selftest_run`)

Start clean:

```bash
dpkg -l cowsay 2>/dev/null | grep '^ii' && sudo apt purge -y cowsay
```

`apt update` must **not** create a snapshot. Count the snapshots before and after; the number must be the same:

```bash
sudo snapper -c root list
sudo apt update
sudo snapper -c root list
```

Installing a package must create one, described with the apt command line and with cleanup `number`:

```bash
sudo apt install -y cowsay
sudo snapper -c root list                  # a new snapshot mentioning cowsay; note its NUMBER
sudo snapper -c root list --columns number,cleanup,description
```

Roll back to it. Answer `yes` and note the `@rootfs.old-...` name it prints:

```bash
sudo bash /data/admin/rollback.sh NUMBER
sudo reboot
```

## Part 2: check the result (`selftest_check`)

```bash
dpkg -l cowsay 2>/dev/null | grep '^ii'    # prints nothing: cowsay is gone
findmnt -no FSROOT /                       # /@rootfs
```

Delete the old system left by the rollback:

```bash
TOP=/run/btrfs-top
DEV=$(findmnt -no SOURCE / | sed 's/\[.*//')
sudo mkdir -p "$TOP"
sudo mount -o subvolid=5 "$DEV" "$TOP"
sudo btrfs subvolume delete --recursive "$TOP/@rootfs.old-DATE-TIME"     # the name you noted
sudo umount "$TOP"
```

Check that only two apt snapshots are kept:

```bash
sudo apt install -y hello
sudo apt remove -y hello
sudo apt install -y hello
sudo apt remove -y hello
sudo snapper -c root list --columns number,cleanup,description
```

You must see exactly two snapshots with cleanup `number`, and none described `boot`. If a `boot` snapshot exists, look at `systemctl list-timers 'snapper*'`.
