# 09 · Incus with the web UI (steps `incus_install`, `incus_init`, `incus_check`)

Debian's own `incus` package is an older long-term release without the web UI, so the Zabbly repository (channel `stable`) is used.

## 1. Install (`incus_install`)

`/var/lib/incus` must be its own subvolume:

```bash
findmnt -no FSROOT /var/lib/incus          # /@incus
```

Add the repository:

```bash
sudo mkdir -p /etc/apt/keyrings
sudo curl -fsSL https://pkgs.zabbly.com/key.asc -o /etc/apt/keyrings/zabbly.asc
sudo tee /etc/apt/sources.list.d/zabbly-incus-stable.sources <<END
Enabled: yes
Types: deb
URIs: https://pkgs.zabbly.com/incus/stable
Suites: $(. /etc/os-release && echo $VERSION_CODENAME)
Components: main
Architectures: $(dpkg --print-architecture)
Signed-By: /etc/apt/keyrings/zabbly.asc
END
sudo apt update
apt policy incus
```

In the `apt policy` output the **Candidate** must come from `pkgs.zabbly.com`, not from Debian's own mirror. If it does not, stop.

Install and set up:

```bash
sudo apt install incus incus-ui-canonical
grep -q '^root:' /etc/subuid || echo "root:1000000:1000000000" | sudo tee -a /etc/subuid
grep -q '^root:' /etc/subgid || echo "root:1000000:1000000000" | sudo tee -a /etc/subgid
sudo systemctl enable --now incus.socket
sudo systemctl restart incus.service
sudo usermod -aG incus-admin $USER
sudo reboot
```

`subuid`/`subgid` give containers their own range of user IDs, so "root" inside a container is not root on your machine. Members of `incus-admin` effectively control the whole computer: only add yourself.

## 2. Initialise (`incus_init`)

The script feeds Incus a preseed (the answers to `incus admin init`). By hand you can do the same:

```bash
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
```

The storage pool `source` is a path inside `/var/lib/incus` (the `@incus` subvolume), so the pool is a subvolume and not a loop file.

Or answer the questions interactively with `sudo incus admin init`: accept the defaults with **btrfs** as the storage backend; if it asks whether to create a new btrfs subvolume under `/var/lib/incus`, answer **yes**; answer **yes** to "available over the network" and enter **127.0.0.1** as the address (port 8443). That keeps the UI reachable from this computer only. If you skip that question, set it later:

```bash
sudo incus config set core.https_address 127.0.0.1:8443
```

## 3. Check (`incus_check`)

```bash
sudo incus storage show default            # source must be a folder under /var/lib/incus, NOT a .img file
ss -ltn | grep 8443                        # 127.0.0.1:8443
sudo incus launch images:debian/13 debian-setup-test
sleep 10; sudo incus list                  # the container has an IPv4 address (wait up to a minute)
sudo incus delete debian-setup-test --force
```

If the pool is a `.img` file, it is a loop file and not on your `@incus` subvolume: stop before creating anything else. If the container has no IPv4 address after a minute, look at `sudo incus network list` and `sudo incus list`.

If you use `ufw`, containers lose network access until you allow the bridge. Debian has no firewall enabled by default; only run this if `sudo ufw status` says active:

```bash
sudo ufw allow in on incusbr0
sudo ufw route allow in on incusbr0
sudo ufw route allow out on incusbr0
```

## 4. The web UI

Open **https://127.0.0.1:8443**. With the self-signed certificate the browser warns; accept it, or follow [10](10-incus-trusted-certificate.md) to make the warning go away. The UI then walks you through creating a client certificate and trusting it in Incus (that is the login). On recent versions `incus webui` may open it already logged in.
