#!/bin/sh

chmod +x ../.lib/lib.sh
. ../.lib/lib.sh
SYS_USB="$(setting SYS_USB ./install.sh)"

qvm-shutdown --quiet --wait --force "${VM_USB}"
push_command "${VM_CORE}" "rm -rf /opt/liteqube/p11-kit-*"
qvm-shutdown --quiet --wait --force "${VM_CORE}"

qvm-start --quiet --skip-if-running "${SYS_USB}"
qvm-prefs --set "${SYS_USB}" autostart True
qvm-prefs --set "${SYS_USB}" autostart True

if [ -d /tmp/liteqube-rollback.3 ] ; then
    [ ! -e /tmp/liteqube-rollback.3/50-config-input.policy ] || sudo cp /tmp/liteqube-rollback.3/50-config-input.policy /etc/qubes/policy.d/
    [ ! -e /tmp/liteqube-rollback.3/50-config-u2f.policy ] || sudo cp /tmp/liteqube-rollback.3/50-config-u2f.policy /etc/qubes/policy.d/
    sudo cp /tmp/liteqube-rollback.3/40-config-liteqube.policy /etc/qubes/policy.d/
    qvm-volume revert "${VM_CORE}:root" `cat /tmp/liteqube-rollback.3/snapshot-${VM_CORE}-root.id`
    qvm-volume revert "${VM_CORE}:private" `cat /tmp/liteqube-rollback.3/snapshot-${VM_CORE}-private.id`
else
    message "ROLLBACK DIRECTORY NOT FOUND"
fi
# Includes the liteqube.pkcs11 rules of the smartcard clients, whose target is core-usb
remove_permissions_of "${VM_USB}"
# A smartcard qube of its own (VM_SC in lib.sh) is not removed here: only its liteqube.pkcs11 rules go
[ x"${VM_SC}" = x"${VM_USB}" ] || remove_permissions_of --service liteqube.pkcs11 "${VM_SC}"

for POLICY in /etc/qubes/policy.d/50-config-input.policy /etc/qubes/policy.d/50-config-u2f.policy ; do
    [ ! -e "${POLICY}" ] || sudo sed -i "s/${VM_USB}/${SYS_USB}/g" "${POLICY}"
done
qvm-remove --force "${VM_USB}"
