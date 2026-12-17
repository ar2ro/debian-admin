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

## 5. Access a remote Incus server (web UI + CLI) with a trusted HTTPS certificate

Guide to recreate the setup from scratch.

- **Client**: your main PC. Runs Chrome and the `incus` CLI. Called "this machine" below.
- **Server**: `chuwi`, at `192.168.1.102`. Debian with Incus and the web UI (`incus-ui-canonical`) installed from Zabbly's repo.

### Starting point

On the **client**:

- Incus and the web UI work at `https://127.0.0.1:8443/`.
- Chrome has a client certificate named **"Incus UI 127.0.0.1 (Browser Generated)"**.
- Certificate files, generated earlier by the web UI:
    - `/data/private/certs/incus-ui.crt` (public cert)
    - `/data/private/certs/incus-ui.pfx` (cert + private key, imported into Chrome)
- `/data/admin/incus-ui-cert/ca.crt` is an older CA, only useful for `127.0.0.1`. It has no private key, so it cannot sign anything new.

On the **server**:

- Incus and the web UI are installed.
- Nothing else is configured. The default server cert only lists `127.0.0.1` and `localhost` as SANs, so it is not valid for `192.168.1.102`.

### Step 1. Make the server listen on the LAN

On the **server**:

```bash
sudo incus config set core.https_address=192.168.1.102:8443
incus config get core.https_address
```

Check that it is listening:

```bash
sudo ss -tlnp | grep 8443
```

If a firewall (nftables/ufw) is active, open TCP 8443 from the LAN.

### Step 2. Trust your existing browser certificate on the server

This lets the web UI at `https://192.168.1.102:8443/` accept the same Chrome client certificate you use locally.

On the **client**, check which file matches Chrome's certificate. Chrome shows a fingerprint starting with `8e5f62b4...`:

```bash
openssl x509 -in /data/private/certs/incus-ui.crt -noout -fingerprint -sha256
```

Copy the public cert to the server:

```bash
scp /data/private/certs/incus-ui.crt a@192.168.1.102:/tmp/incus-ui.crt
```

On the **server**:

```bash
sudo incus config trust add-certificate /tmp/incus-ui.crt
incus config trust list
rm /tmp/incus-ui.crt
```

The list should show the same fingerprint (`8e5f62b4...`).

Only the public `.crt` goes to the server. The `.pfx` and private key stay on the client.

At this point `https://192.168.1.102:8443/` already works. Chrome will show a self-signed certificate warning, and you pick the "Incus UI 127.0.0.1" client certificate when asked. The next steps remove the warning.

### Step 3. Create a CA (one time, on the client)

The CA signs the server's HTTPS certificate. Chrome and the CLI trust the CA, so they trust anything it signs.

```bash
mkdir -p /data/admin/incus-chuwi-ca && cd /data/admin/incus-chuwi-ca
umask 077

openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-384 -nodes \
  -keyout ca.key -out ca.crt -days 3650 -sha256 \
  -subj "/CN=Chuwi Incus CA" \
  -addext "basicConstraints=critical,CA:TRUE,pathlen:0" \
  -addext "keyUsage=critical,keyCertSign,cRLSign"
```

**Keep `ca.key` private and backed up.** Anyone with it can create certificates your browser will trust, and you need it to renew or add servers later.

### Step 4. Issue the server certificate for chuwi

Still on the **client**, in `/data/admin/incus-chuwi-ca`:

```bash
cat > chuwi.ext <<'EOF'
subjectAltName = IP:192.168.1.102, IP:127.0.0.1, DNS:chuwi, DNS:localhost
basicConstraints = CA:FALSE
keyUsage = digitalSignature, keyEncipherment
extendedKeyUsage = serverAuth
EOF

openssl req -new -newkey ec -pkeyopt ec_paramgen_curve:P-384 -nodes \
  -keyout chuwi.key -out chuwi.csr -subj "/CN=chuwi"

openssl x509 -req -in chuwi.csr -CA ca.crt -CAkey ca.key -CAcreateserial \
  -out chuwi.crt -days 825 -sha256 -extfile chuwi.ext
```

Check the SANs:

```bash
openssl x509 -in chuwi.crt -noout -ext subjectAltName
```

### Step 5. Install the certificate on the server

On the **client**:

```bash
scp chuwi.crt chuwi.key a@192.168.1.102:/tmp/
```

On the **server**:

```bash
sudo install -m 644 /tmp/chuwi.crt /var/lib/incus/server.crt
sudo install -m 600 /tmp/chuwi.key /var/lib/incus/server.key
sudo rm /tmp/chuwi.crt /tmp/chuwi.key
sudo systemctl restart incus
```

Restarting the Incus daemon does not stop running instances.

On the **client**, you can delete the copy of the server's private key once it is installed (optional):

```bash
rm /data/admin/incus-chuwi-ca/chuwi.key
```

### Step 6. Trust the CA in Chrome (client)

**Via the GUI:** Settings → Privacy and security → Security → Manage certificates → **Authorities** tab → Import → `/data/admin/incus-chuwi-ca/ca.crt` → tick **"Trust this certificate for identifying websites"**.

> Do not use the "Your certificates" tab. It treats the file as a client certificate and asks for a password.

**Via the terminal** (Chrome on Linux uses the NSS database):

```bash
sudo apt install libnss3-tools
certutil -d sql:$HOME/.pki/nssdb -A -t "C,," -n "Chuwi Incus CA" -i /data/admin/incus-chuwi-ca/ca.crt
```

Restart Chrome fully. `https://192.168.1.102:8443/` should now load with no warning, and Chrome offers your existing client certificate.

### Step 7. Trust the CA for the CLI (client)

Chrome uses its own trust store, but the `incus` CLI uses the system store:

```bash
sudo cp /data/admin/incus-chuwi-ca/ca.crt /usr/local/share/ca-certificates/chuwi-incus-ca.crt
sudo update-ca-certificates
```

The filename is arbitrary but must end in `.crt`.

### Step 8. Add chuwi as a CLI remote

On the **server**, generate a trust token (the name is just a label):

```bash
incus config trust add laptop
```

On the **client**:

```bash
incus remote add chuwi https://192.168.1.102:8443
```

There should be no fingerprint prompt, because the CA is trusted. Paste the token at `Trust token for chuwi:`.

Verify:

```bash
incus remote list
incus list chuwi:
```

The CLI authenticates with its own certificate in `~/.config/incus/client.crt`, separate from the browser certificate. The server now trusts both:

```bash
incus config trust list    # on the server
```

### Maintenance

#### Renew the server certificate (every ~825 days)

Repeat **Step 4** (reuse the same `ca.key`; the CA itself is valid for 10 years) and **Step 5**. Chrome and the CLI keep working without changes. To see when it expires:

```bash
openssl x509 -in /var/lib/incus/server.crt -noout -enddate
```

#### Chuwi's IP changes

Reissue the certificate with the new IP in the SAN (Step 4 + 5). Better: reserve `192.168.1.102` for chuwi in your router's DHCP settings.

#### Add another Incus server later

Repeat Steps 1, 2 and 4-5 with the new server's IP and name. Reuse the same CA, so Steps 3, 6 and 7 are not needed again. Then add it as a remote (Step 8).

#### Remove things

```bash
incus remote remove chuwi                                       # client: forget the remote
incus config trust list                                         # server: find the fingerprint
incus config trust remove <fingerprint>                         # server: revoke a client cert
sudo rm /usr/local/share/ca-certificates/chuwi-incus-ca.crt
sudo update-ca-certificates --fresh                             # client: remove the CA from the system store
certutil -d sql:$HOME/.pki/nssdb -D -n "Chuwi Incus CA"         # client: remove the CA from Chrome
```

---

## Troubleshooting

|Symptom|Check|
|---|---|
|Connection refused / timeout|`sudo ss -tlnp \| grep 8443` on the server. Check the firewall.|
|Browser doesn't offer the client cert|Restart Chrome or use a private window. Chrome caches the "no cert" decision per host.|
|UI loads but "not authorized"|The fingerprint isn't trusted on the server. Compare `incus config trust list` with `openssl x509 -in /data/private/certs/incus-ui.crt -noout -fingerprint -sha256`.|
|Chrome still shows a warning|Confirm the CA is imported under Authorities, then restart Chrome. Check the SANs with `openssl x509 -in /var/lib/incus/server.crt -noout -ext subjectAltName` on the server.|
|`incus remote add` prompts for a fingerprint|The CA isn't in the system store. Redo Step 7.|
|Chrome asks for a password when importing `ca.crt`|You are on the wrong tab. Use **Authorities**, not "Your certificates".|
|No web UI at all|Make sure `incus-ui-canonical` is installed on the server and Incus was restarted after installing it.|

## Files at a glance

|File|Where|Purpose|
|---|---|---|
|`/data/private/certs/incus-ui.pfx`|client|Browser client cert + key (imported into Chrome)|
|`/data/private/certs/incus-ui.crt`|client|Public part of the browser cert (trusted on the server)|
|`/data/admin/incus-chuwi-ca/ca.key`|client|CA private key (**secret, back it up**)|
|`/data/admin/incus-chuwi-ca/ca.crt`|client|CA cert (imported into Chrome and the system store)|
|`/var/lib/incus/server.crt` / `server.key`|server|HTTPS cert and key signed by the CA|
|`~/.config/incus/client.crt` / `client.key`|client|CLI client cert (trusted on the server via token)|