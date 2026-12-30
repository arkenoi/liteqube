#!/bin/bash
# Tests of some of Liteqube's scripts, run anywhere: test/run.sh
#
# No qube, no dom0 and no network: the scripts (or the part of an installer
# named in the test) are copied to a temporary directory with their paths moved
# there, and test/fake stands in for every command that would change a system.
#
# LQ_TREE=DIR tests the scripts of another copy of the repository.

set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
TREE="${LQ_TREE:-${HERE}/..}"
W="$(mktemp -d "${TMPDIR:-/tmp}/lq-test.XXXXXX")" || exit 1
trap 'rm -rf "${W:?}"' EXIT
PASSED=0
FAILED=0

mkdir "${W}/bin"
for TOOL in sudo systemctl shutdown chown qvm-check qvm-create qvm-prefs qvm-remove qvm-shutdown qvm-start \
            qrexec-client notify-send dbus-send logger ; do
    ln -s "${HERE}/fake" "${W}/bin/${TOOL}"
done
REAL_PATH="${PATH}"
export PATH="${W}/bin:${PATH}" FAKE_DIR="${W}"
[ "$(command -v sudo)" = "${W}/bin/sudo" ] || { echo "the fake commands are not in front of the PATH" ; exit 1 ; }

# check NAME CONDITION...: the condition is a command
check()
{
    local WHAT="$1"
    shift
    if "$@" ; then
        PASSED=$((PASSED + 1))
        echo "PASS ${WHAT}"
    else
        FAILED=$((FAILED + 1))
        echo "FAIL ${WHAT}"
    fi
}
called() { grep -q -- "$1" "${W}/calls" 2>/dev/null ; }
forget() { : > "${W}/calls" ; }

# ---- the Mirage firewall's image: only the pinned build is installed --------

INSTALL="${TREE}/2.Network/install.sh"
IMAGE="default.fw-mirage/dom0/var/lib/qubes/vm-kernels/mirage-firewall/vmlinuz"

# The installer's own lines, from "is it there already" to the end of that "if",
# with the image $1 as what core-update sends
firewall_step()
{
    mkdir -p "${W}/net/${IMAGE%/*}" "${W}/kernels"
    cp "$1" "${W}/served"
    cat > "${W}/net/step.sh" <<'END'
set -e
message() { echo "$1" ; }
vm_exists() { true ; }
push_from_dir() { cp "$1/dom0/var/lib/qubes/vm-kernels/mirage-firewall/vmlinuz" "${FAKE_DIR}/kernels/vmlinuz" ; }
push_command_user() { qrexec-client -d "$1" user:"$2" ; }
YELLOW="" PREFIX="" VM_UPDATE="core-update"
END
    sed -n '/^MIRAGE_[A-Z0-9]*=/p' "${INSTALL}" >> "${W}/net/step.sh"
    [ -z "${2:-}" ] || echo "MIRAGE_SHA256='$2'" >> "${W}/net/step.sh"
    sed -n '/^dom0_download()/,/^}/p' "${TREE}/.lib/lib.sh" >> "${W}/net/step.sh"
    sed -n '/if \[\[ -e .*mirage-firewall\/vmlinuz \]\]/,/^    fi$/p' "${INSTALL}" |
        sed "s|/var/lib/qubes/vm-kernels/mirage-firewall/vmlinuz \]\]|${W}/kernels/vmlinuz ]]|" >> "${W}/net/step.sh"
    ( cd "${W}/net" && bash ./step.sh > "${W}/out" 2>&1 )
}

printf 'the pinned build\n' > "${W}/good.xen"
printf 'another build\n' > "${W}/other.xen"
GOOD="$(sha256sum < "${W}/good.xen" | cut -d' ' -f1)"

check "mirage-firewall: the pin in the installer is a sha256" \
    grep -q '^MIRAGE_SHA256="[0-9a-f]\{64\}"' "${INSTALL}"
firewall_step "${W}/other.xen" "${GOOD}"
RC=$?
check "mirage-firewall: another build than the pinned one stops the installer" [ "${RC}" -ne 0 ]
check "mirage-firewall: and is not installed" [ ! -e "${W}/kernels/vmlinuz" ]
check "mirage-firewall: nor left where a later run would take it" [ ! -e "${W}/net/${IMAGE}" ]
check "mirage-firewall: the message names the variable" grep -q MIRAGE_SHA256 "${W}/out"
rm -f "${W}/kernels/vmlinuz"
firewall_step "${W}/good.xen" "${GOOD}"
RC=$?
check "mirage-firewall: the pinned build is installed" cmp -s "${W}/good.xen" "${W}/kernels/vmlinuz"
check "mirage-firewall: and the installer goes on" [ "${RC}" -eq 0 ]
firewall_step "${W}/other.xen" "${GOOD}"
check "mirage-firewall: an image installed before is left alone" cmp -s "${W}/good.xen" "${W}/kernels/vmlinuz"
rm -f "${W}/kernels/vmlinuz"
head -c 80000000 /dev/zero > "${W}/large.xen"
firewall_step "${W}/large.xen" "$(sha256sum < "${W}/large.xen" | cut -d' ' -f1)"
check "dom0_download: no more than 64 MiB arrive in dom0" [ ! -e "${W}/kernels/vmlinuz" ]
rm -f "${W}/large.xen" "${W}/served" "${W}/net/${IMAGE}"

# ---- liteqube.TorSetAP: the caller's name stays one directory ----------------

sed -e "s|/rw/config/tor|${W}/tor/rw|" -e "s|/var/lib/tor|${W}/tor/lib|" \
    -e 's,/s\?bin/\(systemctl\|shutdown\|chown\),\1,' \
    "${TREE}/2.Network/default.first/debian-core/etc/qubes-rpc/liteqube.TorSetAP" > "${W}/TorSetAP"
if grep -q '[" ]/rw/\|/var/lib/\|/bin/systemctl' "${W}/TorSetAP" ; then
    echo "liteqube.TorSetAP: a path is not moved to the test's directory" ; exit 1
fi
tor_set_ap() { USER=root sh "${W}/TorSetAP" "$@" > "${W}/out" 2>&1 ; }
# as core-tor is after some time at the network "home"
tor_qube()
{
    rm -rf "${W:?}/tor"
    mkdir -p "${W}/tor/rw/var-lib/home" "${W}/tor/rw/var-lib/work" "${W}/tor/lib"
    echo home > "${W}/tor/rw/ap"
    echo bridges > "${W}/tor/rw/obfs4"
    echo "guards at work" > "${W}/tor/rw/var-lib/work/state"
    echo "guards at home" > "${W}/tor/lib/state"
    forget
}
is() { [ "$(cat "${W}/tor/$1" 2>/dev/null)" = "$2" ] ; }

for NAME in .. . 'a/../..' '../../lib' 'a b' '*' ; do
    tor_qube
    tor_set_ap "${NAME}"
    RC=$?
    check "TorSetAP '${NAME}': refused" [ "${RC}" -ne 0 ]
    check "TorSetAP '${NAME}': Tor keeps its state and its network" \
        eval 'is lib/state "guards at home" && is rw/ap home && ! called "stop tor" && ! called shutdown'
    tor_set_ap ''
    check "TorSetAP '${NAME}', then without a name: only home's directory is written" \
        eval 'is rw/obfs4 bridges && is rw/var-lib/work/state "guards at work" && is rw/var-lib/home/state "guards at home"'
done
for NAME in .. . ; do
    tor_qube
    echo "${NAME}" > "${W}/tor/rw/ap"
    tor_set_ap ''
    check "TorSetAP: '${NAME}' stored by an earlier version is not used as a directory" \
        eval 'is rw/obfs4 bridges && is rw/var-lib/work/state "guards at work"'
    tor_set_ap work
    check "TorSetAP: and the next network's name replaces it" eval 'is rw/ap work && is lib/state "guards at work"'
done
tor_qube
tor_set_ap ''
check "TorSetAP without a name: home's state is saved, Tor's directory emptied" \
    eval 'is rw/var-lib/home/state "guards at home" && [ ! -e "${W}/tor/lib/state" ] && called "shutdown +1"'
tor_set_ap work
check "TorSetAP with a name: that network's state is restored" \
    eval 'is lib/state "guards at work" && is rw/ap work && called "start tor"'
LONG="$(printf '%0128d' 0)"
tor_qube
tor_set_ap "${LONG}0"
RC=$?
check "TorSetAP, a name of 129 characters: refused" eval '[ "${RC}" -ne 0 ] && is rw/ap home && ! called "stop tor"'
for NAME in 'Cafe_1.OG+5G' .hidden -n ..x "${LONG}" ; do
    tor_qube
    tor_set_ap "${NAME}"
    check "TorSetAP '${NAME}': accepted" eval 'is rw/ap "${NAME}" && [ -d "${W}/tor/rw/var-lib/${NAME}" ]'
done

# ---- the Tor unikernel's qube may send dom0 its notices ----------------------

# The installer's own lines with lib.sh's functions; a rule as "service from to action"
tor_u_rules()
{
    bash -c 'add_line() { echo "$3" | tr -s "\t" " " ; }
             eval "$(sed -n "/^add_permission()/,/^}/p; /^setup_permissions()/,/^}/p" "$1/.lib/lib.sh")"
             VM_TOR_U="core-tor-u" LQ_POLICYFILE="policy"
             eval "$(sed -n "/vm_configure \${VM_TOR_U}/,/^else/p" "$1/2.Network/install.sh" | grep "_permission")"' - "${TREE}"
}
# upgrade.py's idea of them, for a dom0 with that qube
tor_u_rules_upgrade()
{
    (cd "${TREE}" && PYTHONDONTWRITEBYTECODE=1 python3 - <<'END'
import sys
sys.path.insert(0, '.lib')
import upgrade
det = {'modules': ['1.Base', '2.Network'], 'firewall': 'mirage', 'net_class': 'AppVM', 'net_wifi': False,
       'torified': True, 'tor_kernel_qubes': ['core-tor-u']}
for rule in upgrade.manifest(det)['2.Network']['rules']:
    if rule[1] == 'core-tor-u':
        print(rule[0], '*', *rule[1:])
END
    )
}
for BY in tor_u_rules tor_u_rules_upgrade ; do
    ${BY} | sort > "${W}/rules"
    check "${BY}: core-tor-u may call Error, Message and SignalTor in dom0, nothing else" \
        [ "$(cat "${W}/rules")" = "$(printf 'liteqube.%s * core-tor-u dom0 allow\n' Error Message SignalTor)" ]
done

# ---- liteqube.Message and liteqube.Error: how often one qube is heard --------

RPC="${W}/rpc"
mkdir -p "${RPC}" "${W}/run"
for NAME in Message Error ; do
    sed "s|/run/user/\$(id -u)|${W}/run|g; s|/etc/qubes-rpc/|${RPC}/|g; s|/var/lib/qubes/|${W}/lib/|g" \
        "${TREE}/1.Base/default/dom0/etc/qubes-rpc/liteqube.${NAME}" > "${RPC}/liteqube.${NAME}"
done
chmod +x "${RPC}"/*
# say QUBE SERVICE TEXT [CALLED]: as qrexec runs it for the qube (CALLED, when another service passes it on)
say() { QREXEC_REMOTE_DOMAIN="$1" QREXEC_SERVICE_FULL_NAME="${4:-liteqube.$2}" "${RPC}/liteqube.$2" "$3" ; }
shown() { grep -c "^notify-send .*$1" "${W}/calls" ; }
# the qube's record, made N milliseconds older
older()
{
    awk -v n="$2" '{ printf "%.0f %s\n", $1 - n, $2 }' "${W}/run/liteqube-message/$1" > "${W}/older" 2>/dev/null
    cp "${W}/older" "${W}/run/liteqube-message/$1" 2>/dev/null
}

forget
say work Message one_message
check "Message: shown, titled with the qube's name" called "^notify-send .*-- work one message$"
for N in 1 2 3 4 5 6 ; do say work Message "again_${N}" ; done
check "Message, six more within the second: one line says so, no more" \
    eval '[ "$(shown "again")" = 0 ] && [ "$(shown "work Too many messages")" = 1 ] && [ "$(shown .)" = 2 ]'
check "Message dropped: dom0 does not look for the icon either" [ "$(grep -c "^qvm-prefs" "${W}/calls")" = 2 ]
check "Message dropped: its text is in dom0's log, and the line says where" \
    eval '[ "$(grep -c "^logger -t liteqube-dropped -- work: again [1-6]$" "${W}/calls")" = 6 ] &&
          called "Too many messages from this qube.*journalctl -t liteqube-dropped"'
say work Error no_such_key
check "Error right after a Message: shown" called "^notify-send --urgency=critical .*-- work no such key$"
say home Message other_qube
check "another qube meanwhile: shown" called "-- home other qube$"
older work 1100
say work Message a_second_later
check "Message a second later: shown" called "-- work a second later$"
forget
for N in $(seq 1 14) ; do older mail 1100 ; say mail Message "mail_${N}" ; done
check "Message every second: ten a minute, and one line that says so" \
    eval '[ "$(shown "-- mail mail")" = 10 ] && called "-- mail mail 10$" && [ "$(shown "-- mail Too many")" = 1 ]'
check "the record stays short" [ "$(wc -l < "${W}/run/liteqube-message/mail")" -le 11 ]
older mail 60000
say mail Message a_minute_later
check "a minute later: shown again" called "-- mail a minute later$"
older mail -500000
say mail Message clock_set_back
check "dom0's clock set back since: shown" called "-- mail clock set back$"
forget
for N in 1 2 3 ; do say core-net Message "Wifi_${N}" liteqube.SignalWifi+x ; done
check "three notices of a Signal service at once: all shown" [ "$(shown "-- core-net Wifi")" = 3 ]
forget
for N in 1 2 3 ; do env -u QREXEC_REMOTE_DOMAIN "${RPC}/liteqube.Message" "dom0_${N}" ; done
check "dom0's own calls are not limited" [ "$(shown "-- dom0 dom0")" = 3 ]
forget
for N in $(seq 1 30) ; do say flood Message "at_once_${N}" & done
wait
check "thirty calls at the same time: one message and the line" eval '[ "$(shown "at once")" = 1 ] && [ "$(shown .)" = 2 ]'
# the same with time to spare between the look at the record and the new entry
cp "${RPC}/liteqube.Message" "${W}/Message"
sed -i 's/^    printf .*KEEP.*/    sleep 0.2\n&/' "${RPC}/liteqube.Message"
check "(the slow copy is slow)" grep -q "^    sleep 0.2$" "${RPC}/liteqube.Message"
forget
for N in 1 2 3 4 ; do say slow Message "at_once_${N}" & done
wait
check "four slow calls at the same time: each sees the one before" eval '[ "$(shown "at once")" = 1 ] && [ "$(shown .)" = 2 ]'
cp "${W}/Message" "${RPC}/liteqube.Message"
# core-keys' notices, which name the qube that asks
LONGEST="a23456789-123456789-123456789-1"   # 31 characters, as many as a qube's name may have
mkdir -p "${W}/lib/vm-templates/debian-core"
for NAME in core-rdp core-mail my_work flood "${LONGEST}" "${LONGEST}2" ; do mkdir -p "${W}/lib/appvms/${NAME}" ; done
asks() { say core-keys Message "$1_requested_password_for_$2" ; }
forget
asks core-rdp server ; asks core-mail bank ; asks my_work first ; asks my_work second
check "core-keys tells of three qubes at once, and of two requests of one: all shown" \
    eval 'called "-- core-keys core-rdp requested password for server$" && called "-- core-keys core-mail requested password for bank$" &&
          [ "$(shown "-- core-keys my work requested")" = 2 ]'
for N in $(seq 1 12) ; do asks flood "flood_${N}" ; done
asks core-mail another
check "one qube asks core-keys too often: ten shown, the line names it, the rest in the log" \
    eval '[ "$(shown "-- core-keys flood requested")" = 10 ] && [ "$(shown "-- core-keys Too many messages from flood,")" = 1 ] &&
          called "^logger .*core-keys: flood requested password for flood 12$"'
check "and another qube's request is shown meanwhile" called "-- core-keys core-mail requested password for another$"
asks debian-core one ; asks debian-core two
check "a template asks: counted for it as well" [ "$(shown "-- core-keys debian-core requested")" = 2 ]
rm -rf "${W}/run/liteqube-message"
forget
for N in $(seq 1 40) ; do asks "invented${N}" "server" ; done
check "core-keys names forty qubes that do not exist: limited like its other messages" \
    eval '[ "$(shown "-- core-keys invented")" -le 10 ] && [ "$(shown "-- core-keys Too many messages from this qube,")" = 1 ]'
check "and they leave one record, core-keys' own" [ "$(ls "${W}/run/liteqube-message")" = "core-keys" ]
check "and qubesd is not asked about them" eval '! called "^qvm-check"'
asks core-mail bank
check "a qube that does exist, meanwhile: shown" called "-- core-keys core-mail requested password for bank$"
rm -rf "${W}/run/liteqube-message"
forget
TOOLONG="$(printf 'a%.0s' $(seq 1 260))"
for N in $(seq 1 20) ; do asks "${TOOLONG}" "s${N}" ; asks "${LONGEST}2" "s${N}" ; done
check "names too long for a qube, or for a file: limited too" \
    eval '[ "$(shown "requested")" -le 10 ] && [ "$(ls "${W}/run/liteqube-message")" = "core-keys" ]'
rm -rf "${W}/run/liteqube-message"
forget
for N in $(seq 1 20) ; do asks "." "s${N}" ; asks ".." "s${N}" ; done
check "a directory that is no qube's: limited too" \
    eval '[ "$(shown "requested")" -le 10 ] && [ "$(ls "${W}/run/liteqube-message")" = "core-keys" ]'
asks "${LONGEST}" one ; asks "${LONGEST}" two
check "the longest name a qube may have: counted for that qube" [ "$(shown "-- core-keys ${LONGEST} requested")" = 2 ]
forget
for N in 1 2 3 ; do say named Message "name${N}_requested_password_for_x" ; done
check "another qube than core-keys cannot have itself counted by names of its choice" [ "$(shown "requested password")" = 1 ]
rm -rf "${W}/run" ; : > "${W}/run"
forget
say work Message no_record
check "where no record can be kept: shown" called "-- work no record$"

# ---- 4.VPN: core-vpn can read the OpenVPN profiles that the installer puts into core-keys

# Real owners: root and user of a user namespace. The installer's own loop with
# lib.sh's checksum_to_vm; /home/user of core-keys and /etc/protect of
# debian-core are directories here
cat > "${W}/ovpn.sh" <<'END'
set -e
chown() { local O="$1" ; shift ; command chown "${O//user/1000}" "$@" ; }
export -f chown
TREE="$1" K="$2/core-keys" C="$2/debian-core"
VM_CORE="debian-core" VM_KEYS="core-keys" VM_VPN="core-vpn"
P="${C}/etc/protect"
fetch()
{
    sed -e "s|/home/user/|${K}/home/user/|" -e 's|^/usr/bin/\(sudo\|qrexec-client-vm\) .*||' \
        "${TREE}/1.Base/default/debian-core/etc/qubes-rpc/liteqube.SplitFile" > "$2/SplitFile"
    QREXEC_REMOTE_DOMAIN="${VM_VPN}" setpriv --reuid 1000 --regid 1000 --clear-groups sh "$2/SplitFile" "$3"
}
case "$3" in
    install)
        if [ ! -e "${K}" ] ; then   # as 1.Base leaves them
            mkdir -p "${K}/home/user" "${P}/checksum.core-keys/home/user"
            chown 1000:1000 "${K}/home/user" "${P}/checksum.core-keys/home/user"
            chmod 0750 "${K}/home/user" "${P}/checksum.core-keys/home/user"
        fi
        push_command()
        {
            case "$1" in
                "${VM_KEYS}") bash -c "${2//\/home\/user/${K}/home/user}" ;;
                "${VM_CORE}") bash -c "${2//\/etc\/protect/${P}}" ;;
            esac
        }
        eval "$(sed -n '/^checksum_to_vm()/,/^}/p' "${TREE}/.lib/lib.sh")"
        cd "$4"
        eval "$(sed -n '/for FILE in \.\/files\.ovpn/,/^    done/p' "${TREE}/4.VPN/install.sh")"
        ;;
    boot)   # core-keys' own start, its private volume not mounted but in place
        sed -e "s|^VM=.*|VM=core-keys|" -e "s|^BASEDIR=.*|BASEDIR='${P}'|" -e "s|^MOUNTPOINT=.*|MOUNTPOINT='${K}'|" \
            -e '/^# Mount private volume/,/^fi$/d' -e 's/^if umount .*/if true ; then/' \
            "${TREE}/1.Base/default/debian-core/etc/protect/vm-boot-protect.sh" > "$2/protect.sh"
        sh "$2/protect.sh"
        ;;
    fetch) fetch "$1" "$2" "$4" ;;
    modes) cd "${K}/home/user" && stat -c '%a %u:%g %n' core-vpn core-vpn/* ;;
esac
END
ovpn() { env PATH="${REAL_PATH}" unshare --map-auto --map-root-user bash "${W}/ovpn.sh" "${TREE}" "${W}/ovpn" "$@" 2> "${W}/err" ; }
if ! env PATH="${REAL_PATH}" unshare --map-auto --map-root-user true 2>/dev/null || [ "$(id -u)" != 1000 ] ; then
    echo "SKIP 4.VPN's OpenVPN profiles: needs unshare --map-auto, as uid 1000"
else
    mkdir -p "${W}/ovpn" "${W}/vpn/files.ovpn"
    chmod a+x "${W}"   # user, in there, is another than the owner
    echo "a profile" > "${W}/vpn/files.ovpn/work.zip"
    echo "another" > "${W}/vpn/files.ovpn/home.zip"
    ovpn install "${W}/vpn" > "${W}/out"
    RC=$?
    check "OpenVPN profiles: put into core-keys" [ "${RC}" -eq 0 ]
    check "OpenVPN profiles: core-vpn can fetch one at once" [ "$(ovpn fetch work.zip)" = "a profile" ]
    check "OpenVPN profiles: and the other" [ "$(ovpn fetch "home.zip")" = "another" ]
    ovpn boot > "${W}/out"
    check "OpenVPN profiles: and after core-keys has started again" \
        eval '[ "$(ovpn fetch work.zip)" = "a profile" ] && [ "$(ovpn fetch "home.zip")" = "another" ]'
    check "OpenVPN profiles: nobody but user reads them" \
        [ "$(ovpn modes)" = "$(printf '%s\n' '700 1000:1000 core-vpn' '600 1000:1000 core-vpn/home.zip' '600 1000:1000 core-vpn/work.zip')" ]
    rm -f "${W}/vpn/files.ovpn/home.zip" ; echo "a new one" > "${W}/vpn/files.ovpn/work.zip"
    ovpn install "${W}/vpn" > "${W}/out" ; ovpn boot > "${W}/out"
    check "OpenVPN profiles: installed again, the new one is there and the other stays" \
        eval '[ "$(ovpn fetch work.zip)" = "a new one" ] && [ "$(ovpn fetch "home.zip")" = "another" ]'
    env PATH="${REAL_PATH}" unshare --map-auto --map-root-user rm -rf "${W:?}/ovpn"
fi

# -----------------------------------------------------------------------------

echo "${PASSED} passed, ${FAILED} failed"
[ "${FAILED}" -eq 0 ]
