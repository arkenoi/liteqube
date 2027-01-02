#!/bin/sh

chmod +x ../.lib/lib.sh
. ../.lib/lib.sh
# The packages install.sh installs, as set there
PDF_PREVIEW="$(setting PDF_PREVIEW ./install.sh)"
PRINTER_DRIVERS="$(setting PRINTER_DRIVERS ./install.sh)"

message "DELETE ${YELLOW}${VM_PRINT}"
qvm-shutdown --quiet --wait --force "${VM_PRINT}" 2>/dev/null
vm_release_netvm "${VM_PRINT}"
qvm-remove --force "${VM_PRINT}"
if vm_exists "${VM_PRINT}" ; then
    message "ERROR: ${YELLOW}${VM_PRINT}${PREFIX} COULD NOT BE REMOVED. IT WAS SHUT DOWN AND QUBES USING IT AS NETVM NOW USE THE DEFAULT NETVM; ITS FILES, PACKAGES AND POLICY RULES ARE LEFT IN PLACE"
    exit 1
fi

message "CLEANUP ${YELLOW}${VM_GUI}"
push_command "${VM_GUI}" "rm -rf /etc/protect/template.${VM_PRINT} /lib/systemd/system/liteqube-print-monitor.service 2>/dev/null 1>&2"
# whiptail, qubes-usb-proxy and qubes-core-agent-networking stay: other qubes based on gui-core may use them
purge_packages "${VM_GUI}" cups zathura ${PDF_PREVIEW} ${PRINTER_DRIVERS}
qvm-shutdown --quiet --wait --force "${VM_GUI}" 2>/dev/null

message "CLEANUP ${YELLOW}dom0"
rm -f ~/bin/lq-printers 2>/dev/null
[ ! -d ~/bin ] || rmdir ~/bin 2>/dev/null || true

# Includes the liteqube.PrintFile rules of the qubes that print, whose target is core-print
remove_permissions_of "${VM_PRINT}"
# Older releases put an empty legacy policy file here
[ -s /etc/qubes-rpc/policy/liteqube.PrintFile ] || sudo rm -f /etc/qubes-rpc/policy/liteqube.PrintFile

message "DONE"
exit 0
