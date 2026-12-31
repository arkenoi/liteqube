#!/bin/sh
# Qubes runs this as root in every running qube after the computer wakes up.
[ "$(qubesdb-read /name)" = "core-net" ] || exit 0

# The WiFi card is a new device for NetworkManager now, and the monitor watches the old one: start it again, as soon
# as the card is there
for DELAY in 1 1 1 2 2 3 5 5 ; do
    nmcli -t -f type device | grep -qx wifi && break
    sleep "${DELAY}"
done
systemctl try-restart liteqube-wifi-monitor-state liteqube-wifi-monitor-signal

exit 0
