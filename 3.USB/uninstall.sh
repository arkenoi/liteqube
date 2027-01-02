#!/bin/sh

chmod +x ../.lib/lib.sh
. ../.lib/lib.sh
SYS_USB="$(setting SYS_USB ./install.sh)"

qvm-shutdown --quiet --wait --force "${VM_USB}"
message "CLEANUP ${YELLOW}${VM_CORE}"
push_command "${VM_CORE}" "rm -rf /opt/liteqube/p11-kit-* /etc/protect/template.${VM_USB}"
push_command "${VM_CORE}" "rm -rf /etc/qubes-rpc/liteqube.pkcs11 /lib/systemd/system/pcscd.service.d"
# 5.Storage uses these too
vm_exists "${VM_DECRYPT}" || vm_exists "${VM_ISCSI}" ||
    push_command "${VM_CORE}" "rm -f /etc/qubes-rpc/liteqube.StorageConfig /etc/udev/rules.d/99-liteqube-amount.rules /lib/systemd/system/liteqube-amount@.service"
# The other packages of 3.USB stay: other qubes based on debian-core may use them
purge_packages "${VM_CORE}" usbguard pcscd opensc-pkcs11 opensc gnutls-bin
qvm-shutdown --quiet --wait --force "${VM_CORE}"

qvm-start --quiet --skip-if-running "${SYS_USB}"
qvm-prefs --set "${SYS_USB}" autostart True
qvm-prefs --set "${SYS_USB}" autostart True

if [ -d /tmp/liteqube-rollback.3 ] ; then
    [ ! -e /tmp/liteqube-rollback.3/50-config-input.policy ] || sudo cp /tmp/liteqube-rollback.3/50-config-input.policy /etc/qubes/policy.d/
    [ ! -e /tmp/liteqube-rollback.3/50-config-u2f.policy ] || sudo cp /tmp/liteqube-rollback.3/50-config-u2f.policy /etc/qubes/policy.d/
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
