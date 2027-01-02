#!/bin/bash
#
# Install Liteqube, or more parts of it. Run it in dom0 as your normal user.
#
#   ./install.sh                     Ask which parts to install.
#   ./install.sh network usb         Install these parts and what they need.
#   ./install.sh --check [PART...]   Only check, change nothing.
#
# A part is a folder with a file named component, such as 3.USB. The parts are
# installed in the order of their numbers, each by the install.sh in its folder.
# Nothing is changed until all checks have passed and you have said yes.
#
# To move an existing installation to a new release, use upgrade.sh.

cd "$(dirname "${0}")" || exit 1
. ./.lib/lib.sh
. ./.lib/parts.sh

### Parts ###

# Choose part $1 and the parts it needs
choose()
{
    is_chosen "${1}" && return
    load "$(folder_of "${1}")"
    for NEED in ${NEEDS} ; do
        is_installed "$(folder_of "${NEED}")" || choose "${NEED}"
    done
    CHOSEN="${CHOSEN} ${1}"
}

### Checks ###

# A misspelt name in your settings would be ignored without a word
check_settings()
{
    if [ ! -f "${LQ_SETTINGS}" ] ; then
        note "You have no ${LQ_SETTINGS}, so the usual settings are used. See liteqube.conf.example"
        return
    fi
    note "Your settings are in ${LQ_SETTINGS}"
    for NAME in $(sed -n 's/^[ \t]*\([A-Za-z0-9_]*\)=.*/\1/p' "${LQ_SETTINGS}") ; do
        # RECEIVER_3 is known because there is a RECEIVER_1
        grep -q "^#\{0,1\}${NAME%_[0-9]*}\(_1\)\{0,1\}=" .lib/lib.sh [0-9]*/install*.sh [0-9]*/settings-installer.sh ||
            problem "There is no setting ${NAME}, see liteqube.conf.example"
    done
}

# Templates have no network. They download through the qube that Qubes' policy names for them
check_template_updates()
{
    for TEMPLATE in "${VM_CORE}" "${VM_BASE}" ; do
        vm_exists "${TEMPLATE}" || continue
        ALLOWED="$(qrexec-policy-graph --include-ask --source "${TEMPLATE}" --service qubes.UpdatesProxy 2>/dev/null)" || return
        [[ "${ALLOWED}" = *"->"* ]] && return
        problem "Templates cannot download: Qubes' policy names no qube for it, or one that is gone. Usual line in /etc/qubes/policy.d/50-config-updates.policy:"
        note "qubes.UpdatesProxy * @type:TemplateVM @default allow target=sys-net"
        return
    done
}

check_system()
{
    message "CHECKING ${YELLOW}Qubes OS"
    check_settings
    grep -q 'release 4\.[34]' /etc/qubes-release || problem "Qubes OS 4.3 or 4.4 is needed, this is $(cat /etc/qubes-release)"
    [ -n "$(qubes-prefs updatevm)" ] || problem "dom0 has no updates qube, set one in Qubes Global Config"
    check_template_updates
    FREE="$(python3 -c 'import qubesadmin
app = qubesadmin.Qubes()
pool = app.pools[str(app.default_pool)]
print((pool.size - pool.usage) >> 30)' 2>/dev/null)"
    if [ -z "${FREE}" ] ; then
        note "Could not tell how much space is free: 10 GiB are needed"
    elif [ "${FREE}" -lt 10 ] ; then
        problem "Only ${FREE} GiB are free in the default storage pool, 10 are needed"
    fi
    LAST="$(cat "${UNFINISHED}" 2>/dev/null)"
    if [ -n "${LAST}" ] && is_installed "$(folder_of "${LAST}")" ; then
        problem "The last installation of ${LAST} did not finish. Run ./remove.sh ${LAST} first"
    fi
}

check_parts()
{
    for PART in ${CHOSEN} ; do
        FOLDER="$(folder_of "${PART}")"
        message "CHECKING ${YELLOW}${FOLDER}"
        if is_installed "${FOLDER}" ; then
            problem "It is installed already. For a new release use upgrade.sh, to start over run ./remove.sh ${PART} first"
        fi
        load "${FOLDER}"
        cd "${FOLDER}" || exit 1
        component_check
        cd ..
    done
}

### Installation ###

# The parts after 2.Network download through its new qubes, and Tor needs a while to connect
wait_for_network()
{
    message "WAITING FOR THE NETWORK"
    for TRY in 1 2 3 4 5 6 7 8 9 10 ; do
        qvm-run --quiet --no-gui "${VM_UPDATE}" "curl --silent --head --max-time 30 https://deb.qubes-os.org/" </dev/null && return 0
        sleep 15
    done
    return 1
}

# Folder $1 was installed only in part
offer_undo()
{
    read -r -p "Undo ${1} now? The parts before it stay. [y/N] " ANSWER
    if [ x"${ANSWER}" != x"y" ] ; then
        echo "When the cause is gone, run ./remove.sh $(name_of "${1}"), then this again."
        return
    fi
    message "UNDOING ${YELLOW}${1}"
    ( cd "${1}" && ./uninstall.sh )
    if is_installed "${1}" ; then
        message "${YELLOW}${1}${PREFIX} IS STILL THERE IN PART, THE REASON IS ABOVE"
        return
    fi
    rm -f "${UNFINISHED}"
    message "${YELLOW}${1}${PREFIX} IS UNDONE. WHEN THE CAUSE IS GONE, RUN THIS AGAIN"
}

install_part()
{
    FOLDER="$(folder_of "${1}")"
    message "INSTALLING ${YELLOW}${FOLDER}"
    echo "${1}" > "${UNFINISHED}"
    if ! ( cd "${FOLDER}" && ./install.sh ) ; then
        message "${YELLOW}${FOLDER}${PREFIX} WAS NOT INSTALLED COMPLETELY, THE REASON IS ABOVE"
        offer_undo "${FOLDER}"
        exit 1
    fi
    rm -f "${UNFINISHED}"
}

### Main ###

CHECK_ONLY="" ; PARTS="" ; CHOSEN=""

for ARG in "$@" ; do
    case "${ARG}" in
        --check) CHECK_ONLY="yes" ;;
        -*) sed -n '3,13s/^# \{0,1\}//p' install.sh ; exit 2 ;;
        *) PARTS="${PARTS} ${ARG}" ;;
    esac
done

in_dom0 || exit 1

[ -n "${PARTS}" ] || ask_parts "WHICH PARTS OF LITEQUBE DO YOU WANT?"
check_names
for PART in ${PARTS} ; do
    choose "${PART}"
done
# By number: a part only ever needs parts with lower ones
CHOSEN="$(by_number | xargs)"

check_system
check_parts
if [ "${PROBLEMS}" -gt 0 ] ; then
    message "NOTHING WAS CHANGED. PROBLEMS TO SOLVE FIRST: ${PROBLEMS}"
    exit 1
fi

message "THESE PARTS WILL BE INSTALLED: ${YELLOW}${CHOSEN}"
[ -z "${CHECK_ONLY}" ] || exit 0
read -r -p "Go on? [y/N] " ANSWER
[ x"${ANSWER}" = x"y" ] || { echo "Nothing was changed." ; exit 1 ; }

for PART in ${CHOSEN} ; do
    install_part "${PART}"
    if [ x"${PART}" = x"network" ] ; then
        wait_for_network || message "STILL NO NETWORK IN ${YELLOW}${VM_UPDATE}${PREFIX}, GOING ON"
    fi
done
message "DONE. INSTALLED: ${YELLOW}${CHOSEN}"
