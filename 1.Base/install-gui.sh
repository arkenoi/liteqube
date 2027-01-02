#!/bin/sh

# The template for qubes with windows, and the disposables that show terminals (lq-xterm).
# install.sh runs this. On an existing installation, run it by hand after upgrade.sh.

# Keep this many disposables started for the next terminals. With 1, a window opens almost at once, but
# 300 MB of memory are taken all the time. Change it later: qvm-features gui-dvm preload-dispvm-max 1
TERMINALS_READY="0"

# Memory of the new qubes in MB
VM_GUI_MEMORY=1024
VM_GUI_DVM_MEMORY=300

# dom0 changes:
# creates the template $VM_GUI, a clone of $VM_CORE in which the GUI agent runs
# creates $VM_GUI_DVM, the template of its disposables

. ../.lib/lib.sh
set -e

vm_fail_if_missing "${VM_CORE}"

if ! vm_exists "${VM_GUI}" ; then
    message "CREATING ${YELLOW}${VM_GUI}"
    # debian-core has the rules of vm-boot-protect.sh for gui-core already (template.gui-core). Without
    # them the first start would put the clone's own files into quarantine.
    vm_shutdown "${VM_CORE}"
    qvm-clone --class TemplateVM "${VM_CORE}" "${VM_GUI}"
else
    message "VM ${YELLOW}${VM_GUI}${PREFIX} ALREADY EXISTS"
fi
vm_configure "${VM_GUI}" 'pvh' "${VM_GUI_MEMORY}" '' ''
add_rules rules

message "CONFIGURING ${YELLOW}${VM_GUI}"
qvm-start --quiet --skip-if-running "${VM_GUI}"
push_command "${VM_GUI}" "mount / -o rw,remount"
push_command "${VM_GUI}" "/bin/sh -e" < forget-qubes.sh
push_from_dir "./default.gui" "${VM_GUI}"
push_command "${VM_GUI}" "apt-get -q update"
install_packages "${VM_GUI}" $(packages_of default.gui)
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
vm_configure "${VM_GUI_DVM}" 'pvh' "${VM_GUI_DVM_MEMORY}" '' ''
qvm-prefs --quiet "${VM_GUI_DVM}" template_for_dispvms True

# Its disposables need a private disk with a file system. The first start makes it and puts
# rc.local there, the second one runs rc.local, which empties the disk and shuts the qube down.
# qvm-start may complain that the qube is gone before it could talk to it.
message "PREPARING THE DISK OF ${YELLOW}${VM_GUI_DVM}"
qvm-start --quiet --skip-if-running "${VM_GUI_DVM}" 2>/dev/null || true
vm_shutdown "${VM_GUI_DVM}" || true
qvm-start --quiet --skip-if-running "${VM_GUI_DVM}" 2>/dev/null || true
for TRY in $(seq 60) ; do
    qvm-check --quiet --running "${VM_GUI_DVM}" 2>/dev/null || break
    sleep 1
done
if qvm-check --quiet --running "${VM_GUI_DVM}" 2>/dev/null ; then
    message "ERROR: ${YELLOW}${VM_GUI_DVM}${PREFIX} DID NOT SHUT DOWN BY ITSELF, ITS DISPOSABLES WOULD NOT WORK"
    exit 1
fi
[ "${TERMINALS_READY}" = "0" ] || qvm-features "${VM_GUI_DVM}" preload-dispvm-max "${TERMINALS_READY}"

message "DONE!"
exit 0
