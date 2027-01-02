#!/bin/bash
# Liteqube's pull requests 79, 80, 81, 83, 86, 87 and 88 together, in the dom0 of a test computer, as the
# normal user, after "whole44.sh start keep" and before "whole44.sh back":
#   ./drafts.sh check     only looks whether it can start. Changes nothing
#   ./drafts.sh start     everything below, by itself, detached, two to four hours
#   ./drafts.sh status    how far it is
# The log is ~/drafts.log. Its last line is ALL PASSED, or how many checks failed. Details are in ~/lq-drafts-logs.
#
# 1. upgrades the installed Liteqube to the one with these pull requests, goes back, and upgrades again (87, 88)
# 2. removes one part after the other with remove.sh, and at the end all of it (79, 81)
# 3. installs it again from packages (83, 86). On the way 3.USB breaks off and is undone (80)
# Liteqube stays installed then. whole44.sh's guard stands in front of Qubes' commands here, too, and its "back"
# brings it back to where it was before.
set -u
HERE="$(dirname "$(realpath "$0")")"
WHOLE="${HOME}/lq-whole"                # what whole44.sh left: its guard, and the names of the qubes that aren't ours
DIR="${HOME}/lq-drafts"
LOGS="${HOME}/lq-drafts-logs"
RELEASE="${DIR}/liteqube"
CONF="${HOME}/.config/liteqube.conf"
# Files of Qubes' own that the installers change. whole44.sh back wants them as it left them
SHARED="/etc/dnf/dnf.conf /etc/yum.repos.d/qubes-dom0.repo /etc/qubes/policy.d/50-config-input.policy
        /etc/qubes/policy.d/50-config-u2f.policy /etc/qubes/policy.d/50-config-updates.policy"
ONLINE="https://www.qubes-os.org/"
TOR="https://check.torproject.org/api/ip"
export TERM="${TERM:-xterm}"
PLAIN_PATH="${PATH}"
FAILED=0

say() { echo ; echo "#### $* ($(date +%T))" ; }
bad() { echo "FAILED  $*" ; FAILED=$(( FAILED + 1 )) ; }
# check WHAT COMMAND...: the command has to succeed, its output only shows when it doesn't
check()
{
    local WHAT="$1" OUT
    shift
    if OUT="$("$@" 2>&1 </dev/null)" ; then echo "ok      ${WHAT}" ; return 0 ; fi
    bad "${WHAT}"
    tail -n 20 <<< "${OUT}" | cut -c1-300 | sed 's/^/            /'
    return 1
}
until_ok()
{
    local END=$(( SECONDS + $1 ))
    shift
    until "$@" ; do [ "${SECONDS}" -lt "${END}" ] || return 1 ; sleep 5 ; done
}
exists() { qvm-check -q "$1" >/dev/null 2>&1 </dev/null ; }
up() { qvm-check -q --running "$1" >/dev/null 2>&1 </dev/null ; }
in_qube() { timeout "${T:-60}" qvm-run -p --no-gui -u root "$1" "$2" </dev/null ; }
# Liteqube's own qubes, and those that these tests make. No other qube is ever started or shut down here
LITEQUBE='^(debian-core|gui-core|gui-dvm|fw-(base|dvm|net|tor)|lq-(try|old|rollback)-.*|core-(dvm|xorg|keys|net|tor|tor-u|update|usb|vpn|vpn-u|iscsi|decrypt|rdp|print|getmail|sendmail|sound|control))$'
# those that are there, all or the running ones
ours() { qvm-ls --raw-data --fields NAME,STATE </dev/null | grep -v '^dom0|' | grep -E "${1:-}\$" | cut -d'|' -f1 | grep -E "${LITEQUBE}" | grep -vxFf "${WHOLE}/foreign" ; }
free_disk() { df --output=avail -BG /var/lib/qubes | tail -n 1 | tr -dc 0-9 ; }

can_start()
{
    say "Can it start?"
    check "a normal user with sudo" eval '[ "$(id -u)" -ne 0 ] && sudo -n true'
    check "the release is the right one" eval '(cd "${HERE}" && sha256sum -c SHA256SUMS)'
    check "whole44.sh has installed Liteqube and kept it" eval '[ -s "${WHOLE}/foreign" ] && [ -x "${WHOLE}/guard.py" ] && [ -d "${WHOLE}/liteqube" ]'
    check "whole44.sh isn't running any more" eval '! pgrep -u "$(id -u)" -f "whole44.sh run"'
    check "its installation is there" eval 'for Q in debian-core core-keys core-net core-tor fw-net core-update core-usb lq-try-old lq-try-app ; do exists "${Q}" || { echo "no ${Q}" ; exit 1 ; } ; done'
    check "no upgrade is waiting for --finalize, and no part is half installed" eval '! ls -d ~/.liteqube-upgrade/current ~/.liteqube-unfinished'
    check "nothing is left of an earlier run" eval '[ ! -e "${DIR}" ]'
    check "enough room: 25 GiB (there are $(free_disk))" [ "$(free_disk)" -ge 25 ]
    [ "${FAILED}" = 0 ]
}

# run NAME ANSWERS COMMAND...: with the guard in front of Qubes' commands. "ask" as ANSWERS: install.sh's and
# remove.sh's questions get a yes. Else the lines to type
run()
{
    local NAME="$1" ANSWERS="$2" BEGIN="${SECONDS}" RESULT
    shift 2
    (
        if [ "${ANSWERS}" = ask ] ; then
            read()
            {
                case "$*" in
                    INPUT) ;;
                    *"Go on?"*|*"Undo "*) ANSWER=y ;;
                    *) builtin read "$@" ;;
                esac
            }
            export -f read
            ANSWERS=""
        fi
        export PATH="${DIR}/bin:${PLAIN_PATH}"
        cd "${RELEASE}" || exit 1
        if [ -z "${ANSWERS}" ] ; then exec timeout -k 60 7200 "$@" </dev/null ; fi
        printf "${ANSWERS}" | timeout -k 60 7200 "$@"
    ) > "${LOGS}/${NAME}.log" 2>&1
    RESULT=$?
    echo "        ${NAME}: $(( (SECONDS - BEGIN) / 60 )) minutes, ended with ${RESULT}"
    return "${RESULT}"
}
end_of() { tail -n 15 "${LOGS}/$1.log" | cut -c1-300 | sed 's/^/            /' ; }
upgrade() { run "$1" "$2" ./upgrade.sh "${@:3}" ; }

prepare()
{
    say "Unpacking the release, with the settings and files of the installed one"
    mkdir -p "${DIR}/bin" "${RELEASE}" && rm -rf "${LOGS}" && mkdir "${LOGS}" || return 1
    cp "${WHOLE}/foreign" "${DIR}/" || return 1
    # upgrade.sh and the test of remove.sh read with these two as well
    sed 's/^SUDO = "sh /SUDO = "sh lvs grep /' "${WHOLE}/guard.py" > "${DIR}/guard.py" && chmod +x "${DIR}/guard.py" || return 1
    grep -q '^SUDO = "sh lvs grep ' "${DIR}/guard.py" || return 1
    local LINK
    for LINK in "${WHOLE}"/bin/* ; do ln -s ../guard.py "${DIR}/bin/${LINK##*/}" ; done
    : > "${DIR}/guard.log"
    local FILE
    mkdir "${DIR}/shared" || return 1
    for FILE in ${SHARED} ; do ! sudo test -e "${FILE}" || sudo cp -p "${FILE}" "${DIR}/shared/" || return 1 ; done
    tar -C "${RELEASE}" --strip-components=1 -xzf "${HERE}/liteqube.tar.gz" || return 1
    cp -R "${WHOLE}/liteqube/4.VPN/files.ssh" "${WHOLE}/liteqube/4.VPN/files.ovpn" "${WHOLE}/liteqube/4.VPN/files.wg" "${RELEASE}/4.VPN/" &&
        cp -R "${WHOLE}/liteqube/5.Storage/files/open-iscsi" "${RELEASE}/5.Storage/files/" || return 1
    # remove.sh makes lq-try-old the qube for the network and for updates again, as it would sys-firewall and sys-whonix
    cp "${CONF}" "${DIR}/liteqube.conf" && sed -i 's/^SYS_WHONIX=.*/SYS_WHONIX="lq-try-old"/' "${CONF}" &&
        qvm-prefs lq-try-old provides_network True </dev/null
}

# ---- looking at it -------------------------------------------------------------------------------------------

packages() { in_qube debian-core "dpkg-query -W -f='\${db:Status-Status} \${Package}\n' 'liteqube-*'" | sed -n 's/^installed //p' | grep -vx liteqube-no-cpp | sort ; }
# files NAME: all files in debian-core and dom0 that an upgrade may touch
files()
{
    local FIND='find $DIRS -xdev \( -type f ! -name hosts ! -name hostname ! -name resolv.conf -printf "%m %u:%g " -exec sha256sum {} \; -o -type l -printf "%p -> %l\n" \)'
    qvm-start -q --skip-if-running debian-core </dev/null
    { T=900 in_qube debian-core "DIRS='/etc /root /usr /opt /var/lib/dpkg' ; ${FIND}"
      sudo sh -c "DIRS='/etc/qubes /etc/qubes-rpc ${HOME}/bin /var/lib/qubes/vm-kernels' ; ${FIND}" ; } | grep -v -e ' /etc/ld.so.cache$' -e '^/etc/resolv.conf ' | sort -k 4 > "${DIR}/$1"
    qvm-shutdown --wait debian-core </dev/null
    [ "$(wc -l < "${DIR}/$1")" -gt 10000 ]
}
app() { in_qube lq-try-app "$1" ; }
behind() { qvm-shutdown --wait --timeout 60 lq-try-app </dev/null ; qvm-prefs lq-try-app netvm "$1" </dev/null && qvm-start -q lq-try-app </dev/null ; }
# All of Liteqube's qubes start anew: do they come up, does a service fail, is a file in quarantine, is there network?
look()
{
    local LINE Q
    say "Restarting Liteqube's qubes and looking at them: $1"
    behind '' >/dev/null 2>&1
    # shellcheck disable=SC2046
    qvm-shutdown --wait --force --timeout 90 $(ours Running) </dev/null
    for Q in $(ours Running) ; do qvm-kill "${Q}" </dev/null ; done
    for Q in $(ours) ; do
        [ "$(qvm-prefs "${Q}" autostart 2>/dev/null </dev/null)" != True ] || qvm-start -q --skip-if-running "${Q}" </dev/null
    done
    sleep 30
    while IFS= read -r LINE ; do
        # the older qubes were shut down by hand before this
        Q="$(sed -n 's/^FAILED  \(.*\) came up with the computer$/\1/p' <<< "${LINE}")"
        [ -z "${Q}" ] || ! grep -qx "${Q}" "${WHOLE}/foreign" || LINE="note    ${Q} is off"
        echo "${LINE}"
        [[ "${LINE}" != FAILED* ]] || FAILED=$(( FAILED + 1 ))
    done < <(cd "${RELEASE}" && PATH="${DIR}/bin:${PLAIN_PATH}" timeout 3600 test/after-install.sh 2>&1 </dev/null)
    check "a qube behind fw-net reaches the internet" eval "behind fw-net && until_ok 90 app 'curl -sSf -m 20 -o /dev/null ${ONLINE}'"
    check "a qube behind core-tor goes through Tor" eval "behind core-tor && until_ok 300 eval \"app 'curl -sSf -m 40 ${TOR}' | grep 'IsTor.:true'\""
    behind '' >/dev/null 2>&1
}

# ---- the three steps -----------------------------------------------------------------------------------------

upgrades()
{
    local DROPPED
    say "1. The upgrade"
    files before || { bad "could not list the files" ; return 1 ; }
    upgrade upgrade-check '' --check || { bad "upgrade.sh --check" ; end_of upgrade-check ; return 1 ; }
    sed -n '/WHAT THE UPGRADE WOULD CHANGE/,$p' "${LOGS}/upgrade-check.log" | cut -c1-200 | head -n 60
    upgrade upgrade 'y\ny\n' || { bad "the upgrade" ; end_of upgrade ; return 1 ; }
    qvm-start -q --skip-if-running debian-core </dev/null
    packages > "${DIR}/packages.upgraded"
    echo "        Liteqube's packages now:" $(cat "${DIR}/packages.upgraded")
    check "Liteqube's files are packages now" grep -qx liteqube-base "${DIR}/packages.upgraded"
    DROPPED="$(cat "${RELEASE}"/*/default*/removed | xargs)"
    check "files that the release doesn't have any more are gone" eval '[ -z "$(in_qube debian-core "ls '"${DROPPED}"' 2>/dev/null")" ]'
    check "no second copy of a setting gets into the qubes" eval '[ -z "$(in_qube debian-core "find /etc/protect -name \"*.dpkg-*\"")" ]'
    qvm-shutdown --wait debian-core </dev/null
    look "after the upgrade"

    say "Going back"
    upgrade upgrade-rollback 'y\n' --rollback || { bad "upgrade.sh --rollback" ; end_of upgrade-rollback ; return 1 ; }
    files after
    check "all files are as before the upgrade" diff "${DIR}/before" "${DIR}/after" || diff "${DIR}/before" "${DIR}/after" > "${LOGS}/rollback.diff"
    upgrade upgrade-finalize 'y\n' --finalize || bad "upgrade.sh --finalize after the rollback"
    look "after going back"

    say "Upgrading again, to keep it"
    upgrade upgrade-again 'y\ny\n' && upgrade upgrade-finalize-again 'y\n' --finalize || { bad "the second upgrade" ; end_of upgrade-again ; return 1 ; }
    upgrade upgrade-check-again '' --check
    check "another upgrade has nothing to do in debian-core" grep -q 'debian-core: 0 to write' "${LOGS}/upgrade-check-again.log"
}

removals()
{
    local LINE
    say "2. Removing one part after the other"
    # The rehearsal's own test, for the parts that are here, and without what needs Docker
    sed -e 's/ 7\.Audio//' -e 's/remove.sh network audio/remove.sh network/' -e '/test\/install\/check.sh/d' \
        "${RELEASE}/test/install/uninstall-parts.sh" > "${RELEASE}/test/install/uninstall-here.sh"
    chmod +x "${RELEASE}/test/install/uninstall-here.sh"
    # the test wants nothing of Liteqube in the home folder at its end, and these are the records of finished upgrades
    [ ! -e ~/.liteqube-upgrade ] || mv ~/.liteqube-upgrade "${LOGS}/upgrades"
    run removals ask test/install/uninstall-here.sh
    while IFS= read -r LINE ; do
        echo "${LINE}"
        [[ "${LINE}" != FAILED* ]] || FAILED=$(( FAILED + 1 ))
    done < <(grep -A8 -e '^ok  ' -e '^FAILED' "${LOGS}/removals.log" | grep -e '^ok  ' -e '^FAILED' -e '^        ')
    check "the test came to its end" grep -q 'all of Liteqube removed' "${LOGS}/removals.log"
    check "no qube of Liteqube is left" eval '! ours | grep -E "^(core|fw|gui)-|^debian-core$"'
}

installs()
{
    local CUSTOM="${RELEASE}/3.USB/custom/custom.sh" PART
    say "3. Installing it again, from packages"
    cp "${DIR}/liteqube.conf" "${CONF}"
    cp -p "${CUSTOM}" "${DIR}/custom.sh"
    printf '#!/bin/bash\nexit 1\n' > "${CUSTOM}"        # 3.USB/install.sh runs it near its end
    ! run install-breaks-off ask ./install.sh network usb || bad "install.sh didn't notice that 3.USB broke off"
    cp -p "${DIR}/custom.sh" "${CUSTOM}"
    check "1.Base and 2.Network are there, 3.USB broke off and is undone" eval \
        'exists debian-core && exists core-update && ! exists core-usb && [ ! -e ~/.liteqube-unfinished ] && grep -q "3.USB.*IS UNDONE" "${LOGS}/install-breaks-off.log"' ||
        { end_of install-breaks-off ; return 1 ; }
    for PART in usb storage rdp print vpn mail ; do
        if run "install-${PART}" ask ./install.sh "${PART}" ; then echo "ok      ${PART} is installed" ; continue ; fi
        bad "${PART} was not installed"
        end_of "install-${PART}"
    done
    qvm-start -q --skip-if-running debian-core </dev/null
    packages > "${DIR}/packages.installed"
    qvm-shutdown --wait debian-core </dev/null
    check "debian-core has the same packages of Liteqube as after the upgrade" diff "${DIR}/packages.upgraded" "${DIR}/packages.installed"
    look "after the installation"
}

the_end()
{
    local FILE SAVED
    trap - EXIT
    say "The end"
    if [ -e ~/.liteqube-upgrade/current ] ; then
        echo "an upgrade was not finished, undoing it"
        upgrade end-rollback 'y\n' --rollback && upgrade end-finalize 'y\n' --finalize || echo "see ${LOGS}/end-*.log"
    fi
    cp "${DIR}/guard.log" "${LOGS}/" 2>/dev/null
    for FILE in ${SHARED} ; do
        sudo test -e "${DIR}/shared" || break
        SAVED="${DIR}/shared/${FILE##*/}"
        if ! sudo test -e "${SAVED}" ; then
            ! sudo test -e "${FILE}" || { echo "note    ${FILE} is new, removing it" ; sudo rm -f "${FILE}" ; }
        elif ! sudo cmp -s "${SAVED}" "${FILE}" ; then
            echo "note    ${FILE} was different after the last installation (< before), putting it back:"
            sudo diff "${SAVED}" "${FILE}" | cut -c1-200 | sed 's/^/            /'
            sudo cp -p "${SAVED}" "${FILE}"
        fi
    done
    # packages that came into dom0 on the way, whole44.sh back removes them, too
    [ ! -s "${DIR}/packages.ours" ] || cat "${DIR}/packages.ours" >> "${WHOLE}/packages.ours"
    check "nothing unexpected was tried with what isn't Liteqube's" eval '! grep ^REFUSED "${DIR}/guard.log"'
    [ ! -s "${DIR}/liteqube.conf" ] || cp "${DIR}/liteqube.conf" "${CONF}"
    sudo rm -rf "${DIR}" ; rm -rf ~/.liteqube-before ~/.liteqube-upgrade ~/.liteqube-unfinished
    echo "Liteqube stays there. The way back: whole44.sh back"
    [ "${FAILED}" = 0 ] && echo "ALL PASSED" || echo "${FAILED} CHECKS FAILED. The logs are in ${LOGS}"
    exit "${FAILED}"
}

case "${1:-}" in
    check) can_start ; exit ;;
    status) tail -n 25 ~/drafts.log ; exit ;;
    start)
        ! pgrep -u "$(id -u)" -f 'drafts.sh run' || { echo "It is running already" ; exit 1 ; }
        can_start || { echo "STOPPED, nothing was changed" ; exit 1 ; }
        setsid nohup bash "$0" run > ~/drafts.log 2>&1 </dev/null &
        echo "Started. Follow it with: ./drafts.sh status" ; exit 0 ;;
    run) ;;
    *) sed -n '2,7p' "$0" ; exit 1 ;;
esac

trap 'exit 1' INT TERM HUP
trap 'bad "it broke off" ; the_end' EXIT
if ! prepare ; then bad "could not prepare"
elif upgrades && removals ; then installs
else bad "the rest was not tried"
fi
the_end
