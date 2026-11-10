# Connecting the phone to eduroam

eduroam is WPA2-Enterprise (802.1X): no shared key, each person logs in with their own
institutional account, and the phone must verify the RADIUS server's certificate.
NetworkManager and `wpa_supplicant` on the image already support it; the work is getting
the right settings and installing one profile.

**Status:** working. The phone joined eduroam on 2026-11-10 and has internet (see "Result").
It needed two things: the profile below, and this phone's own Wi-Fi board data
(section 3), without which the radio could not even see eduroam.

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

## 3. The radio needs this phone's own board data

**Symptom.** The phone sat next to a laptop that saw eduroam on five access points (2.4 and
5 GHz) and saw none of them. It saw two networks in total, none on 5 GHz, and its link to
the home access point was `-84 dBm` at `MCS 0` / 1 Mbit/s.

**Cause.** The Wi-Fi chip (QCA6174, `ath10k`) needs a board data file with this device's
radio calibration. The kernel's `board-2.bin` has no entry for this phone
(`failed to fetch board data ... from board-2.bin` in `dmesg`), so it falls back to a generic
`board.bin`, which works badly on this hardware.

**Fix.** The original Android partitions are still on the phone. The `modem` partition holds
the vendor's board data, `modem/image/bdwlan30.bin` (8,124 bytes, differs from the generic
file in 2,885 bytes). Installing it as the board file changed the result at once:

| | generic board data | phone's own board data |
|---|---|---|
| Visible networks | 2, all 2.4 GHz | 18 in one scan, 2.4 and 5 GHz, including eduroam |
| Home access point (2.4 GHz) | -84 dBm, MCS 0, 1 Mbit/s rx | its 5 GHz network is now visible too |
| eduroam (5 GHz, channel 52) | not visible | -61 dBm, rx 243 Mbit/s, tx 200 Mbit/s |

To repeat it:

```sh
scripts/pull-stock-firmware.sh      # copies the files to .build/firmware/ (read-only mounts)
scripts/make-images.sh              # installs board.bin into the image
```

On an already installed phone, put the file where the kernel looks first (a plain file wins
over the packaged `.zst`) and reload the driver:

```sh
sudo install -m 644 board.bin /lib/firmware/ath10k/QCA6174/hw3.0/board.bin
sudo rc-service networkmanager stop
sudo modprobe -r ath10k_pci ath10k_core && sudo modprobe ath10k_pci
sudo rc-service networkmanager start
```

Delete the file and reload again to go back. These files are Qualcomm/Xiaomi property, so
they stay in the gitignored `.build/` folder and are never committed.

The same partitions hold the stock Bluetooth firmware (`bluetooth/image/btfw32.tlv`,
`btnv32.bin`). The script copies them too, for comparison; they are not used yet.

## 4. Checked before the first connection

* `wpa_supplicant` 2.11 has TTLS, PEAP, MS-CHAPv2 and PAP.
* The clock was in sync (chrony); certificate checks fail if it is far off.
* The profile loads in NetworkManager with the expected EAP method, inner method, CA and
  server name (`nmcli -s connection show eduroam`).

## 5. Verify and debug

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
| no eduroam in the scan although other devices see it | board data (section 3) |
| connects, no IP | DHCP problem on the access point; try the other band |
| IP but no DNS | check `/etc/resolv.conf`; eduroam serves DNS by DHCP |

## 6. Reaching the phone on eduroam

eduroam normally isolates clients from each other, so SSH to the phone's eduroam address
from another device often does not work. Keep using the USB link
(`ssh sacca@172.16.42.1`) or a VPN such as Tailscale.

## Result

Tested 2026-11-10, phone on the USB link to a laptop in range of eduroam:

* NetworkManager picked `eduroam` by itself after the driver reload; TTLS/PAP was accepted
  with the pinned server name and the CA bundle from the installer.
* Associated to a 5 GHz access point (channel 52) at -61 dBm.
* DHCP address `172.24.13.148/16`, default route through `172.24.2.4`.
* DNS resolves, `ping 1.1.1.1` answers in 17-21 ms with no loss, and an HTTPS request to
  `example.org` returns the page.

Not tested: roaming between access points, a reboot on eduroam, a long run.
