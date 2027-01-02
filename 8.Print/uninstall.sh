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

message "CLEANUP ${YELLOW}${VM_GUI}"
push_command "${VM_GUI}" "rm -rf /etc/protect/template.${VM_PRINT} 2>/dev/null 1>&2"
# whiptail, qubes-usb-proxy and qubes-core-agent-networking stay: other qubes based on gui-core may use them
<<<<<<< HEAD
purge_packages "${VM_GUI}" cups ${PDF_PREVIEW} ${PRINTER_DRIVERS}
=======
purge_packages "${VM_GUI}" cups zathura ${PDF_PREVIEW} ${PRINTER_DRIVERS}
>>>>>>> claude/gui-core-print
qvm-shutdown --quiet --wait --force "${VM_GUI}" 2>/dev/null

message "CLEANUP ${YELLOW}dom0"
rm -f ~/bin/lq-printers 2>/dev/null
[ ! -d ~/bin ] || rmdir ~/bin 2>/dev/null || true

if [ -d /tmp/liteqube-rollback.8 ] ; then
    message "ROLLBACK DIRECTORY FOUND, RESTORING STATE"
    qvm-shutdown --force --wait ${VM_GUI}
    sudo cp /tmp/liteqube-rollback.8/40-config-liteqube.policy /etc/qubes/policy.d/
    qvm-volume revert "${VM_GUI}:root" `cat /tmp/liteqube-rollback.8/snapshot-${VM_GUI}-root.id`
    qvm-volume revert "${VM_GUI}:private" `cat /tmp/liteqube-rollback.8/snapshot-${VM_GUI}-private.id`
else
    message "ROLLBACK DIRECTORY NOT FOUND"
fi
# Includes the liteqube.PrintFile rules of the qubes that print, whose target is core-print
remove_permissions_of "${VM_PRINT}"
# Older releases put an empty legacy policy file here
[ -s /etc/qubes-rpc/policy/liteqube.PrintFile ] || sudo rm -f /etc/qubes-rpc/policy/liteqube.PrintFile

message "DONE"
exit 0
