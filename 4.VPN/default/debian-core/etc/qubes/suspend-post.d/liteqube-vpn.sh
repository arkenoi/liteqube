#!/bin/sh
# Qubes runs this as root in every running qube after the computer wakes up.
[ "$(qubesdb-read /name)" = "core-vpn" ] || exit 0

# Connect to the same server again now, not when openvpn has noticed by itself, up to 2 minutes later. The tunnel's
# interface and the firewall stay as they are. ssh needs nothing here: see ServerAliveInterval in liteqube-vpn.
pkill -USR1 -x openvpn

exit 0
