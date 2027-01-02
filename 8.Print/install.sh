#!/bin/bash


# Space-separated list of qubes having access to printing
QUBES_ALLOWED_TO_PRINT="personal work"

# PDF previewer package (and command)
PDF_PREVIEW="zathura-pdf-poppler"

# Space-separated list of printer drivers packages to install
PRINTER_DRIVERS=""


#########################################################################
#       Do not edit code below unless you know what you are doing       #
#########################################################################

chmod +x ../.lib/lib.sh
. ../.lib/lib.sh
set -e


vm_fail_if_missing "${VM_CORE}"
vm_fail_if_missing "${VM_GUI_DVM}"
vm_create "${VM_PRINT}" "gui-dispvm"
vm_configure "${VM_PRINT}" "pvh" 1024 'fw-net' 'dom0'

message "RECORDING SNAPSHOT FOR ${YELLOW}${VM_GUI}"
qvm-shutdown --force --wait ${VM_GUI}
mkdir -p /tmp/liteqube-rollback.8
qvm-volume info "${VM_GUI}:root" revisions|tail -1 >"/tmp/liteqube-rollback.8/snapshot-${VM_GUI}-root.id"
qvm-volume info "${VM_GUI}:private" revisions|tail -1 >"/tmp/liteqube-rollback.8/snapshot-${VM_GUI}-private.id"
message "MAKING ${YELLOW}dom0${PREFIX} CONFIG BACKUPS"
cp ${LQ_POLICYFILE} /tmp/liteqube-rollback.8/

message "CONFIGURING ${YELLOW}${VM_GUI}"
qvm-start --quiet --skip-if-running "${VM_GUI}"
push_command "${VM_GUI}" "mount / -o rw,remount"
push_command "${VM_GUI}" "apt-get -q update"
# 1.Base made gui-core before there was a network: it can lack the package that sets up the network card
install_packages "${VM_GUI}" qubes-core-agent-networking cups qubes-usb-proxy whiptail "${PDF_PREVIEW}" ${PRINTER_DRIVERS}
push_files "${VM_GUI}"
if vm_before_gui "${VM_PRINT}" ; then
    message "MOVING ${YELLOW}${VM_PRINT}${PREFIX} AND ITS PRINTERS FROM ${YELLOW}${VM_CORE}${PREFIX} TO ${YELLOW}${VM_GUI}"
    vm_shutdown "${VM_PRINT}"
    # without /etc/cups nothing arrives, and the installation stops here
    push_command "${VM_CORE}" "cd /etc/cups && tar c ppd \$(ls printers.conf 2>/dev/null)" | push_command "${VM_GUI}" "tar x -C /etc/cups"
    qvm-prefs --quiet --set "${VM_PRINT}" template "${VM_GUI_DVM}"
    push_command "${VM_CORE}" "rm -rf /etc/protect/template.${VM_PRINT} /lib/systemd/system/liteqube-print-monitor.service"
<<<<<<< HEAD
    purge_packages "${VM_CORE}" cups ${PDF_PREVIEW} ${PRINTER_DRIVERS}
=======
    purge_packages "${VM_CORE}" cups zathura ${PDF_PREVIEW} ${PRINTER_DRIVERS}
>>>>>>> claude/gui-core-print
    vm_shutdown "${VM_CORE}"
fi


message "CONFIGURING ${YELLOW}cups"
message "PLEASE PUT:"
message "  - ${YELLOW}printers.conf${PREFIX} into ${YELLOW}files${PREFIX} folder"
message "  - any ppd files into ${YELLOW}files/ppd${PREFIX} folder"
message "PRESS ENTER WHEN READY"
read INPUT
[ -f "./files/printers.conf" ] && file_to_vm "./files/printers.conf" "${VM_GUI}" "/etc/cups/printers.conf"
for PPD in ./files/ppd/* ; do
    [ -f "${PPD}" ] || continue
    NAME="$(basename "${PPD}")"
    file_to_vm "${PPD}" "${VM_GUI}" "/etc/cups/ppd/${NAME}"
done


message "CONFIGURING ${YELLOW}dom0"
push_files "dom0"
setup_permissions "${VM_PRINT}"
for VM in ${QUBES_ALLOWED_TO_PRINT} ; do
    if ! vm_exists "${VM}" ; then
        message "QUBE ${YELLOW}${VM}${PREFIX} NOT FOUND, SKIPPING PRINTER SETUP FOR IT"
        continue
    fi
    add_permission "PrintFile" "${VM}" "${VM_PRINT}" "ask default_target=${VM_PRINT}"
done
dom0_install_command lq-printers
#TODO: create script for easy usb device sharing
#dom0_install_command lq-usb


message "INSTALLING ${YELLOW}cups-pdf${PREFIX} TO TEMPLATES"
TEMPLATES_MODIFIED=""
for VM in ${QUBES_ALLOWED_TO_PRINT} ; do
    vm_exists "${VM}" || continue
    TEMPLATE="$(vm_find_template "${VM}")"
    if ! echo "${TEMPLATES_MODIFIED}" | grep -qxF "${TEMPLATE}" ; then
        TEMPLATE_TYPE="$(vm_type "${TEMPLATE}")"
        case "${TEMPLATE_TYPE}" in
            debian)
                push_command "${TEMPLATE}" "apt-get install printer-driver-cups-pdf"
                push_command "${TEMPLATE}" "lpadmin -p Qubes_Printer -v cups-pdf:/ -E -P /usr/share/ppd/cups-pdf/CUPS-PDF_opt.ppd"
                push_command "${TEMPLATE}" "lpoptions -p Qubes_Printer -o PostProcessing=/usr/bin/liteqube-print"
                push_command "${TEMPLATE}" "lpadmin -d Qubes_Printer"
                file_to_vm "./files/liteqube-print" "${TEMPLATE}" "/usr/bin/liteqube-print"
                ;;
            fedora)
                push_command "${TEMPLATE}" "dnf install cups-pdf"
                push_command "${TEMPLATE}" "lpadmin -p Qubes_Printer -v cups-pdf:/ -E -P /usr/share/ppd/cupsfilters/Generic-PDF_Printer-PDF.ppd"
                push_command "${TEMPLATE}" "lpoptions -p Qubes_Printer -o PostProcessing=/usr/bin/liteqube-print"
                push_command "${TEMPLATE}" "lpadmin -d Qubes_Printer"
                file_to_vm "./files/liteqube-print" "${TEMPLATE}" "/usr/bin/liteqube-print"
                ;;
            *)
                message "ERROR: DON'T KNOW HOW TO HANDLE ${YELLOW}${TEMPLATE_TYPE}"
                ;;
        esac
        qvm-shutdown --quiet --wait --force "${TEMPLATE}"
        TEMPLATES_MODIFIED="${TEMPLATES_MODIFIED}${ENTER}${TEMPLATE}"
    fi
done


message "CUSTOMISING INSTALLATION"
if [ -x ./custom/custom.sh ] ; then
    . ./custom/custom.sh
fi
message "DONE CUSTOMISING"


message "TERMINATING ${YELLOW}${VM_GUI}"
qvm-shutdown --quiet --wait --force "${VM_GUI}"


message "DONE!"
exit 0
