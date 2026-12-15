#!/bin/sh

chmod +x ../.lib/lib.sh
. ../.lib/lib.sh
# The remote desktop apps install.sh installs, as set there
REMOTE_APPS="$(sed -n 's/^REMOTE_APPS="\(.*\)"$/\1/p' ./install.sh | head -n 1)"

message "DELETE ${YELLOW}${VM_RDP}"
qvm-shutdown --quiet --wait --force "${VM_RDP}" 2>/dev/null
# it provides network: qubes using it get the default netvm back
vm_release_netvm "${VM_RDP}"
qvm-remove --force "${VM_RDP}"
if vm_exists "${VM_RDP}" ; then
    message "ERROR: ${YELLOW}${VM_RDP}${PREFIX} COULD NOT BE REMOVED. IT WAS SHUT DOWN AND QUBES USING IT AS NETVM NOW USE THE DEFAULT NETVM; ITS FILES, PACKAGES AND POLICY RULES ARE LEFT IN PLACE"
    exit 1
fi

message "CLEANUP ${YELLOW}${VM_CORE}"
push_command "${VM_CORE}" "rm -rf /etc/protect/template.${VM_RDP} /etc/qubes-rpc/liteqube.RDP 2>/dev/null 1>&2"
if vm_exists "${VM_AUDIO}" ; then
    message "${VM_AUDIO} STILL USES PIPEWIRE, KEEPING ITS PACKAGES AND liteqube-pipewire.service"
    purge_packages "${VM_CORE}" ${REMOTE_APPS} pipewire-qubes
else
    push_command "${VM_CORE}" "rm -f /lib/systemd/system/liteqube-pipewire.service 2>/dev/null 1>&2"
    purge_packages "${VM_CORE}" ${REMOTE_APPS} pipewire pipewire-pulse wireplumber pipewire-qubes
fi
qvm-shutdown --quiet --wait --force "${VM_CORE}" 2>/dev/null

message "CLEANUP ${YELLOW}dom0"
rm -f ~/bin/lq-remote 2>/dev/null
[ ! -d ~/bin ] || rmdir ~/bin 2>/dev/null || true

if [ -d /tmp/liteqube-rollback.6 ] ; then
    message "ROLLBACK DIRECTORY FOUND, RESTORING STATE"
    qvm-shutdown --force --wait ${VM_CORE}
    sudo cp /tmp/liteqube-rollback.6/40-config-liteqube.policy /etc/qubes/policy.d/
    qvm-volume revert "${VM_CORE}:root" `cat /tmp/liteqube-rollback.6/snapshot-${VM_CORE}-root.id`
    qvm-volume revert "${VM_CORE}:private" `cat /tmp/liteqube-rollback.6/snapshot-${VM_CORE}-private.id`
else
    message "ROLLBACK DIRECTORY NOT FOUND"
fi
remove_permissions_of "${VM_RDP}"

message "DONE"
exit 0
