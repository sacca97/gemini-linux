#!/bin/sh
# Save the time every 5 minutes, so a start without internet continues from
# there. The stamp never goes back: a start with a wrong clock keeps it.
STAMP=/var/lib/savetime
save() {
	now=$(date +%s)
	[ "$now" -gt "$(cat $STAMP 2>/dev/null || echo 0)" ] || return 0
	echo "$now" > $STAMP.new && sync $STAMP.new && mv $STAMP.new $STAMP
}
[ "$1" = once ] && { save; exit; }
while :; do
	sleep 300
	save
done
