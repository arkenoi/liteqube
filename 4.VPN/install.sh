#!/bin/bash


. ../.lib/lib.sh
. ./settings-installer.sh
set -e
#set -x


if [ -z "${VPN_SSH}" -a -z "${VPN_OVPN}" -a -z "${VPN_WG}" ] ; then
    message "Please set at least one of 'VPN_SSH', 'VPN_OVPN' or 'VPN_WG' in ${YELLOW}settings-installer.sh${PREFIX} to proceed"
    exit 1
fi
vm_fail_if_missing "${VM_CORE}"
vm_fail_if_missing "${VM_DVM}"
vm_fail_if_missing "${VM_KEYS}"
[ -z "${VPN_WG}" ] || vm_fail_if_missing "${VM_FW_NET}"

# Is $1 a name that the unikernel takes for a profile? It becomes part of a qrexec service's name
is_wg_name()
{
    [[ "${1}" =~ ^[A-Za-z0-9_][A-Za-z0-9._-]{0,31}$ ]]
}

# The unikernel's image and the settings
check_mirage_vpn()
{
    if ! [ -s "${VPN_WG_IMAGE}" ] ; then
        message "VPN_WG IS SET BUT ${YELLOW}${VPN_WG_IMAGE}${PREFIX} IS MISSING, EXITING"
        exit 1
    fi
    if ! echo "${VPN_WG_SHA256}  ${VPN_WG_IMAGE}" | sha256sum --check --status 2>/dev/null ; then
        message "${YELLOW}${VPN_WG_IMAGE}${PREFIX} HAS SHA256 $(sha256sum < "${VPN_WG_IMAGE}" | cut -d' ' -f1), NOT VPN_WG_SHA256, EXITING"
        exit 1
    fi
    if [ -n "${VPN_WG_PROFILE}" ] && ! is_wg_name "${VPN_WG_PROFILE}" ; then
        message "VPN_WG_PROFILE ${YELLOW}${VPN_WG_PROFILE}${PREFIX} IS NOT A PROFILE'S NAME (UP TO 32 LETTERS, DIGITS, '.', '_' AND '-'), EXITING"
        exit 1
    fi
}

# The WireGuard configuration files
check_wg_profiles()
{
    for FILE in ./files.wg/*.conf ; do
        [ -e "${FILE}" ] || continue
        if ! is_wg_name "$(basename "${FILE}" .conf)" ; then
            message "RENAME ${YELLOW}${FILE}${PREFIX}: A PROFILE'S NAME HAS UP TO 32 LETTERS, DIGITS, '.', '_' AND '-'. EXITING"
            exit 1
        fi
        if ! grep -qi '^[[:space:]]*\[Interface\]' "${FILE}" || ! grep -qi '^[[:space:]]*\[Peer\]' "${FILE}" ; then
            message "${YELLOW}${FILE}${PREFIX} IS NOT A WIREGUARD CONFIGURATION, EXITING"
            exit 1
        fi
    done
}

# Checked before anything is changed
if [ -n "${VPN_WG}" ] ; then
    check_mirage_vpn
    message "PUT WIREGUARD CONFIGURATION FILES, AS wg-quick TAKES THEM, INTO ${YELLOW}./files.wg/<NAME>.conf${PREFIX} AND PRESS ENTER"
    read INPUT
    check_wg_profiles
fi

message "RECORDING SNAPSHOT FOR ${YELLOW}${VM_CORE}"
qvm-shutdown --force --wait ${VM_CORE}
mkdir -p /tmp/liteqube-rollback.4
qvm-volume info "${VM_CORE}:root" revisions|tail -1 >"/tmp/liteqube-rollback.4/snapshot-${VM_CORE}-root.id"
qvm-volume info "${VM_CORE}:private" revisions|tail -1 >"/tmp/liteqube-rollback.4/snapshot-${VM_CORE}-private.id"
message "MAKING ${YELLOW}dom0${PREFIX} CONFIG BACKUPS"
cp ${LQ_POLICYFILE} /tmp/liteqube-rollback.4/

if [ -n "${VPN_SSH}" -o -n "${VPN_OVPN}" ] ; then

vm_exists "${VM_VPN}" && qvm-shutdown --quiet --wait --force "${VM_VPN}" || vm_create "${VM_VPN}" "dispvm"
message "CONFIGURING ${YELLOW}${VM_VPN}"
vm_configure "${VM_VPN}" "pvh" 176 "${VM_FW_NET}" ''
qvm-prefs --quiet --set "${VM_VPN}" provides_network True
vm_exists "${VM_FW_NET}"|| qvm-prefs --quiet --default "${VM_VPN}" netvm

message "CONFIGURING ${YELLOW}${VM_CORE}"
qvm-start --quiet --skip-if-running "${VM_CORE}"
push_files "${VM_CORE}"
add_line "${VM_CORE}" "/etc/hosts" "127.0.0.1 ${VM_VPN}"
install_settings "${VM_VPN}"

fi

message "CONFIGURING ${YELLOW}dom0"
push_files "dom0"
if [ -n "${VPN_SSH}" ] ; then
    setup_permissions "${VM_VPN}" xorg ssh
fi
if [ -n "${VPN_OVPN}" ] ; then
    setup_permissions "${VM_VPN}" xorg file password
fi
[ -z "${VPN_SSH}" -a -z "${VPN_OVPN}" ] || add_permission "SignalVPN" "${VM_VPN}" "dom0" "allow"
dom0_install_command lq-vpn
# TODO This is only needed until Base is updated
dom0_install_command lq-addkey

if [ -n "${VPN_SSH}" ] ; then
    message "CONFIGURING ${YELLOW}${VM_CORE}${PREFIX} FOR SSH VPN"
    push_command "${VM_CORE}" "apt-get -q -y install redsocks dnscrypt-proxy"
    push_from_dir "./default.ssh" "${VM_CORE}"

    message "PUSHING SSH FILES TO ${YELLOW}${VM_KEYS}"
    message "PUT ${YELLOW}id_rsa, id_rsa.pub, known_hosts${PREFIX} INTO ${YELLOW}./files.ssh${PREFIX} AND PRESS ENTER"
    read INPUT

    [ ! -e "./files.ssh/known_hosts" ] || cat "./files.ssh/known_hosts" | push_command "${VM_CORE}" "cat > /etc/protect/template.${VM_VPN}/home/user/.ssh/known_hosts"

    for FILE in ./files.ssh/id_rsa* ; do
        checksum_to_vm "${FILE}" "${VM_KEYS}" "/home/user/.ssh/$(basename "$FILE")"
    done

    push_command "${VM_KEYS}" "chmod 0600 /home/user/.ssh/*"
    # the directory too: liteqube.SplitSSH runs as user
    push_command "${VM_KEYS}" "chown user:user /home/user/.ssh /home/user/.ssh/*"
    push_command "${VM_CORE}" "chmod 0600 /etc/protect/checksum.${VM_KEYS}/home/user/.ssh/*"
    push_command "${VM_CORE}" "chown user:user /etc/protect/checksum.${VM_KEYS}/home/user/.ssh /etc/protect/checksum.${VM_KEYS}/home/user/.ssh/*"
fi

if [ -n "${VPN_OVPN}" ] ; then
    message "CONFIGURING ${YELLOW}${VM_CORE}${PREFIX} FOR OPENVPN"
    push_command "${VM_CORE}" "apt-get -q -y install openvpn"
    push_from_dir "./default.ovpn" "${VM_CORE}"

    message "PUSHING OPENVPN CONFIG FILES TO ${YELLOW}${VM_KEYS}"
    message "PUT ZIP FILES WITH OPENVPN CONFIG INTO ${YELLOW}./files.ovpn${PREFIX} AND PRESS ENTER"
    read INPUT
    qvm-start --quiet --skip-if-running "${VM_KEYS}"
    for FILE in ./files.ovpn/*.zip ; do
        checksum_to_vm "${FILE}" "${VM_KEYS}" "/home/user/${VM_VPN}/$(basename "$FILE")"
        # liteqube.SplitFile runs as user, so user has to own the profile. core-keys takes owner and mode from the
        # checksum in debian-core when it starts, so set them there too. Only for this file: profiles of an earlier
        # installation are immutable in core-keys, and chown would fail on them.
        PROFILE="${VM_VPN}/$(basename "$FILE")"
        push_command "${VM_KEYS}" "cd /home/user/ && chown user:user \"${VM_VPN}\" \"${PROFILE}\" && chmod 0600 \"${PROFILE}\""
        push_command "${VM_CORE}" "cd /etc/protect/checksum.${VM_KEYS}/home/user/ && chown user:user \"${VM_VPN}\" \"${PROFILE}\" && chmod 0600 \"${PROFILE}\""
    done
fi

if [ -n "${VPN_WG}" ] ; then
    message "INSTALLING MIRAGE-VPN TO ${YELLOW}dom0"
    if vm_exists "${VM_VPN_U}" ; then
        qvm-shutdown --quiet --wait --force "${VM_VPN_U}"
        message "VM ${YELLOW}${VM_VPN_U}${PREFIX} ALREADY EXISTS"
    fi
    cp "${VPN_WG_IMAGE}" "./default.wg/dom0/var/lib/qubes/vm-kernels/mirage-vpn/vmlinuz"
    push_from_dir "./default.wg" "dom0"
    if ! vm_exists "${VM_VPN_U}" ; then
        message "CREATING ${YELLOW}${VM_VPN_U}"
        qvm-create --quiet --class StandaloneVM --label "${COLOR_WORKERS}" "${VM_VPN_U}"
        VM_LVM="${VM_VPN_U//-/--}"
        sudo lvresize -fn "/dev/mapper/qubes_dom0-vm--${VM_LVM}--root" -L 4M || true
        sudo lvresize -fn "/dev/mapper/qubes_dom0-vm--${VM_LVM}--private" -L 4M || true
    fi
    vm_configure "${VM_VPN_U}" "pvh" "${VPN_WG_MEM}" "${VM_FW_NET}" ''
    qvm-prefs --quiet --set "${VM_VPN_U}" kernel mirage-vpn
    # The value begins with "--": without the "--" before it, qvm-prefs takes it for an option of its own
    qvm-prefs --quiet --set -- "${VM_VPN_U}" kernelopts "${VPN_WG_PROFILE:+--profile=${VPN_WG_PROFILE}}"
    qvm-prefs --quiet --set "${VM_VPN_U}" provides_network True
    qvm-features "${VM_VPN_U}" no-default-kernelopts 1
    qvm-features "${VM_VPN_U}" skip-update 1
    # It fetches profiles from core-keys and tells dom0 the state of the tunnel. It calls nothing else.
    add_permission "SplitFile" "${VM_VPN_U}" "${VM_KEYS}" "allow"
    add_permission "SignalVPN" "${VM_VPN_U}" "dom0" "allow"

    message "PUSHING WIREGUARD CONFIGURATION FILES TO ${YELLOW}${VM_KEYS}"
    for FILE in ./files.wg/*.conf ; do
        [ -e "${FILE}" ] || continue
        PROFILE="${VM_VPN_U}/$(basename "${FILE}")"
        checksum_to_vm "${FILE}" "${VM_KEYS}" "/home/user/${PROFILE}"
        # As for the OpenVPN profiles above: owner and mode on both sides, and only of this file
        push_command "${VM_KEYS}" "cd /home/user/ && chown user:user ${VM_VPN_U} ${PROFILE} && chmod 0700 ${VM_VPN_U} && chmod 0600 ${PROFILE}"
        push_command "${VM_CORE}" "cd /etc/protect/checksum.${VM_KEYS}/home/user/ && chown user:user ${VM_VPN_U} ${PROFILE} && chmod 0700 ${VM_VPN_U} && chmod 0600 ${PROFILE}"
    done
fi

message "CUSTOMISING INSTALLATION"
[ ! -x ./custom/custom.sh ] || . ./custom/custom.sh
message "DONE CUSTOMISING"

message "TERMINATING ${YELLOW}${VM_CORE}"
qvm-shutdown --quiet --wait --force "${VM_CORE}"

message "DONE!"
exit 0
