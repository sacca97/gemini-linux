# Connecting the phone to eduroam

eduroam is WPA2-Enterprise (802.1X): no shared key, each person logs in with their own
institutional account, and the phone must verify the RADIUS server's certificate.
NetworkManager and `wpa_supplicant` on the image already support it; the work is getting
the right settings and installing one profile.

**Status:** profile installed and checked offline (supplicant support, certificates,
clock). The first real connection has not been tested yet, because the phone was not
within eduroam coverage. See "Result" at the end once that is filled in.

## 1. Get your institution's settings

Do not guess them. Open <https://cat.eduroam.org>, pick your institution, and download
the Linux installer. It is a Python script that contains everything the phone needs; **read
it, don't run it**. The values live at the bottom of the file, in the `Config.` lines:

| Setting | In the installer | EURECOM example |
|---|---|---|
| Outer EAP method | `Config.eap_outer` | TTLS |
| Inner method | `Config.eap_inner` | PAP |
| Anonymous (outer) identity | `Config.anonymous_identity` | `anonymous@eurecom.fr` |
| RADIUS server name | `Config.server_match` / `servers` | `eduroam.eurecom.fr` |
| User realm | `Config.user_realm` | `eurecom.fr` (log in as `name@eurecom.fr`) |
| CA certificates | `Config.CA` (PEM, several certificates) | USERTrust RSA and HARICA TLS RSA Root CA 2021 |

Save the `Config.CA` text as a PEM file. `openssl crl2pkcs7 -nocrl -certfile ca.pem | openssl
pkcs7 -print_certs -noout` lists the certificates in it.

## 2. Profile

NetworkManager keeps connections as keyfiles in `/etc/NetworkManager/system-connections/`
(mode 600, owned by root). Writing the file avoids putting the password on a command line:

```ini
[connection]
id=eduroam
type=wifi
interface-name=wlan0

[wifi]
mode=infrastructure
ssid=eduroam

[wifi-security]
key-mgmt=wpa-eap

[802-1x]
eap=ttls;
identity=YOU@YOUR-REALM
anonymous-identity=anonymous@YOUR-REALM
password=YOUR-PASSWORD
phase2-auth=pap
ca-cert=/etc/NetworkManager/eduroam-ca.pem
domain-suffix-match=eduroam.eurecom.fr

[ipv4]
method=auto

[ipv6]
method=auto
```

* Copy the CA PEM to `/etc/NetworkManager/eduroam-ca.pem` on the phone.
* **Keep `domain-suffix-match`.** With the CA alone, any certificate issued by a public CA
  is accepted, so a rogue access point called "eduroam" could collect your login. This
  matters most with PAP, which sends the password inside the TLS tunnel.
* Install with `install -m 600 -o root -g root eduroam.nmconnection
  /etc/NetworkManager/system-connections/` and `nmcli connection reload`.
* Connections autoconnect by default, so the phone joins whichever known network it can
  see. The regulatory domain is set in `/etc/modprobe.d/cfg80211-regdom.conf`.

## 3. What was checked before going to the hotspot

* `wpa_supplicant` 2.11 on the phone has TTLS, PEAP, MS-CHAPv2 and PAP.
* The phone clock was in sync (chrony); certificate checks fail if it is far off.
* The profile loads in NetworkManager with the expected EAP method, inner method, CA and
  server name (`nmcli -s connection show eduroam`).
* The QCA6174 radio supports 5 GHz, so it can join either band.

## 4. Verify and debug

```sh
sudo nmcli dev wifi rescan; nmcli dev wifi list | grep eduroam
sudo nmcli connection up eduroam
ip -4 addr show wlan0; ip route
nslookup example.org; ping -c3 1.1.1.1; wget -qO- https://example.org | head
```

If it does not connect, turn on logging and read the supplicant's messages:

```sh
sudo rc-service syslog start                      # the log is off by default on this image
sudo nmcli general logging level DEBUG domains WIFI,SUPPLICANT,DEVICE
logread | grep -iE 'eduroam|wpa_supplicant|EAP|CTRL-EVENT|TLS|certificate'
```

| Log shows | Usually |
|---|---|
| `CTRL-EVENT-EAP-FAILURE` after `TLS: ... certificate` | wrong CA file or `domain-suffix-match` |
| `EAP-MSCHAPV2` / `reject` with no TLS error | wrong inner method, identity or password |
| `CTRL-EVENT-SSID-TEMP-DISABLED ... reason=CONN_FAILED` | repeated auth failure; fix, then `nmcli connection up eduroam` |
| connects, no IP | DHCP problem on the access point; try the other band |
| IP but no DNS | check `/etc/resolv.conf`; eduroam serves DNS by DHCP |

## 5. Reaching the phone on eduroam

eduroam normally isolates clients from each other, so SSH to the phone's eduroam address
from another device often does not work. Keep using the USB link
(`ssh sacca@172.16.42.1`) or a VPN such as Tailscale.

## Result

(Not yet tested on a real eduroam network.)
