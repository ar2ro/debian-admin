#!/bin/bash
#
# debian-setup.sh
#
# Automates the guides from the first login after the netinstall (the part of
# debian-02 that starts with "Then update, install the tools the next stages
# need") up to a working KDE Plasma desktop with a "Base KDE" snapshot
# (the end of debian-05), then the apps guide (debian-02-apps.md): Podman and
# Flatpak checks, Incus with its web UI, and VirtualBox with its Extension Pack. Afterwards, continue
# with debian-06-config.md.
#
#   SKIP_UI_CERT=1 bash debian-setup.sh    do not make the browser trust the
#                                          Incus web UI at https://127.0.0.1:8443
#
#   bash debian-setup.sh              run, or resume where the last run stopped
#   bash debian-setup.sh --status     show progress
#   bash debian-setup.sh --from STEP  redo from STEP (names in --status)
#   SKIP_SELFTEST=1 bash debian-setup.sh   skip the practice rollback (not advised)
#
# Run it as your normal user, in a terminal (over ssh: ssh -t). It uses sudo and
# asks for your password. It reboots by itself when a step needs it. After each
# reboot, log in and run it again: it continues from the last finished step.
# A log is kept in ~/debian-setup.log.
#
# New machine:   wget https://raw.githubusercontent.com/ar2ro/debian-admin/main/debian-setup.sh
#                bash debian-setup.sh
# Every step also has manual instructions: docs/ in https://github.com/ar2ro/debian-admin

set -Eeuo pipefail

KDE_PACKAGES=(kde-plasma-desktop plasma-nm plasma-discover konsole dolphin yakuake kcalc okular ark krdc mpv gwenview kcolorchooser flatpak plasma-discover-backend-flatpak podman)
BASE_PACKAGES=(btrfs-progs git vim rsync curl gnupg ca-certificates systemd-zram-generator)

STEPS=(base subvolumes mounts snapshots selftest_run selftest_check system_config clean_snapshot kde_install apps_check final
       incus_install incus_init incus_check incus_cert virtualbox virtualbox_check virtualbox_extpack)

STATE_OLD=${STATE_OLD:-/var/lib/debian-setup/state}   # before /data exists
STATE_NEW=${STATE_NEW:-/data/admin/setup-state}       # outside rollbacks
SNAPDIR=${SNAPDIR:-/.snapshots}
TOP=${TOP:-/run/btrfs-top}
LOG=${LOG:-$HOME/debian-setup.log}
SELF=$(readlink -f "${BASH_SOURCE[0]}")
REBOOT=0
CURRENT=""

# ---------------------------------------------------------------- helpers

say()  { printf '\n\033[1;34m==> %s\033[0m\n' "$*"; }
warn() { printf '\033[1;33mWARNING: %s\033[0m\n' "$*" >&2; }
die()  { printf '\n\033[1;31mERROR: %s\033[0m\n' "$*" >&2; exit 1; }

on_error() {
  printf '\n\033[1;31mFailed in step "%s" (line %s).\033[0m\n' "${CURRENT:-start}" "$1" >&2
  printf 'Fix the problem and run this script again: it resumes from this step.\n' >&2
}
trap 'on_error $LINENO' ERR

apt_get() {
  sudo env DEBIAN_FRONTEND=noninteractive apt-get -y \
    -oDpkg::Options::=--force-confdef -oDpkg::Options::=--force-confold "$@"
}

apt_get_interactive() {   # same as apt_get, but lets debconf ask questions (Secure Boot password)
  sudo apt-get -y -oDpkg::Options::=--force-confdef -oDpkg::Options::=--force-confold "$@"
}

# repo_candidate_ok PACKAGE HOST: true if the version apt would install comes from HOST
repo_candidate_ok() {
  local cand
  cand=$(apt-cache policy "$1" | awk '/Candidate:/ { print $2 }')
  [[ -n $cand && $cand != "(none)" ]] || return 1
  apt-cache policy "$1" | awk -v c="$cand" -v h="$2" '
    /Version table:/ { t = 1; next }
    !t { next }
    { v = ($1 == "***") ? $2 : $1; isver = ($1 == "***") ? (NF == 3) : (NF == 2) }
    isver { on = (v == c); next }
    on && index($0, h) { f = 1 }
    END { exit !f }'
}

secure_boot_on() {
  local out
  out=$(mokutil --sb-state 2>&1 || true)
  grep -qi 'SecureBoot enabled' <<< "$out"
}

pkg_installed() {
  [[ $(dpkg-query -W -f='${Status}' "$1" 2>/dev/null || true) == "install ok installed" ]]
}

# --- progress file: "KEY=VALUE" lines. Lives in /var/lib until /data exists,
# --- then in /data/admin, which a rollback never touches.
state_file() { if [[ -f $STATE_NEW ]]; then echo "$STATE_NEW"; else echo "$STATE_OLD"; fi; }

state_val() {
  local f; f=$(state_file)
  [[ -f $f ]] || return 0
  sed -n "s/^$1=//p" "$f" | tail -n 1
}

state_set() {
  local f; f=$(state_file)
  sudo mkdir -p "$(dirname "$f")"
  sudo touch "$f"
  sudo sed -i "/^$1=/d" "$f"
  printf '%s=%s\n' "$1" "$2" | sudo tee -a "$f" >/dev/null
}

# --- snapper: number <TAB> cleanup <TAB> description, oldest first
snap_list() {
  sudo bash -c '
    for d in "$1"/[0-9]*; do
      f=$d/info.xml
      [[ -f $f ]] || continue
      c=$(sed -n "s:.*<cleanup>\(.*\)</cleanup>.*:\1:p" "$f")
      s=$(sed -n "s:.*<description>\(.*\)</description>.*:\1:p" "$f")
      printf "%s\t%s\t%s\n" "${d##*/}" "$c" "$s"
    done' _ "$SNAPDIR" | sort -n
}
snap_count_number() { snap_list | awk -F'\t' '$2 == "number"' | wc -l; }
snap_find() { snap_list | awk -F'\t' -v re="$1" '$3 ~ re { n = $1 } END { print n }'; }

# --- top level of the Btrfs disk
top_mount() {
  local dev; dev=$(findmnt -no SOURCE / | sed 's/\[.*//')
  sudo mkdir -p "$TOP"
  mountpoint -q "$TOP" || sudo mount -o subvolid=5 "$dev" "$TOP"
}
top_umount() { if mountpoint -q "$TOP"; then sudo umount "$TOP"; fi; }

# --- /etc/fstab
fstab_has() { awk -v t="$1" '$1 !~ /^#/ && $2 == t { f = 1 } END { exit !f }' /etc/fstab; }

fstab_apply() {   # fstab_apply NEWFILE: check it, keep a backup, install it
  local out
  out=$(sudo findmnt --verify --tab-file "$1" 2>&1 || true)
  if grep -q '\[E\]' <<< "$out"; then
    echo "$out"
    die "The new fstab has errors. Nothing was changed."
  fi
  sudo cp /etc/fstab /etc/fstab.backup
  sudo install -m 644 -o root -g root "$1" /etc/fstab
}

# --- NetworkManager takes over from /etc/network/interfaces
network_handoff() {
  local f=/etc/network/interfaces extra ssid psk
  # lines that stay active: comments, "source" lines and the loopback
  local keep='^[[:space:]]*(#|$|source(-directory)?[[:space:]]|auto[[:space:]]+lo[[:space:]]*$|allow-hotplug[[:space:]]+lo[[:space:]]*$|iface[[:space:]]+lo[[:space:]]+inet[[:space:]]+loopback[[:space:]]*$)'
  [[ -f $f ]] || return 0
  extra=$(grep -Ev "$keep" "$f" || true)
  if [[ -z $extra ]]; then
    echo "$f has nothing but the loopback: NetworkManager can manage the network."
    return 0
  fi
  ssid=$(sed -n '/^[[:space:]]*wpa-ssid[[:space:]]\+/{s///p;q}' "$f")
  psk=$(sed -n '/^[[:space:]]*wpa-psk[[:space:]]\+/{s///p;q}' "$f")
  sudo cp "$f" "$f.backup"
  sudo sed -i -E "/$keep/!s/^/# /" "$f"
  sudo chmod 600 "$f" "$f.backup"   # both can hold the Wi-Fi password
  echo "Commented out the non-loopback lines in $f (the original is $f.backup)."
  if [[ -n $ssid && -n $psk ]]; then
    if sudo nmcli connection add type wifi con-name "$ssid" ssid "$ssid" \
         wifi-sec.key-mgmt wpa-psk wifi-sec.psk "$psk" connection.autoconnect yes >/dev/null; then
      echo "Wi-Fi network \"$ssid\" was saved for NetworkManager."
    else
      warn "Could not save the Wi-Fi network \"$ssid\". Connect to it from the network applet after the reboot."
    fi
  fi
}

# --------------------------------------------------------------- checks

preflight() {
  [[ $EUID -ne 0 ]] || die "Run this as your normal user, not as root and not with sudo."
  [[ -t 0 ]] || die "Run this in a terminal (over ssh use: ssh -t user@host)."
  command -v sudo >/dev/null || die "sudo is not installed. Leave the root password empty in the installer so your user gets sudo."
  sudo -v || die "Your user cannot use sudo."
  [[ $(findmnt -no FSTYPE /) == btrfs ]] || die "/ is not Btrfs. Stop and show me: findmnt /"
  [[ $(findmnt -no FSROOT /) == /@rootfs ]] || die "/ is not in the subvolume @rootfs. Stop and show me: findmnt -no FSROOT,OPTIONS /"
  [[ -d /sys/firmware/efi ]] || warn "This computer did not boot in UEFI mode. The guides assume UEFI."
}

check_base_state() {
  [[ $(swapon --show=NAME --noheadings 2>/dev/null || true) == *zram* ]] \
    || warn "zram swap is not active (swapon --show). Continuing; look at it later."
  [[ $(findmnt -no OPTIONS /) == *compress=zstd* ]] \
    || warn "/ is not mounted with compression. Continuing; look at it later."
}

# ----------------------------------------------------------------- steps
# Every step can be run again safely. A step that needs a reboot sets REBOOT=1.

step_base() {   # debian-02: update, tools, zram, compression on /
  say "Updating the system and installing the base tools"
  apt_get update
  apt_get full-upgrade
  apt_get install "${BASE_PACKAGES[@]}"

  say "Configuring compressed swap in RAM (zram)"
  sudo tee /etc/systemd/zram-generator.conf >/dev/null <<'EOS'
[zram0]
zram-size = ram / 2
compression-algorithm = zstd
swap-priority = 100
EOS

  say "Turning on compression for /"
  awk '$1 !~ /^#/ && $2 == "/" && $3 == "btrfs" { f = 1 } END { exit !f }' /etc/fstab \
    || die "No Btrfs line for / in /etc/fstab. Stop and show me: cat /etc/fstab"
  if awk '$1 !~ /^#/ && $2 == "/" && $3 == "btrfs" && $4 !~ /compress/ { f = 1 } END { exit !f }' /etc/fstab; then
    local tmp; tmp=$(mktemp)
    awk '$1 !~ /^#/ && $2 == "/" && $3 == "btrfs" && $4 !~ /compress/ { $4 = $4 ",compress=zstd:1" } { print }' /etc/fstab > "$tmp"
    fstab_apply "$tmp"
    rm -f "$tmp"
  else
    echo "Already done."
  fi
  REBOOT=1
}

copy_into() {   # copy_into DIR SUBVOLUME: copy DIR into @SUBVOLUME unless already mounted from it
  local src=$1 sv=$2
  [[ -d $src ]] || return 0
  if [[ $(findmnt -no FSROOT -T "$src" 2>/dev/null || true) == "/@$sv" ]]; then return 0; fi
  sudo cp -a --reflink=auto "$src/." "$TOP/@$sv/"
}

step_subvolumes() {   # debian-03 steps 1 to 5
  check_base_state
  say "Creating the protected subvolumes"
  local uuid sv mp tmp changed=0
  uuid=$(findmnt -no UUID /)
  top_mount
  for sv in home data incus vbox containers flatpak log; do
    if [[ -d $TOP/@$sv ]]; then echo "@$sv exists"; else sudo btrfs subvolume create "$TOP/@$sv"; fi
  done
  if [[ -z $(sudo ls -A "$TOP/@vbox") ]]; then sudo chattr +C "$TOP/@vbox"; fi

  say "Copying what already exists"
  copy_into /home home
  copy_into /var/log log
  sudo chmod --reference=/var/log "$TOP/@log"
  sudo chown --reference=/var/log "$TOP/@log"
  copy_into /var/lib/flatpak flatpak
  copy_into /var/lib/containers containers

  say "Creating the mount points and editing fstab"
  sudo mkdir -p /data /vms/virtualbox /var/lib/incus /var/lib/containers /var/lib/flatpak
  tmp=$(mktemp)
  cat /etc/fstab > "$tmp"
  while read -r mp sv; do
    if ! fstab_has "$mp"; then
      printf 'UUID=%s %-24s btrfs subvol=@%s,compress=zstd:1 0 0\n' "$uuid" "$mp" "$sv" >> "$tmp"
      changed=1
    fi
  done <<'EOS'
/home home
/data data
/var/lib/incus incus
/vms/virtualbox vbox
/var/lib/containers containers
/var/lib/flatpak flatpak
/var/log log
EOS
  if (( changed )); then fstab_apply "$tmp"; else echo "fstab already has all the lines."; fi
  rm -f "$tmp"

  # the log keeps growing in the old /home: put the current copy into the new one
  if [[ -d $TOP/@home/$(basename "$HOME") ]]; then
    sudo cp "$LOG" "$TOP/@home/$(basename "$HOME")/" 2>/dev/null || true
  fi
  top_umount
  REBOOT=1
}

step_mounts() {   # debian-03 step 6 + check, and move the progress file to /data
  say "Checking the new mounts"
  local pair mp sv
  for pair in /home:home /data:data /var/lib/incus:incus /vms/virtualbox:vbox \
              /var/lib/containers:containers /var/lib/flatpak:flatpak /var/log:log; do
    mp=${pair%%:*}; sv=${pair##*:}
    [[ $(findmnt -no FSROOT "$mp" 2>/dev/null || true) == "/@$sv" ]] \
      || die "$mp is not mounted from @$sv. Stop and show me: findmnt -t btrfs ; cat /etc/fstab"
  done
  sudo chown "$USER:$USER" /data /vms/virtualbox
  sudo mkdir -p /data/admin
  if [[ ! -f $STATE_NEW ]]; then
    if [[ -f $STATE_OLD ]]; then sudo cp "$STATE_OLD" "$STATE_NEW"; else sudo touch "$STATE_NEW"; fi
  fi
  if [[ $SELF -ef /data/admin/debian-setup.sh ]]; then
    echo "Mounts are fine. This script already runs from /data/admin."
  else
    sudo cp "$SELF" /data/admin/debian-setup.sh
    echo "Mounts are fine. A copy of this script is in /data/admin/debian-setup.sh"
  fi
}

step_snapshots() {   # debian-04 steps 1 to 5
  say "Installing snapper"
  apt_get install snapper

  say "Creating the snapper configuration"
  if [[ ! -f /etc/snapper/configs/root ]]; then
    sudo snapper -c root create-config /
  else
    echo "Already there."
  fi

  say "Moving snapshot storage to its own subvolume (@snapshots)"
  if [[ $(findmnt -no FSROOT /.snapshots 2>/dev/null || true) == /@snapshots ]]; then
    echo "Already done."
  else
    local uuid tmp; uuid=$(findmnt -no UUID /)
    top_mount
    if [[ ! -d $TOP/@snapshots ]]; then sudo btrfs subvolume create "$TOP/@snapshots"; fi
    if sudo btrfs subvolume show /.snapshots >/dev/null 2>&1; then sudo btrfs subvolume delete /.snapshots; fi
    sudo mkdir -p /.snapshots
    if ! fstab_has /.snapshots; then
      tmp=$(mktemp)
      cat /etc/fstab > "$tmp"
      printf 'UUID=%s %-24s btrfs subvol=@snapshots,compress=zstd:1 0 0\n' "$uuid" /.snapshots >> "$tmp"
      fstab_apply "$tmp"
      rm -f "$tmp"
    fi
    sudo systemctl daemon-reload
    sudo mount /.snapshots
    sudo chmod 750 /.snapshots
    top_umount
  fi

  say "No automatic snapshots, keep two"
  sudo snapper -c root set-config \
    TIMELINE_CREATE=no \
    TIMELINE_LIMIT_HOURLY=0 TIMELINE_LIMIT_DAILY=0 TIMELINE_LIMIT_WEEKLY=0 \
    TIMELINE_LIMIT_MONTHLY=0 TIMELINE_LIMIT_YEARLY=0 \
    NUMBER_CLEANUP=yes NUMBER_LIMIT=2 NUMBER_LIMIT_IMPORTANT=2 NUMBER_MIN_AGE=0
  sudo systemctl mask --now snapper-timeline.timer snapper-boot.timer || warn "Could not mask the snapper timers."
  sudo systemctl enable --now snapper-cleanup.timer || true
  systemctl list-timers 'snapper*' --no-pager || true

  say "Turning off Debian's own apt hook and installing ours"
  if grep -q '^DISABLE_APT_SNAPSHOT=' /etc/default/snapper; then
    sudo sed -i 's/^DISABLE_APT_SNAPSHOT=.*/DISABLE_APT_SNAPSHOT="yes"/' /etc/default/snapper
  else
    echo 'DISABLE_APT_SNAPSHOT="yes"' | sudo tee -a /etc/default/snapper >/dev/null
  fi
  grep DISABLE_APT_SNAPSHOT /etc/default/snapper

  sudo mkdir -p /data/admin
  sudo tee /data/admin/apt-snapper.sh >/dev/null <<'EOS'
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
  sudo tee /etc/apt/apt.conf.d/81snapper-command >/dev/null <<'EOS'
DPkg::Pre-Invoke { "[ -r /data/admin/apt-snapper.sh ] && bash /data/admin/apt-snapper.sh || true"; };
EOS

  say "Installing the rollback script"
  sudo tee /data/admin/rollback.sh >/dev/null <<'EOS'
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
  echo "Snapshots are configured."
}

step_selftest_run() {   # debian-04 check, first half: the hook, then a real rollback
  if [[ ${SKIP_SELFTEST:-0} == 1 ]]; then warn "Skipping the practice rollback (SKIP_SELFTEST=1)."; return 0; fi
  say "Practice: the apt hook and a real rollback (the system will reboot into the rolled-back state)"
  if pkg_installed cowsay; then sudo apt purge -y cowsay; fi

  local before after n out old
  before=$(snap_list | wc -l)
  sudo apt update
  after=$(snap_list | wc -l)
  (( after == before )) || die "'apt update' created a snapshot. It must not. Stop and show me: sudo snapper -c root list"

  sudo apt install -y cowsay
  n=$(snap_find 'cowsay')
  [[ -n $n ]] || die "'apt install cowsay' created no snapshot. Stop and show me: ls /etc/apt/apt.conf.d | grep snapper ; sudo snapper -c root list"
  snap_list | awk -F'\t' -v n="$n" '$1 == n && $2 != "number" { bad = 1 } END { exit bad }' \
    || die "Snapshot $n has no 'number' cleanup tag. Stop and show me: sudo snapper -c root list"
  echo "The hook made snapshot $n for cowsay. Rolling back to it."

  out=$(mktemp)
  echo yes | sudo bash /data/admin/rollback.sh "$n" | tee "$out"
  old=$(sed -n 's/^Done\. Previous system saved as //p' "$out")
  rm -f "$out"
  [[ $old == @rootfs.old-* ]] || die "The rollback did not report the old system's name."
  state_set TEST_OLD "$old"
  REBOOT=1
}

step_selftest_check() {   # debian-04 check, second half
  if [[ ${SKIP_SELFTEST:-0} == 1 ]]; then return 0; fi
  say "Checking the result of the practice rollback"
  if pkg_installed cowsay; then die "cowsay is still installed: the rollback did not take effect. Stop and show me: findmnt / ; sudo snapper -c root list"; fi
  [[ $(findmnt -no FSROOT /) == /@rootfs ]] || die "/ is not @rootfs after the rollback."
  echo "OK: cowsay is gone and / is @rootfs."

  local old; old=$(state_val TEST_OLD)
  if [[ $old == @rootfs.old-* ]]; then
    say "Deleting the old system left by the practice rollback ($old)"
    top_mount
    if [[ -d $TOP/$old ]]; then
      sudo btrfs subvolume delete --recursive "$TOP/$old" || sudo btrfs subvolume delete "$TOP/$old"
    fi
    top_umount
  fi

  say "Checking the limit of two apt snapshots"
  sudo apt install -y hello
  sudo apt remove -y hello
  sudo apt install -y hello
  sudo apt remove -y hello
  local count; count=$(snap_count_number)
  (( count == 2 )) || die "Expected 2 apt snapshots, found $count. Stop and show me: sudo snapper -c root list ; sudo snapper -c root get-config"
  echo "OK: exactly 2 apt snapshots."

  if [[ -n $(snap_list | awk -F'\t' '$3 == "boot" { print $1 }') ]]; then
    warn "A snapshot described 'boot' exists. Check: systemctl list-timers 'snapper*'"
  else
    echo "OK: no boot snapshots."
  fi
  snap_list
}

step_system_config() {   # backports and IPv4 preference, before "clean netinstall"
  say "Enabling the backports repository"
  local codename release list=/etc/apt/sources.list.d/debian-backports.sources
  codename=$(. /etc/os-release && echo "${VERSION_CODENAME:-}")
  release=$(. /etc/os-release && echo "${VERSION_ID:-}")   # empty on testing/sid
  [[ -n $codename && -n $release ]] || die "Not a stable Debian release: there are no backports for it."
  sudo tee "$list" >/dev/null <<EOS
Types: deb
URIs: http://deb.debian.org/debian
Suites: $codename-backports
Components: main non-free-firmware
Enabled: yes
Signed-By: /usr/share/keyrings/debian-archive-keyring.gpg
EOS
  sudo chmod 644 "$list"
  apt_get update
  local policy; policy=$(apt-cache policy)
  grep -q "$codename-backports" <<< "$policy" \
    || die "apt does not see $codename-backports. Check: sudo apt update"

  say "Preferring IPv4 over IPv6"
  # One "precedence" line replaces glibc's whole default table, so write all of it.
  local gai=/etc/gai.conf
  sudo touch "$gai"
  [[ -f $gai.backup ]] || sudo cp "$gai" "$gai.backup"
  sudo sed -i -E '/^[[:space:]]*precedence[[:space:]]/d; /^# debian-setup: prefer IPv4$/d' "$gai"
  sudo tee -a "$gai" >/dev/null <<'EOS'
# debian-setup: prefer IPv4
precedence ::1/128       50
precedence ::/0          40
precedence 2002::/16     30
precedence ::/96         20
precedence ::ffff:0:0/96 100
EOS
}

step_clean_snapshot() {   # debian-05 step 1
  say "Snapshot of the clean system"
  if [[ -n $(snap_find '^clean netinstall$') ]]; then
    echo "It already exists."
  else
    sudo snapper --no-dbus -c root create -d "clean netinstall"
  fi
  snap_list
}

step_kde_install() {   # debian-05 steps 2 to 4
  say "Installing KDE Plasma (a big download)"
  apt_get install "${KDE_PACKAGES[@]}"
  apt_get install btrfs-assistant || warn "btrfs-assistant could not be installed. It is optional."
  flatpak remote-add --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo
  flatpak override --user --filesystem=/data
  sudo systemctl set-default graphical.target
  if systemctl cat sddm.service >/dev/null 2>&1; then sudo systemctl enable sddm.service || true; fi

  say "Handing the network to NetworkManager"
  network_handoff
  REBOOT=1
}

step_final() {   # debian-05 steps 5 and check
  say "Final check"
  echo "Display manager: $(systemctl is-active display-manager 2>/dev/null || true)"
  nmcli device status || true
  if [[ ${XDG_SESSION_TYPE:-tty} == tty ]]; then
    warn "You are on a text console. It is better to run this from Konsole inside the Plasma desktop."
  fi
  echo
  echo "Connect to your network from the applet in the Plasma panel if it is not connected."
  local a
  read -rp "Did the Plasma desktop start and does the network work? (yes/no) " a
  if [[ $a != yes ]]; then
    echo "No snapshot was made. Fix the problem (see debian-05-desktop.md), then run this script again."
    exit 1
  fi
  if [[ -n $(snap_find '^Base KDE$') ]]; then
    echo "The Base KDE snapshot already exists."
  else
    sudo snapper --no-dbus -c root create -d "Base KDE"
  fi
  snap_list
}

step_apps_check() {   # debian-02-apps: Flatpak and Podman (installed and configured in kde_install)
  say "Checking Flatpak and Podman"
  local out root
  command -v podman >/dev/null || die "podman is not installed. Stop and show me: apt policy podman"
  command -v flatpak >/dev/null || die "flatpak is not installed. Stop and show me: apt policy flatpak"

  out=$(flatpak remotes 2>&1 || true)
  grep -q flathub <<< "$out" || die "The flathub remote is missing. Stop and show me: flatpak remotes"
  out=$(flatpak override --user --show 2>&1 || true)
  grep -q '/data' <<< "$out" || die "Flatpak apps have no access to /data. Stop and show me: flatpak override --user --show"
  echo "OK: flathub is configured and Flatpak apps can reach /data."

  # rootless Podman must keep its images inside your home (which is its own subvolume)
  root=$(podman info --format '{{.Store.GraphRoot}}' 2>/dev/null || true)
  if [[ -z $root ]]; then
    warn "'podman info' failed. Look at it by hand: podman info | grep -i graphroot"
  elif [[ $root == "$HOME"/* ]]; then
    echo "OK: Podman stores its data in $root (inside your home)."
  else
    die "Podman's graphroot is $root, not inside your home. Stop and show me: podman info | grep -i graphroot"
  fi
}

step_incus_install() {   # debian-02-apps: Incus from Zabbly, with the web UI
  say "Adding the Zabbly repository (Incus stable channel)"
  [[ $(findmnt -no FSROOT /var/lib/incus 2>/dev/null || true) == /@incus ]] \
    || die "/var/lib/incus is not mounted from @incus. Stop and show me: findmnt -t btrfs ; cat /etc/fstab"
  local codename arch
  codename=$(. /etc/os-release && echo "${VERSION_CODENAME:-}")
  arch=$(dpkg --print-architecture)
  [[ -n $codename ]] || die "Cannot find the Debian codename in /etc/os-release."

  sudo mkdir -p /etc/apt/keyrings
  sudo curl -fsSL https://pkgs.zabbly.com/key.asc -o /etc/apt/keyrings/zabbly.asc
  sudo tee /etc/apt/sources.list.d/zabbly-incus-stable.sources >/dev/null <<EOS
Enabled: yes
Types: deb
URIs: https://pkgs.zabbly.com/incus/stable
Suites: $codename
Components: main
Architectures: $arch
Signed-By: /etc/apt/keyrings/zabbly.asc
EOS
  apt_get update
  if ! repo_candidate_ok incus pkgs.zabbly.com; then
    apt-cache policy incus || true
    die "The Candidate for incus does not come from pkgs.zabbly.com (see the output above). Stop and show me that output."
  fi

  say "Installing Incus and its web UI"
  apt_get install incus incus-ui-canonical
  grep -q '^root:' /etc/subuid || echo "root:1000000:1000000000" | sudo tee -a /etc/subuid >/dev/null
  grep -q '^root:' /etc/subgid || echo "root:1000000:1000000000" | sudo tee -a /etc/subgid >/dev/null
  sudo systemctl enable --now incus.socket
  sudo systemctl restart incus.service
  sudo usermod -aG incus-admin "$USER"
  REBOOT=1
}

step_incus_init() {   # debian-02-apps: "incus admin init" with the guide's answers, as a preseed
  say "Initialising Incus (btrfs pool as a subvolume, UI on 127.0.0.1:8443 only)"
  if sudo incus storage show default >/dev/null 2>&1; then
    echo "Incus is already initialised."
    return 0
  fi
  # source = a path inside /var/lib/incus (the @incus subvolume): the pool becomes a
  # subvolume, not a loop file. This is what the "create a new btrfs subvolume" answer does.
  sudo incus admin init --preseed <<'EOS'
config:
  core.https_address: 127.0.0.1:8443
networks:
- name: incusbr0
  type: bridge
  config:
    ipv4.address: auto
    ipv6.address: auto
storage_pools:
- name: default
  driver: btrfs
  config:
    source: /var/lib/incus/storage-pools/default
profiles:
- name: default
  devices:
    eth0:
      name: eth0
      network: incusbr0
      type: nic
    root:
      path: /
      pool: default
      type: disk
EOS
}

step_incus_check() {   # debian-02-apps: Incus "Check"
  say "Checking Incus"
  local src out ip="" i
  src=$(sudo incus storage show default | sed -n 's/^ *source: *//p' | head -n 1)
  if [[ -z $src || $src == *.img ]]; then
    sudo incus storage show default || true
    die "The storage pool is a loop file ('$src'), not a folder on the @incus subvolume. Stop and show me the output above. Do not create anything else."
  fi
  echo "OK: the storage pool source is $src"

  out=$(ss -ltn)
  grep -q '127\.0\.0\.1:8443' <<< "$out" || { echo "$out"; die "Nothing listens on 127.0.0.1:8443. Stop and show me: incus config get core.https_address ; ss -ltn"; }
  echo "OK: the web UI listens on 127.0.0.1:8443 only."

  say "Launching a test container (needs the internet)"
  sudo incus delete debian-setup-test --force >/dev/null 2>&1 || true
  sudo incus launch images:debian/13 debian-setup-test
  for i in $(seq 1 12); do
    sleep 5
    ip=$(sudo incus list '^debian-setup-test$' -c 4 --format csv | tr -d '"')
    [[ $ip =~ [0-9]+\.[0-9]+\.[0-9]+\.[0-9]+ ]] && break
    ip=""
  done
  sudo incus list || true
  if [[ -z $ip ]]; then
    sudo incus network list || true
    sudo incus delete debian-setup-test --force || true
    die "The test container has no IPv4 address after a minute. Stop and show me: incus network list ; incus list (shown above)."
  fi
  sudo incus delete debian-setup-test --force
  echo "OK: the test container got an IPv4 address ($ip) and was deleted."

  out=$(command -v ufw >/dev/null && sudo ufw status 2>/dev/null || true)
  if grep -q 'Status: active' <<< "$out"; then
    say "ufw is active: allowing the Incus bridge"
    sudo ufw allow in on incusbr0
    sudo ufw route allow in on incusbr0
    sudo ufw route allow out on incusbr0
  else
    echo "No firewall is active, so containers need nothing extra. (If you install ufw later:"
    echo "  sudo ufw allow in on incusbr0 ; sudo ufw route allow in on incusbr0 ; sudo ufw route allow out on incusbr0)"
  fi
}

step_incus_cert() {   # optional: make https://127.0.0.1:8443 trusted, so browsers stop warning
  if [[ ${SKIP_UI_CERT:-0} == 1 ]]; then warn "Skipping the trusted certificate for the Incus web UI (SKIP_UI_CERT=1)."; return 0; fi
  say "Making the Incus web UI certificate trusted"
  local dir=/data/admin/incus-ui-cert srv=/var/lib/incus need=1 tmp i ok=0 db pol
  sudo mkdir -p "$dir"
  sudo chmod 755 "$dir"

  # keep the current certificate while it is ours and valid for 60 more days
  if [[ -f $dir/ca.crt ]] \
     && sudo openssl verify -CAfile "$dir/ca.crt" "$srv/server.crt" >/dev/null 2>&1 \
     && sudo openssl x509 -checkend $((60 * 86400)) -noout -in "$srv/server.crt" >/dev/null 2>&1; then
    need=0
    echo "The certificate is already in place."
  fi

  if (( need )); then
    echo "Creating a private certificate authority and a certificate for 127.0.0.1 / localhost"
    tmp=$(sudo mktemp -d)
    sudo bash -c '
      set -e
      cd "$1"
      openssl ecparam -genkey -name prime256v1 -noout -out ca.key
      openssl req -x509 -new -key ca.key -sha256 -days 3650 -subj "/CN=Incus UI local CA" \
        -addext "basicConstraints=critical,CA:TRUE,pathlen:0" \
        -addext "keyUsage=critical,keyCertSign,cRLSign" -out ca.crt
      openssl ecparam -genkey -name prime256v1 -noout -out server.key
      openssl req -new -key server.key -subj "/CN=localhost" -out server.csr
      printf "%s\n" "subjectAltName=IP:127.0.0.1,DNS:localhost" "basicConstraints=critical,CA:FALSE" \
        "keyUsage=critical,digitalSignature" "extendedKeyUsage=serverAuth" > ext.cnf
      openssl x509 -req -in server.csr -CA ca.crt -CAkey ca.key -CAcreateserial -days 825 \
        -sha256 -extfile ext.cnf -out server.crt
      rm -f ca.key ca.srl server.csr ext.cnf   # nobody can issue more certificates with this CA
    ' _ "$tmp"
    sudo install -m 644 "$tmp/ca.crt" "$dir/ca.crt"

    # keep the self-signed pair Incus made itself, once, so we can go back
    [[ -f $srv/server.crt.self-signed ]] || sudo cp -p "$srv/server.crt" "$srv/server.crt.self-signed"
    [[ -f $srv/server.key.self-signed ]] || sudo cp -p "$srv/server.key" "$srv/server.key.self-signed"
    sudo install -m 644 -o root -g root "$tmp/server.crt" "$srv/server.crt"
    sudo install -m 600 -o root -g root "$tmp/server.key" "$srv/server.key"
    sudo rm -rf "$tmp"
  fi

  # system trust store (curl, wget, most command-line tools)
  sudo install -m 644 "$dir/ca.crt" /usr/local/share/ca-certificates/incus-ui-local-ca.crt
  sudo update-ca-certificates

  sudo systemctl restart incus.service
  for i in $(seq 1 20); do
    if curl -fsS -o /dev/null https://127.0.0.1:8443/1.0 2>/dev/null; then ok=1; break; fi
    sleep 1
  done
  if (( ! ok )); then
    warn "Incus did not answer with the new certificate. Going back to its own certificate."
    if [[ -f $srv/server.crt.self-signed && -f $srv/server.key.self-signed ]]; then
      sudo cp -p "$srv/server.crt.self-signed" "$srv/server.crt"
      sudo cp -p "$srv/server.key.self-signed" "$srv/server.key"
      sudo systemctl restart incus.service
    fi
    die "The trusted certificate did not work (nothing else was changed). Rerun with SKIP_UI_CERT=1 to skip it. Stop and show me: journalctl -u incus -n 30"
  fi
  echo "OK: curl trusts https://127.0.0.1:8443 through the system store."

  # browsers: Chromium/Chrome use ~/.pki/nssdb, Firefox can read the system store through a policy
  apt_get install libnss3-tools
  db="sql:$HOME/.pki/nssdb"
  mkdir -p "$HOME/.pki/nssdb"
  [[ -f $HOME/.pki/nssdb/cert9.db ]] || certutil -d "$db" -N --empty-password
  certutil -d "$db" -D -n "Incus UI local CA" >/dev/null 2>&1 || true
  certutil -d "$db" -A -t "C,," -n "Incus UI local CA" -i "$dir/ca.crt"

  pol=/etc/firefox/policies/policies.json
  if [[ -e $pol ]]; then
    warn "$pol already exists, so I left it alone. For Firefox, add: \"Certificates\": {\"ImportEnterpriseRoots\": true}"
  else
    sudo mkdir -p /etc/firefox/policies
    sudo tee "$pol" >/dev/null <<'EOS'
{ "policies": { "Certificates": { "ImportEnterpriseRoots": true } } }
EOS
  fi
  echo "Restart your browser. The certificate warning for https://127.0.0.1:8443 should be gone."
  echo "Browsers installed as Flatpak keep their own certificate store and will still warn."
  echo "You still create and trust a client certificate in the UI the first time (that is the login)."
}

step_virtualbox() {   # debian-02-apps: VirtualBox from Oracle's repository
  say "Adding Oracle's VirtualBox repository"
  [[ $(dpkg --print-architecture) == amd64 ]] || die "Oracle's VirtualBox repository is for amd64 only."
  local codename kver
  codename=$(. /etc/os-release && echo "${VERSION_CODENAME:-}")
  [[ -n $codename ]] || die "Cannot find the Debian codename in /etc/os-release."
  curl -fsSL https://www.virtualbox.org/download/oracle_vbox_2016.asc \
    | sudo gpg --dearmor --yes -o /usr/share/keyrings/oracle-virtualbox-2016.gpg
  echo "deb [arch=amd64 signed-by=/usr/share/keyrings/oracle-virtualbox-2016.gpg] https://download.virtualbox.org/virtualbox/debian $codename contrib" \
    | sudo tee /etc/apt/sources.list.d/virtualbox.list >/dev/null
  apt_get update
  if ! repo_candidate_ok virtualbox-7.2 download.virtualbox.org; then
    apt-cache policy virtualbox-7.2 || true
    die "The Candidate for virtualbox-7.2 does not come from download.virtualbox.org (see above). Stop and show me that output."
  fi

  say "Installing VirtualBox (kernel modules are built by DKMS)"
  apt_get install linux-headers-amd64 build-essential dkms mokutil
  if secure_boot_on; then
    warn "Secure Boot is on. The installer will now ask you for a one-time password: remember it."
    apt_get_interactive install virtualbox-7.2
  else
    apt_get install virtualbox-7.2
  fi
  sudo usermod -aG vboxusers "$USER"

  # kernels 6.16 and newer need this for VirtualBox next to KVM; Debian 13's 6.12 does not
  kver=$(uname -r | sed -E 's/^([0-9]+\.[0-9]+).*/\1/')
  if [[ $(printf '%s\n' 6.16 "$kver" | sort -V | head -n 1) == 6.16 ]]; then
    echo "Kernel $kver: adding 'options kvm enable_virt_at_load=0'"
    echo "options kvm enable_virt_at_load=0" | sudo tee /etc/modprobe.d/virtualbox-kvm.conf >/dev/null
    sudo update-initramfs -u
  fi

  if secure_boot_on; then
    echo
    echo "AFTER THE REBOOT a blue screen (MOK manager) appears. You must be at the computer:"
    echo "  Enroll MOK -> Continue -> Yes -> type the password you just chose -> Reboot."
    echo "Then log in and run this script again."
  fi
  REBOOT=1
}

step_virtualbox_check() {   # debian-02-apps: VirtualBox "Check", plus the machine folder
  say "Checking VirtualBox"
  local st loaded
  st=$(systemctl is-active vboxdrv 2>&1 || true)
  loaded=$(lsmod | awk '$1 == "vboxdrv"')
  if [[ $st != active && -z $loaded ]]; then
    sudo systemctl start vboxdrv || true
    st=$(systemctl is-active vboxdrv 2>&1 || true)
  fi
  if [[ $st != active ]]; then
    systemctl status vboxdrv --no-pager || true
    if secure_boot_on; then
      echo "Secure Boot is on: the kernel modules only load once the key is enrolled (blue screen at boot)."
    fi
    die "vboxdrv is not running. Wait a minute after boot and reboot once; if it still fails, stop and show me: systemctl status vboxdrv ; mokutil --sb-state"
  fi
  echo "OK: vboxdrv is active."

  VBoxManage setproperty machinefolder /vms/virtualbox
  VBoxManage unregistervm vbtest --delete >/dev/null 2>&1 || true
  VBoxManage createvm --name vbtest --register >/dev/null
  if [[ ! -d /vms/virtualbox/vbtest ]]; then
    VBoxManage unregistervm vbtest --delete >/dev/null 2>&1 || true
    die "A new VM was not created under /vms/virtualbox. Stop and show me: VBoxManage list systemproperties | grep -i folder"
  fi
  VBoxManage unregistervm vbtest --delete >/dev/null
  echo "OK: a test VM was created under /vms/virtualbox and deleted."
  echo "Reminder: do not run Incus VMs and VirtualBox VMs at the same time (Incus containers are fine)."
}

step_virtualbox_extpack() {   # the Extension Pack must have exactly the same version as VirtualBox
  say "Installing the VirtualBox Extension Pack"
  local full base out dir file url
  full=$(VBoxManage --version)       # e.g. 7.2.4r170000
  base=${full%%r*}
  out=$(VBoxManage list extpacks 2>&1 || true)
  if grep -Eq "^Version:[[:space:]]+$base\$" <<< "$out" && grep -Eq '^Usable:[[:space:]]+true' <<< "$out"; then
    echo "The Extension Pack $base is already installed."
    return 0
  fi
  file=Oracle_VirtualBox_Extension_Pack-$base.vbox-extpack
  url=https://download.virtualbox.org/virtualbox/$base
  dir=$(mktemp -d)
  curl -fsSL -o "$dir/$file" "$url/$file" \
    || { rm -rf "$dir"; die "Could not download $url/$file"; }
  curl -fsSL -o "$dir/SHA256SUMS" "$url/SHA256SUMS" \
    || { rm -rf "$dir"; die "Could not download $url/SHA256SUMS"; }
  ( cd "$dir" && grep -F "$file" SHA256SUMS | sha256sum -c - ) \
    || { rm -rf "$dir"; die "The checksum of $file does not match. Nothing was installed."; }
  echo
  echo "VirtualBox will now show Oracle's license for the Extension Pack (PUEL:"
  echo "free for personal use, not for commercial use). Read it and answer y to accept."
  sudo VBoxManage extpack install --replace "$dir/$file" \
    || { rm -rf "$dir"; die "The Extension Pack was not installed (license declined or an error). Run again with: bash $SELF --from virtualbox_extpack"; }
  rm -rf "$dir"
  out=$(VBoxManage list extpacks 2>&1 || true)
  grep -Eq '^Usable:[[:space:]]+true' <<< "$out" || { echo "$out"; die "The Extension Pack is installed but not usable. Stop and show me the output above."; }
  echo "OK: Extension Pack $base installed. After a VirtualBox upgrade, rerun: bash $SELF --from virtualbox_extpack"
}

# ------------------------------------------------------------------ main

idx_of() {
  local i
  for i in "${!STEPS[@]}"; do
    if [[ ${STEPS[$i]} == "$1" ]]; then echo "$i"; return 0; fi
  done
  echo -1
}

do_reboot() {
  say "Rebooting in 10 seconds. After you log in, run again:  bash $SELF   (Ctrl+C now to cancel)"
  sleep 10
  sudo systemctl reboot
  sleep 60
}

show_status() {
  local last next idx
  last=$(state_val STEP)
  idx=-1
  if [[ -n $last ]]; then idx=$(idx_of "$last"); fi
  echo "Steps: ${STEPS[*]}"
  echo "Last finished step: ${last:-none}"
  if (( idx + 1 < ${#STEPS[@]} )); then next=${STEPS[$((idx + 1))]}; echo "Next step: $next"; else echo "All steps are finished."; fi
}

set_from() {
  local i; i=$(idx_of "${1:-}")
  (( i >= 0 )) || die "Unknown step '${1:-}'. Steps: ${STEPS[*]}"
  if (( i == 0 )); then state_set STEP ""; else state_set STEP "${STEPS[$((i - 1))]}"; fi
}

run_steps() {
  local last done_idx=-1 i s
  last=$(state_val STEP)
  if [[ -n $last ]]; then done_idx=$(idx_of "$last"); fi
  for i in "${!STEPS[@]}"; do
    s=${STEPS[$i]}
    if (( i <= done_idx )); then continue; fi
    CURRENT=$s
    REBOOT=0
    say "Step $((i + 1)) of ${#STEPS[@]}: $s"
    "step_$s"
    state_set STEP "$s"
    if (( REBOOT )); then do_reboot; return 0; fi
  done
  CURRENT=""
  say "All done. KDE Plasma (snapshot Base KDE), Podman, Flatpak, Incus and VirtualBox are ready."
  echo "Continue with debian-06-config.md."
}

main() {
  case "${1:-}" in
    -h|--help) sed -n '2,/^set -E/p' "$SELF" | sed '$d; s/^# \{0,1\}//'; exit 0 ;;
  esac
  exec > >(tee -a "$LOG") 2>&1
  preflight
  ( while true; do sudo -n true 2>/dev/null; sleep 50; kill -0 "$$" 2>/dev/null || exit 0; done ) &
  trap 'kill $! 2>/dev/null || true' EXIT
  case "${1:-}" in
    --status) show_status; exit 0 ;;
    --from)   set_from "${2:-}"; show_status ;;
    "")       ;;
    *)        die "Unknown option '$1'. Try --help" ;;
  esac
  run_steps
  sleep 1
}

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then main "$@"; fi
