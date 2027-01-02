#!/bin/sh

. ../.lib/lib.sh

message "SWITCHING OFF THE ICONS"
[ ! -x ~/bin/lq-widgets ] || ~/bin/lq-widgets none

if vm_exists "${VM_CONTROL}" ; then
    message "DELETE ${YELLOW}${VM_CONTROL}"
    qvm-remove --force "${VM_CONTROL}"
fi
if vm_exists "${VM_GUI}" ; then
    message "CLEANUP ${YELLOW}${VM_GUI}"
    push_command "${VM_GUI}" "mount / -o rw,remount ; sed -i '/${VM_CONTROL}\$/d' /etc/hosts ; rm -rf /etc/protect/template.${VM_CONTROL} /usr/bin/lq-tray /usr/bin/lq-tray-call /usr/share/lq-tray /etc/qubes-rpc/liteqube.Signal* /lib/systemd/system/liteqube-tray.service /etc/systemd/user/*/30-liteqube.conf"
    vm_shutdown "${VM_GUI}"
fi

message "CLEANUP ${YELLOW}dom0"
sudo rm -f /usr/local/bin/lq-tray /usr/local/bin/lq-tray-call
sudo rm -rf /etc/liteqube
rm -f ~/bin/lq-widgets
remove_permissions_of "${VM_CONTROL}"

message "DONE"
exit 0
