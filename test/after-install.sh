#!/bin/bash
# Looks at a Liteqube that was installed on a real computer. Run it in dom0 as your normal user, two minutes after a
# restart: test/after-install.sh
#
# It changes nothing, except that it starts the qubes that are down.

cd "$(dirname "$0")/.." || exit 1
. .lib/lib.sh

FAILED=0
# check WHAT COMMAND...: the command must succeed
check()
{
    WHAT="$1"
    shift
    if OUTPUT="$("$@" 2>&1 </dev/null)" ; then
        echo "ok      ${WHAT}"
    else
        echo "FAILED  ${WHAT}"
        echo "${OUTPUT}" | tail -n 5 | sed 's/^/        /'
        FAILED=1
    fi
}

# ---- what came up by itself --------------------------------------------------

for QUBE in $(qvm-ls --raw-data --fields NAME,AUTOSTART | sed -n 's/|True$//p') ; do
    check "${QUBE} came up with the computer" qvm-check --quiet --running "${QUBE}"
done

# ---- each of Liteqube's qubes ------------------------------------------------

for QUBE in ${VM_KEYS} ${VM_NET} ${VM_TOR} ${VM_UPDATE} ${VM_USB} ${VM_VPN} ${VM_ISCSI} ${VM_DECRYPT} ${VM_RDP} \
            ${VM_AUDIO} ${VM_PRINT} ${VM_GETMAIL} ${VM_SENDMAIL} ; do
    vm_exists "${QUBE}" || continue
    check "${QUBE} starts" qvm-start --quiet --skip-if-running "${QUBE}"
    check "${QUBE}: no service failed" \
        push_command "${QUBE}" 'LIST="$(systemctl --failed --no-legend --plain)" ; echo "${LIST}" ; [ -z "${LIST}" ]'
    # vm-boot-protect.sh moves files there that it does not expect
    check "${QUBE}: no file in quarantine" \
        push_command "${QUBE}" 'ls -A /rw/QUARANTINE 2>/dev/null ; [ -z "$(ls -A /rw/QUARANTINE 2>/dev/null)" ]'
done

# ---- firewalls and unikernels: they take no commands --------------------------

for QUBE in ${VM_FW_NET} ${VM_FW_TOR} core-tor-u core-vpn-u ; do
    vm_exists "${QUBE}" || continue
    check "${QUBE} starts" qvm-start --quiet --skip-if-running "${QUBE}"
    sleep 10
    check "${QUBE} is still running after 10 seconds" qvm-check --quiet --running "${QUBE}"
done

# ---- updates -----------------------------------------------------------------

check "${VM_CORE}: no package is broken" push_command "${VM_CORE}" "apt-get check"
check "${VM_CORE}: gets its lists of packages" push_command "${VM_CORE}" "apt-get -q update -o APT::Update::Error-Mode=any"
qvm-shutdown --quiet --wait "${VM_CORE}"

[ "${FAILED}" -ne 0 ] || echo "Everything is fine"
exit "${FAILED}"
