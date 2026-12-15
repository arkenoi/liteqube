#!/bin/sh

chmod +x ../.lib/lib.sh
. ../.lib/lib.sh
# The packages install.sh installs, as set there
PDF_PREVIEW="$(sed -n 's/^PDF_PREVIEW="\(.*\)"$/\1/p' ./install.sh | head -n 1)"
PRINTER_DRIVERS="$(sed -n 's/^PRINTER_DRIVERS="\(.*\)"$/\1/p' ./install.sh | head -n 1)"

message "DELETE ${YELLOW}${VM_PRINT}"
qvm-shutdown --quiet --wait --force "${VM_PRINT}" 2>/dev/null
qvm-remove --force "${VM_PRINT}" 2>/dev/null

message "CLEANUP ${YELLOW}${VM_CORE}"
push_command "${VM_CORE}" "rm -rf /etc/protect/template.${VM_PRINT} 2>/dev/null 1>&2"
# qubes-usb-proxy stays while 3.USB's qube needs it
PURGE="cups whiptail ${PDF_PREVIEW} ${PRINTER_DRIVERS}"
vm_exists "${VM_USB}" || PURGE="${PURGE} qubes-usb-proxy"
push_command "${VM_CORE}" "apt-get -q -y purge --autoremove ${PURGE}"
qvm-shutdown --quiet --wait --force "${VM_CORE}" 2>/dev/null

message "CLEANUP ${YELLOW}dom0"
rm -f ~/bin/lq-printers 2>/dev/null
[ ! -d ~/bin ] || rmdir ~/bin 2>/dev/null || true

if [ -d /tmp/liteqube-rollback.8 ] ; then
    message "ROLLBACK DIRECTORY FOUND, RESTORING STATE"
    qvm-shutdown --force --wait ${VM_CORE}
    sudo cp /tmp/liteqube-rollback.8/40-config-liteqube.policy /etc/qubes/policy.d/
    qvm-volume revert "${VM_CORE}:root" `cat /tmp/liteqube-rollback.8/snapshot-${VM_CORE}-root.id`
    qvm-volume revert "${VM_CORE}:private" `cat /tmp/liteqube-rollback.8/snapshot-${VM_CORE}-private.id`
else
    message "ROLLBACK DIRECTORY NOT FOUND"
fi
# Includes the liteqube.PrintFile rules of the qubes that print, whose target is core-print
remove_permissions_of "${VM_PRINT}"
# Older releases put an empty legacy policy file here
[ -s /etc/qubes-rpc/policy/liteqube.PrintFile ] || sudo rm -f /etc/qubes-rpc/policy/liteqube.PrintFile

message "DONE"
exit 0
