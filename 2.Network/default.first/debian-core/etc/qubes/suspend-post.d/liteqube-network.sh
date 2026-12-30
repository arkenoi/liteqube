#!/bin/sh
# Qubes runs this as root in every running qube after the computer wakes up.

case "$(qubesdb-read /name)" in

    core-tor)
        # Its clock is behind by the time the computer slept. Qubes corrects the clock of every qube except the
        # clockvm, which core-tor is. Tor fails with a late clock, and dom0, which takes the time from the clockvm
        # every hour, would be set back too.
        /usr/bin/qvm-sync-clock
        ;;

    core-net)
        # The WiFi card is a new device for NetworkManager now, and the monitor watches the old one
        for DELAY in 1 1 1 2 2 3 5 5 ; do
            nmcli -t -f type device | grep -qx wifi && break
            sleep "${DELAY}"
        done
        systemctl try-restart liteqube-wifi-monitor-state liteqube-wifi-monitor-signal
        ;;

esac

exit 0
