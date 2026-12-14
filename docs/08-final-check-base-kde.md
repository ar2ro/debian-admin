# 08 · Final check and the "Base KDE" snapshot (step `final`)

Only for machines with the part `kde`.

Do this from Konsole inside the Plasma desktop, not from a text console.

```bash
systemctl is-active display-manager        # active
nmcli device status                        # your network device is "connected"
```

If it is not connected, connect from the network applet in the Plasma panel.

When the desktop starts and the network works, take the snapshot (once):

```bash
sudo snapper -c root list                  # is there already one described "Base KDE"?
sudo snapper --no-dbus -c root create -d "Base KDE"
sudo snapper -c root list
```

If the desktop does not start or the network does not work, do not take the snapshot. Fix it first.

This is the clean KDE base you can roll back to. Everything after it (Incus, VirtualBox) lives in the apt-snapshot history, which only keeps the last two.
