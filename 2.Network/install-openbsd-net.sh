#!/bin/bash
# EXPERIMENTAL: core-net-bsd, a network qube on OpenBSD beside the Linux core-net.
# Run in dom0 after 2.Network/install.sh. It changes nothing about core-net or the
# running network; `lq-openbsd-net try` then switches over, with a way back by itself.
# `./install-openbsd-net.sh remove` takes everything away again (not the template).

# The community template: https://github.com/Nio692001/qubes-bsd-guests (its own README
# calls it early testing). The package must have this sha256 and be signed by the key in
# files/openbsd, 68A2907FEDF3499F11AC01172B878FCC2AE93423 (also in the project's thread
# on forum.qubes-os.org). An openbsd-8 template that is there already is used as it is.
BSD_TEMPLATE="openbsd-8"
BSD_URL="https://github.com/Nio692001/qubes-bsd-guests/releases/download/openbsd-drop4/qubes-template-openbsd-8-8.0.4-1.noarch.rpm"
BSD_SHA256="13bb29c8a4a324048dcf14eed42d0693b50f0b86f6149293266184baca01e172"
BSD_KEY="./files/openbsd/RPM-GPG-KEY-qubes-bsd-guests"
BSD_FILE="./files/openbsd/qubes-template-openbsd-8-8.0.4-1.noarch.rpm"

# WiFi firmware to add to the template, which comes without the big Intel ones: OpenBSD's own
# packages. files/openbsd/SHA256.sig lists them, signed with OpenBSD's 8.0 firmware key; the
# template checks that signature before it installs them. "" for a card that needs none.
BSD_FIRMWARE="iwx-firmware-20251021p0.tgz iwm-firmware-20240410.tgz"
BSD_FIRMWARE_URL="http://firmware.openbsd.org/firmware/8.0"

# Memory of core-net-bsd in MB
BSD_MEM=384

VM_DVM_BSD="core-dvm-bsd"
VM_NET_BSD="core-net-bsd"


#########################################################################
#       Do not edit code below unless you know what you are doing       #
#########################################################################

cd "$(dirname "$(realpath "${0}")")" || exit 1
chmod +x ../.lib/lib.sh
. ../.lib/lib.sh

if [ x"${1}" = x"remove" ] ; then
    if vm_exists "${VM_NET_BSD}" && [ -n "$(qvm-ls --raw-data --fields NAME,NETVM | awk -F'|' -v n="${VM_NET_BSD}" '$2 == n')" ] ; then
        message "${YELLOW}${VM_NET_BSD}${PREFIX} IS IN USE. FIRST: ${YELLOW}lq-openbsd-net rollback"
        exit 1
    fi
    for VM in "${VM_NET_BSD}" "${VM_DVM_BSD}" ; do
        vm_exists "${VM}" || continue
        qvm-shutdown --quiet --wait --force "${VM}"
        qvm-remove --force "${VM}"
    done
    remove_permissions_of "${VM_NET_BSD}"
    push_command "${VM_KEYS}" "if [ -d /home/user/core-net-bsd ] ; then chattr -R -i /home/user/core-net-bsd ; rm -r /home/user/core-net-bsd ; fi"
    push_command "${VM_CORE}" "if [ -d /etc/protect/checksum.core-keys/home/user/core-net-bsd ] ; then rm -r /etc/protect/checksum.core-keys/home/user/core-net-bsd ; fi"
    qvm-shutdown --quiet --wait --force "${VM_KEYS}"
    qvm-shutdown --quiet --wait --force "${VM_CORE}"
    [ ! -e ~/bin/lq-openbsd-net ] || rm ~/bin/lq-openbsd-net
    sudo rm -rf /var/lib/qubes/lq-openbsd-net       # its notes, and the copy of itself for the way back
    message "DONE. THE TEMPLATE STAYS: ${YELLOW}qvm-template remove ${BSD_TEMPLATE}"
    exit 0
fi

set -e
vm_fail_if_missing "${VM_CORE}"
vm_fail_if_missing "${VM_KEYS}"
vm_fail_if_missing "${VM_NET}"
if vm_exists "${VM_NET_BSD}" && qvm-check --quiet --running "${VM_NET_BSD}" 2>/dev/null ; then
    message "${YELLOW}${VM_NET_BSD}${PREFIX} IS RUNNING. FIRST: ${YELLOW}lq-openbsd-net rollback"
    exit 1
fi


if ! vm_exists "${BSD_TEMPLATE}" ; then
    if ! echo "${BSD_SHA256}  ${BSD_FILE}" | sha256sum --check --status 2>/dev/null ; then
        message "DOWNLOADING ${YELLOW}${BSD_TEMPLATE}${PREFIX}, 650 MB"
        dom0_download "${BSD_URL}" "${BSD_FILE}.lq-tmp"
        if ! echo "${BSD_SHA256}  ${BSD_FILE}.lq-tmp" | sha256sum --check --status ; then
            message "ERROR: ${YELLOW}${BSD_URL}${PREFIX} COULD NOT BE DOWNLOADED OR IS NOT THE PINNED PACKAGE. PUT IT AT ${YELLOW}${BSD_FILE}${PREFIX} BY HAND, OR RETRY. EXITING"
            exit 1
        fi
        mv -f "${BSD_FILE}.lq-tmp" "${BSD_FILE}"
    fi
    message "INSTALLING ${YELLOW}${BSD_TEMPLATE}"
    # it checks the signature against this key only
    qvm-template --keyring "$(realpath "${BSD_KEY}")" install "$(realpath "${BSD_FILE}")"
    vm_fail_if_missing "${BSD_TEMPLATE}"
fi

# Before core-dvm-bsd exists, so that it starts with them
for FW in ${BSD_FIRMWARE} ; do
    push_command "${BSD_TEMPLATE}" "test -e /var/db/pkg/${FW%.tgz}" </dev/null && continue
    message "ADDING ${YELLOW}${FW%.tgz}${PREFIX} TO ${YELLOW}${BSD_TEMPLATE}"
    SUM="$(sed -n "s/^SHA256 (${FW}) = //p" ./files/openbsd/SHA256.sig | base64 -d | od -An -v -tx1 | tr -d ' \n')"
    if ! echo "${SUM}  ./files/openbsd/${FW}" | sha256sum --check --status 2>/dev/null ; then
        dom0_download "${BSD_FIRMWARE_URL}/${FW}" "./files/openbsd/${FW}"
        if ! echo "${SUM}  ./files/openbsd/${FW}" | sha256sum --check --status ; then
            rm -f "./files/openbsd/${FW}"
            message "ERROR: ${YELLOW}${BSD_FIRMWARE_URL}/${FW}${PREFIX} COULD NOT BE DOWNLOADED OR IS NOT THE LISTED FILE. EXITING"
            exit 1
        fi
    fi
    push_command "${BSD_TEMPLATE}" "rm -rf /root/liteqube-fw && mkdir -m 700 /root/liteqube-fw" </dev/null
    file_to_vm ./files/openbsd/SHA256.sig "${BSD_TEMPLATE}" /root/liteqube-fw/SHA256.sig
    file_to_vm "./files/openbsd/${FW}" "${BSD_TEMPLATE}" "/root/liteqube-fw/${FW}"
    push_command "${BSD_TEMPLATE}" "fw_update -p /root/liteqube-fw ${FW%%-*} ; rm -rf /root/liteqube-fw ; test -e /var/db/pkg/${FW%.tgz}" </dev/null
done
! qvm-check --quiet --running "${BSD_TEMPLATE}" 2>/dev/null || qvm-shutdown --quiet --wait --force "${BSD_TEMPLATE}"


message "CONFIGURING ${YELLOW}${VM_DVM_BSD}"
if ! vm_exists "${VM_DVM_BSD}" ; then
    qvm-create --class AppVM --template "${BSD_TEMPLATE}" --label "${COLOR_WORKERS}" "${VM_DVM_BSD}"
fi
vm_configure "${VM_DVM_BSD}" hvm "${BSD_MEM}" "" ""
qvm-prefs --quiet --set "${VM_DVM_BSD}" template_for_dispvms True
qvm-prefs --quiet --set "${VM_DVM_BSD}" qrexec_timeout 240
# no desktop: neither the qube nor its tray icons need one
qvm-features "${VM_DVM_BSD}" gui ''
# its first start formats the private disk
push_command "${VM_DVM_BSD}" "test -e /rw/.qubes-rw"
push_from_dir "./default.net-openbsd" "${VM_DVM_BSD}"


message "GIVING ${YELLOW}${VM_NET_BSD}${PREFIX} THE WIFI SETTINGS OF ${YELLOW}${VM_NET}"
# Those with a password are copied inside core-keys, and do not pass through dom0. Their
# checksums go the same way in debian-core, or core-keys would put the copies in quarantine.
push_command "${VM_KEYS}" "cd /home/user && mkdir -p -m 700 core-net-bsd && chattr -R -i core-net-bsd && if [ -d core-net ] ; then for F in core-net/* ; do [ ! -f \"\$F\" ] || [ \"\$F\" = core-net/secret_key ] || cat \"\$F\" > \"core-net-bsd/\${F#core-net/}\" ; done ; fi"
push_command "${VM_CORE}" "cd /etc/protect && mkdir -p -m 700 checksum.core-keys/home/user/core-net-bsd && cd checksum.core-keys/home/user && if [ -d core-net ] ; then for F in core-net/* ; do [ ! -f \"\$F\" ] || [ \"\$F\" = core-net/secret_key ] || cat \"\$F\" > \"core-net-bsd/\${F#core-net/}\" ; done ; fi"
# Those without one are in debian-core; ./files has them from the installation
for AP in ./files/AccessPoints/* ; do
    [ -f "${AP}" ] || continue
    grep -qE '^type=(wifi|802-11-wireless)' "${AP}" || continue
    NAME="$(basename "${AP}")"
    checksum_to_vm "${AP}" "${VM_KEYS}" "/home/user/${VM_NET_BSD}/${NAME//[^A-Za-z0-9_-]/_}"
done
push_command "${VM_CORE}" "chmod -R go-rwx /etc/protect/checksum.core-keys/home/user/core-net-bsd ; chown -R user:user /etc/protect/checksum.core-keys/home/user"
# the names only; they come from a qube, so nothing but plain file names is taken
NETWORKS="$(push_command "${VM_KEYS}" "ls -1 /home/user/core-net-bsd" </dev/null | tr -d '\r' | grep -xE '[A-Za-z0-9_][A-Za-z0-9_.-]{0,100}' || true)"
echo "${NETWORKS}" | push_command "${VM_DVM_BSD}" "cat > /rw/config/liteqube/networks"
message "$(echo "${NETWORKS}" | grep -c .) WIFI NETWORKS"
qvm-shutdown --quiet --wait --force "${VM_DVM_BSD}"
qvm-shutdown --quiet --wait --force "${VM_CORE}"
qvm-shutdown --quiet --wait --force "${VM_KEYS}"


if ! vm_exists "${VM_NET_BSD}" ; then
    message "CREATING ${YELLOW}${VM_NET_BSD}"
    qvm-create --class DispVM --template "${VM_DVM_BSD}" --label "${COLOR_WORKERS}" "${VM_NET_BSD}"
fi
vm_configure "${VM_NET_BSD}" hvm "${BSD_MEM}" "" ""
qvm-prefs --quiet --set "${VM_NET_BSD}" provides_network True
qvm-prefs --quiet --set "${VM_NET_BSD}" qrexec_timeout 240
qvm-prefs --quiet --set "${VM_NET_BSD}" autostart False
qvm-features "${VM_NET_BSD}" gui ''

message "CONFIGURING ${YELLOW}dom0"
remove_permissions_of "${VM_NET_BSD}"   # a second run would add them twice
setup_permissions "${VM_NET_BSD}" file
add_permission "SignalWifi" "${VM_NET_BSD}" "dom0" "allow"
# As core-net's rule has it: with the Tor unikernel that call must not start core-tor
TOR_ACTION="$(sudo awk -v net="${VM_NET}" '$1 == "liteqube.TorSetAP" && $3 == net { $1 = $2 = $3 = $4 = "" ; sub(/^ +/, "") ; print ; exit }' "${LQ_POLICYFILE}")"
add_permission "TorSetAP" "${VM_NET_BSD}" "${VM_TOR}" "${TOR_ACTION:-allow}"
dom0_command lq-openbsd-net

message "DONE. TO TRY IT FOR 15 MINUTES: ${YELLOW}lq-openbsd-net try"
