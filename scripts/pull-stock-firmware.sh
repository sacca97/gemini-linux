#!/usr/bin/env bash
# Copy this phone's own Wi-Fi board data, motion sensor calibration and the stock Bluetooth
# firmware from the
# Android partitions that are still on it. Partitions are mounted read-only; nothing is
# written to the phone's flash.
#
# Why: the generic ath10k board file has no entry for this phone, so the kernel falls back
# to a generic one and the radio is barely usable (-84 dBm next to the access point, no 5 GHz,
# one antenna chain). The phone's own board data fixes that. See docs/eduroam.md.
#
# Output (.build/firmware/, gitignored: proprietary files, never commit them):
#   board.bin   modem/image/bdwlan30.bin, installed by make-images.sh as the ath10k board file
#   sns.reg     persist/sensors/sns.reg, sensor calibration of this phone, installed likewise
#   stock/      the other stock files, for reference (variant boards, otp, BT firmware and NV)
#
# PHONE (default sacca@172.16.42.1) is the ssh target. Root is needed on the phone:
# PHONE_SUDO_PASSWORD_FILE (default .build/credentials/user-password.txt) or an interactive prompt.

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PHONE="${PHONE:-sacca@172.16.42.1}"
PW="${PHONE_SUDO_PASSWORD_FILE:-$ROOT/.build/credentials/user-password.txt}"
OUT="$ROOT/.build/firmware"
mkdir -p "$OUT/stock"
# the key setup-build.sh generated; the phone's host key is remembered in .build/known_hosts
SSH=(ssh -o IdentitiesOnly=yes -o UserKnownHostsFile="$ROOT/.build/known_hosts" -o StrictHostKeyChecking=accept-new)
[ -f "$ROOT/.build/ssh/gemini_ed25519" ] && SSH+=(-i "$ROOT/.build/ssh/gemini_ed25519")

as_root() {
    if [ -f "$PW" ]; then "${SSH[@]}" "$PHONE" "sudo -S -p '' sh -c '$1'" < "$PW"
    else "${SSH[@]}" -t "$PHONE" "sudo sh -c '$1'"; fi
}

as_root 'mkdir -p /mnt/stock/modem /mnt/stock/bluetooth /mnt/stock/persist
mount -o ro /dev/disk/by-partlabel/modem /mnt/stock/modem
mount -o ro /dev/disk/by-partlabel/bluetooth /mnt/stock/bluetooth
mount -o ro,noload /dev/disk/by-partlabel/persist /mnt/stock/persist
cd /mnt/stock && tar cf /tmp/stock-fw.tar \
    modem/image/bdwlan30.bin modem/image/bd30_*.bin modem/image/otp30.bin modem/image/qwlan30.bin \
    bluetooth/image/btfw32.tlv bluetooth/image/btnv32.bin bluetooth/image/btnv32.b15 \
    -C /mnt/stock/persist/sensors --transform s,^sns.reg,./persist/sns.reg, sns.reg
cd /; umount /mnt/stock/modem /mnt/stock/bluetooth /mnt/stock/persist; rmdir /mnt/stock/modem /mnt/stock/bluetooth /mnt/stock/persist /mnt/stock
chmod 644 /tmp/stock-fw.tar'
"${SSH[@]}" "$PHONE" 'cat /tmp/stock-fw.tar' | tar -C "$OUT/stock" --strip-components=2 -xf -
as_root 'rm -f /tmp/stock-fw.tar'
cp "$OUT/stock/bdwlan30.bin" "$OUT/board.bin"
cp "$OUT/stock/sns.reg" "$OUT/sns.reg"
(cd "$OUT" && sha256sum board.bin sns.reg stock/* | tee SHA256SUMS)
echo "==> done: $OUT (make-images.sh installs board.bin into the image)"
