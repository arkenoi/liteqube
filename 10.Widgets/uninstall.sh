#!/bin/sh

. ../.lib/lib.sh

message "CLEANUP ${YELLOW}dom0"
pkill -u "$(id -u)" -x lq-tray
sudo rm -f /usr/local/bin/lq-tray /usr/local/bin/lq-tray-call /etc/xdg/autostart/lq-tray.desktop /etc/liteqube/lq-tray.conf
sudo rmdir /etc/liteqube 2>/dev/null

message "DONE"
exit 0
