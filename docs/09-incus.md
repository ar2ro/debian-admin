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

## 5. Connecting to the web UI of another machine

The web UI listens on `127.0.0.1` only (section 2), so another computer reaches it through an SSH tunnel. The examples use:

- **Server:** 192.168.1.102, the machine that runs Incus.
- **Client:** 192.168.1.100, the machine whose browser you will use.
- **User:** `youruser`, your user on the server.

The tunnel uses local port **9443**, so it does not clash with an Incus web UI that may run on the client itself (port 8443).

### 5.1 On the server: an SSH server

```bash
sudo apt install openssh-server
systemctl status ssh                       # active (running)
```

### 5.2 On the client: log in with a key instead of a password

A default key:
```bash
ssh-keygen -t ed25519 -C "main-machine"    # accept the default file; a passphrase is recommended
ssh-copy-id youruser@192.168.1.102         # asks for the server password once
ssh youruser@192.168.1.102                 # now it logs in with the key; exit to come back
```

A custom key:
```bash
ssh-copy-id -i .ssh/chuwi.pub a@192.168.1.102
ssh -i .ssh/chuwi a@192.168.1.102 # now it logs in with the key; exit to come back
ssh chuwi # now it logs in with the key; exit to come back
```

`ssh-copy-id` needs password login to be allowed on the server once. If it is disabled, append the contents of `~/.ssh/id_ed25519.pub` to `~/.ssh/authorized_keys` on the server by hand.

If you set a passphrase, load the key once per session with `ssh-add`. Otherwise every connection asks for it, and an automatic tunnel (5.6) cannot start.

### 5.3 On the client: a name for the server in `~/.ssh/config`

```bash
mkdir -p ~/.ssh && chmod 700 ~/.ssh
nano ~/.ssh/config                         # or any editor
chmod 600 ~/.ssh/config
```

Put this in the file:

```
Host incus102
    HostName 192.168.1.102
    User youruser
    IdentityFile ~/.ssh/id_ed25519
    LocalForward 9443 127.0.0.1:8443
    ServerAliveInterval 30
    ExitOnForwardFailure yes
```

- `Host incus102` is the name you type; it can be any word.
- `HostName` and `User` say where to connect and as whom.
- `LocalForward 9443 127.0.0.1:8443` means: port 9443 on this computer leads to port 8443 *as seen from the server*, that is the server's own Incus.
- `ServerAliveInterval 30` keeps the connection from silently dropping.
- `ExitOnForwardFailure yes` makes ssh quit if port 9443 is already taken, instead of staying connected with no tunnel.

From now on `ssh incus102` replaces the long command. It also gives you a normal shell on the server, with the tunnel open.

### 5.4 Shell aliases to start and stop the tunnel

The `Host` entry above is an SSH name. To make the whole command a single word, add shell aliases on the client:

```bash
cat >> ~/.bashrc <<'EOS'

# Incus web UI of 192.168.1.102, through an SSH tunnel on port 9443
alias incus102-up='ssh -fN incus102'
alias incus102-down='pkill -f "ssh -fN incus102"'
alias incus102-status='ss -ltn | grep 9443 || echo "tunnel is down"'
EOS
source ~/.bashrc
```

- `-N` means "no shell, only the tunnel". `-f` sends ssh to the background once it has logged in.
- Run `incus102-up`, then open **https://127.0.0.1:9443**. Run `incus102-down` when you are done.
- Without aliases: `ssh -N incus102` runs in the foreground, and Ctrl+C stops it.
- The tunnel ends at reboot. Run `incus102-up` again, or use the automatic start in 5.6.

### 5.5 The first time in the browser

Note, check this better, I did it like this:

```bash
$ incus102-down
  
$ scp /data/private/certs/incus-ui.crt a@192.168.1.102:
a@192.168.1.102's password: 
incus-ui.crt                                             100% 1088     1.7KB/s   00:00

$ ssh -t incus102 'ls -la ~/incus-ui.crt'
-rw-rw-r-- 1 a a 1088 Dec 14 11:55 /home/a/incus-ui.crt
Connection to 192.168.1.102 closed.

$ ssh -t incus102 'sudo incus config trust add-certificate incus-ui.crt'
[sudo] password for a: 
Connection to 192.168.1.102 closed.

$ ssh -t incus102 'sudo incus config trust list'
[sudo] password for a: 
┌──────────────┬────────┬─────────────┬──────────────┬───────────────────────┐
│     NAME     │  TYPE  │ DESCRIPTION │ FINGERPRINT  │        EXPIRES        │
├──────────────┼────────┼─────────────┼──────────────┼───────────────────────┤
│ incus-ui.crt │ client │             │ 8e5f62b44f45 │ 2029/09/09 08:53 CEST │
└──────────────┴────────┴─────────────┴──────────────┴───────────────────────┘
Connection to 192.168.1.102 closed.

$ incus102-up
```
At this point I'm able to access the remote webui on https://127.0.0.1:9443/

The following is what claude wrote but I think it's overcomplicated

Open **https://127.0.0.1:9443**. Two separate things happen: the browser checks the server's certificate (the warning), and the server checks yours (the login).

**The certificate warning.** Accept it once, or make the browser trust the server's certificate authority (the one created by the `incus_cert` step on the server). Its certificate is valid for `127.0.0.1`, so it also works through the tunnel. On the client:

```bash
scp -o ClearAllForwardings=yes youruser@192.168.1.102:/data/admin/incus-ui-cert/ca.crt ~/incus-102-ca.crt
sudo install -m 644 ~/incus-102-ca.crt /usr/local/share/ca-certificates/incus-ui-192-168-1-102.crt
sudo update-ca-certificates
certutil -d sql:$HOME/.pki/nssdb -A -t "C,," -n "Incus UI CA 192.168.1.102" -i ~/incus-102-ca.crt
```

Use a different file name and nickname from the local ones, as above. If the client has its own Incus CA, reusing `Incus UI local CA` would overwrite it. Firefox needs the policy from [10](10-incus-trusted-certificate.md), step 4. Restart the browser afterwards. Flatpak browsers keep their own store and still warn.

**The login: use the client certificate you already have.** Each Incus server keeps its own list of trusted client certificates. If you already set up the web UI on another Incus (for example the local one), your browser already holds a certificate. The remote UI shows the page *Create a new certificate* (`/ui/login/certificate-generate`) only because the remote server does not know that certificate yet. You do not need a new one: add the same certificate to the remote server's list.

1. Find the public certificate (the `.crt` file) from when you set up the first UI, for example `incus-ui.crt`. If you only have the `.pfx` backup of the certificate (the browser's export), extract the public part:

   ```bash
   openssl pkcs12 -in backup.pfx -clcerts -nokeys -out incus-ui.crt
   ```

   The `.crt` is public and safe to copy around. Keep the `.pfx` and any `.key` private.

2. Copy it to the server and trust it there:

   ```bash
   scp -o ClearAllForwardings=yes incus-ui.crt youruser@192.168.1.102:
   ssh -t -o ClearAllForwardings=yes incus102 'sudo incus config trust add-certificate incus-ui.crt'
   ssh -t -o ClearAllForwardings=yes incus102 'sudo incus config trust list'     # it should appear here
   ```

   `-o ClearAllForwardings=yes` is needed because `incus102` in `~/.ssh/config` includes the port forward. While the tunnel is running, each new `ssh incus102 ...` tries to open port 9443 again and stops with `bind: Address already in use` and `Could not request local forwarding`, before running your command. The option turns the forward off for that call. Alternatively, run `incus102-down` first and `incus102-up` afterwards.

3. Reload `https://127.0.0.1:9443`. The browser must present the certificate:
   - **Chrome or Chromium:** it asks you to choose a certificate. Pick the Incus one.
   - **Firefox:** if it does not ask, set Settings → Privacy & Security → Certificates to **Ask you every time**, then reload.
   - **Still showing the create page:** close the browser completely and open it again, or try a private window. Browsers can remember "no certificate" for a host, and your local Incus and the tunnel are both `127.0.0.1`, only on different ports.

**Alternative: a separate certificate just for this server.** Use this if you have no certificate yet, or want a different one per server. Either create it in the UI, or from the command line.

*In the UI.* On the *Create a new certificate* page, click the button to create one and download the files it offers. Then trust the `.crt` on the server with the `scp` and `ssh` commands in step 2, and import the other file (the `.pfx`) into the browser as the UI explains.

*From the command line.* On the client:

```bash
openssl req -x509 -newkey rsa:3072 -sha384 -nodes -days 3650 \
  -keyout incus-102.key -out incus-102.crt \
  -subj "/CN=incus UI 192.168.1.102" -addext "extendedKeyUsage=clientAuth"
openssl pkcs12 -export -inkey incus-102.key -in incus-102.crt \
  -out incus-102.pfx -name "Incus 192.168.1.102"
```

The second command asks for an export password; you need it when importing. Then:

1. Trust `incus-102.crt` on the server, with the commands from step 2 above (use that file name).
2. Import `incus-102.pfx` into the browser:
   - **Firefox:** Settings → Privacy & Security → Certificates → View Certificates → Your Certificates → Import.
   - **Chrome or Chromium:** `sudo apt install libnss3-tools`, then `pk12util -d sql:$HOME/.pki/nssdb -i incus-102.pfx`.
3. Reload the page and pick the new certificate when the browser asks.
4. Keep the `.pfx` somewhere private and delete the loose `incus-102.key`.

With several client certificates in one browser, it asks which to use. Pick the right one for each server. Each browser profile has its own imported certificates.

### 5.6 Extra: start the tunnel automatically at login

This needs key login without a prompt (5.2: a key with no passphrase, or an agent that already holds it). Create `~/.config/systemd/user/incus102-tunnel.service` on the client:

```ini
[Unit]
Description=SSH tunnel to the Incus UI on 192.168.1.102
After=network-online.target
Wants=network-online.target

[Service]
ExecStart=/usr/bin/ssh -N -o ExitOnForwardFailure=yes -o ServerAliveInterval=30 incus102
Restart=always
RestartSec=10

[Install]
WantedBy=default.target
```

```bash
mkdir -p ~/.config/systemd/user            # before creating the file above
systemctl --user daemon-reload
systemctl --user enable --now incus102-tunnel
systemctl --user status incus102-tunnel
```

It restarts by itself if the server was off or the network dropped. Stop it with `systemctl --user disable --now incus102-tunnel`. Do not also run `incus102-up` while the service is running: the port is already in use.

### 5.7 Extra: direct over the LAN, without a tunnel

This is for when you want to open `https://192.168.1.102:8443` straight from the client. The UI is then reachable by every computer that can reach the server, protected by TLS and the client certificates. Limit it with the firewall (step 2).

**1. On the server: listen on the LAN address.** Give the server a fixed IP or a DHCP reservation first.

```bash
sudo incus config set core.https_address 192.168.1.102:8443
incus config get core.https_address
```

Incus listens on one address, so this replaces `127.0.0.1:8443` (the server can still use the IP itself). `:8443` listens on every interface instead. To go back: `sudo incus config set core.https_address 127.0.0.1:8443`.

**2. On the server: if `ufw` is active, allow only the client.**

```bash
sudo ufw allow from 192.168.1.100 to any port 8443 proto tcp
```

**3. On the server: a certificate that includes the LAN address.** Follow [10](10-incus-trusted-certificate.md) by hand, with one change in step 1: the `printf` line becomes

```bash
printf "%s\n" "subjectAltName=IP:127.0.0.1,IP:192.168.1.102,DNS:localhost" "basicConstraints=critical,CA:FALSE" \
  "keyUsage=critical,digitalSignature" "extendedKeyUsage=serverAuth" > ext.cnf
```

The CA key is deleted after signing, so this creates a new CA. The script's `incus_cert` step only knows `127.0.0.1` and `localhost`. Running it again is harmless while the certificate is valid, but when the script renews it (fewer than 60 days left), the LAN address is lost and you must repeat this step.

**4. On the client: trust the new CA**, with the commands from 5.5.

**5. On the client: open `https://192.168.1.102:8443`.** The login is the same as in 5.5: create the client certificate in the UI, then run `sudo incus config trust add-certificate` on the server.
