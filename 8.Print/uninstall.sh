#!/bin/sh

chmod +x ../.lib/lib.sh
. ../.lib/lib.sh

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

qvm-shutdown --quiet --wait --force "${VM_PRINT}"
qvm-remove --force "${VM_PRINT}"
