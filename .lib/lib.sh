#!/bin/sh

# COMMON SETTINGS #
###################

# Root partidion size of template vm in Mb, unset for no resize
ROOT_DISK_MB=4096

# Private partition size of template and dvm template vms, unset for no resize
PRIVATE_DISK_MB=1024

# Location for Liteqube policies. Default priority is 40 which means it overrides most settings
LQ_POLICYFILE="/etc/qubes/policy.d/40-config-liteqube.policy"
LQ_BEFORE="${HOME}/.liteqube-before"

# VM NAMES & COLORS #
#####################

VM_BASE="debian-13-minimal"
VM_CORE="debian-core"
VM_DVM="core-dvm"
VM_GUI="gui-core"
VM_GUI_DVM="gui-dvm"
VM_XORG="core-xorg"
VM_KEYS="core-keys"
VM_USB="core-usb"
VM_SC="core-usb"
VM_NET="core-net"
VM_TOR="core-tor"
VM_VPN="core-vpn"
VM_VPN_U="core-vpn-u"
VM_ISCSI="core-iscsi"
VM_DECRYPT="core-decrypt"
VM_UPDATE="core-update"
VM_RDP="core-rdp"
VM_AUDIO="core-sound"
VM_PRINT="core-print"
VM_GETMAIL="core-getmail"
VM_SENDMAIL="core-sendmail"
VM_FW_BASE="fw-base"
VM_FW_DVM="fw-dvm"
VM_FW_NET="fw-net"
VM_FW_TOR="fw-tor"

COLOR_TEMPLATE="black"
COLOR_WORKERS="gray"


# Support functions #
#####################

PREFIX="$(tput setaf 7)$(tput bold)"
YELLOW="$(tput setaf 3)$(tput bold)"
POSTFIX="$(tput sgr0)"
TAB="$(echo -e '\t')"
ENTER="
"

message()
{
    echo "${PREFIX}${1}${POSTFIX}"
}

# Keep dom0's files $2... as they are before part $1 changes them, for the part's uninstall.sh. Only the first time:
# a second installation would save what the first one wrote. Not in /tmp, which a restart empties
save_dom0()
{
    _SD_DIR="${LQ_BEFORE}/${1}"
    shift
    [ ! -d "${_SD_DIR}" ] || return 0
    message "SAVING ${YELLOW}dom0${PREFIX} SETTINGS TO ${YELLOW}${_SD_DIR}"
    mkdir -p "${_SD_DIR}"
    for _SD_FILE in "$@" ; do
        [ ! -e "${_SD_FILE}" ] || cp "${_SD_FILE}" "${_SD_DIR}/"
    done
}

vm_exists()
{
    _VMEX_VM="${1}"

    if [ -d "/var/lib/qubes/vm-templates/${_VMEX_VM}" ] || [ -d "/var/lib/qubes/appvms/${_VMEX_VM}" ] ; then
        return 0
    else
        return 1
    fi
}

vm_create()
{
    _VMC_VM="${1}"
    _VMC_TYPE="${2}"

    if vm_exists "${_VMC_VM}" ; then
        message "VM ${YELLOW}${_VMC_VM}${PREFIX} ALREADY EXISTS"
    else
        message "CREATING ${YELLOW}${_VMC_VM}"
        case ${_VMC_TYPE} in
            dispvm)
                qvm-create --class DispVM --template "${VM_DVM}" --label "${COLOR_WORKERS}" "${_VMC_VM}"
                ;;
            appvm)
                qvm-create --class AppVM --template "${VM_CORE}" --label "${COLOR_WORKERS}" "${_VMC_VM}"
                ;;
            *)
                message "ERROR: UNKNOWN VM TYPE ${YELLOW}${_VMC_TYPE}${PREFIX} FOR ${YELLOW}${_VMC_VM}${PREFIX}"
                exit 1
                ;;
        esac
    fi
}

# Set the netvm of qube $1 to $2. Qubes detaches and re-attaches the network card of a running qube even when the value
# stays the same, and mirage-firewall does not pick the card up again. So do nothing if a running qube has this netvm.
vm_set_netvm()
{
    if qvm-check --quiet --running "${1}" 2>/dev/null && [ x"$(qvm-prefs "${1}" netvm 2>/dev/null)" = x"${2}" ] ; then
        return 0
    fi
    qvm-prefs --quiet --set "${1}" netvm "${2}"
}

vm_configure()
{
    _VM="${1}"

    message "CONFIGURING ${YELLOW}${_VM}"
    qvm-prefs --quiet --set "${_VM}" virt_mode "${2}"
    qvm-prefs --quiet --set "${_VM}" maxmem 0
    qvm-prefs --quiet --set "${_VM}" memory "${3}"
    vm_set_netvm "${_VM}" "${4}"
    #qvm-prefs --quiet --set "${_VM}" guivm "${5}"
    qvm-prefs --quiet --set "${_VM}" audiovm ''
    qvm-prefs --quiet --set "${_VM}" vcpus 1
    qvm-features "${_VM}" servicevm 1
    # Lets the Qui Domains widget in dom0 offer a debug console for headless qubes
    qvm-features "${_VM}" expert-mode 1
}

# Shut down qube $1 and wait for it. A qube that has only just started can miss the request: qvm-shutdown then waits
# for the whole timeout and fails, and the qube keeps running. It happens mostly to the clockvm, because starting any
# other qube starts it too. So ask up to three times.
vm_shutdown()
{
    for _VSD_TRY in 1 2 3 ; do
        qvm-shutdown --quiet --wait --force --timeout 60 "${1}" && return 0
    done
    return 1
}

# Where volume $2 of qube $1 is if it's in LVM. Qubes knows the name: a second Qubes on the same disk may have
# volumes that are called the same. For a qube that isn't in LVM there is no such device, so test it with -b
vm_lvm_path()
{
    echo "/dev/mapper/$(qvm-volume info "${1}:${2}" vid | sed 's/-/--/g ; s|/|-|')"
}

# A unikernel needs no disk, so its volumes become as small as LVM makes them
vm_shrink_volumes()
{
    for _VSV_VOLUME in root private ; do
        _VSV_PATH="$(vm_lvm_path "${1}" "${_VSV_VOLUME}")"
        [ ! -b "${_VSV_PATH}" ] || sudo lvresize -fn "${_VSV_PATH}" -L 4M || true
    done
}

vm_resize_private()
{
    _VRP_VM="${1}"
    _VRP_SIZE="${2}"
    if [[ -z "${_VRP_SIZE}" || "${_VRP_SIZE}" -eq 0 ]] ; then
        message "RESIZE SKIPPED"
        return
    fi
    _VRP_POOL="$(qvm-volume info "${_VRP_VM}:private" | grep '^pool ' | awk '{print $2}')"
    _VRP_DRIVER="$(qvm-pool info "${_VRP_POOL}" | grep '^driver ' | awk '{print $2}')"

    if [ x"${_VRP_DRIVER}" = x"lvm_thin" ] ; then
        message "RESIZING PRIVATE FILESYSTEM OF ${YELLOW}${_VRP_VM}"
        _VRP_PATH="$(vm_lvm_path "${_VRP_VM}" private)"
        if [[ -b "${_VRP_PATH}" ]] ; then
            qvm-shutdown --quiet --wait --force "${_VRP_VM}"
            sudo e2fsck -fy "${_VRP_PATH}"
            sudo resize2fs "${_VRP_PATH}" $(( ${_VRP_SIZE}-200 ))M
            sudo lvresize -y -f "${_VRP_PATH}" -L ${_VRP_SIZE}M || true
        else
            message "VOLUME NOT FOUND"
        fi
    else
        message "RESIZE SKIPPED, UNKNOWN DRIVER ${_VRP_DRIVER}"
        return
    fi
}

vm_resize_root()
{
    _VRR_VM="${1}"
    _VRR_SIZE="${2:-0}"
    _VRR_PATH="$(vm_lvm_path "${_VRR_VM}" root)"
    [ "${_VRR_SIZE}" -ne 0 ] && [ -b "${_VRR_PATH}" ] || return 0
    message "RESIZING ROOT FILESYSTEM OF ${YELLOW}${_VRR_VM}"
    sudo kpartx -a "${_VRR_PATH}"
    sudo e2fsck -fy "${_VRR_PATH}3"
    sudo resize2fs "${_VRR_PATH}3" $(( ${_VRR_SIZE}-700 ))M
    sudo kpartx -d "${_VRR_PATH}"
    _VRR_SECTORS=$(( ((_VRR_SIZE - 300) * 1024 * 1024) / 512))
    _VRR_START=$(sudo sfdisk -d "${_VRR_PATH}"|tail -1|grep -oP 'start=\s*\K[0-9]+')
    echo "${_VRR_START},${_VRR_SECTORS}"|sudo sfdisk --no-reread -N 3 "${_VRR_PATH}"
    echo "y" | sudo lvresize -y -f "${_VRR_PATH}" -L ${_VRR_SIZE}M || true
    sudo sgdisk -e "${_VRR_PATH}"
    sudo kpartx -a "${_VRR_PATH}"
    sudo e2fsck -fy "${_VRR_PATH}3"
    sudo kpartx -d "${_VRR_PATH}"
}

vm_fail_if_missing()
{
    _VM="${1}"

    vm_exists "${_VM}" && return
    message "ERROR: ${YELLOW}${_VM}${PREFIX} NOT FOUND, PLEASE INSTALL IT FIRST"
    exit 1
}

push_command()
{
    qvm-start --quiet --skip-if-running "${1}"
    qrexec-client -d "${1}" root:"${2}"
}

push_command_user()
{
    qvm-start --quiet --skip-if-running "${1}"
    qrexec-client -d "${1}" user:"${2}"
}

push_files_to_domain()
{
    DOMAIN="${1}"
    SOURCE="${5}"
    TARGET="${5//\.\/$DOMAIN/}"
    P_USER="${2:1:3}"
    P_GROUP="${2:4:3}"
    P_OTHER="${2:7:3}"
    P_USER="${P_USER//-/}"
    P_GROUP="${P_GROUP//-/}"
    # "rws" in a list means x and s. chmod needs both
    P_GROUP="${P_GROUP//s/xs}"
    P_OTHER="${P_OTHER//-/}"
    if [ -L "${SOURCE}" ] ; then
        SOURCE="$(readlink ${SOURCE})"
        if [ x"${DOMAIN}" = x"dom0" ] ; then
            sudo rm -rf "${TARGET}" >/dev/null 2>&1
            sudo ln --symbolic "${SOURCE}" "${TARGET}"
        else
            qrexec-client -d "${DOMAIN}" root:"rm -rf ${TARGET} ; ln --symbolic ${SOURCE} ${TARGET}" </dev/null
        fi
        return
    fi
    if [ -d "${SOURCE}" ] ; then
        if [ x"${DOMAIN}" = x"dom0" ] ; then
            if ! sudo test -d "${TARGET}" ; then
                sudo rm -f "${TARGET}" >/dev/null 2>&1
                sudo mkdir "${TARGET}"
            fi
            sudo chown "${3}:${4}" "${TARGET}"
            sudo chmod "u=${P_USER},g=${P_GROUP},o=${P_OTHER}" "${TARGET}"
        else
            qrexec-client -d "${DOMAIN}" root:"if ! [ -d ${TARGET} ] ; then rm -f ${TARGET} ; mkdir ${TARGET} ; fi ; chown ${3}:${4} ${TARGET} ; chmod u=${P_USER},g=${P_GROUP},o=${P_OTHER} ${TARGET}" </dev/null
        fi
        return
    fi
    if [ -f "${SOURCE}" ] ; then
        if [ x"${DOMAIN}" = x"dom0" ] ; then
            sudo rm -f "${TARGET}" >/dev/null 2>&1
            sudo cp "${SOURCE}" "${TARGET}"
            sudo chown "${3}:${4}" "${TARGET}"
            sudo chmod "u=${P_USER},g=${P_GROUP},o=${P_OTHER}" "${TARGET}"
        else
            qrexec-client -d "${DOMAIN}" root:"rm -f ${TARGET} ; cat > ${TARGET} ; chown ${3}:${4} ${TARGET} ; chmod u=${P_USER},g=${P_GROUP},o=${P_OTHER} ${TARGET}" <"${SOURCE}"
        fi
        return
    fi
    message "UNKNOWN TYPE OF ${YELLOW}${SOURCE}${PREFIX}, EXITING"
    exit 1
}

# Install the files of folder $1 in template $2 as a Debian package, which is made here and now from these files. The
# files under Left-Out in the folder's "package" are not in it: they are copied afterwards, one by one
install_from_dir()
{
    _IFD_NAME="$(sed -n 's/^Package: //p' "${1}/package")"
    _IFD_LEFT_OUT="$(sed -n -e 's/^Left-Out: //p' -e 's/^ //p' "${1}/package" | xargs)"
    _IFD_DIR="$(mktemp -d)"
    ../.lib/make-packages.py "$(cat ../VERSION)" "${_IFD_DIR}" "$(basename "${PWD}")/$(basename "${1}")"
    message "INSTALLING ${YELLOW}${_IFD_NAME}${PREFIX} IN ${YELLOW}${2}"
    qvm-start --quiet --skip-if-running "${2}"
    push_command "${2}" "cat > /tmp/${_IFD_NAME}.deb" < "${_IFD_DIR}/${_IFD_NAME}_$(cat ../VERSION)_all.deb"
    push_command "${2}" "apt-get -q -y -o Dpkg::Options::=--force-confnew install --reinstall /tmp/${_IFD_NAME}.deb" </dev/null
    push_command "${2}" "rm /tmp/${_IFD_NAME}.deb" </dev/null
    rm -r "${_IFD_DIR}"
    [ -z "${_IFD_LEFT_OUT}" ] || push_from_dir "${1}" "${2}" "${_IFD_LEFT_OUT}"
}

# Copy the files that folder $1 has for qube $2, one by one. With $3, only the files named there
push_from_dir()
{
    cd "${1}"
    _VM="${2}"
    _ONLY="${3-}"
    [ x"${_VM}" = x"dom0" ] || qvm-start --quiet --skip-if-running "${_VM}"
    if [ -e "./permissions" ] ; then
        cat "./permissions" | grep "${TAB}./${_VM}" | while IFS= read -r LINE ; do
            [[ -z "${_ONLY}" || " ${_ONLY} " = *" ${LINE##*"${TAB}./${_VM}"} "* ]] || continue
            push_files_to_domain "${_VM}" $LINE
        done
    else
        message "PERMISSIONS FILE ${YELLOW}${1}/permissions${PREFIX} NOT FOUND, EXITING"
        exit 1
    fi
    cd ..
}

push_files()
{
    push_from_dir "./default" "${1}"
}

push_custom_files()
{
    push_from_dir "./custom" "${1}"
}

add_line()
{
    _ADL_VM="${1}"
    _ADL_FILE="${2}"
    _ADL_LINE="${3}"

    if [ x"${_ADL_VM}" = x"dom0" ] ; then
        # -F: the "*" in a policy rule is a star, not a pattern. -x: a longer line that contains this one isn't it
        sudo cat "${_ADL_FILE}" 2>/dev/null | grep -qxF -- "${_ADL_LINE}" || sudo /bin/sh -c "echo \"${_ADL_LINE}\" >> \"${_ADL_FILE}\""
    else
        qrexec-client -d "${_ADL_VM}" root:"cat \"${_ADL_FILE}\" | grep \"${_ADL_LINE}\" >/dev/null 2>&1 || echo \"${_ADL_LINE}\" >> \"${_ADL_FILE}\""
    fi
}

replace_text()
{
    _VM="${1}"
    _FILE="${2}"
    _FIND="${3}"
    _REPLACE="${4}"

    if [ x"${_VM}" = x"dom0" ] ; then
        sudo sed -i "s/${_FIND}/${_REPLACE}/g" "${_FILE}"
    else
        qrexec-client -d "${_VM}" root:"sed -i \"s/${_FIND}/${_REPLACE}/g\" \"${_FILE}\""
    fi
}

#TODO remove once all installers are upgraded
dom0_command()
{
    _FILE="${1}"


    [ -d ~/bin ] || mkdir ~/bin
    cp "./files/${_FILE}" ~/bin
    chmod +x ~/bin/"${_FILE}"
}

dom0_install_command()
{
    _DIC_FILE="${1}"

    [ -d ~/bin ] || mkdir ~/bin
    [ ! -e "./dom0-scripts/${_DIC_FILE}" ] || cp "./dom0-scripts/${_DIC_FILE}" ~/bin
    #TODO remove once all installers are upgraded
    [ ! -e "./files/${_DIC_FILE}" ] || cp "./files/${_DIC_FILE}" ~/bin
    chmod 0755 ~/bin/"${_DIC_FILE}"
}

file_to_vm()
{
    _LOCALFILE="${1}"
    _VM="${2}"
    # %q: the name of a WiFi network can have any characters
    _REMOTEFILE="$(printf '%q' "${3}")"

    cat "${_LOCALFILE}" | push_command "${_VM}" "cat > ${_REMOTEFILE}"
}

checksum_to_vm()
{
    _LOCALFILE="${1}"
    _VM="${2}"
    # %q: the name of a WiFi network can have any characters
    _REMOTEFILE="$(printf '%q' "${3}")"
    _REMOTEDIR="$(printf '%q' "$(dirname "${3}")")"

    cat "${_LOCALFILE}" | push_command "${_VM}" "mkdir -p -m 700 ${_REMOTEDIR} ; chattr -i ${_REMOTEFILE} ; cat > ${_REMOTEFILE}"
    _SHA256="$(sha256sum -b "${_LOCALFILE}" | cut -d' ' -f1)"
    _SHA512="$(sha512sum -b "${_LOCALFILE}" | cut -d' ' -f1)"
    push_command "${VM_CORE}" "mkdir -p -m 700 /etc/protect/checksum.${_VM}${_REMOTEDIR} ; rm -f /etc/protect/checksum.${_VM}${_REMOTEFILE} ; echo -e \"${_SHA256}\n${_SHA512}\" > /etc/protect/checksum.${_VM}${_REMOTEFILE}"
}

dom0_download()
{
    _URL="${1}"
    _DEST="${2}"
    _SHA256URL="${3}"
    # set anew on every call: only a core-update made here for this download is removed again
    _UPDATE_AUTOREMOVE=""
    if ! vm_exists "${VM_UPDATE}" ; then 
        message "${VM_UPDATE} does not exist yet, making a temporary one"
        _UPDATE_AUTOREMOVE="True"
    # Not using vm_create because dvm template may lack networking configuration at this point
        qvm-create --class DispVM --label "${COLOR_WORKERS}" "${VM_UPDATE}"
    fi

    # TODO: implement SHA256 check
    TMPFILE=`push_command_user "${VM_UPDATE}" "mktemp"` 
    push_command_user "${VM_UPDATE}" "curl -L -o ${TMPFILE} ${_URL}" 
    push_command_user "${VM_UPDATE}" "cat ${TMPFILE}" > "${_DEST}"

    if [ x"${_UPDATE_AUTOREMOVE}" = x"True" ] ; then
        message "${VM_UPDATE} cleaning up"
        qvm-shutdown --wait "${VM_UPDATE}"
        qvm-remove --force "${VM_UPDATE}"
    fi
}

install_packages()
{
    _VM="${1}"
    _PACKAGES_TO_INSTALL=""

    shift
    qvm-start --quiet --skip-if-running "${_VM}"
    for _PACKAGE in $@ ; do
        # A package that was removed but not purged still has its .list file, so ask dpkg for the state
        qrexec-client -d "${_VM}" root:"[ x\"\$(dpkg-query -W -f='\${db:Status-Status}' ${_PACKAGE} 2>/dev/null)\" = x\"installed\" ]" || _PACKAGES_TO_INSTALL="${_PACKAGES_TO_INSTALL} ${_PACKAGE}"
    done
    [ -z "${_PACKAGES_TO_INSTALL}" ] || qrexec-client -d "${_VM}" root:"apt -q -y install ${_PACKAGES_TO_INSTALL}"
}

add_permission()
{
    _ADP_PERMISSION_NAME="${1}"
    _ADP_VM_FROM="${2}"
    _ADP_VM_TO="${3}"
    _ADP_PERMISSION="${4}"
    add_line dom0 "${LQ_POLICYFILE}" "liteqube.${_ADP_PERMISSION_NAME}	*	${_ADP_VM_FROM}	${_ADP_VM_TO}	${_ADP_PERMISSION}"
}

# The rules in file $1: one in a line, with what add_permission takes
add_rules()
{
    while read -r _ADR_RULE <&3 ; do
        [ -z "${_ADR_RULE%%#*}" ] || eval "add_permission ${_ADR_RULE}"
    done 3< "${1}"
}

setup_permissions()
{
    _SOURCE_VM="${1}"
    shift
    add_permission "Message" "${_SOURCE_VM}" "dom0" "allow"
    add_permission "Error" "${_SOURCE_VM}" "dom0" "allow"
    for _PERMISSION in $@; do
        case "${_PERMISSION}" in
            xorg)
                add_permission "SplitXorg" "${_SOURCE_VM}" "${VM_XORG}" "allow" ;;
            file)
                add_permission "SplitFile" "${_SOURCE_VM}" "${VM_KEYS}" "allow" ;;
            password)
                add_permission "SplitPassword" "${_SOURCE_VM}" "dom0" "ask default_target=dom0" 
                add_permission "SplitPassword" "${_SOURCE_VM}" "${VM_KEYS}" "ask default_target=${VM_KEYS}" ;;
            ssh)
                add_permission "SplitSSH" "${_SOURCE_VM}" "${VM_KEYS}" "ask default_target=${VM_KEYS}" ;;
            serverkey)
                add_permission "KnownServer" "${_SOURCE_VM}" "${VM_KEYS}" "allow" ;;
            gpg)
                add_permission "SplitGPG" "${_SOURCE_VM}" "${VM_KEYS}" "ask default_target=${VM_KEYS}" ;;
            *)
                message "ERROR: ${_SOURCE_VM} REQUESTED UNKNOWN ${_PERMISSION}" 
                exit 1;;
        esac
    done
}

vm_find_template()
{
    _FIT_VM="${1}"
    while qvm-prefs --get "${_FIT_VM}" template 1>/dev/null 2>&1 ; do
        _FIT_VM="$(qvm-prefs --get "${_FIT_VM}" template)"
    done
    echo "${_FIT_VM}"
}

vm_type()
{
    _VMT_VM="${1}"
    case "${_VMT_VM}" in
        *[Dd]ebian*)
            echo "debian" ;;
        *[Ff]edora*)
            echo "fedora" ;;
        *)
            qvm-start --quiet --skip-if-running "${_VMT_VM}"
            case "$(qrexec-client -d "${_VMT_VM}" root:"cat /etc/*release")" in
                *[Dd]ebian*)
                    echo "debian" ;;
                *[Ff]edora*)
                    echo "fedora" ;;
                *)
                    echo "unknown" ;;
            esac
            ;;
    esac
}

# Drop rules from policy file $1. $2 is an awk program over the rule lines that counts the rules it
# drops in "gone" and prints the others; comments, blank lines and ! lines are kept before it sees
# them, and its -v assignments follow as further arguments. When rules were dropped, the new file
# replaces the old one in a single rename, with the same owner and mode, once qubes-policy-lint
# accepts it. ${_PF_WHAT} names the rules in messages.
_policy_filter()
{
    _PF_FILE="${1}"
    _PF_PROGRAM="${2}"
    shift 2
    [ -f "${_PF_FILE}" ] || return 0
    _PF_OLD="$(mktemp)" || return 1
    _PF_NEW="$(mktemp --suffix=.policy)" || { rm -f "${_PF_OLD}" ; return 1 ; }
    _PF_STAGE="$(dirname "${_PF_FILE}")/.$(basename "${_PF_FILE}").lq-new"
    if ! sudo cat "${_PF_FILE}" > "${_PF_OLD}" ; then
        message "ERROR: COULD NOT READ ${YELLOW}${_PF_FILE}${PREFIX}, ${_PF_WHAT} STAY"
    else
        _PF_GONE="$(awk "$@" -v out="${_PF_NEW}" '
            /^[ \t]*$/ || /^[ \t]*[#!]/ { print > out ; next }
            '"${_PF_PROGRAM}"'
            END { print gone + 0 }' "${_PF_OLD}")"
        if [ -z "${_PF_GONE}" ] ; then
            message "ERROR: COULD NOT FILTER ${YELLOW}${_PF_FILE}${PREFIX}, ${_PF_WHAT} STAY"
        elif [ "${_PF_GONE}" -eq 0 ] ; then
            :
        elif command -v qubes-policy-lint >/dev/null 2>&1 && ! qubes-policy-lint "${_PF_NEW}" >/dev/null 2>&1 ; then
            message "ERROR: ${YELLOW}${_PF_FILE}${PREFIX} WOULD NOT PASS qubes-policy-lint, ${_PF_WHAT} STAY"
        elif sudo install -T -m "$(sudo stat -c %a "${_PF_FILE}")" -o "$(sudo stat -c %u "${_PF_FILE}")" \
                    -g "$(sudo stat -c %g "${_PF_FILE}")" "${_PF_NEW}" "${_PF_STAGE}" && \
             sudo mv -f -T "${_PF_STAGE}" "${_PF_FILE}" ; then
            message "REMOVED ${_PF_WHAT} FROM ${YELLOW}${_PF_FILE}"
        else
            sudo rm -f "${_PF_STAGE}"
            message "ERROR: COULD NOT UPDATE ${YELLOW}${_PF_FILE}${PREFIX}, ${_PF_WHAT} STAY"
        fi
    fi
    rm -f "${_PF_OLD}" "${_PF_NEW}"
    return 0
}

# Remove from ${LQ_POLICYFILE} every rule whose source or target is one of the given qubes: the rules
# the installers wrote for the qubes an uninstaller removes. With --service SERVICE first, only the
# rules of that service. Names are compared as whole fields, so core-tor does not match core-tor-u,
# and a name that appears only in a rule's parameters (target=, default_target=) does not count.
remove_permissions_of()
{
    _RPO_SERVICE=""
    if [ x"${1-}" = x"--service" ] ; then
        _RPO_SERVICE="${2}"
        shift 2
    fi
    [ $# -gt 0 ] || return 0
    _PF_WHAT="THE POLICY RULES OF ${YELLOW}$*${PREFIX}"
    _policy_filter "${LQ_POLICYFILE}" '
        (service == "" || $1 == service) && (index(qubes, " " $3 " ") || index(qubes, " " $4 " ")) { gone++ ; next }
        { print > out }' -v qubes=" $* " -v service="${_RPO_SERVICE}"
}

# Remove from policy file $1 the rules that send calls to qube $2 with target= or default_target=, as
# the update proxy rules Qubes Global Config writes do, so that the rules behind them apply again.
remove_redirects_to()
{
    [ -n "${2-}" ] || return 0
    _PF_WHAT="THE RULES THAT SEND CALLS TO ${YELLOW}${2}${PREFIX}"
    _policy_filter "${1}" '
        { for (i = 6 ; i <= NF ; i++) if ($i == "target=" qube || $i == "default_target=" qube) { gone++ ; next } }
        { print > out }' -v qube="${2}"
}

# Purge the given packages from qube $1, one at a time: names that are not installed, or that apt
# does not know, are skipped, and a package whose purge would also remove others is kept and named.
# Then apt removes what no package needs any more.
purge_packages()
{
    _PP_VM="${1}"
    shift
    [ $# -gt 0 ] || return 0
    qvm-start --quiet --skip-if-running "${_PP_VM}"
    qrexec-client -d "${_PP_VM}" root:"/bin/sh -s $*" <<'LQ_PURGE'
# the script comes on stdin: nothing below may read it
export DEBIAN_FRONTEND=noninteractive
for P in "$@" ; do
    [ "$(dpkg-query -W -f='${db:Status-Status}' "$P" </dev/null 2>/dev/null)" = installed ] || continue
    # what else the purge would take; packages of this same list may go
    OTHERS="$(apt-get -s -q purge "$P" </dev/null 2>/dev/null | awk -v p="$P" -v list=" $* " '($1 == "Purg" || $1 == "Remv") && $2 != p && !index(list, " " $2 " ") { printf "%s ", $2 }')"
    if [ -n "$OTHERS" ] ; then
        echo "KEEPING $P: purging it would also remove $OTHERS"
        continue
    fi
    apt-get -q -y purge "$P" </dev/null >/dev/null 2>&1 || echo "COULD NOT PURGE $P"
done
apt-get -q -y autoremove --purge </dev/null >/dev/null 2>&1 || true
LQ_PURGE
}

install_settings()
{
    _INSTS_VM="${1}"
    _INSTS_TARGET="/etc/protect/template.${_INSTS_VM}/config/liteqube-settings"
    file_to_vm "./settings-qube.sh" "${VM_CORE}" "${_INSTS_TARGET}"
    push_command "${VM_CORE}" "chmod 755 ${_INSTS_TARGET}"
}

# Point every qube that uses $1 as its netvm elsewhere, so $1 can be removed: to the default netvm, or to $2 if
# given ('' for no network, which is what qubes behind a Tor qube need rather than a clearnet default)
vm_release_netvm()
{
    _VRN_NETVM="${1}"
    _VRN_FALLBACK="${2-default}"

    vm_exists "${_VRN_NETVM}" || return 0
    qvm-ls --raw-data --fields NAME,NETVM 2>/dev/null | while IFS='|' read -r _VRN_VM _VRN_VM_NETVM ; do
        [ x"${_VRN_VM_NETVM}" = x"${_VRN_NETVM}" ] || continue
        [ x"${_VRN_VM}" = x"${_VRN_NETVM}" ] && continue
        if [ x"${_VRN_FALLBACK}" = x"default" ] ; then
            message "RESETTING NETVM OF ${YELLOW}${_VRN_VM}${PREFIX} TO DEFAULT"
            qvm-prefs --quiet --default "${_VRN_VM}" netvm 2>/dev/null || qvm-prefs --quiet --set "${_VRN_VM}" netvm '' 2>/dev/null || true
        else
            message "SETTING NETVM OF ${YELLOW}${_VRN_VM}${PREFIX} TO ${YELLOW}${_VRN_FALLBACK:-none}"
            qvm-prefs --quiet --set "${_VRN_VM}" netvm "${_VRN_FALLBACK}" 2>/dev/null || true
        fi
    done
}

# YOUR SETTINGS #
#################

# Every script reads its own settings first and lib.sh after them, so what is set in your file wins.
# liteqube.conf.example lists what you may want to change
LQ_SETTINGS="${HOME}/.config/liteqube.conf"
[ ! -f "${LQ_SETTINGS}" ] || . "${LQ_SETTINGS}"

# The value of setting $1: from your file if it is there, else from file $2 of the release.
# For lines like NAME="value"
setting()
{
    cat "${2}" "${LQ_SETTINGS}" 2>/dev/null | sed -n "s/^${1}=[\"']\{0,1\}\([^\"']*\)[\"']\{0,1\}\$/\1/p" | tail -n 1
}
