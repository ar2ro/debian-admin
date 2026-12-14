# 06 · Clean snapshot and KDE Plasma (steps `clean_snapshot` and `kde_install`)

## 1. Snapshot of the clean system (`clean_snapshot`)

Do it once:

```bash
sudo snapper -c root list                  # is there already one described "clean netinstall"?
sudo snapper --no-dbus -c root create -d "clean netinstall"
```

## 2. Install KDE Plasma (`kde_install`)

A big download.

```bash
sudo apt install kde-plasma-desktop plasma-nm plasma-discover konsole dolphin yakuake kcalc okular ark krdc mpv gwenview kcolorchooser flatpak plasma-discover-backend-flatpak podman
sudo apt install btrfs-assistant           # optional; fine if it is not available
```

Flatpak's store and permissions:

```bash
flatpak remote-add --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo
flatpak override --user --filesystem=/data     # gives ALL Flatpak apps access to /data
```

Boot into the graphical login:

```bash
sudo systemctl set-default graphical.target
sudo systemctl enable sddm.service
```

## 3. Hand the network to NetworkManager

Debian's installer may have configured the network in `/etc/network/interfaces`, which stops NetworkManager from managing it. If that file contains only comments, `source` lines and the loopback (`lo`), you are done. Otherwise:

```bash
cat /etc/network/interfaces
sudo cp /etc/network/interfaces /etc/network/interfaces.backup
sudoedit /etc/network/interfaces           # put "# " in front of every line except the loopback ones
sudo chmod 600 /etc/network/interfaces /etc/network/interfaces.backup    # they can hold the Wi-Fi password
```

If the old file had `wpa-ssid` and `wpa-psk` lines, save the Wi-Fi network for NetworkManager (or connect from the network applet after the reboot):

```bash
sudo nmcli connection add type wifi con-name "SSID" ssid "SSID" \
  wifi-sec.key-mgmt wpa-psk wifi-sec.psk "PASSWORD" connection.autoconnect yes
```

## 4. Reboot

```bash
sudo reboot
```

You should land on the Plasma login screen.
