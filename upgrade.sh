#!/bin/bash
#
# Upgrade an installed Liteqube to the release this script comes with, in
# place, with a rollback point. Run it in dom0 as your normal user, from the
# unpacked new release.
#
#   ./upgrade.sh --check          Show exactly what the upgrade would change, and
#                                 save every replaced or kept file as a diff in
#                                 ~/.liteqube-upgrade/check.diff. Starts
#                                 debian-core to read its files (a start and stop
#                                 records a new volume revision, as any start
#                                 does); changes nothing.
#   ./upgrade.sh                  Detect, create a rollback point, show the
#                                 exact changes, ask, then upgrade.
#   ./upgrade.sh --try-usb        After an upgrade: restart core-usb from the
#                                 new template; if it does not start, or you do
#                                 not confirm within 90 seconds that keyboard
#                                 and mouse still work, roll back automatically.
#                                 Refuses while other qubes use its devices.
#   ./upgrade.sh --rollback       Undo the last upgrade (shows the plan, asks;
#                                 --yes skips the question).
#   ./upgrade.sh --finalize       Keep the upgrade and delete the rollback holder.
#   ./upgrade.sh --status         Show the current rollback point, if any.
#
# The installed system is the only reference: the modules and variants are
# detected from it, the plan compares it with this release, and the rollback
# returns to it. No earlier release is needed or consulted.
#
# What the upgrade does, per installed module (see .lib/upgrade.py):
#   - writes the release's files listed in the module's permissions files into
#     debian-core and dom0 (dom0: only /etc/qubes-rpc/liteqube.*), for the
#     variant you installed, where they are missing or differ; configuration
#     you may have tuned (apt sources, usbguard, VPN, sound and suspend
#     settings, dotfiles) is written only when missing, never changed;
#   - replaces the Tor unikernel's image (kernel mirage-tor) when it is
#     installed already and differs, with 2.Network/files/qubes-tor.xen when
#     the release has it, else with the build MIRAGE_TOR_SHA256 pins, from the
#     qubes-mirage-tor release MIRAGE_TOR_RELEASE (kept as
#     2.Network/files/qubes-tor-<release>.xen, downloaded when it is not there;
#     a build of your own is replaced too, unless it is in the release with
#     its sha256); it never installs the unikernel;
#   - replaces the firewall unikernel's image (kernel mirage-firewall) in the
#     same way, with the build MIRAGE_SHA256 in 2.Network/install.sh pins. It
#     never restarts a firewall: you do, or you reboot;
#   - installs the same files as Debian packages (liteqube-base and so on), so
#     that debian-core knows which files are Liteqube's;
#   - installs packages the module needs that are missing in debian-core,
#     only if apt can do so without removing anything;
#   - adds Liteqube's policy rules for services no policy line anywhere can
#     decide yet (includes followed; a rule for every service counts when it
#     can be about the same qube) and lists those it left out at the end,
#     drops known-bad and dead duplicate ones, and installs the policy file
#     only after qubes-policy-lint accepts it;
#   - updates ~/bin scripts the same way as files, and sets the servicevm and
#     expert-mode features on Liteqube's qubes;
#   - does the debian-core part of the two installer steps whose files are
#     downloaded, pinned by sha256: 3.USB's extra p11-kit server build (with
#     smartcard support, PKCS11_EXTRA_SERVER_VERSION in this release's
#     3.USB/install.sh) and 2.Network's onion-grater (torified, with
#     WHONIX_WORKSTATIONS="True" in 2.Network/install.sh). The files come from
#     the installers' download cache in this release, or are downloaded
#     through core-update before the plan is shown (core-update is started for
#     that if it is down, with the network qubes it needs, and shut down
#     again); --check only lists them.
#     Moving Whonix workstations to core-tor and updating smartcard client
#     templates are left to you; the plan says how.
# Every file it would replace, and every configuration file it keeps although
# the release's differs, is saved as a unified diff before anything changes.
# It never runs the module installers and never creates, removes or
# reconfigures qubes, global prefs, other templates, keys, passwords, WiFi
# secrets, mail accounts or policy rules naming your own qubes.
#
# The rollback point: debian-core is shut down and thin-cloned into a halted
# holder qube, lq-rollback-debian-core, tagged liteqube-rollback, excluded from
# updates and backups, and prohibited from starting. The dom0 files, ~/bin
# scripts, policy file and features the plan touches are recorded before and
# after. --rollback copies debian-core back from the holder and reverts only
# what the upgrade changed and was not changed again since.
#
# State lives in ~/.liteqube-upgrade/. One rollback point at a time.

set -u
set -o pipefail

LQ_DIR="$(cd "$(dirname "${0}")" && pwd)"
STATE_ROOT="${HOME}/.liteqube-upgrade"
CURRENT="${STATE_ROOT}/current"
HELPER="${LQ_DIR}/.lib/upgrade.py"
HOLDER_TAG="liteqube-rollback"
HOLDER_FEATURE="liteqube-rollback-of"
HOLDER_PREFIX="lq-rollback-"
MODULES="1.Base 2.Network 3.USB 4.VPN 5.Storage 6.RDP 7.Audio 8.Print 9.Mail"

# shellcheck source=.lib/lib.sh
. "${LQ_DIR}/.lib/lib.sh"
# The engine takes qube names and the policy file from lib.sh.
export LQ_POLICYFILE VM_CORE VM_DVM VM_XORG VM_KEYS VM_USB VM_NET VM_TOR VM_VPN VM_VPN_U VM_ISCSI \
       VM_DECRYPT VM_UPDATE VM_RDP VM_AUDIO VM_PRINT VM_GETMAIL VM_SENDMAIL VM_FW_BASE \
       VM_FW_DVM VM_FW_NET VM_FW_TOR


### Helpers ###

die()
{
    message "ERROR: ${1}" >&2
    exit 1
}

confirm()
{
    [ x"${ASSUME_YES}" = x"true" ] && return 0
    _CONFIRM_ANSWER=""
    printf '%s [y/N] ' "${1}"
    read -r _CONFIRM_ANSWER || return 1
    [ x"${_CONFIRM_ANSWER}" = x"y" ] || [ x"${_CONFIRM_ANSWER}" = x"Y" ]
}

helper()
{
    python3 -I -u "${HELPER}" "$@"
}

vm_running()
{
    qvm-check --quiet --running "${1}" >/dev/null 2>&1 </dev/null
}

# lib.sh's vm_exists looks for directories under /var/lib/qubes; ask qubesd instead.
vm_exists()
{
    qvm-check --quiet "${1}" >/dev/null 2>&1 </dev/null
}

point_get()
{
    sed -n "s/^${1}=//p" "${POINT}/meta" 2>/dev/null | tail -n 1
}

point_set()
{
    echo "${1}=${2}" >> "${POINT}/meta"
}

is_holder()
{
    qvm-tags "${1}" list 2>/dev/null </dev/null | grep -x -- "${HOLDER_TAG}" >/dev/null
}

# Qubes whose volumes form the rollback point. The upgrade only writes into
# debian-core, and debian-core holds no user data.
anchor_vms()
{
    vm_exists "${VM_CORE}" && echo "${VM_CORE}"
}

# Volumes of a qube that persist across restarts (save_on_stop)
persistent_volumes()
{
    for _PV_VOL in root private ; do
        [ x"$(qvm-volume info "${1}:${_PV_VOL}" save_on_stop 2>/dev/null </dev/null)" = x"True" ] && echo "${_PV_VOL}"
    done
}

# Shut the given qubes down together
shutdown_vms()
{
    _SV_LIST=""
    for _SV_VM in "$@" ; do
        vm_running "${_SV_VM}" && _SV_LIST="${_SV_LIST} ${_SV_VM}"
    done
    [ -n "${_SV_LIST}" ] || return 0
    message "SHUTTING DOWN ${YELLOW}${_SV_LIST# }"
    # shellcheck disable=SC2086
    qvm-shutdown --quiet --wait --force ${_SV_LIST} </dev/null || die "could not shut down:${_SV_LIST}"
}

start_core()
{
    message "STARTING ${YELLOW}${VM_CORE}"
    qvm-start --quiet --skip-if-running "${VM_CORE}" </dev/null || die "could not start ${VM_CORE}"
}

snapshot_complete()
{
    [ -f "${1}/scope.json" ] && [ -f "${1}/files.json" ] && [ -f "${1}/features.json" ]
}


### Rollback point ###

require_no_point()
{
    [ -e "${CURRENT}" ] || return 0
    POINT="$(readlink -f "${CURRENT}")"
    die "a rollback point from $(point_get started) exists (status: $(point_get status)). Run --rollback or --finalize first."
}

load_point()
{
    [ -e "${CURRENT}" ] || die "no rollback point found in ${STATE_ROOT}"
    POINT="$(readlink -f "${CURRENT}")"
    [ -f "${POINT}/meta" ] || die "rollback point ${POINT} is incomplete (no meta file)"
}

holder_fail()
{
    message "ERROR: ${1}" >&2
    cancel_point
}

make_holders()
{
    for _MH_VM in $(anchor_vms) ; do
        _MH_HOLDER="${HOLDER_PREFIX}${_MH_VM}"
        # Not yet in the holders file, so cancel_point leaves a qube of that name alone.
        vm_exists "${_MH_HOLDER}" && holder_fail "${_MH_HOLDER} already exists. If no rollback point uses it, remove it by hand first."
        shutdown_vms "${_MH_VM}"
        point_set "uuid_${_MH_VM}" "$(qvm-prefs --get "${_MH_VM}" uuid 2>/dev/null </dev/null)"
        message "SAVING ${YELLOW}${_MH_VM}${PREFIX} AS ${YELLOW}${_MH_HOLDER}"
        # Record the holder before creating it, so a failure below can clean it up.
        echo "${_MH_VM} ${_MH_HOLDER}" >> "${POINT}/holders"
        qvm-clone --quiet "${_MH_VM}" "${_MH_HOLDER}" </dev/null || holder_fail "qvm-clone ${_MH_VM} failed"
        qvm-tags "${_MH_HOLDER}" add "${HOLDER_TAG}" >/dev/null </dev/null || holder_fail "could not tag ${_MH_HOLDER}"
        qvm-features "${_MH_HOLDER}" "${HOLDER_FEATURE}" "${_MH_VM}" </dev/null || holder_fail "could not mark ${_MH_HOLDER}"
        # Nothing may start the holder: 3.USB's installer, for one, starts every template.
        qvm-features "${_MH_HOLDER}" prohibit-start "Liteqube rollback point of ${_MH_VM}" </dev/null || holder_fail "could not protect ${_MH_HOLDER}"
        qvm-features "${_MH_HOLDER}" skip-update 1 </dev/null || holder_fail "could not exclude ${_MH_HOLDER} from updates"
        qvm-prefs --quiet --set "${_MH_HOLDER}" include_in_backups False </dev/null || message "COULD NOT EXCLUDE ${YELLOW}${_MH_HOLDER}${PREFIX} FROM BACKUPS"
        qvm-prefs --quiet --set "${_MH_HOLDER}" autostart False 2>/dev/null </dev/null || true
        for _MH_VOL in $(persistent_volumes "${_MH_VM}") ; do
            echo "${_MH_VM} ${_MH_VOL} ${_MH_HOLDER}" >> "${POINT}/volumes"
        done
    done
    [ -s "${POINT}/volumes" ] || holder_fail "no volumes recorded for the rollback point"
}

# Returns non-zero if a listed holder is still there afterwards.
remove_holders()
{
    [ -f "${POINT}/holders" ] || return 0
    _RH_LEFT=""
    while read -r _RH_VM _RH_HOLDER ; do
        vm_exists "${_RH_HOLDER}" || continue
        if ! is_holder "${_RH_HOLDER}" ; then
            message "NOT REMOVING ${YELLOW}${_RH_HOLDER}${PREFIX}: it lacks the ${HOLDER_TAG} tag."
            echo "A run that died while creating it leaves it like that. Check it, remove it with"
            echo "qvm-remove ${_RH_HOLDER} if it is not yours, then run this again."
            _RH_LEFT="${_RH_LEFT} ${_RH_HOLDER}"
            continue
        fi
        message "REMOVING ${YELLOW}${_RH_HOLDER}"
        qvm-shutdown --quiet --wait --force "${_RH_HOLDER}" >/dev/null 2>&1 </dev/null || true
        qvm-remove --force "${_RH_HOLDER}" </dev/null || { message "COULD NOT REMOVE ${YELLOW}${_RH_HOLDER}" ; _RH_LEFT="${_RH_LEFT} ${_RH_HOLDER}" ; }
    done < "${POINT}/holders"
    [ -z "${_RH_LEFT}" ]
}


### Rollback ###

do_rollback()
{
    load_point
    _RB_STATUS="$(point_get status)"
    case "${_RB_STATUS}" in
        rolled-back) die "this rollback point was already rolled back; run --finalize to delete it" ;;
        finalized)   die "this rollback point was finalized" ;;
    esac
    if [ ! -s "${POINT}/volumes" ] || ! snapshot_complete "${POINT}/pre" ; then
        die "the upgrade stopped before changing anything (status: ${_RB_STATUS}). Run --finalize to delete the rollback holder."
    fi
    # An upgrade that died without its post-upgrade snapshot (power loss, a
    # killed run) gets one built from the plan, not taken from the system now:
    # that would count your edits since as the upgrade's, and revert them.
    if ! snapshot_complete "${POINT}/post" ; then
        message "THE POST-UPGRADE SNAPSHOT IS MISSING: USING WHAT THE PLAN WRITES INSTEAD"
        echo "Only items that still hold exactly what the upgrade writes are reverted."
        helper expected-snapshot "${POINT}/post" "${POINT}/state.json" "${POINT}/pre" </dev/null \
            || die "could not build the post-upgrade snapshot from the plan"
    fi

    message "ROLLBACK PLAN (upgrade of $(point_get started))"
    while read -r _RB_VM _RB_VOL _RB_HOLDER ; do
        echo "will restore ${_RB_VM}:${_RB_VOL} from ${_RB_HOLDER}"
    done < "${POINT}/volumes"
    helper rollback "${POINT}/pre" "${POINT}/post" </dev/null
    _RB_PLAN=$?
    case "${_RB_PLAN}" in
        0) ;;
        3) message "Items marked conflict were changed again after the upgrade; they are left as they are." ;;
        *) die "could not compute the rollback plan (exit ${_RB_PLAN})" ;;
    esac
    echo
    echo "Template updates installed in ${VM_CORE} since the upgrade are undone too."
    echo "${VM_CORE} will be shut down; other qubes keep running until you restart them."
    confirm "Roll back?" || die "rollback cancelled, nothing changed"

    shutdown_vms "${VM_CORE}"
    trap '' INT TERM HUP
    while read -r _RB_VM _RB_VOL _RB_HOLDER ; do
        message "RESTORING ${YELLOW}${_RB_VM}:${_RB_VOL}"
        helper restore-volume "${_RB_HOLDER}" "${_RB_VM}" "${_RB_VOL}" "$(point_get "uuid_${_RB_VM}")" </dev/null \
            || die "restoring ${_RB_VM}:${_RB_VOL} failed; nothing after it was changed. Fix it and rerun --rollback."
    done < "${POINT}/volumes"
    helper rollback "${POINT}/pre" "${POINT}/post" --apply --force </dev/null
    _RB_APPLY=$?
    trap - INT TERM HUP

    if [ ${_RB_APPLY} -ne 0 ] ; then
        point_set status rollback-incomplete
        message "${VM_CORE} IS RESTORED, BUT SOME FILES OR FEATURES WERE NOT (see FAILED lines). Fix the cause and rerun --rollback."
        return 1
    fi
    point_set status rolled-back
    point_set rolled_back "$(date '+%F %T')"
    message "ROLLED BACK. Restart the Liteqube qubes (or reboot) to run the restored ${VM_CORE}."
    echo "Their files managed by Liteqube follow ${VM_CORE} at their next start. If a qube reports"
    echo "quarantined files, look in its /rw/QUARANTINE: nothing there is deleted."
    echo "Then run ./upgrade.sh --finalize to delete the rollback holder."
}


### Finalize, status, try-usb ###

do_finalize()
{
    load_point
    echo "Rollback point: $(point_get started), status $(point_get status)"
    case "$(point_get status)" in
        upgraded)
            echo "Finalizing keeps the upgrade. After this, it can no longer be rolled back." ;;
        upgrading|failed|rollback-incomplete)
            echo "WARNING: the upgrade or its rollback did not complete. Finalizing deletes the"
            echo "only copy of the old ${VM_CORE}. Consider ./upgrade.sh --rollback instead." ;;
    esac
    [ -f "${POINT}/holders" ] && cut -d' ' -f2 "${POINT}/holders" | sed 's/^/will remove holder /'
    confirm "Finalize?" || die "finalize cancelled, nothing changed"
    remove_holders || die "a holder is still there; nothing else changed"
    point_set status finalized
    point_set finalized "$(date '+%F %T')"
    rm -f "${CURRENT}"
    message "FINALIZED. The records (plan, logs, saved dom0 files) stay in ${POINT}"
}

do_status()
{
    if [ ! -e "${CURRENT}" ] ; then
        echo "No rollback point."
        return 0
    fi
    load_point
    echo "Rollback point: ${POINT}"
    echo "Started:        $(point_get started)"
    echo "Status:         $(point_get status)"
    echo "Modules:        $(point_get modules)"
    [ -f "${POINT}/holders" ] && echo "Holders:        $(cut -d' ' -f2 "${POINT}/holders" | tr '\n' ' ')"
    return 0
}

do_try_usb()
{
    load_point
    [ x"$(point_get status)" = x"upgraded" ] || die "--try-usb is for a completed upgrade (status: $(point_get status))"
    vm_exists "${VM_USB}" || die "${VM_USB} does not exist"
    # The answer must come from the keyboard; without a terminal there is no telling.
    { : < /dev/tty ; } 2>/dev/null || die "--try-usb must run in a terminal"
    if _TU_USERS="$(helper usb-users "${VM_USB}" </dev/null)" ; then
        [ -z "${_TU_USERS}" ] || die "these ${VM_USB} devices are in use by other qubes; unmount and detach them first:${ENTER}${_TU_USERS}"
    else
        echo "Could not check which USB devices other qubes use; detach USB storage by hand first."
    fi
    echo "This restarts ${VM_USB} from the upgraded ${VM_CORE}; every USB device disconnects for"
    echo "a moment. If your USB keyboard and mouse stop working, just wait: without an answer"
    echo "within 90 seconds, or if ${VM_USB} does not start, the upgrade is rolled back"
    echo "automatically and ${VM_USB} is restarted from the old ${VM_CORE}."
    confirm "Restart ${VM_USB} now?" || die "cancelled, nothing changed"
    shutdown_vms "${VM_USB}"
    if ! qvm-start --quiet "${VM_USB}" </dev/null || ! vm_running "${VM_USB}" ; then
        message "${VM_USB} DID NOT START FROM THE UPGRADED ${VM_CORE}: ROLLING BACK"
        try_usb_rollback
        return $?
    fi
    read -r -t 90 -p "Press Enter within 90 seconds if keyboard and mouse work: " _TU_ANSWER < /dev/tty
    # Only a timeout (status above 128) means no input; Enter or Ctrl-D came from a keyboard.
    if [ $? -le 128 ] ; then
        message "GOOD: input works with the upgraded ${VM_USB}."
        return 0
    fi
    echo
    message "NO ANSWER WITHIN 90 SECONDS: ROLLING BACK"
    try_usb_rollback
}

# Returns 2 when the rollback worked: the upgrade was undone for lack of input.
try_usb_rollback()
{
    ASSUME_YES="true"
    _TU_RC=0
    ( do_rollback ) || _TU_RC=$?
    if [ ${_TU_RC} -ne 0 ] && [ x"$(point_get status)" = x"rollback-incomplete" ] ; then
        message "${VM_CORE} IS RESTORED, BUT SOME DOM0 FILES OR FEATURES WERE NOT; rerun ./upgrade.sh --rollback"
    elif [ ${_TU_RC} -ne 0 ] ; then
        message "THE ROLLBACK DID NOT COMPLETE (see above); ${VM_CORE} MAY STILL BE THE UPGRADED ONE."
        echo "Without a USB keyboard: reboot, and in the GRUB menu press e, remove"
        echo "rd.qubes.hide_all_usb from the dom0 kernel line, add qubes.skip_autostart, boot with"
        echo "Ctrl-X, log in with the keyboard plugged in, and run ./upgrade.sh --rollback --yes here."
    fi
    shutdown_vms "${VM_USB}"
    qvm-start --quiet "${VM_USB}" </dev/null || message "COULD NOT START ${YELLOW}${VM_USB}"
    [ ${_TU_RC} -eq 0 ] && return 2
    return ${_TU_RC}
}


### Preflight (read-only) ###

preflight()
{
    [ -r /etc/qubes-release ] && command -v qvm-ls >/dev/null 2>&1 || die "this must run in dom0"
    grep -q 'release 4\.[34]' /etc/qubes-release || die "Qubes OS 4.3 or 4.4 is required, found: $(cat /etc/qubes-release)"
    python3 -I -c 'import qubesadmin' 2>/dev/null || die "python3 with qubesadmin is required in dom0"
    command -v qubes-policy-lint >/dev/null 2>&1 || die "qubes-policy-lint is missing; the upgrade will not edit policy files without it"
    command -v flock >/dev/null 2>&1 || die "flock is missing"
    [ -r "${HELPER}" ] || die "${HELPER} is missing; is the release unpacked completely?"
    for _PF_MODULE in ${MODULES} ; do
        [ -d "${LQ_DIR}/${_PF_MODULE}" ] || die "${_PF_MODULE} is missing from this release"
    done
    vm_exists "${VM_CORE}" || die "${VM_CORE} not found: no Liteqube installed under the names in .lib/lib.sh"
    if [ ! -f "${LQ_POLICYFILE}" ] && [ ! -f /etc/qubes/policy.d/50-config-liteqube.policy ] && \
       ! ls /etc/qubes-rpc/policy/liteqube.* >/dev/null 2>&1 ; then
        die "no Liteqube policy found in dom0: Liteqube does not look installed"
    fi
    vm_running "${VM_CORE}" && die "${VM_CORE} is running (maybe updating); let it finish, shut it down and rerun"

    _PF_OS="$(qvm-features "${VM_CORE}" os-distribution 2>/dev/null </dev/null) $(qvm-features "${VM_CORE}" os-version 2>/dev/null </dev/null)"
    case "${_PF_OS}" in
        "debian 13"*) ;;
        "debian "[0-9]*) die "${VM_CORE} reports ${_PF_OS}; this release needs Debian 13. Upgrade the template or reinstall." ;;
        *) WARNINGS="${WARNINGS}${ENTER}  ${VM_CORE} does not report its Debian version (features os-distribution/os-version); assuming 13" ;;
    esac

    for _PF_VM in $(anchor_vms) ; do
        vm_exists "${HOLDER_PREFIX}${_PF_VM}" && die "${HOLDER_PREFIX}${_PF_VM} exists without a rollback point. Check it and remove it by hand."
        for _PF_VOL in $(persistent_volumes "${_PF_VM}") ; do
            read -r _PF_POOL _PF_DRIVER _PF_DATA _PF_META _PF_FREE _PF_USED _PF_DIRTY \
                <<< "$(helper pool-info "${_PF_VM}" "${_PF_VOL}" 2>/dev/null </dev/null)"
            case "${_PF_DRIVER:-}" in
                lvm_thin|file-reflink) ;;
                *) die "${_PF_VM}:${_PF_VOL} is in pool '${_PF_POOL:-?}' with driver '${_PF_DRIVER:-?}'; only lvm_thin and file-reflink pools can be cloned cheaply" ;;
            esac
            # A crashed session would be resumed by debian-core but not be in the holder.
            case "${_PF_DIRTY:-?}" in
                yes) die "${_PF_VM}:${_PF_VOL} holds a session that crashed. Start ${_PF_VM}, shut it down cleanly, then rerun." ;;
                no) ;;
                *) WARNINGS="${WARNINGS}${ENTER}  could not tell whether ${_PF_VM}:${_PF_VOL} was shut down cleanly; if dom0 crashed while it ran, start and stop it first" ;;
            esac
            case "${_PF_DATA:-?}" in
                [0-9]*) [ "${_PF_DATA}" -lt 90 ] || die "pool ${_PF_POOL} is ${_PF_DATA}% full; free some space first" ;;
                *) WARNINGS="${WARNINGS}${ENTER}  could not tell how full pool ${_PF_POOL} is; make sure it has room" ;;
            esac
            case "${_PF_META:-?}" in
                [0-9]*) [ "${_PF_META}" -lt 80 ] || die "the metadata of pool ${_PF_POOL} is ${_PF_META}% full; fix that first" ;;
            esac
            # Without reflink support a clone is a full copy, and a rollback makes another.
            case "${_PF_FREE:-?}${_PF_USED:-?}" in
                *[!0-9]*) WARNINGS="${WARNINGS}${ENTER}  could not compare the size of ${_PF_VM}:${_PF_VOL} with the free space in pool ${_PF_POOL}" ;;
                *) [ "${_PF_FREE}" -gt $(( _PF_USED * 2 )) ] || die "pool ${_PF_POOL} has $(( _PF_FREE / 1048576 )) MiB free; the rollback point for ${_PF_VM}:${_PF_VOL} may need up to $(( _PF_USED * 2 / 1048576 )) MiB" ;;
            esac
        done
    done
    return 0
}


### Check and upgrade ###

do_check()
{
    require_no_point
    WARNINGS=""
    preflight
    _CK_DIR="$(mktemp -d)" || die "could not create a temporary directory"
    trap 'rm -rf "${_CK_DIR}" ; vm_running "${VM_CORE}" && qvm-shutdown --quiet --wait --force "${VM_CORE}" </dev/null' EXIT
    # exit from a trap runs the EXIT trap, so Ctrl-C also shuts debian-core down
    trap 'exit 130' INT TERM HUP
    helper detect "${_CK_DIR}/state.json" || die "detection failed"
    [ -z "${WARNINGS}" ] || echo "Warnings:${WARNINGS}"
    start_core
    helper detect-core "${_CK_DIR}/state.json" </dev/null || die "could not read ${VM_CORE}"
    echo
    message "WHAT THE UPGRADE WOULD CHANGE"
    # The plan writes its diff next to the state; keep it after the temporary directory goes.
    helper plan "${_CK_DIR}/state.json" </dev/null | sed "s|${_CK_DIR}/plan.diff|${STATE_ROOT}/check.diff|"
    [ "${PIPESTATUS[0]}" -eq 0 ] || die "could not work out the plan"
    cp "${_CK_DIR}/plan.diff" "${STATE_ROOT}/check.diff" || die "could not save ${STATE_ROOT}/check.diff"
    echo
    message "NOTHING WAS CHANGED."
}

on_interrupt()
{
    trap '' INT TERM HUP
    point_set status failed
    echo
    message "INTERRUPTED. Recording the state so --rollback can undo exactly what was done."
    vm_running "${VM_CORE}" && qvm-shutdown --quiet --wait --force "${VM_CORE}" </dev/null
    snapshot_complete "${POINT}/post" || helper snapshot "${POINT}/post" "${POINT}/state.json" </dev/null
    message "Run ./upgrade.sh --rollback to undo the upgrade."
    exit 130
}

cancel_point()
{
    trap '' INT TERM HUP
    echo
    shutdown_vms "${VM_CORE}"
    if remove_holders ; then
        rm -f "${CURRENT}"
        rm -rf "${POINT}"
        die "upgrade cancelled; the rollback holder was removed and nothing was changed"
    fi
    point_set status cancelled
    die "upgrade cancelled and nothing was changed, but the holder could not be removed; run --finalize"
}

do_upgrade()
{
    require_no_point
    WARNINGS=""
    preflight
    _UP_TMP="$(mktemp -d)" || die "could not create a temporary directory"
    trap 'rm -rf "${_UP_TMP}"' EXIT
    helper detect "${_UP_TMP}/state.json" || die "detection failed"
    [ -z "${WARNINGS}" ] || echo "Warnings:${WARNINGS}"
    echo
    echo "Next: ${VM_CORE} is cloned into ${HOLDER_PREFIX}${VM_CORE} as the rollback point, then"
    echo "started to work out the exact changes, which you confirm before anything is written."
    echo "Files the installers download, pinned by sha256, that this release's download cache lacks"
    echo "are fetched through ${VM_UPDATE} first; if ${VM_UPDATE} is down, it is started for that and"
    echo "shut down again."
    confirm "Continue?" || die "upgrade cancelled, nothing changed"

    POINT="${STATE_ROOT}/$(date '+%Y%m%d-%H%M%S')"
    mkdir "${POINT}" || die "could not create ${POINT}"
    mv "${_UP_TMP}/state.json" "${POINT}/state.json" || die "could not move the detection results"
    point_set started "$(date '+%F %T')"
    point_set release "${LQ_DIR}"
    point_set status preparing
    ln -sfn "${POINT}" "${CURRENT}" || die "could not create ${CURRENT}"

    # Creating the holder is not interrupted halfway (Ctrl-C there could leave
    # an untagged clone). From then until the apply, Ctrl-C cancels cleanly.
    trap '' INT TERM HUP
    make_holders
    trap cancel_point INT TERM HUP
    start_core
    helper detect-core "${POINT}/state.json" </dev/null || cancel_point
    echo
    message "THE UPGRADE WILL MAKE THESE CHANGES"
    helper plan "${POINT}/state.json" --fetch </dev/null | tee -i "${POINT}/plan.txt"
    [ "${PIPESTATUS[0]}" -eq 0 ] || { message "COULD NOT WORK OUT THE PLAN" ; cancel_point ; }
    point_set modules "$(python3 -I -c 'import json,sys; print(" ".join(json.load(open(sys.argv[1]))["detect"]["modules"]))' "${POINT}/state.json")"
    echo
    confirm "Apply these changes?" || cancel_point

    message "RECORDING THE PRE-UPGRADE STATE"
    helper snapshot "${POINT}/pre" "${POINT}/state.json" </dev/null || cancel_point
    point_set status upgrading
    trap on_interrupt INT TERM HUP
    helper apply "${POINT}/state.json" </dev/null 2>&1 | tee -i "${POINT}/apply.log"
    _UP_RC=${PIPESTATUS[0]}
    trap '' INT TERM HUP
    shutdown_vms "${VM_CORE}"
    message "RECORDING THE POST-UPGRADE STATE"
    helper snapshot "${POINT}/post" "${POINT}/state.json" </dev/null || message "COULD NOT RECORD THE POST-UPGRADE STATE; --rollback will build it from the plan"
    trap - INT TERM HUP
    snapshot_complete "${POINT}/post" && helper changes "${POINT}/pre" "${POINT}/post" > "${POINT}/changes"

    if [ ${_UP_RC} -ne 0 ] ; then
        point_set status failed
        message "THE UPGRADE FAILED, see ${POINT}/apply.log"
        if confirm "Roll back now?" ; then
            do_rollback
        else
            message "Not rolled back. Run ./upgrade.sh --rollback later to undo."
        fi
        exit 1
    fi
    point_set status upgraded
    _UP_TOR_NOTE=""
    if python3 -I -c 'import json,sys; sys.exit(0 if json.load(open(sys.argv[1]))["plan"].get("tor_kernel") else 1)' \
            "${POINT}/state.json" 2>/dev/null ; then
        _UP_TOR_NOTE="
     The Tor unikernel image was replaced: its qube runs it only after a restart
     (the note above says how)."
    fi
    if python3 -I -c 'import json,sys; sys.exit(0 if json.load(open(sys.argv[1]))["plan"].get("firewall_kernel") else 1)' \
            "${POINT}/state.json" 2>/dev/null ; then
        _UP_TOR_NOTE="${_UP_TOR_NOTE}
     The FIREWALL image was replaced: ${VM_FW_NET} runs it only after a restart, and
     nothing behind it has network meanwhile. So reboot, before --finalize."
    fi
    message "UPGRADED. The plan is in ${POINT}/plan.txt, the replaced files' diff in ${POINT}/plan.diff"
    cat <<EOF
Test before you reboot:
  1. ./upgrade.sh --try-usb   restarts ${VM_USB} from the new template and rolls back by
                              itself if you lose USB keyboard and mouse.
  2. Restart the other Liteqube qubes one by one (network qubes last), or reboot.${_UP_TOR_NOTE}
  3. ./upgrade.sh --finalize to keep the upgrade, or ./upgrade.sh --rollback to undo it.
If you reboot and have no keyboard: in the GRUB menu press e, remove rd.qubes.hide_all_usb
from the dom0 kernel line and add qubes.skip_autostart, boot with Ctrl-X, log in, and run
./upgrade.sh --rollback --yes from this release folder.
EOF

    _UP_RULES="$(helper rules-left-out "${POINT}/state.json")" || _UP_RULES="(could not be read, see ${POINT}/plan.txt)"
    if [ -n "${_UP_RULES}" ] ; then
        echo
        message "WARNING: THESE POLICY RULES OF THIS RELEASE WERE NOT ADDED"
        cat <<EOF
${_UP_RULES}
Your own rules might already decide these calls, so the upgrade left them alone;
${POINT}/plan.txt says why for each. If your rules don't allow them, what needs them
does not work: add the lines above to ${LQ_POLICYFILE} then.
EOF
    fi
}


### Main ###

ASSUME_YES="false"
ACTION="upgrade"
while [ $# -gt 0 ] ; do
    case "${1}" in
        --check)    ACTION="check" ;;
        --rollback) ACTION="rollback" ;;
        --finalize) ACTION="finalize" ;;
        --status)   ACTION="status" ;;
        --try-usb)  ACTION="try-usb" ;;
        --yes)      ASSUME_YES="true" ;;
        -h|--help)  sed -n '2,/^$/s/^# \{0,1\}//p' "${0}" ; exit 0 ;;
        *)          die "unknown option: ${1} (see --help)" ;;
    esac
    shift
done
case "${ACTION}" in
    rollback) ;;
    *) [ x"${ASSUME_YES}" = x"false" ] || die "--yes only works with --rollback" ;;
esac
[ "$(id -u)" != "0" ] || die "run this as your normal dom0 user, not as root"

mkdir -p "${STATE_ROOT}" || die "could not create ${STATE_ROOT}"
exec 9> "${STATE_ROOT}/lock"
flock -n 9 || die "another upgrade.sh is running"

case "${ACTION}" in
    check)    do_check ;;
    upgrade)  do_upgrade ;;
    rollback) do_rollback ;;
    finalize) do_finalize ;;
    status)   do_status ;;
    try-usb)  do_try_usb ;;
esac
