#!/bin/bash


# Space-separated remote connection apps to install. Currently TightVNC and xfreerdp3 are supported
REMOTE_APPS="freerdp3-x11 xtightvncviewer"


#########################################################################
#       Do not edit code below unless you know what you are doing       #
#########################################################################


chmod +x ../.lib/lib.sh
. ../.lib/lib.sh
set -e

vm_fail_if_missing "${VM_CORE}"
vm_fail_if_missing "${VM_GUI_DVM}"
vm_fail_if_missing "${VM_KEYS}"

if ! vm_exists "${VM_FW_NET}" ; then
    message "ERROR: ${YELLOW}${VM_FW_NET}${PREFIX} NOT FOUND, PLEASE RUN NETWORK INSTALL"
    exit 1
fi

message "RECORDING SNAPSHOT FOR ${YELLOW}${VM_GUI}"
qvm-shutdown --force --wait ${VM_GUI}
mkdir -p /tmp/liteqube-rollback.6
qvm-volume info "${VM_GUI}:root" revisions|tail -1 >"/tmp/liteqube-rollback.6/snapshot-${VM_GUI}-root.id"
qvm-volume info "${VM_GUI}:private" revisions|tail -1 >"/tmp/liteqube-rollback.6/snapshot-${VM_GUI}-private.id"
message "MAKING ${YELLOW}dom0${PREFIX} CONFIG BACKUPS"
cp ${LQ_POLICYFILE} /tmp/liteqube-rollback.6/

if vm_before_gui "${VM_RDP}" ; then
    message "MOVING ${YELLOW}${VM_RDP}${PREFIX} FROM ${YELLOW}${VM_CORE}${PREFIX} TO ${YELLOW}${VM_GUI}"
    vm_shutdown "${VM_RDP}"
    qvm-prefs --quiet --set "${VM_RDP}" template "${VM_GUI_DVM}"
    push_command "${VM_CORE}" "rm -rf /etc/protect/template.${VM_RDP} /etc/qubes-rpc/liteqube.RDP"
    purge_packages "${VM_CORE}" ${REMOTE_APPS} pipewire-qubes
    vm_shutdown "${VM_CORE}"
fi
vm_create "${VM_RDP}" "gui-dispvm"
vm_configure "${VM_RDP}" "pvh" "384" "${VM_FW_NET}"
qvm-prefs --quiet --set "${VM_RDP}" provides_network True

message "CONFIGURING ${YELLOW}${VM_GUI}"
qvm-start --quiet --skip-if-running "${VM_GUI}"
push_command "${VM_GUI}" "mount / -o rw,remount"
add_line "${VM_GUI}" "/etc/hosts" "127.0.1.1       ${VM_RDP}"
push_files "${VM_GUI}"
push_command "${VM_GUI}" "apt-get -q update"
# 1.Base made gui-core before there was a network: it can lack the package that sets up the network card
# the RDP client plays through pipewire-pulse; pipewire-qubes forwards the sound to core-sound (audiovm)
install_packages "${VM_GUI}" qubes-core-agent-networking ${REMOTE_APPS} pipewire pipewire-pulse wireplumber pipewire-qubes

message "CONFIGURING ${YELLOW}dom0"
setup_permissions "${VM_RDP}" password ssh serverkey

dom0_command lq-remote


message "CUSTOMISING INSTALLATION"
if [ -x ./custom/custom.sh ] ; then
    . ./custom/custom.sh
fi
message "DONE CUSTOMISING"


message "TERMINATING ${YELLOW}${VM_GUI}"
qvm-shutdown --quiet --wait --force "${VM_GUI}"


message "DONE!"
exit 0
