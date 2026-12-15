#!/bin/sh

chmod +x ../.lib/lib.sh
. ../.lib/lib.sh
# The packages install.sh installs, as set there
PDF_PREVIEW="$(sed -n 's/^PDF_PREVIEW="\(.*\)"$/\1/p' ./install.sh | head -n 1)"
PRINTER_DRIVERS="$(sed -n 's/^PRINTER_DRIVERS="\(.*\)"$/\1/p' ./install.sh | head -n 1)"

message "DELETE ${YELLOW}${VM_PRINT}"
qvm-shutdown --quiet --wait --force "${VM_PRINT}" 2>/dev/null
vm_release_netvm "${VM_PRINT}"
qvm-remove --force "${VM_PRINT}"
if vm_exists "${VM_PRINT}" ; then
    message "ERROR: ${YELLOW}${VM_PRINT}${PREFIX} COULD NOT BE REMOVED. IT WAS SHUT DOWN AND QUBES USING IT AS NETVM NOW USE THE DEFAULT NETVM; ITS FILES, PACKAGES AND POLICY RULES ARE LEFT IN PLACE"
    exit 1
fi

message "CLEANUP ${YELLOW}${VM_CORE}"
push_command "${VM_CORE}" "rm -rf /etc/protect/template.${VM_PRINT} 2>/dev/null 1>&2"
# whiptail and qubes-usb-proxy stay: other qubes based on debian-core may use them
purge_packages "${VM_CORE}" cups ${PDF_PREVIEW} ${PRINTER_DRIVERS}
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
