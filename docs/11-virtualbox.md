# 11 · VirtualBox (steps `virtualbox` and `virtualbox_check`)

VirtualBox is not in Debian 13's repositories, so Oracle's repository is used (amd64 only). The kernel modules are built on your machine by DKMS, which is why the kernel headers are installed.

## 1. Add the repository and install (`virtualbox`)

```bash
. /etc/os-release
curl -fsSL https://www.virtualbox.org/download/oracle_vbox_2016.asc | sudo gpg --dearmor --yes -o /usr/share/keyrings/oracle-virtualbox-2016.gpg
echo "deb [arch=amd64 signed-by=/usr/share/keyrings/oracle-virtualbox-2016.gpg] https://download.virtualbox.org/virtualbox/debian $VERSION_CODENAME contrib" | sudo tee /etc/apt/sources.list.d/virtualbox.list
sudo apt update
apt policy virtualbox-7.2
```

The **Candidate** must come from `download.virtualbox.org`. If not, stop.

```bash
sudo apt install linux-headers-amd64 build-essential dkms mokutil
mokutil --sb-state
```

If Secure Boot is enabled, the next command asks for a one-time password to enroll a key so the kernel modules can load. Remember it.

```bash
sudo apt install virtualbox-7.2
sudo usermod -aG vboxusers $USER
```

Kernels 6.16 and newer need an option so VirtualBox can coexist with KVM. Debian 13's default 6.12 does not; check with `uname -r` and only then:

```bash
echo "options kvm enable_virt_at_load=0" | sudo tee /etc/modprobe.d/virtualbox-kvm.conf
sudo update-initramfs -u
```

Reboot:

```bash
sudo reboot
```

If Secure Boot is on, a blue screen (MOK manager) appears at the next boot, and you must be at the computer: **Enroll MOK → Continue → Yes →** type the password you chose **→ Reboot**.

## 2. Check (`virtualbox_check`)

```bash
systemctl status vboxdrv                   # active
VBoxManage setproperty machinefolder /vms/virtualbox
VBoxManage createvm --name vbtest --register
ls /vms/virtualbox                         # a vbtest folder
VBoxManage unregistervm vbtest --delete
```

After kernel updates, if VirtualBox stops working, wait a minute after boot and reboot once (the module is rebuilt automatically).

**Don't run Incus VMs and VirtualBox VMs at the same time**: both want the processor's virtualization feature. Incus containers are fine.

Then install the Extension Pack: [12](12-virtualbox-extension-pack.md).
