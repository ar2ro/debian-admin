# 12 · VirtualBox Extension Pack (step `virtualbox_extpack`)

The Extension Pack (USB 2/3, disk encryption, RDP and more) must have **exactly the same version** as VirtualBox, so install it again after every VirtualBox upgrade. Its license (PUEL) allows personal use only; read it when VirtualBox shows it.

```bash
VBoxManage --version                       # for example 7.2.4r170000
V=7.2.4                                    # the part before the "r"
cd "$(mktemp -d)"
curl -fLO https://download.virtualbox.org/virtualbox/$V/Oracle_VirtualBox_Extension_Pack-$V.vbox-extpack
curl -fLO https://download.virtualbox.org/virtualbox/$V/SHA256SUMS
grep -F "Oracle_VirtualBox_Extension_Pack-$V.vbox-extpack" SHA256SUMS | sha256sum -c -     # must say OK
sudo VBoxManage extpack install --replace Oracle_VirtualBox_Extension_Pack-$V.vbox-extpack
VBoxManage list extpacks                   # Version matches, Usable: true
```

`extpack install` shows the license and waits for you to answer `y`.

To remove it: `sudo VBoxManage extpack uninstall "Oracle VM VirtualBox Extension Pack"`.
