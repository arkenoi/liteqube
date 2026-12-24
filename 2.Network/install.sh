#!/bin/bash

# Support wireless
NETVM_WIFI="True"

# Set to "True" to use mirage-firewall for firewall vms
USE_MIRAGE="True"
MIRAGE_RELEASE="v0.9.5"
MIRAGE_SHA256="2bfb49696e59a8ffbb660399e52bd82ffadbd02437d282eb8daab568b3261999"  # of MIRAGE_RELEASE's qubes-firewall.xen, from qubes-firewall-release.sha256 at that tag; change both together
MIRAGE_URL="https://github.com/mirage/qubes-mirage-firewall/releases/download/"
MIRAGE_MEM=64

# Set to "True" to also create fw-tor, a firewall between the Tor qube and the qubes behind it. Off by default:
# torified qubes attach to the Tor qube directly (netvm core-tor, or core-tor-u with USE_MIRAGE_TOR) and each one
# gets circuits of its own. Qubes behind fw-tor reach the Tor qube with fw-tor's address, so they share circuits
# (per destination port: two of them opening port 443 within 10 minutes can share an exit, which can link them).
# In exchange fw-tor applies their qvm-firewall rules and shields them from a compromised Tor qube. See "Torified
# qubes" in README.md. An fw-tor from an earlier install is kept, with the qubes behind it.
USE_FW_TOR="False"

# EXPERIMENTAL: set to "True" to make the qubes-mirage-tor unikernel (VM_TOR_U)
# the Tor qube of torified qubes, core-update and fw-tor instead of the Debian
# core-tor. core-tor is still created (clockvm, Whonix workstations, Tor Browser
# control port, obfs4 bridges). The image has never booted on Xen.
USE_MIRAGE_TOR="False"
# The image: your own at MIRAGE_TOR_IMAGE when it is there, else qubes-tor.xen
# of the qubes-mirage-tor release MIRAGE_TOR_RELEASE, kept in
# files/qubes-tor-<release>.xen (downloaded unless it is there already; without
# network, put it there by hand). Either way it is installed only if its sha256
# is MIRAGE_TOR_SHA256 (the release notes give it); upgrade.sh checks a new
# image against it too. For a build of your own, put it at MIRAGE_TOR_IMAGE and
# set MIRAGE_TOR_SHA256 to its sha256.
MIRAGE_TOR_URL="https://github.com/arkenoi/qubes-mirage-tor/releases/download"
MIRAGE_TOR_RELEASE="v0.2.0"
MIRAGE_TOR_IMAGE="./files/qubes-tor.xen"
MIRAGE_TOR_SHA256="f76c36516aea00773c4790f98bd10e18e837352f28ef8b6b0966d923b5fdbe1c"
MIRAGE_TOR_MEM=96
VM_TOR_U="core-tor-u"

# Set to "True" to use DispVM for NetVm
NETVM_DISPOSABLE="True"

# Space-separated list of package names [with network cards firmware] to install
FIRMWARE_PACKAGES="firmware-iwlwifi"

# Net vm memory in Mb. Default works fine for intel drivers but you may need to allocate
# more memory if net qube crashes or hangs on start.
# To my exeperience, even if you see plenty of available memory inside the Qube, anything below 384Mb
# may give you random glitches on RPC calls.
#
TOR_VM_MEMORY="256"
NET_VM_MEMORY="384"
FW_VM_MEMORY="184"

# Set to "True" to not require PCI device reset
NET_NO_STRICT_RESET="True"

# Set to "True" if you need to run network diagnostics
#NET_DEBUG="True"

# sys-net and sys-firewall vm names
SYS_NET="sys-net"
SYS_FIREWALL="sys-firewall"
SYS_WHONIX="sys-whonix"

# core-tor always serves Whonix-Workstation's per-application SOCKS ports (Whonix's stream isolation settings, at the
# workstation's hardcoded gateway address). Set to "True" to also run onion-grater in core-tor, the filtered Tor
# control port that the workstation's sdwdate needs to set the clock, and to switch Whonix workstations from
# sys-whonix to core-tor. They must use core-tor directly: behind fw-tor they reach fw-tor instead. Uninstalling
# switches them back.
WHONIX_WORKSTATIONS="True"
# onion-grater 14.5-1 and Whonix's default onion-grater profile from anon-gw-anonymizer-config 22.1-1, pinned by
# commit; sha256 sums are checked in dom0. Fields: URL, sha256, path in debian-core, mode.
ONION_GRATER_FILES="
https://raw.githubusercontent.com/Whonix/onion-grater/347c8f0af8c7481c0ef534007ad7fddfabdb4491/usr/lib/onion-grater a7c2a2270e6e565cef15844f99a6c2796109a678e428f23a3d2cebde5e58e749 /usr/lib/onion-grater 0755
https://raw.githubusercontent.com/Whonix/onion-grater/347c8f0af8c7481c0ef534007ad7fddfabdb4491/usr/lib/systemd/system/onion-grater.service cedbf9a5446bab69b4b8989cee719b2ac6d68af5ac7a4e53a11f5bb2a6d29781 /lib/systemd/system/onion-grater.service 0644
https://raw.githubusercontent.com/Whonix/anon-gw-anonymizer-config/d498a4a660762a75280c07517a6fec2bdc10dc35/etc/onion-grater-merger.d/30_whonix-default.yml 5dce67bedf366df247b1c4831e6871d9ec824f7f1d209c550b3688405e8f76b7 /etc/onion-grater.d/30_whonix-default.yml 0644
"


#########################################################################
#       Do not edit code below unless you know what you are doing       #
#########################################################################

# TODO: all firewall VMs are alike, make a function to create them

chmod +x ../.lib/lib.sh
. ../.lib/lib.sh

# fw-tor with USE_FW_TOR, or when an earlier install left one: it is kept for the qubes behind it
if [ x"${USE_FW_TOR}" = x"True" ] || vm_exists "${VM_FW_TOR}" ; then
    WITH_FW_TOR="True"
else
    WITH_FW_TOR="False"
fi
set -e

vm_fail_if_missing "${VM_CORE}"
vm_fail_if_missing "${VM_DVM}"
vm_fail_if_missing "${VM_XORG}"
vm_fail_if_missing "${VM_KEYS}"

# The Tor unikernel's image, in MIRAGE_TOR_FILE: present, ELF and Solo5 (the
# same check as upgrade.sh and lq-mirage-tor.sh), and the build
# MIRAGE_TOR_SHA256 names
check_mirage_tor_image()
{
    MIRAGE_TOR_FILE="${MIRAGE_TOR_IMAGE}"
    # An image of your own at MIRAGE_TOR_IMAGE is used as it is (it must pass
    # the checks below). Otherwise the pinned release's: from files/ when an
    # earlier run kept it there under its release's name, else downloaded
    # through core-update (as mirage-firewall is). It is moved into place only
    # with the pinned sha256, so nothing half-downloaded is ever used.
    if ! [ -e "${MIRAGE_TOR_IMAGE}" ] && [ -n "${MIRAGE_TOR_SHA256}" ] ; then
        MIRAGE_TOR_FILE="./files/qubes-tor-${MIRAGE_TOR_RELEASE}.xen"
        if ! echo "${MIRAGE_TOR_SHA256}  ${MIRAGE_TOR_FILE}" | sha256sum --check --status 2>/dev/null ; then
            _MT_URL="${MIRAGE_TOR_URL%/}/${MIRAGE_TOR_RELEASE}/qubes-tor.xen"
            message "DOWNLOADING THE TOR UNIKERNEL ${YELLOW}${MIRAGE_TOR_RELEASE}"
            rm -f "${MIRAGE_TOR_FILE}.lq-tmp"
            dom0_download "${_MT_URL}" "${MIRAGE_TOR_FILE}.lq-tmp" || true
            if ! echo "${MIRAGE_TOR_SHA256}  ${MIRAGE_TOR_FILE}.lq-tmp" | sha256sum --check --status 2>/dev/null ; then
                rm -f "${MIRAGE_TOR_FILE}.lq-tmp"
                message "ERROR: ${YELLOW}${_MT_URL}${PREFIX} COULD NOT BE DOWNLOADED OR IS NOT THE BUILD MIRAGE_TOR_SHA256 NAMES. PUT IT AT ${YELLOW}${MIRAGE_TOR_FILE}${PREFIX} BY HAND, OR RETRY. EXITING"
                exit 1
            fi
            mv -f "${MIRAGE_TOR_FILE}.lq-tmp" "${MIRAGE_TOR_FILE}"
        fi
    fi
    if ! [ -s "${MIRAGE_TOR_FILE}" ] ; then
        message "USE_MIRAGE_TOR IS SET BUT ${YELLOW}${MIRAGE_TOR_FILE}${PREFIX} IS MISSING, EXITING"
        exit 1
    fi
    if [ "$(head -c 4 "${MIRAGE_TOR_FILE}" | od -An -tx1 | tr -d ' \n')" != "7f454c46" ] || \
       ! grep -q -a Solo5 "${MIRAGE_TOR_FILE}" ; then
        message "${YELLOW}${MIRAGE_TOR_FILE}${PREFIX} IS NOT A SOLO5/XEN UNIKERNEL, EXITING"
        exit 1
    fi
    if [ -z "${MIRAGE_TOR_SHA256}" ] ; then
        message "SET ${YELLOW}MIRAGE_TOR_SHA256${PREFIX} TO THE SHA256 OF ${YELLOW}${MIRAGE_TOR_FILE}${PREFIX}, EXITING"
        exit 1
    fi
    _MT_GOT="$(sha256sum < "${MIRAGE_TOR_FILE}" | cut -d' ' -f1)"
    if [ "${_MT_GOT}" != "$(printf '%s' "${MIRAGE_TOR_SHA256}" | tr 'A-F' 'a-f')" ] ; then
        message "${YELLOW}${MIRAGE_TOR_FILE}${PREFIX} HAS SHA256 ${_MT_GOT}, NOT MIRAGE_TOR_SHA256, EXITING"
        exit 1
    fi
}

# checked before anything is changed
if [ x"${USE_MIRAGE_TOR}" = x"True" ] ; then
    check_mirage_tor_image
fi

mkdir -p /tmp/liteqube-rollback.2
qvm-shutdown --force --wait "${VM_CORE}"
qvm-volume config "${VM_CORE}:root" revisions_to_keep 10
qvm-volume config "${VM_CORE}:private" revisions_to_keep 10
message "RECORDING SNAPSHOT FOR ${YELLOW}${VM_CORE}"
qvm-volume info "${VM_CORE}:root" revisions|tail -1 >"/tmp/liteqube-rollback.2/snapshot-${VM_CORE}-root.id"
qvm-volume info "${VM_CORE}:private" revisions|tail -1 >"/tmp/liteqube-rollback.2/snapshot-${VM_CORE}-private.id"
message "MAKING ${YELLOW}dom0 ${PREFIX}CONFIG BACKUPS"
qubes-prefs --quiet --get updatevm >/tmp/liteqube-rollback.2/updatevm
cp ${LQ_POLICYFILE} /tmp/liteqube-rollback.2/
[ ! -e /etc/qubes/policy.d/50-config-updates.policy ] || cp /etc/qubes/policy.d/50-config-updates.policy /tmp/liteqube-rollback.2/
cp /etc/yum.repos.d/qubes-dom0.repo /tmp/liteqube-rollback.2
cp /etc/dnf/dnf.conf /tmp/liteqube-rollback.2

message "CONFIGURING ${YELLOW}dom0"
push_from_dir "./default.first" "dom0"


message "CONFIGURING ${YELLOW}${VM_CORE}"
qvm-start --quiet --skip-if-running "${VM_CORE}"
sleep 3
push_from_dir "./default.first" "${VM_CORE}"


if [ x"${USE_MIRAGE}" = x"True" ] ; then  # Mirage firewall

    if [[ -e /var/lib/qubes/vm-kernels/mirage-firewall/vmlinuz ]] ; then
        message "MIRAGE-FIREWALL ALREADY INSTALLED IN dom0"
    else
        message "DOWNLOADING MIRAGE-FIREWALL"
        MIRAGE_FILE="./default.fw-mirage/dom0/var/lib/qubes/vm-kernels/mirage-firewall/vmlinuz"
        rm -f "${MIRAGE_FILE}"
        dom0_download "${MIRAGE_URL%/}/${MIRAGE_RELEASE}/qubes-firewall.xen" "${MIRAGE_FILE}" || true
        # It comes through a qube: only the build named above may become the firewall's kernel
        if ! echo "${MIRAGE_SHA256}  ${MIRAGE_FILE}" | sha256sum --check --status 2>/dev/null ; then
            rm -f "${MIRAGE_FILE}"
            message "ERROR: ${YELLOW}${MIRAGE_URL%/}/${MIRAGE_RELEASE}/qubes-firewall.xen${PREFIX} COULD NOT BE DOWNLOADED OR IS NOT THE BUILD MIRAGE_SHA256 NAMES, NOT INSTALLING IT. EXITING"
            exit 1
        fi
        message "INSTALLING MIRAGE-FIREWALL TO ${YELLOW}dom0"
        push_from_dir "./default.fw-mirage" "dom0"
    fi
    if vm_exists "${VM_FW_BASE}" ; then
        message "${YELLOW}${VM_FW_BASE}${PREFIX} ALREADY EXISTS"
    else
        message "CREATING ${YELLOW}${VM_FW_BASE}"
        qvm-create --quiet --class TemplateVM --label "${COLOR_TEMPLATE}" "${VM_FW_BASE}"
    fi
    vm_configure ${VM_FW_BASE} pvh ${MIRAGE_MEM} "" ""
    qvm-prefs --quiet --set "${VM_FW_BASE}" label "${COLOR_TEMPLATE}"
    qvm-prefs --quiet --set "${VM_FW_BASE}" kernel mirage-firewall
    qvm-prefs --quiet --set "${VM_FW_BASE}" kernelopts ""
    qvm-features "${VM_FW_BASE}" no-default-kernelopts 1
    qvm-features "${VM_FW_BASE}" qubes-firewall 1
    qvm-features "${VM_FW_BASE}" skip-update 1
    VM_LVM="${VM_FW_BASE//-/--}"
    sudo lvresize -fn "/dev/mapper/qubes_dom0-vm--${VM_LVM}--root" -L 4M || true
    sudo lvresize -fn "/dev/mapper/qubes_dom0-vm--${VM_LVM}--private" -L 4M || true


    if ! vm_exists "${VM_FW_DVM}" ; then
        message "CREATING ${YELLOW}${VM_FW_DVM}"
        qvm-create --class AppVM --template "${VM_FW_BASE}" --label "${COLOR_WORKERS}" "${VM_FW_DVM}"
    else
        message "VM ${YELLOW}${VM_FW_DVM}${PREFIX} ALREADY EXISTS"
    fi


    vm_configure ${VM_FW_DVM} pvh ${MIRAGE_MEM} "" ""
    qvm-prefs --quiet --set "${VM_FW_DVM}" label "${COLOR_WORKERS}"
    qvm-prefs --quiet --set "${VM_FW_DVM}" template_for_dispvms True
    VM_LVM="${VM_FW_DVM//-/--}"
    sudo lvresize -f "/dev/mapper/qubes_dom0-vm--${VM_LVM}--private" -L 4M || true


    if ! vm_exists "${VM_FW_NET}" ; then
        message "CREATING ${YELLOW}${VM_FW_NET}"
        qvm-create --class DispVM --template "${VM_FW_DVM}" --label "${COLOR_WORKERS}" "${VM_FW_NET}"
    else
        message "VM ${YELLOW}${VM_FW_NET}${PREFIX} ALREADY EXISTS"
    fi

    vm_configure ${VM_FW_NET} pvh ${MIRAGE_MEM} "" ""
    qvm-prefs --quiet --set "${VM_FW_NET}" label "${COLOR_WORKERS}"
    qvm-prefs --quiet --set "${VM_FW_NET}" provides_network True
    if cat /var/lib/qubes/vm-kernels/mirage-firewall/vmlinuz | grep Solo5 >/dev/null 2>&1 ; then
        qvm-prefs --quiet --set "${VM_FW_NET}" virt_mode pvh
    else
        qvm-prefs --quiet --set "${VM_FW_NET}" virt_mode pv
    fi

    if [ x"${WITH_FW_TOR}" = x"True" ] ; then
        if ! vm_exists "${VM_FW_TOR}" ; then
            message "CREATING ${YELLOW}${VM_FW_TOR}"
            qvm-create --class DispVM --template "${VM_FW_DVM}" --label "${COLOR_WORKERS}" "${VM_FW_TOR}"
        else
            message "VM ${YELLOW}${VM_FW_TOR}${PREFIX} ALREADY EXISTS"
        fi


        vm_configure ${VM_FW_TOR} pvh ${MIRAGE_MEM} "" ""
        qvm-prefs --quiet --set "${VM_FW_TOR}" label "${COLOR_WORKERS}"
        qvm-prefs --quiet --set "${VM_FW_TOR}" provides_network True
        if cat /var/lib/qubes/vm-kernels/mirage-firewall/vmlinuz | grep Solo5 >/dev/null 2>&1 ; then
            qvm-prefs --quiet --set "${VM_FW_TOR}" virt_mode pvh
        else
            qvm-prefs --quiet --set "${VM_FW_TOR}" virt_mode pv
        fi
    fi

else  # Plain linux firewall

    vm_create "${VM_FW_NET}" "dispvm"
    vm_configure ${VM_FW_NET} pvh 384 "" ""
    qvm-prefs --quiet --set "${VM_FW_NET}" provides_network True

    if [ x"${WITH_FW_TOR}" = x"True" ] ; then
        vm_create "${VM_FW_TOR}" "dispvm"
        vm_configure ${VM_FW_TOR} pvh 384 "" ""
        qvm-prefs --quiet --set "${VM_FW_TOR}" provides_network True
    fi

    message "CONFIGURING ${YELLOW}dom0"
    setup_permissions "${VM_FW_NET}" xorg
    [ x"${WITH_FW_TOR}" != x"True" ] || setup_permissions "${VM_FW_TOR}" xorg

    message "CONFIGURING ${YELLOW}${VM_CORE}"
    push_from_dir "./default.fw-linux" "${VM_CORE}"

fi


if ! vm_exists "${VM_NET}" ; then
    message "CREATING ${YELLOW}${VM_NET}"
    if [ x"${NETVM_DISPOSABLE}" = x"True" ] ; then
        vm_create "${VM_NET}" "dispvm"
    else
        vm_create "${VM_NET}" "appvm"
    fi
    VM_NET_CREATED="true"
else
    message "VM ${YELLOW}${VM_NET}${PREFIX} ALREADY EXISTS"
    VM_NET_CREATED="false"
fi


vm_configure ${VM_NET} hvm ${NET_VM_MEMORY} "" ""
qvm-prefs --quiet --set "${VM_NET}" provides_network True
# need to set this early, otherwise xen virtual bridge interfaces won't properly propagate
#
qvm-prefs --quiet --set "${VM_FW_NET}" netvm "${VM_NET}"


  
if [ x"${NETVM_WIFI}" = x"True" ] ; then

    message "READING ACCESSPOINTS FROM ${YELLOW}${SYS_NET}"
    OLD_IFS="${IFS}"
    IFS="
    "
    for FILE in $(push_command "${SYS_NET}" "ls -1 /etc/NetworkManager/system-connections/") ; do
     if [ -e "./files/AccessPoints/${FILE}" ] || [ -e "./files/AccessPoints-secure/${FILE}" ] ; then
            echo "Skipping "${FILE}""
         else
            echo "Fetching "${FILE}""
            push_command "${SYS_NET}" "cat '/etc/NetworkManager/system-connections/${FILE}'" |grep -v "^interface-name=" > "./files/AccessPoints/${FILE}"
            if grep "psk=" < "./files/AccessPoints/${FILE}" >/dev/null 2>&1 ; then
                 if ! [ -e "./files/AccessPoints-secure/${FILE}" ] ; then
                    echo "Safeguarding ${FILE}"
                    mv "./files/AccessPoints/${FILE}" "./files/AccessPoints-secure/"
                 fi
            fi
         fi
    done
    IFS="${OLD_IFS}"

    message "CONFIGURING ${YELLOW}${VM_CORE}"
    message "PLEASE PUT:"
    message "    ANY ADDITIONAL NETWORKMANAGER ACCESSPOINT FILES INTO ${YELLOW}files/AccessPoints${PREFIX} FOLDER"
    if [ x"${NETVM_DISPOSABLE}" = x"True" ] ; then
        message "    PUT NETWORKMANAGER ACCESSPOINT FILES CONTAINING PASSWORDS INTO ${YELLOW}files/AccessPoints-secure${PREFIX} FOLDER"
    fi
    message "    NETWORKMANAGER RANDOM SEED (512 BYTES) IN ${YELLOW}files/RandomSeed${PREFIX} FILE, SKIP FOR AUTO-GENERATION"
    message "    FIRMWARE IN ${YELLOW}files/Firmware${PREFIX} FOLDER IF NEEDED"
    message "PRESS ENTER WHEN READY"
    read INPUT
    qvm-start --quiet --skip-if-running "${VM_KEYS}"
    push_command "${VM_CORE}" "apt update && apt -y upgrade"
    install_packages ${VM_CORE} python3-gi python3-dbus network-manager wpasupplicant qubes-core-agent-dom0-updates tor apt-transport-tor htpdate tinyproxy qubes-core-agent-networking ${FIRMWARE_PACKAGES}
    for FW in ./files/Firmware/* ; do
        if [ -e "${FW}" ] ; then
            NAME="$(basename "${FW}")"
            push_command "${VM_CORE}" "mkdir /lib/firmware >/dev/null 2>&1 || true"
            file_to_vm "${FW}" "${VM_CORE}" "/lib/firmware/${NAME}"
        fi
    done
    if ! [ x"$(du -b ./files/RandomSeed | cut -f1)" = x"512" ] ; then
        dd if=/dev/urandom of=./files/RandomSeed bs=512 count=1
    fi
    if [ x"${NETVM_DISPOSABLE}" = x"True" ] ; then
        checksum_to_vm "./files/RandomSeed" "${VM_KEYS}" "/home/user/${VM_NET}/secret_key"
        push_from_dir "./default.net-dispvm" "${VM_CORE}"
        push_from_dir "./default.net-dispvm" "dom0"
        push_command "${VM_CORE}" "/usr/lib/qubes/qubes-fix-nm-conf.sh"
        for AP in ./files/AccessPoints/* ; do
            if [ -e "${AP}" ] ; then
                NAME="$(basename "${AP}")"
                file_to_vm "${AP}" "${VM_CORE}" "/etc/protect/template.${VM_NET}/bind-dirs/etc/NetworkManager/system-connections/${NAME}"
            fi
        done
        for AP in ./files/AccessPoints-secure/* ; do
            if [ -e "${AP}" ] ; then
                 NAME="$(basename "${AP}")"
                 checksum_to_vm "${AP}" "${VM_KEYS}" "/home/user/${VM_NET}/${NAME//[. ]/_}"
                 push_command "${VM_CORE}" "rm -f \"/etc/protect/template.${VM_NET}/bind-dirs/etc/NetworkManager/system-connections/${NAME}\" ; ln -s \"/run/liteqube/${NAME}\" \"/etc/protect/template.${VM_NET}/bind-dirs/etc/NetworkManager/system-connections/${NAME}\""
            fi
        done
        push_command "${VM_CORE}" "chmod 0600 /etc/NetworkManager/system-connections/* || true"
        push_command "${VM_CORE}" "chown -R user:user /etc/protect/checksum.${VM_KEYS}/home/user || true"
    else
        qvm-start --quiet --skip-if-running "${VM_NET}"
        sleep 3
        qvm-shutdown --quiet --wait --force "${VM_NET}"
        mkdir -p "default.net-appvm/core-net/rw/bind-dirs/var/lib/NetworkManager" \
                 "default.net-appvm/debian-core/etc/protect/checksum.core-net/bind-dirs/var/lib/NetworkManager"
        cat ./files/RandomSeed > "default.net-appvm/core-net/rw/bind-dirs/var/lib/NetworkManager/secret_key"
        sha256sum -b ./files/RandomSeed | cut -d' ' -f1 > "default.net-appvm/debian-core/etc/protect/checksum.core-net/bind-dirs/var/lib/NetworkManager/secret_key"
        sha512sum -b ./files/RandomSeed | cut -d' ' -f1 >> "default.net-appvm/debian-core/etc/protect/checksum.core-net/bind-dirs/var/lib/NetworkManager/secret_key"
        push_from_dir "./default.net-appvm" "${VM_CORE}"
        push_command "${VM_CORE}" "/usr/lib/qubes/qubes-fix-nm-conf.sh"
        qvm-start --quiet --skip-if-running "${VM_NET}"
        push_from_dir "./default.net-appvm" "${VM_NET}"
        push_command "${VM_NET}" "rm -rf /rw/QUARANTINE"
        push_command "${VM_NET}" "mkdir -p /rw/bind-dirs//etc/NetworkManager/system-connections || true"
        for AP in ./files/AccessPoints/* ; do
            if [ -e "${AP}" ] ; then
                NAME="$(basename "${AP}")"
                file_to_vm "${AP}" "${VM_NET}" "/rw/bind-dirs/etc/NetworkManager/system-connections/${NAME}"
            fi
        done
        for AP in ./files/AccessPoints-secure/* ; do
           if [ -e "${AP}" ] ; then
                NAME="$(basename "${AP}")"
                file_to_vm "${AP}" "${VM_NET}" "/rw/bind-dirs/etc/NetworkManager/system-connections/${NAME}"
           fi
        done
        push_command "${VM_NET}" "chmod 0600 /rw/bind-dirs/etc/NetworkManager/system-connections/* >/dev/null 2>&1"
        sleep 50
    fi
    push_command "${VM_CORE}" "systemctl enable NetworkManager-dispatcher" >/dev/null 2>&1 || true
else
    if [ x"${NETVM_DISPOSABLE}" = x"True" ] ; then
        push_from_dir "./default.wired-dispvm" "${VM_CORE}"
    else
        push_from_dir "./default.wired-appvm" "${VM_CORE}"
        qvm-start --quiet --skip-if-running "${VM_NET}"
        push_command "${VM_NET}" "rm -rf /rw/QUARANTINE"
    fi
    message "CONFIGURING ${YELLOW}${VM_CORE} for wired network"
    push_command "${VM_CORE}" "apt update && apt -y upgrade"
    install_packages ${VM_CORE} iproute2 libcap2-bin ifupdown2 isc-dhcp-client qubes-core-agent-networking python3-gi python3-dbus tinyproxy apt-transport-tor  qubes-core-agent-dom0-updates tor htpdate
fi

if [ x"${NET_DEBUG}" = x"True" ] ; then
    install_packages ${VM_CORE} tcpdump bind9-dnsutils iputils-ping traceroute ethtool
fi

add_line "${VM_CORE}" "/etc/hosts" "127.0.1.1       ${VM_NET}"
add_line "${VM_CORE}" "/etc/hosts" "127.0.1.1       ${VM_TOR}"
add_line "${VM_CORE}" "/etc/hosts" "127.0.1.1       ${VM_UPDATE}"

qvm-shutdown --quiet --wait --force "${VM_CORE}"
qvm-shutdown --quiet --wait --force "${VM_NET}"

if [ x"${VM_NET_CREATED}" = x"true" ]  && [ x"${NETVM_DISPOSABLE}" != x"True" ] ; then

    vm_resize_private ${VM_NET} ${PRIVATE_DISK_MB}
    qvm-start --quiet --skip-if-running "${VM_NET}"
    push_command "${VM_NET}" "rm -rf /rw/QUARANTINE"
    sleep 3
    qvm-shutdown --quiet --wait --force "${VM_NET}"
fi

qvm-shutdown --quiet --wait --force "${VM_KEYS}"

push_command "${VM_CORE}" "rm -rf /etc/network/interfaces.d ; ln -sf /run/interfaces.d /etc/network/interfaces.d"

message "DISABLING SERVICES IN ${YELLOW}${VM_CORE}"
for SERVICE in qubes-network-uplink qubes-network systemd-resolved qubes-updates-proxy tinyproxy wpa_supplicant tor htpdate ; do
    push_command "${VM_CORE}" "systemctl stop ${SERVICE} >/dev/null 2>&1" >/dev/null 2>&1 || true
    push_command "${VM_CORE}" "systemctl disable ${SERVICE} >/dev/null 2>&1" >/dev/null 2>&1 || true
done
push_command "${VM_CORE}" "systemctl enable qubes-firewall"
qvm-shutdown --quiet --wait --force "${VM_CORE}"


message "CONFIGURING ${YELLOW}dom0"
setup_permissions "${VM_NET}" xorg file
add_permission "SignalWifi" "${VM_NET}" "dom0" "allow"
setup_permissions "${VM_TOR}" xorg
add_permission "SignalTor" "${VM_TOR}" "dom0" "allow"
add_permission "TorSetAP" "${VM_NET}" "${VM_TOR}" "allow"
add_permission "WifiRequestAP" "${VM_TOR}" "${VM_NET}" "allow"
setup_permissions "${VM_UPDATE}" xorg
dom0_command lq-connect


if vm_exists "${SYS_NET}" ; then
    message "ATTACHING ${YELLOW}${SYS_NET}${PREFIX} DEVICES TO ${YELLOW}${VM_NET}"
    qvm-shutdown --quiet --wait --force "${SYS_WHONIX}" 2>/dev/null || true
    qvm-shutdown --quiet --wait --force "${SYS_FIREWALL}" 2>/dev/null || true
    qvm-shutdown --quiet --wait --force "${SYS_NET}" 2>/dev/null || true
    if [ x"${NET_NO_STRICT_RESET}" = x"True" ] ; then
        OPTIONS="--option no-strict-reset=true"
    fi
    qvm-pci list --assignments | grep "${SYS_NET}" | cut -f 1 -d " " | uniq| while read DEVICE ; do
        message "ATTACHING ${DEVICE}"
        qvm-pci attach "${VM_NET}" "${DEVICE}" --persistent ${OPTIONS} || true
    done
    message "CONFIGURING ${YELLOW}${VM_NET}"
    qvm-prefs --set "${VM_NET}" autostart True
    qvm-prefs --default "${SYS_NET}" autostart
    qvm-prefs --default "${SYS_FIREWALL}" autostart
else
    if qvm-pci list --assignments| grep "${VM_NET}" >/dev/null 2>&1 ; then
        message "STARTING ${YELLOW}${VM_NET}"
        qvm-prefs --set "${VM_NET}" autostart True
        qvm-start --quiet --skip-if-running "${VM_NET}"
        push_command "${VM_NET}" "rm -rf /rw/QUARANTINE"
    else
        message "NO DEVICES ATTACHED TO ${YELLOW}${VM_NET}${PREFIX}, PLEASE ATTACH AND START ${YELLOW}${VM_NET} MANUALY"
    fi
fi


if ! vm_exists "${VM_TOR}" ; then
    message "CREATING ${YELLOW}${VM_TOR}"
    qvm-create --class AppVM --template "${VM_CORE}" --label "${COLOR_WORKERS}" "${VM_TOR}"
    VM_TOR_CREATED="true"
else
    message "VM ${YELLOW}${VM_TOR}${PREFIX} ALREADY EXISTS"
    VM_TOR_CREATED="false"
fi


vm_configure ${VM_TOR} pvh 512 ${VM_FW_NET} ""
qvm-prefs --quiet --set "${VM_TOR}" provides_network True
# A running qube cannot be put on a halted netvm (qubesd refuses), so fw-tor goes down first
if [ x"${WITH_FW_TOR}" = x"True" ] ; then
    qvm-shutdown --quiet --wait --force "${VM_FW_TOR}" 2>/dev/null || true
    qvm-prefs --quiet --set "${VM_FW_TOR}" netvm "${VM_TOR}"
fi
qvm-shutdown --quiet --wait --force "${VM_TOR}"
qvm-start --quiet --skip-if-running "${VM_TOR}"
qvm-shutdown --quiet --wait --force "${VM_TOR}"

if [ x"${VM_TOR_CREATED}" = x"true" ] ; then

    vm_resize_private ${VM_TOR} ${PRIVATE_DISK_MB}

fi

qvm-start --quiet --skip-if-running "${VM_TOR}"
sleep 10 
push_command "${VM_TOR}" "rm -rf /rw/QUARANTINE"
qvm-shutdown --quiet --wait --force "${VM_TOR}"


if [ x"${USE_MIRAGE_TOR}" = x"True" ] ; then  # Tor unikernel instead of core-tor for torified qubes

    check_mirage_tor_image
    message "INSTALLING MIRAGE-TOR TO ${YELLOW}dom0"
    cp "${MIRAGE_TOR_FILE}" "./default.tor-mirage/dom0/var/lib/qubes/vm-kernels/mirage-tor/vmlinuz"
    push_from_dir "./default.tor-mirage" "dom0"

    if ! vm_exists "${VM_TOR_U}" ; then
        message "CREATING ${YELLOW}${VM_TOR_U}"
        qvm-create --quiet --class StandaloneVM --label "${COLOR_WORKERS}" "${VM_TOR_U}"
        # Only for a new qube: on an existing one, kernelopts may hold the
        # guard that lq-mirage-tor.sh pin-guard stored there.
        qvm-prefs --quiet --set "${VM_TOR_U}" kernelopts ""
        VM_LVM="${VM_TOR_U//-/--}"
        sudo lvresize -fn "/dev/mapper/qubes_dom0-vm--${VM_LVM}--root" -L 4M || true
        sudo lvresize -fn "/dev/mapper/qubes_dom0-vm--${VM_LVM}--private" -L 4M || true
    else
        message "VM ${YELLOW}${VM_TOR_U}${PREFIX} ALREADY EXISTS, ITS KERNELOPTS (PINNED GUARD) ARE KEPT"
    fi
    vm_configure ${VM_TOR_U} pvh ${MIRAGE_TOR_MEM} ${VM_FW_NET} ""
    qvm-prefs --quiet --set "${VM_TOR_U}" kernel mirage-tor
    qvm-prefs --quiet --set "${VM_TOR_U}" provides_network True
    qvm-features "${VM_TOR_U}" no-default-kernelopts 1
    qvm-features "${VM_TOR_U}" skip-update 1
    if [ x"${WITH_FW_TOR}" = x"True" ] ; then
        qvm-shutdown --quiet --wait --force "${VM_FW_TOR}" 2>/dev/null || true
        qvm-prefs --quiet --set "${VM_FW_TOR}" netvm "${VM_TOR_U}"
    fi
    # The unikernel sends dom0 the Tor status notices core-tor sends, and what it has to say itself
    # (memory, a key it cannot use) through Message and Error, as every other qube of Liteqube
    setup_permissions "${VM_TOR_U}"
    add_permission "SignalTor" "${VM_TOR_U}" "dom0" "allow"
    # The unikernel serves SOCKS5 on its own IP:9050, so point the SOCKS users there
    VM_TOR_SOCKS="${VM_TOR_U}"
    # The Tor qube that torified qubes attach to, and the other one
    VM_TORIFY="${VM_TOR_U}"
    VM_TOR_OTHER="${VM_TOR}"
else
    VM_TOR_SOCKS="${VM_TOR}"
    VM_TORIFY="${VM_TOR}"
    VM_TOR_OTHER="${VM_TOR_U}"
fi


message "CONFIGURING ${YELLOW}dom0"
if vm_exists "${SYS_WHONIX}" ; then
    qvm-shutdown --quiet --wait --force "${SYS_WHONIX}"
    qvm-prefs --default "${SYS_WHONIX}" autostart
fi

vm_create ${VM_UPDATE} dispvm
# down first: it may be running (an update, or a download of this run), and a running qube cannot be put on a
# halted netvm
qvm-shutdown --quiet --wait --force "${VM_UPDATE}" 2>/dev/null || true
# on the Tor qube directly: circuits of its own, not shared with qubes behind fw-tor
vm_configure ${VM_UPDATE} pvh 4096 ${VM_TORIFY} ""
qvm-prefs --quiet --set "${VM_UPDATE}" vcpus 2
# Stupid but this is to keep qubes-global-config happy
qvm-prefs --quiet --set "${VM_UPDATE}" provides_network True

message "CONFIGURING ${YELLOW}dom0"
sudo truncate -s 0 "/etc/qubes/policy.d/50-config-updates.policy"
add_line dom0 "/etc/qubes/policy.d/50-config-updates.policy" "qubes.UpdatesProxy	*	@tag:whonix-updatevm	@default	allow target=${VM_UPDATE}"
add_line dom0 "/etc/qubes/policy.d/50-config-updates.policy" "qubes.UpdatesProxy	*	@type:TemplateVM	@default	allow target=${VM_UPDATE}"


message "SHUTTING DOWN NETWORK QUBES"
qvm-shutdown --quiet --wait --force "${SYS_FIREWALL}"
qvm-shutdown --quiet --wait --force "${SYS_NET}"
[ x"${WITH_FW_TOR}" != x"True" ] || qvm-shutdown --quiet --wait --force "${VM_FW_TOR}"
qvm-shutdown --quiet --wait --force "${VM_TOR}"
qvm-shutdown --quiet --wait --force "${VM_FW_NET}"
qvm-shutdown --quiet --wait --force "${VM_NET}"
sleep 3


message "SETTING DEFAULT NETVM, CLOCKVM AND UPDATEVM"
qvm-prefs --quiet --set "${VM_FW_NET}" netvm "${VM_NET}"
qvm-start --quiet --skip-if-running "${VM_FW_NET}"
qubes-prefs --quiet --set default_netvm "${VM_FW_NET}"
qubes-prefs --quiet --set updatevm "${VM_UPDATE}"
qubes-prefs --quiet --set clockvm "${VM_TOR}"
dom0_command lq-update


message "TORIFYING ${YELLOW}dom0${PREFIX} UPDATES"
push_from_dir "./default.torify" "dom0"


message "TORIFYING ${YELLOW}${VM_CORE}${PREFIX} UPDATES"
qvm-start --quiet --skip-if-running "${VM_CORE}"
sleep 3
push_command "${VM_CORE}" "rm /etc/apt/sources.list.d/qubes-r4.list"
push_from_dir "./default.torify" "${VM_CORE}"
IP="$(qvm-prefs ${VM_TOR} | grep '^ip ' | cut -c26-)"
#add_line ${VM_CORE} "/etc/tinyproxy/tinyproxy-updates.conf" "Upstream socks5 ${IP}:9050"
# one Tor proxy line, for the qube that serves SOCKS now (a re-run may switch between core-tor and core-tor-u)
sudo sed -i -E '/^proxy=socks5h:\/\/[0-9.]+:9050$/d' /etc/dnf/dnf.conf
add_line dom0 "/etc/dnf/dnf.conf" "proxy=socks5h://$(qvm-prefs ${VM_TOR_SOCKS} | grep '^ip ' | cut -c26-):9050"
qvm-shutdown --quiet --wait --force --timeout 60 "${VM_CORE}"
qvm-shutdown --quiet --wait --force --timeout 60 "${VM_UPDATE}"
[ x"${WITH_FW_TOR}" != x"True" ] || qvm-shutdown --quiet --wait --force --timeout 60 "${VM_FW_TOR}"
qvm-shutdown --quiet --wait --force --timeout 60 "${VM_TOR}"
qvm-shutdown --quiet --wait --force --timeout 60 "${VM_FW_NET}"
qvm-shutdown --quiet --wait --force --timeout 60 "${VM_NET}"
qvm-start --quiet --skip-if-running "${VM_NET}"
sleep 60
qvm-start --quiet --skip-if-running "${VM_CORE}"
sleep 3
push_command "${VM_CORE}" "apt-get -q update" || true
push_command "${VM_CORE}" "apt-get -q update" || true
push_command "${VM_TOR}" "rm -rf /rw/QUARANTINE"

qvm-service --enable whonix-workstation-18 skip-torified-updates-proxy-check
qvm-service --enable whonix-gateway-18 skip-torified-updates-proxy-check

# Here the network is up and debian-core's apt goes through Tor
if [ x"${WHONIX_WORKSTATIONS}" = x"True" ] ; then
    message "INSTALLING ${YELLOW}onion-grater${PREFIX} IN ${YELLOW}${VM_CORE}"
    install_packages "${VM_CORE}" python3-stem python3-psutil python3-yaml
    # As in Whonix: a system user that may read Tor's control cookie through group debian-tor
    push_command "${VM_CORE}" "getent passwd onion-grater >/dev/null || useradd --system --user-group --home-dir /run/onion-grater --no-create-home --shell /usr/sbin/nologin onion-grater ; usermod -a -G debian-tor onion-grater ; mkdir -p /etc/onion-grater.d"
    mkdir -p ./files/onion-grater
    echo "${ONION_GRATER_FILES}" | while read -r OG_URL OG_SHA256 OG_TARGET OG_MODE ; do
        [ -n "${OG_URL}" ] || continue
        OG_FILE="./files/onion-grater/$(basename "${OG_URL}")"
        if ! echo "${OG_SHA256}  ${OG_FILE}" | sha256sum --check --status 2>/dev/null ; then
            message "DOWNLOADING ${YELLOW}$(basename "${OG_URL}")"
            dom0_download "${OG_URL}" "${OG_FILE}"
            if ! echo "${OG_SHA256}  ${OG_FILE}" | sha256sum --check --status ; then
                rm -f "${OG_FILE}"
                message "ERROR: CHECKSUM MISMATCH FOR ${YELLOW}${OG_URL}${PREFIX}, NOT INSTALLING IT"
                exit 1
            fi
        fi
        file_to_vm "${OG_FILE}" "${VM_CORE}" "${OG_TARGET}"
        push_command "${VM_CORE}" "chown root:root ${OG_TARGET} ; chmod ${OG_MODE} ${OG_TARGET}"
    done
    # Only now, with onion-grater in place, move the workstations; without it their clock would not sync
    qvm-ls --raw-data --tags anon-vm --fields NAME,NETVM 2>/dev/null | while IFS='|' read -r WS_VM WS_NETVM ; do
        [ x"${WS_NETVM}" = x"${SYS_WHONIX}" ] || continue
        message "SWITCHING ${YELLOW}${WS_VM}${PREFIX} FROM ${YELLOW}${SYS_WHONIX}${PREFIX} TO ${YELLOW}${VM_TOR}"
        qvm-prefs --quiet --set "${WS_VM}" netvm "${VM_TOR}" || message "COULD NOT SWITCH ${YELLOW}${WS_VM}${PREFIX}, SET ITS NETVM TO ${YELLOW}${VM_TOR}${PREFIX} LATER"
    done
fi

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


message "ADJUSTING MEMORY REQUIREMENTS"
qvm-shutdown --quiet --wait --force --timeout 60 "${VM_UPDATE}"
[ x"${WITH_FW_TOR}" != x"True" ] || qvm-shutdown --quiet --wait --force --timeout 60 "${VM_FW_TOR}"
qvm-shutdown --quiet --wait --force --timeout 60 "${VM_TOR}"
qvm-shutdown --quiet --wait --force --timeout 60 "${VM_FW_NET}"
qvm-shutdown --quiet --wait --force --timeout 60 "${VM_NET}"
if [ x"${USE_MIRAGE}" != x"True" ] ; then  
    qvm-prefs --quiet --set "${VM_FW_NET}" memory "${FW_VM_MEMORY}"
    [ x"${WITH_FW_TOR}" != x"True" ] || qvm-prefs --quiet --set "${VM_FW_TOR}" memory "${FW_VM_MEMORY}"
fi
qvm-prefs --quiet --set "${VM_NET}" memory "${NET_VM_MEMORY}"
qvm-prefs --quiet --set "${VM_TOR}" memory "${TOR_VM_MEMORY}"
qvm-start --quiet --skip-if-running "${VM_NET}"
sleep 2
qvm-start --quiet --skip-if-running "${VM_FW_NET}"


# Torified qubes are yours to attach: say where, and what is left elsewhere
message "TO TORIFY A QUBE, SET ITS NETVM TO ${YELLOW}${VM_TORIFY}${PREFIX}: IT GETS CIRCUITS OF ITS OWN"
if [ x"${WITH_FW_TOR}" = x"True" ] ; then
    message "QUBES BEHIND ${YELLOW}${VM_FW_TOR}${PREFIX} SHARE CIRCUITS AND GET ITS QVM-FIREWALL RULES (SEE README.md)"
fi
# A re-run that switched USE_MIRAGE_TOR leaves qubes on the other Tor qube (Whonix workstations stay on core-tor)
TOR_OTHER_QUBES=""
for Q in $(qvm-ls --raw-data --fields NAME,NETVM 2>/dev/null | awk -F'|' -v t="${VM_TOR_OTHER}" '$2 == t {print $1}') ; do
    qvm-tags "${Q}" list 2>/dev/null | grep -qx anon-vm || TOR_OTHER_QUBES="${TOR_OTHER_QUBES} ${Q}"
done
if [ -n "${TOR_OTHER_QUBES}" ] ; then
    message "STILL ATTACHED TO ${YELLOW}${VM_TOR_OTHER}${PREFIX}:${YELLOW}${TOR_OTHER_QUBES}${PREFIX}. TO MOVE ONE: qvm-prefs <qube> netvm ${VM_TORIFY}"
fi


# TODO recover Tor connection after sleep (adjust time)
# TODO terminate firewalls and tor after X minutes of having no clients connected
# TODO suggest saving AP on new connection


message "DONE!"
exit 0
