# 05 · Backports and IPv4 (step `system_config`)

## 1. Backports repository

This only works on a stable Debian release (`VERSION_ID` is set in `/etc/os-release`). The codename (for example `trixie`) is read from the same file.

```bash
. /etc/os-release
echo "$VERSION_CODENAME"
sudo tee /etc/apt/sources.list.d/debian-backports.sources <<EOS
Types: deb
URIs: http://deb.debian.org/debian
Suites: $VERSION_CODENAME-backports
Components: main non-free-firmware
Enabled: yes
Signed-By: /usr/share/keyrings/debian-archive-keyring.gpg
EOS
sudo chmod 644 /etc/apt/sources.list.d/debian-backports.sources
sudo apt update
apt-cache policy | grep backports          # must show the backports repository
```

## 2. Prefer IPv4 over IPv6

One `precedence` line replaces glibc's whole default table, so all five lines are written:

```bash
sudo touch /etc/gai.conf
sudo cp -n /etc/gai.conf /etc/gai.conf.backup
sudo sed -i -E '/^[[:space:]]*precedence[[:space:]]/d; /^# debian-setup: prefer IPv4$/d' /etc/gai.conf
sudo tee -a /etc/gai.conf <<'EOS'
# debian-setup: prefer IPv4
precedence ::1/128       50
precedence ::/0          40
precedence 2002::/16     30
precedence ::/96         20
precedence ::ffff:0:0/96 100
EOS
```

## Undo

```bash
sudo rm /etc/apt/sources.list.d/debian-backports.sources && sudo apt update
sudo cp /etc/gai.conf.backup /etc/gai.conf
```
