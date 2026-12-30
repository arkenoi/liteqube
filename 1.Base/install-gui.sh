#!/bin/sh

# The template for qubes with windows, and the disposables that show terminals (lq-xterm).
# install.sh runs this. On an existing installation, run it by hand after upgrade.sh.

# dom0 changes:
# creates the template $VM_GUI, a clone of $VM_CORE in which the GUI agent runs
# creates $VM_GUI_DVM, the template of its disposables

. ../.lib/lib.sh
set -e

vm_fail_if_missing "${VM_CORE}"

if ! vm_exists "${VM_GUI}" ; then
    message "CREATING ${YELLOW}${VM_GUI}"
    vm_shutdown "${VM_CORE}"
    qvm-clone --class TemplateVM "${VM_CORE}" "${VM_GUI}"
else
    message "VM ${YELLOW}${VM_GUI}${PREFIX} ALREADY EXISTS"
fi
vm_configure "${VM_GUI}" 'pvh' 1024 '' ''
setup_permissions "${VM_GUI}"

message "CONFIGURING ${YELLOW}${VM_GUI}"
qvm-start --quiet --skip-if-running "${VM_GUI}"
push_command "${VM_GUI}" "mount / -o rw,remount"
push_from_dir "./default.gui" "${VM_GUI}"
add_line "${VM_GUI}" "/etc/hosts" "127.0.1.1       ${VM_GUI}"
add_line "${VM_GUI}" "/etc/hosts" "127.0.1.1       ${VM_GUI_DVM}"
# In debian-core the GUI agent is off. This script, which runs after each update, keeps it on here.
push_command "${VM_GUI}" "/root/post-install.sh"
push_command "${VM_GUI}" "rm -rf /rw/QUARANTINE"
vm_shutdown "${VM_GUI}"

if ! vm_exists "${VM_GUI_DVM}" ; then
    message "CREATING ${YELLOW}${VM_GUI_DVM}"
    qvm-create --class AppVM --template "${VM_GUI}" --label "${COLOR_WORKERS}" "${VM_GUI_DVM}"
else
    message "VM ${YELLOW}${VM_GUI_DVM}${PREFIX} ALREADY EXISTS"
fi
vm_configure "${VM_GUI_DVM}" 'pvh' 300 '' ''
qvm-prefs --quiet "${VM_GUI_DVM}" template_for_dispvms True
# Its only start: it empties its private storage and shuts down, as core-dvm does
qvm-start --quiet --skip-if-running "${VM_GUI_DVM}" || true

message "DONE!"
exit 0
