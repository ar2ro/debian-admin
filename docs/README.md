# debian-admin

A setup script for a Debian desktop on Btrfs: separate subvolumes for `/home`, `/data` and the apps' data, snapshots with a one-command rollback, KDE Plasma, Podman, Flatpak, Incus (with its web UI) and VirtualBox. You choose from a menu which parts to install, and it resumes after each reboot.

On a fresh Debian install (Btrfs, root in a subvolume called `@rootfs`), after the first login:

```bash
wget https://raw.githubusercontent.com/ar2ro/debian-admin/main/debian-setup.sh
bash debian-setup.sh
```

Read the script before you run it: it uses `sudo`, edits `/etc/fstab` and reboots the machine.

Everything the script does is also written out by hand in [`docs/`](docs/00-quick-guide.md), which starts with a quick guide.
