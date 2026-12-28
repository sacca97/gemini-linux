#!/bin/sh
# Keep the USB network (SSH on 172.16.42.1) and wall charging alive.
# - USB-C port: prefer device mode, host only for accessories (once, at start)
# - no gadget because the port was in host mode during early boot: create it
# - gadget left without a controller, e.g. an interrupted NetworkManager
#   tethering script: bind it again
# - cable in a computer but the link never comes up: reconnect the gadget
# - link up but no address or DHCP server: restore them
# - wall charger present but the input was switched off: switch it on
G=/sys/kernel/config/usb_gadget/g1
CHG=/sys/class/power_supply/qcom-smbchg-usb
BAT=/sys/class/power_supply/qcom-battery
IP=172.16.42.1 CLIENT=172.16.42.2
log() { logger -t usb-guard "$1"; echo "usb-guard: $1" > /dev/kmsg; }
prefer_device_mode() {
	out=$(/usr/local/sbin/usb-prefer-device 2>&1) || out="${out:-usb-prefer-device failed}"
	[ -z "$out" ] || log "$out"
}
# Same gadget as setup_usb_network_configfs in the initramfs
create_gadget() {
	. /usr/share/misc/source_deviceinfo
	mkdir -p $G/strings/0x409 $G/configs/c.1/strings/0x409 $G/functions/ncm.usb0 || return
	echo "${deviceinfo_usb_idVendor:-0x18D1}" > $G/idVendor
	echo "${deviceinfo_usb_idProduct:-0xD001}" > $G/idProduct
	echo "$deviceinfo_manufacturer" > $G/strings/0x409/manufacturer
	echo "${deviceinfo_usb_serialnumber:-postmarketOS}" > $G/strings/0x409/serialnumber
	echo "$deviceinfo_name" > $G/strings/0x409/product
	echo "USB network" > $G/configs/c.1/strings/0x409/configuration
	[ -e $G/configs/c.1/ncm.usb0 ] || ln -s $G/functions/ncm.usb0 $G/configs/c.1
}
prefer_device_mode
unbound=0 nolink=0 noip=0 nochg=0 tries=0
while :; do
	sleep 5
	udc=$(ls /sys/class/udc 2>/dev/null | head -n1)
	port=$(sed -n 's/^POWER_SUPPLY_USB_TYPE=.*\[\(.*\)\].*/\1/p' $CHG/uevent 2>/dev/null)
	online=$(cat $CHG/online 2>/dev/null)
	[ "$online" = 1 ] || { port=; tries=0; }

	if [ -n "$udc" ] && [ ! -e $G/configs/c.1/ncm.usb0 ]; then
		log "no USB network gadget, creating it"
		create_gadget
	fi

	if [ -n "$udc" ] && [ -d $G ] && [ -z "$(cat $G/UDC)" ]; then unbound=$((unbound + 1)); else unbound=0; fi
	if [ $unbound -ge 2 ]; then
		log "gadget had no controller, binding $udc"
		echo "$udc" > $G/UDC; unbound=0
	fi

	state=$(cat /sys/class/udc/"$udc"/state 2>/dev/null)
	case "$port:$state" in
	SDP:configured|CDP:configured) nolink=0 tries=0 ;;
	SDP:*|CDP:*) nolink=$((nolink + 1)) ;;
	*) nolink=0 ;;
	esac
	if [ $nolink -ge 4 ] && [ $tries -lt 5 ] && [ -n "$(cat $G/UDC)" ]; then
		tries=$((tries + 1)) nolink=0
		log "on a computer port but link is '$state', reconnecting ($tries/5)"
		echo "" > $G/UDC; sleep 1; echo "$udc" > $G/UDC
	fi

	if [ "$(cat /sys/class/net/usb0/carrier 2>/dev/null)" = 1 ]; then
		if ip -4 addr show dev usb0 | grep -q "inet $IP/"; then noip=0; else noip=$((noip + 1)); fi
		if [ $noip -ge 3 ]; then
			log "usb0 has no address, adding $IP"
			ip addr add $IP/16 dev usb0; noip=0
		fi
		if [ $noip = 0 ] && ! pidof unudhcpd >/dev/null; then
			log "starting the DHCP server"
			unudhcpd -i usb0 -s $IP -c $CLIENT >/dev/null 2>&1 &
		fi
	else
		noip=0
	fi

	# Go by the battery current (positive: draining). With charging held back
	# (battery-mode) the status is "Not charging" even if the input is off.
	cur=$(cat $BAT/current_now 2>/dev/null)
	if [ "$port" = DCP ] && [ "${cur:-0}" -gt 50000 ]; then nochg=$((nochg + 1)); else nochg=0; fi
	if [ $nochg -ge 3 ]; then
		log "wall charger present but the battery drains ($((cur / 1000)) mA), enabling the input"
		echo 1 > $CHG/online; nochg=0
	fi
done
