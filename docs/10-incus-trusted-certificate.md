# 10 · Trusted certificate for the Incus web UI (step `incus_cert`)

Optional. Incus serves its web UI with a self-signed certificate, so browsers warn every time. This makes a small private certificate authority (CA), issues a certificate for `127.0.0.1` and `localhost`, gives it to Incus, and makes your browsers trust the CA. It is the part `incus_cert` in the script's menu (it needs Incus); the script also skips it with `SKIP_UI_CERT=1`.

The CA's private key is deleted right after signing, so nobody can issue more certificates with it. It is only trusted for what you install it into.

## 1. Create the CA and the certificate

```bash
sudo -i
T=$(mktemp -d); cd "$T"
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
rm -f ca.key ca.srl server.csr ext.cnf
```

## 2. Give it to Incus

Still as root in the same folder. First keep Incus's own certificate once, so you can go back:

```bash
mkdir -p /data/admin/incus-ui-cert && chmod 755 /data/admin/incus-ui-cert
install -m 644 ca.crt /data/admin/incus-ui-cert/ca.crt
[ -f /var/lib/incus/server.crt.self-signed ] || cp -p /var/lib/incus/server.crt /var/lib/incus/server.crt.self-signed
[ -f /var/lib/incus/server.key.self-signed ] || cp -p /var/lib/incus/server.key /var/lib/incus/server.key.self-signed
install -m 644 -o root -g root server.crt /var/lib/incus/server.crt
install -m 600 -o root -g root server.key /var/lib/incus/server.key
cd /; rm -rf "$T"; exit
```

## 3. Trust the CA on the system

For `curl`, `wget` and most command-line tools:

```bash
sudo install -m 644 /data/admin/incus-ui-cert/ca.crt /usr/local/share/ca-certificates/incus-ui-local-ca.crt
sudo update-ca-certificates
sudo systemctl restart incus.service
curl -fsS -o /dev/null https://127.0.0.1:8443/1.0 && echo OK
```

If Incus does not answer, go back to its own certificate (see Undo) and look at `journalctl -u incus -n 30`.

## 4. Trust it in the browsers

Chromium and Chrome use a personal certificate database:

```bash
sudo apt install libnss3-tools
mkdir -p ~/.pki/nssdb
[ -f ~/.pki/nssdb/cert9.db ] || certutil -d sql:$HOME/.pki/nssdb -N --empty-password
certutil -d sql:$HOME/.pki/nssdb -D -n "Incus UI local CA" 2>/dev/null
certutil -d sql:$HOME/.pki/nssdb -A -t "C,," -n "Incus UI local CA" -i /data/admin/incus-ui-cert/ca.crt
```

Firefox can read the system store through a policy. If `/etc/firefox/policies/policies.json` does not exist:

```bash
sudo mkdir -p /etc/firefox/policies
sudo tee /etc/firefox/policies/policies.json <<'EOS'
{ "policies": { "Certificates": { "ImportEnterpriseRoots": true } } }
EOS
```

If the file exists, add `"Certificates": { "ImportEnterpriseRoots": true }` to its `policies` by hand. Restart the browser. Browsers installed as Flatpak keep their own store and will still warn. You still create and trust a client certificate in the UI the first time: that is the login, a separate thing from the warning.

## Renewing

The certificate lasts 825 days. When fewer than 60 days remain (`sudo openssl x509 -checkend $((60*86400)) -noout -in /var/lib/incus/server.crt`), repeat steps 1 to 4. The new CA replaces the old one under the same names.

## Undo

```bash
sudo cp -p /var/lib/incus/server.crt.self-signed /var/lib/incus/server.crt
sudo cp -p /var/lib/incus/server.key.self-signed /var/lib/incus/server.key
sudo systemctl restart incus.service
sudo rm /usr/local/share/ca-certificates/incus-ui-local-ca.crt
sudo update-ca-certificates --fresh
certutil -d sql:$HOME/.pki/nssdb -D -n "Incus UI local CA"
sudo rm /etc/firefox/policies/policies.json     # only if you created it
```
