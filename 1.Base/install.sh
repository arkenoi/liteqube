#!/bin/sh


# Package to install in template vm for text editing (full vim pulls ~40Mb of runtime files)
DEFAULT_EDITOR_PKG="vim-tiny"

# Memory of the new qubes in MB
VM_CORE_MEMORY=1024
VM_DVM_MEMORY=512
VM_XORG_MEMORY=512
VM_KEYS_MEMORY=160


#########################################################################
#       Do not edit code below unless you know what you are doing       #
#########################################################################

# salt/ uses these two and the files packages-removed and rules as well
DOM0_PACKAGES="zenity parted gdisk e2fsprogs"
CORE_PACKAGES="socat stterm fonts-terminus-otb kmod localepurge parted qubes-vm-dependencies netcat-openbsd openssh-client ca-certificates x11-utils dbus-user-session qubes-core-agent-passwordless-root"

# dom0 changes:
# installs $VN_BASE template if missing
# creates $VM_CORE and VM_DVM templates
# creates $VM_XORG and VM_KEYS VMs
# creates the template $VM_GUI and its disposables (install-gui.sh)
# installs lq-xterm command to ~/bin
# installs parted, gdisk, e2fsprogs
# creates liteqube polocy file in /etc/qubes/policy.d/

chmod +x ../.lib/lib.sh
. ../.lib/lib.sh
set -e

if ! vm_exists "${VM_CORE}" ; then
    if ! vm_exists "${VM_BASE}" ; then
        message "INSTALLING ${YELLOW}${VM_BASE}"
        sudo qvm-template --enablerepo qubes-templates-itl-testing install ${VM_BASE}
    else
        message "VM ${YELLOW}${VM_BASE}${PREFIX} ALREADY INSTALLED"
    fi
    message "CREATING ${YELLOW}${VM_CORE}"
    qvm-clone --class TemplateVM "${VM_BASE}" "${VM_CORE}"
    VM_CORE_CREATED="true"
else
    message "VM ${YELLOW}${VM_CORE}${PREFIX} ALREADY EXISTS"
    VM_CORE_CREATED="false"
fi


vm_configure ${VM_CORE} 'pvh' ${VM_CORE_MEMORY} '' ''

message "CONFIGURING ${YELLOW}dom0"
push_files "dom0"
add_rules rules

for PACKAGE in ${DOM0_PACKAGES} ; do
    rpm --quiet -q "${PACKAGE}" || sudo qubes-dom0-update -y --console --show-output "${PACKAGE}"
done
dom0_command lq-xterm
dom0_command lq-addkey


message "STARTING ${YELLOW}${VM_CORE}"
qvm-start --quiet --skip-if-running "${VM_CORE}"


message "CONFIGURING ${YELLOW}${VM_CORE}${PREFIX} (2/2)"
push_command "${VM_CORE}" "mount / -o rw,remount"
push_command "${VM_CORE}" "sh -c \"rm -rf /root/*\""
#
# These to are needed to fix strange glitch of 4.3
push_command "${VM_CORE}" "apt update && apt -y upgrade"

install_from_dir "./default" "${VM_CORE}"
# Qubes' own list of its repositories stays, with those for testing switched on
push_command "${VM_CORE}" "sed -i '/https:.*testing main/s/^#deb /deb /' /etc/apt/sources.list.d/qubes-r4.list"
push_command "${VM_CORE}" "usermod -a -G qubes user"
push_command "${VM_CORE}" "rm -rf /home.orig"
push_command "${VM_CORE}" "rm -rf /usr/local.orig"
add_line "${VM_CORE}" "/etc/hosts" "127.0.1.1       ${VM_CORE}"
add_line "${VM_CORE}" "/etc/hosts" "127.0.1.1       ${VM_DVM}"
add_line "${VM_CORE}" "/etc/hosts" "127.0.1.1       ${VM_XORG}"
add_line "${VM_CORE}" "/etc/hosts" "127.0.1.1       ${VM_KEYS}"


message "RESTARTING ${YELLOW}${VM_CORE}"
qvm-shutdown --quiet --wait --force "${VM_CORE}"
qvm-start --quiet --skip-if-running "${VM_CORE}"
push_command "${VM_CORE}" "mount / -o rw,remount"

message "FILTERING PACKAGES INSTALLED IN ${YELLOW}${VM_CORE}"
install_packages ${VM_CORE} ${CORE_PACKAGES}

push_command "${VM_CORE}" "apt-get -q -y remove $(xargs < packages-removed)"

install_packages ${VM_CORE} ${DEFAULT_EDITOR_PKG}
push_command "${VM_CORE}" "/bin/sh -e" < no-cpp.sh
push_command "${VM_CORE}" "apt-get -q -y purge --autoremove dbus-x11"
push_command "${VM_CORE}" "apt-get -q -y dist-upgrade"
push_command "${VM_CORE}" "apt-get -q -y autoremove --purge"
# This directory was removed together with cron, but Qubes still bind-mounts it from /rw when a qube starts. The root
# is read-only, so the bind-dirs service cannot create it. It then stops, and no other bind-dir is mounted either, such
# as the WiFi connections of core-net.
push_command "${VM_CORE}" "mkdir -p /var/spool/cron/crontabs"

message "ENABLING TEMPLATING SERVICE IN ${YELLOW}${VM_CORE}"
push_command "${VM_CORE}" "systemctl enable liteqube-vm-template >/dev/null 2>&1" >/dev/null 2>&1


message "STOPPING ${YELLOW}${VM_CORE}"
qvm-shutdown --quiet --wait --force "${VM_CORE}"


if [ x"${VM_CORE_CREATED}" = x"true" ] ; then
    vm_resize_private ${VM_CORE} ${PRIVATE_DISK_MB}
    vm_resize_root ${VM_CORE} ${ROOT_DISK_MB}
fi


message "DELETING INSTALLATION FILES IN ${YELLOW}${VM_CORE}"
qvm-start --quiet --skip-if-running "${VM_CORE}"
sleep 3
push_command "${VM_CORE}" "mount / -o rw,remount"
push_command "${VM_CORE}" "rm -rf /lost+found"
push_command "${VM_CORE}" "rm -rf /rw/QUARANTINE"
qvm-shutdown --quiet --wait --force "${VM_CORE}"


if ! vm_exists "${VM_DVM}" ; then
    message "CREATING ${YELLOW}${VM_DVM}"
    qvm-create --class AppVM --template "${VM_CORE}" --label "${COLOR_WORKERS}" "${VM_DVM}"
    VM_DVM_CREATED="true"
else
    message "VM ${YELLOW}${VM_DVM}${PREFIX} ALREADY EXISTS"
    VM_DVM_CREATED="false"
fi

vm_configure ${VM_DVM} 'pvh' ${VM_DVM_MEMORY} '' ''
qvm-prefs --quiet "${VM_DVM}" template_for_dispvms True
qvm-start --quiet --skip-if-running "${VM_DVM}" || true


if [ x"${VM_DVM_CREATED}" = x"true" ] ; then

    vm_resize_private ${VM_DVM} ${PRIVATE_DISK_MB}
    qvm-start --quiet --skip-if-running "${VM_DVM}" || true

fi


if ! vm_exists "${VM_XORG}" ; then
    message "CREATING ${YELLOW}${VM_XORG}"
    qvm-create --class DispVM --template "${VM_DVM}" --label "${COLOR_WORKERS}" "${VM_XORG}"
else
    message "VM ${YELLOW}${VM_XORG}${PREFIX} ALREADY EXISTS"
fi

vm_configure ${VM_XORG} 'pvh' ${VM_XORG_MEMORY} '' ''

if ! vm_exists "${VM_KEYS}" ; then
    message "CREATING ${YELLOW}${VM_KEYS}"
    qvm-create --class AppVM --template "${VM_CORE}" --label "${COLOR_WORKERS}" "${VM_KEYS}"
    VM_KEYS_CREATED="true"
else
    message "VM ${YELLOW}${VM_KEYS}${PREFIX} ALREADY EXISTS"
    VM_KEYS_CREATED="false"
fi


vm_configure ${VM_KEYS} 'pvh' ${VM_KEYS_MEMORY} '' ''
qvm-start --quiet --skip-if-running "${VM_KEYS}"
sleep 3
push_command "${VM_KEYS}" "rm -rf /rw/QUARANTINE"
qvm-shutdown --quiet --wait --force "${VM_KEYS}"

if [ x"${VM_KEYS_CREATED}" = x"true" ] ; then

    vm_resize_private ${VM_KEYS} ${PRIVATE_DISK_MB}

fi

qvm-start --quiet --skip-if-running "${VM_KEYS}"
sleep 3
push_command "${VM_KEYS}" "rm -rf /rw/QUARANTINE"
qvm-shutdown --quiet --wait --force "${VM_KEYS}"



message "CUSTOMISING INSTALLATION"
if [ -x ./custom/custom.sh ] ; then
    . ./custom/custom.sh
fi
qvm-shutdown --quiet --wait --force "${VM_CORE}"
qvm-start --quiet --skip-if-running "${VM_CORE}"
sleep 3
push_command "${VM_CORE}" "rm -rf /rw/QUARANTINE"
qvm-shutdown --quiet --wait --force "${VM_CORE}"
message "DONE CUSTOMISING"


./install-gui.sh


message "DONE!"
exit 0
