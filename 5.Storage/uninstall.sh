#!/bin/sh

chmod +x ../.lib/lib.sh
. ../.lib/lib.sh

qvm-shutdown --quiet --wait --force "${VM_ISCSI}" 2>/dev/null
qvm-shutdown --quiet --wait --force "${VM_DECRYPT}" 2>/dev/null

qvm-remove --force "${VM_ISCSI}" 2>/dev/null
qvm-remove --force "${VM_DECRYPT}" 2>/dev/null

message "CLEANUP ${YELLOW}${VM_CORE}"
push_command "${VM_CORE}" "rm -rf /etc/protect/template.${VM_DECRYPT} /etc/protect/template.${VM_ISCSI} /lib/systemd/system/liteqube-at-shutdown.service"
# 3.USB installed these, and left them here for the storage qubes if it was uninstalled first
vm_exists "${VM_USB}" ||
    push_command "${VM_CORE}" "rm -f /etc/qubes-rpc/liteqube.StorageConfig /etc/udev/rules.d/99-liteqube-amount.rules /lib/systemd/system/liteqube-amount@.service"
# lvm2, cryptsetup-bin and ethtool stay: other qubes based on debian-core may use them
purge_packages "${VM_CORE}" open-iscsi
# A copy of files/open-iscsi
push_command "${VM_CORE}" "rm -rf /etc/iscsi"
qvm-shutdown --quiet --wait --force "${VM_CORE}" 2>/dev/null

message "CLEANUP ${YELLOW}dom0"
rm -f ~/bin/lq-storage 2>/dev/null
[ ! -d ~/bin ] || rmdir ~/bin 2>/dev/null || true

remove_permissions_of "${VM_DECRYPT}" "${VM_ISCSI}"
message "ISCSI SETTINGS, IF YOU HAD ANY, STAY IN ${YELLOW}${VM_KEYS}${PREFIX}, IN /home/user/${VM_ISCSI}. THEY MAY CONTAIN A PASSWORD"
