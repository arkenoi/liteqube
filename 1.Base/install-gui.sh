#!/bin/sh

# The template for qubes with windows, and the disposables that show terminals (lq-xterm).
# install.sh runs this. On an existing installation, run it by hand after upgrade.sh: it brings gui-core up to date.

# Keep this many disposables started for the next terminals. With 1, a window opens almost at once, but
# 300 MB of memory are taken all the time. Change it later: qvm-features gui-dvm preload-dispvm-max 1
TERMINALS_READY="0"

# dom0 changes:
# creates the template $VM_GUI, a clone of $VM_CORE in which the GUI agent runs
# creates $VM_GUI_DVM, the template of its disposables
# removes $VM_XORG, which had the windows of terminals before
# removes the X server from $VM_CORE, now that $VM_GUI has it

. ../.lib/lib.sh
set -e

vm_fail_if_missing "${VM_CORE}"

GUI_EXISTED="False"
if ! vm_exists "${VM_GUI}" ; then
    message "CREATING ${YELLOW}${VM_GUI}"
    # debian-core has the rules of vm-boot-protect.sh for gui-core already (template.gui-core). Without
    # them the first start would put the clone's own files into quarantine.
    vm_shutdown "${VM_CORE}"
    qvm-clone --class TemplateVM "${VM_CORE}" "${VM_GUI}"
else
    message "VM ${YELLOW}${VM_GUI}${PREFIX} ALREADY EXISTS"
    GUI_EXISTED="True"
fi
vm_configure "${VM_GUI}" 'pvh' 1024 '' ''
setup_permissions "${VM_GUI}"

message "CONFIGURING ${YELLOW}${VM_GUI}"
qvm-start --quiet --skip-if-running "${VM_GUI}"
push_command "${VM_GUI}" "mount / -o rw,remount"
if [ x"${GUI_EXISTED}" = x"True" ] ; then
    # Liteqube's files that came with the clone may have changed since then: put the present ones there. Files that
    # you may have changed stay, and so do the folders of other qubes, which are removed below anyway.
    UPDATE="$(mktemp -d)"
    ln -s "${PWD}/default/debian-core" "${UPDATE}/${VM_GUI}"
    grep -v -e sources.list -e protect/settings -e "protect/[a-z]*\.core-" -e blacklist -e profile -e bashrc -e user-dirs \
        ./default/permissions | sed -n "s|\./debian-core/|./${VM_GUI}/|p" > "${UPDATE}/permissions"
    ( push_from_dir "${UPDATE}" "${VM_GUI}" )
    rm -r "${UPDATE}"
fi
# On an existing installation /etc/protect came with the files of the other qubes, WiFi passwords among
# them. They have no place in qubes with windows. A deleted file can still be read from the disk, so
# overwrite them first. core-control (the tray icons), core-rdp and core-print are based on gui-core.
push_command "${VM_GUI}" "/bin/sh -e" <<'EOF'
cd /etc/protect
for F in template.* checksum.* whitelist.* settings.* ; do
    case "${F#*.}" in
        ALL|debian-core*|gui-*|core-control|core-rdp|core-print|"*") ;;
        *) find "${F}" -type f -exec shred {} + ; rm -rf "${F}" ;;
    esac
done
EOF
push_from_dir "./default.gui" "${VM_GUI}"
push_command "${VM_GUI}" "apt-get -q update"
install_packages "${VM_GUI}" qubes-gui-agent x11-utils xterm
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

# Only on an installation from before gui-core
if vm_exists "${VM_XORG}" ; then
    message "REMOVING ${YELLOW}${VM_XORG}${PREFIX}, TERMINALS DO NOT NEED IT ANY MORE"
    vm_shutdown "${VM_XORG}"
    qvm-remove --force "${VM_XORG}"
    remove_permissions_of "${VM_XORG}"
    for VM in "${VM_CORE}" "${VM_GUI}" ; do
        qvm-start --quiet --skip-if-running "${VM}"
        push_command "${VM}" "mount / -o rw,remount"
        push_command "${VM}" "rm -rf /etc/protect/template.${VM_XORG} /etc/qubes-rpc/liteqube.Xterm /etc/qubes-rpc/liteqube.SplitXorg /lib/systemd/system/liteqube-split-xorg*"
        purge_packages "${VM}" stterm fonts-terminus-otb
        vm_shutdown "${VM}"
    done
fi

# On an older installation core-rdp and core-print still need debian-core's X server, until their install.sh has moved them
if vm_before_gui "${VM_RDP}" || vm_before_gui "${VM_PRINT}" ; then
    message "${YELLOW}${VM_CORE}${PREFIX} KEEPS ITS X SERVER FOR NOW. RUN ${YELLOW}install.sh${PREFIX} IN 6.RDP AND 8.Print IF YOU USE THEM, THEN THIS AGAIN"
else
    message "REMOVING THE X SERVER FROM ${YELLOW}${VM_CORE}"
    qvm-start --quiet --skip-if-running "${VM_CORE}"
    push_command "${VM_CORE}" "mount / -o rw,remount"
    # qubes-vm-dependencies only names packages that a qube should have, the GUI agent among them. Keep the others.
    # x11-common goes with the last library that needs it
    push_command "${VM_CORE}" "apt-mark manual qubes-core-agent systemd sudo >/dev/null ; apt-mark auto x11-common >/dev/null"
    purge_packages "${VM_CORE}" qubes-vm-dependencies qubes-gui-agent xserver-xorg-video-dummyqbs xserver-xorg-input-qubes \
        xserver-xorg-core xserver-common xcvt xinit xauth x11-utils x11-xserver-utils x11-xkb-utils liteqube-no-cpp
    vm_shutdown "${VM_CORE}"
fi

message "DONE!"
exit 0
