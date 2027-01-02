#!/bin/bash
# For dom0, as the normal user. About an hour.
#   bash from-098.sh          turns the installed Liteqube into 0.98, upgrades that, checks it, and goes back
#   bash from-098.sh back     only the way back, if the script died in between
# Next to it: put-old.py, liteqube-main.tar.gz and liteqube-0.98.tar.gz (README.md says from where).
#
# It runs by itself, detached, because it restarts EVERY qube several times and so cuts the network. Only on an
# installation from "whole44.sh start keep" it leaves all qubes alone that were there before that.
# The log is ~/from-098.log and ends with "ALL PASSED" or "SOMETHING FAILED".
# Way back, at the end and after any failure: debian-core and the private disks of the qubes made from it are
# copied back from halted copies (lq-old-*), dom0's files from a tar, and the qubes that ran before are started.
set -u
MAIN_SHA=179547ed0142b0936f97262b60b08cf8dd31a44d547aa9b8e1ee1eb42d2288ff   # c168a2d5490839432a94e851fe0aa4e749cd2377
OLD_SHA=e116c759b45adaae2c6240f82d1e1272db3030715859328cff165eac5c9fa5a2    # 5d1870878e6ee1e36424ed840d56a62238046a40
HERE="$(dirname "$(realpath "$0")")"
DIR="${HOME}/lq-from-098"
MAIN="${DIR}/main" ; OLD="${DIR}/old"
# On an installation that whole44.sh made: the names of the qubes that were there before it. They stay as they are
NOT_OURS="${HOME}/lq-whole/foreign"
# Liteqube's own qubes, and those that these tests make. On such an installation no other is started or shut down
LITEQUBE='^(debian-core|gui-core|gui-dvm|fw-(base|dvm|net|tor)|lq-(try|old|rollback)-.*|core-(dvm|xorg|keys|net|tor|tor-u|update|usb|vpn|vpn-u|iscsi|decrypt|rdp|print|getmail|sendmail|sound|control))$'
POLICY=/etc/qubes/policy.d/40-config-liteqube.policy
ONION="http://qubesosfasa4zl44o4tws22di6kepyzfeqv3tg4e3ztknltfxqrymdad.onion/"
export TERM="${TERM:-xterm}"
FAILED=0
STRICT=yes

exists() { qvm-check -q "$1" >/dev/null 2>&1 </dev/null ; }
up() { qvm-check -q --running "$1" >/dev/null 2>&1 </dev/null ; }
pref() { qvm-prefs "$1" "$2" 2>/dev/null </dev/null ; }
in_qube() { timeout "${T:-60}" qvm-run -q -p --no-gui -u root "$1" "$2" </dev/null 2>&1 ; }
step() { echo ; echo "=== $(date +%T) $*" ; }
engine() { python3 -I -u "${MAIN}/.lib/upgrade.py" "$@" </dev/null ; }
# With 0.98's files a problem is worth knowing, but it isn't the upgrade's fault
bad() { if [ "${STRICT}" = yes ] ; then echo "FAILED  $*" ; FAILED=1 ; else echo "note    $*" ; fi ; }
check() { local WHAT="$1" ; shift ; if "$@" ; then echo "ok      ${WHAT}" ; else bad "${WHAT}" ; fi ; }
# until SECONDS COMMAND...: try until it works
until_ok() { local END=$(( SECONDS + $1 )) ; shift ; until "$@" ; do [ "${SECONDS}" -lt "${END}" ] || return 1 ; sleep 5 ; done ; }

# ---- which qubes ---------------------------------------------------------------------------------------------

# NAME|CLASS of all qubes made from debian-core, directly or through a template for disposables
made_from_core()
{
    qvm-ls --raw-data --fields NAME,CLASS,TEMPLATE | awk -F'|' '
        { class[$1] = $2 ; tpl[$1] = $3 }
        END { for (q in tpl) if (tpl[q] == "debian-core" || tpl[tpl[q]] == "debian-core") print q "|" class[q] }' |
        grep -v -e '^lq-' -e '^disp[0-9]' | sort
}
running() { qvm-ls --raw-data --fields NAME,STATE </dev/null | grep -v '^dom0|' | sed -n 's/|Running$//p' ; }
stop_all()
{
    if ! [ -s "${NOT_OURS}" ] ; then qvm-shutdown --all --wait --force ; return ; fi
    local OURS
    OURS="$(running | grep -E "${LITEQUBE}" | grep -vxFf "${NOT_OURS}")"
    # shellcheck disable=SC2086
    [ -z "${OURS}" ] || qvm-shutdown --wait --force ${OURS} </dev/null
}
restart_all()
{
    step "Restarting all qubes"
    stop_all
    for Q in $(cat "${DIR}/running") ; do qvm-start -q --skip-if-running "${Q}" </dev/null || bad "${Q} does not start" ; done
}

# ---- looking at them -----------------------------------------------------------------------------------------

wifi() { in_qube core-net 'nmcli -t -f TYPE,STATE device' | grep -q '^wifi:connected$' ; }
tor() { T=90 in_qube core-tor "curl -s -f -m 60 -o /dev/null --socks5-hostname \"\$(qubesdb-read /qubes-ip):9050\" ${ONION} && echo yes" | grep -q '^yes$' ; }
# lq-old-client plays a tone for eight seconds, and core-sound records what arrives there. There is no sound card in it.
sound()
{
    local GOT
    qvm-start -q --skip-if-running core-sound </dev/null ; sleep 15
    qvm-shutdown --wait lq-old-client </dev/null ; qvm-start -q lq-old-client </dev/null ; sleep 15
    in_qube core-sound 'runuser -u user -- /etc/qubes-rpc/liteqube.SoundVolume UNMUTE ; runuser -u user -- /etc/qubes-rpc/liteqube.SoundVolume 50
systemctl --no-pager --plain --no-legend list-units "liteqube-*" ; ps -C pacat-simple-vchan -o args='
    in_qube core-sound 'rm -f /dev/shm/in.*
if [ -e /lib/systemd/system/liteqube-pipewire.service ] ; then runuser -u user -- env XDG_RUNTIME_DIR=/run/user/1000 timeout 35 pw-record -P "{ stream.capture.sink = true }" /dev/shm/in.wav
else runuser -u user -- timeout 35 parec -d @DEFAULT_MONITOR@ > /dev/shm/in.raw ; fi' &
    sleep 3
    in_qube lq-old-client 'cat > /tmp/tone.py <<"END"
import math, struct, wave
w = wave.open("/tmp/tone.wav", "wb")
w.setparams((2, 2, 48000, 0, "NONE", ""))
w.writeframes(b"".join(struct.pack("<hh", *[int(9000 * math.sin(i / 17))] * 2) for i in range(8 * 48000)))
END
python3 /tmp/tone.py ; chmod 644 /tmp/tone.wav ; systemctl start user@1000
P="runuser -u user -- env XDG_RUNTIME_DIR=/run/user/1000"
$P systemctl --user start pipewire.service wireplumber.service pipewire-pulse.service ; sleep 3
$P wpctl status | grep -A4 Sinks ; $P timeout 15 pw-play /tmp/tone.wav'
    wait $!
    # bytes that are not silence
    GOT="$(in_qube core-sound 'tail -c +500 /dev/shm/in.* | tr -d "\000" | wc -c')"
    echo "        ${GOT} bytes of sound arrived"
    [ "${GOT}" -gt 100000 ] 2>/dev/null
}
look()
{
    local Q OUT
    step "Looking at the qubes: $1"
    for Q in $(made_from_core | cut -d'|' -f1) fw-net fw-tor core-tor-u core-vpn-u ; do
        exists "${Q}" || continue
        [ "$(pref "${Q}" template_for_dispvms)" != True ] || continue
        check "${Q} starts" qvm-start -q --skip-if-running "${Q}" </dev/null
        sleep 10
        up "${Q}" || { bad "${Q} is off after 10 seconds" ; continue ; }
        [[ "$(pref "${Q}" kernel)" != mirage-* ]] || continue     # unikernels take no commands
        OUT="$(in_qube "${Q}" 'systemctl --failed --no-legend --plain ; [ ! -e /run/liteqube-protect-failed ] || echo "the boot check had errors" ; ls -A /rw/QUARANTINE 2>/dev/null | sed "s/^/quarantined: /" ; echo end')"
        [ "${OUT}" = end ] && echo "ok      ${Q}: no failed service, nothing in quarantine" || bad "${Q}: ${OUT}"
        # what did not run before goes off again, because the memory is needed
        grep -qx "${Q}" "${DIR}/running" || [ "$(pref "${Q}" provides_network)" = True ] || qvm-shutdown --wait "${Q}" </dev/null
    done
    if exists core-net && in_qube core-net 'nmcli -t -f TYPE device' | grep -q '^wifi$' ; then check "WiFi is connected" until_ok 120 wifi
    elif [ -s "${NOT_OURS}" ] ; then echo "note    WiFi not tried, core-net has no WiFi card"
    else bad "core-net has no WiFi card" ; fi
    if exists core-tor ; then qvm-start -q --skip-if-running core-tor </dev/null ; check "Tor reaches Qubes' onion site" until_ok 300 tor ; fi
    if exists lq-old-client ; then
        check "sound from another qube arrives in core-sound" sound
        qvm-shutdown --wait lq-old-client </dev/null ; qvm-shutdown --wait core-sound </dev/null
    elif [ "${STRICT}" = yes ] && [ "$1" = "after the upgrade" ] ; then bad "SOUND NOT TRIED, see above why" ; fi
}
# Every file of Liteqube's folders in debian-core, and dom0's files
list_files()
{
    step "Listing the files: $1"
    qvm-start -q --skip-if-running debian-core </dev/null
    T=600 in_qube debian-core 'find /etc /root /usr/lib/systemd /usr/lib/qubes /usr/local /usr/share/dbus-1 -xdev \( -type f -printf "%m %u:%g " -exec sha256sum {} \; -o -type l -printf "%p -> %l\n" \) | grep -v -e " /etc/hosts" -e "/etc/resolv.conf" | sort' > "${DIR}/$1.core"
    qvm-shutdown --wait debian-core </dev/null
    { sudo find /etc/qubes-rpc -name 'liteqube.*' -printf '%m %u:%g ' -exec sha256sum {} \;
      sudo sha256sum "${POLICY}" ; sha256sum ~/bin/lq-* 2>/dev/null ; } | sort > "${DIR}/$1.dom0"
    echo "$(wc -l < "${DIR}/$1.core") files in debian-core, $(wc -l < "${DIR}/$1.dom0") in dom0"
}
same() { [ -s "${DIR}/$1.core" ] && diff "${DIR}/$1.core" "${DIR}/$2.core" && diff "${DIR}/$1.dom0" "${DIR}/$2.dom0" ; }

# ---- the way back --------------------------------------------------------------------------------------------

way_back()
{
    trap - EXIT
    trap '' INT TERM HUP
    STRICT=yes
    step "WAY BACK to the installation from before"
    if [ -e ~/.liteqube-upgrade/current ] ; then
        ( cd "${MAIN}" && { ./upgrade.sh --rollback --yes ; echo y | ./upgrade.sh --finalize ; } )
    fi
    stop_all
    if [ -e "${DIR}/sound" ] ; then for Q in lq-old-client core-sound ; do ! exists "${Q}" || qvm-remove -f "${Q}" </dev/null ; done ; rm -rf /tmp/liteqube-rollback.7 ; fi
    local Q V LEFT=0
    while read -r Q V ; do
        engine restore-volume "lq-old-${Q}" "${Q}" "${V}" || { bad "${Q}: its ${V} disk is not restored" ; LEFT=1 ; }
    done < "${DIR}/volumes"
    sudo rm -f /etc/qubes-rpc/liteqube.* ; rm -f ~/bin/lq-*
    sudo tar -C / -xpf "${DIR}/dom0.tar" || { bad "dom0's files are not restored, they are in ${DIR}/dom0.tar" ; LEFT=1 ; }
    [ ! -s "${DIR}/before.core" ] || { list_files after ; check "all files are as before the test" same before after ; }
    restart_all
    look "the installation from before"
    if [ "${LEFT}" = 0 ] ; then
        for Q in $(cut -d' ' -f1 "${DIR}/volumes" | sort -u) ; do qvm-remove -f "lq-old-${Q}" </dev/null ; done
        mv "${DIR}" "${DIR}.$(date +%d-%H%M%S)"
    else
        echo "The copies lq-old-* stay. Try again: bash from-098.sh back"
    fi
    echo
    [ "${FAILED}" = 0 ] && echo "ALL PASSED" || echo "SOMETHING FAILED"
    exit "${FAILED}"
}

# ---- start ---------------------------------------------------------------------------------------------------

[ "$(id -u)" != 0 ] || { echo "Run this as your normal user" ; exit 1 ; }
case "${1:-}" in
    ""|back)
        setsid nohup bash "$0" "run${1:-}" >> ~/from-098.log 2>&1 </dev/null &
        echo "Started. The network goes away several times. Follow it with: tail -f ~/from-098.log" ; exit 0 ;;
    runback)
        [ -s "${DIR}/volumes" ] && [ -s "${DIR}/running" ] || { echo "STOPPED: nothing to go back from" ; exit 1 ; }
        way_back ;;
    run) ;;
    *) sed -n '2,12p' "$0" ; exit 1 ;;
esac

stop() { echo "STOPPED, nothing was changed: $1" ; exit 1 ; }
step "Before the start"
cd "${HERE}" || exit 1
echo "${MAIN_SHA}  liteqube-main.tar.gz" | sha256sum -c - || stop "wrong main"
echo "${OLD_SHA}  liteqube-0.98.tar.gz" | sha256sum -c - || stop "wrong 0.98"
[ ! -e "${DIR}" ] || stop "${DIR} is there already, from a run that did not end. See: from-098.sh back"
[ ! -e ~/.liteqube-upgrade/current ] || stop "an upgrade is waiting for --finalize or --rollback"
exists debian-core || stop "no debian-core"
! qvm-ls --raw-list | grep '^lq-old-' || stop "copies from an earlier run"
mkdir -p "${MAIN}" "${OLD}"
trap 'rm -rf "${DIR}"' EXIT
tar -C "${MAIN}" --strip-components=1 -xzf liteqube-main.tar.gz && tar -C "${OLD}" --strip-components=1 -xzf liteqube-0.98.tar.gz || stop "could not unpack"
running | grep -v -e '^disp[0-9]' -e '^debian-core$' > "${DIR}/running"
if [ -s "${NOT_OURS}" ] ; then
    echo "Liteqube is from whole44.sh: the qubes from before it aren't touched, WiFi is only tried if core-net has a card"
    grep -E "${LITEQUBE}" "${DIR}/running" | grep -vxFf "${NOT_OURS}" > "${DIR}/ours" ; mv "${DIR}/ours" "${DIR}/running"
fi
echo "running now, and again at the end:" $(cat "${DIR}/running")

step "Copies of debian-core and of the private disks"
stop_all
echo "debian-core root
debian-core private" > "${DIR}/volumes"
made_from_core | sed -n 's/|AppVM$/ private/p' >> "${DIR}/volumes"
undo_copies() { for Q in $(cut -d' ' -f1 "${DIR}/volumes" | sort -u) ; do ! exists "lq-old-${Q}" || qvm-remove -f "lq-old-${Q}" </dev/null ; done
                for Q in $(cat "${DIR}/running") ; do qvm-start -q --skip-if-running "${Q}" </dev/null ; done ; rm -rf "${DIR}" ; echo "SOMETHING FAILED" ; }
trap undo_copies EXIT
for Q in $(cut -d' ' -f1 "${DIR}/volumes" | sort -u) ; do
    C="lq-old-${Q}"
    # tagged as upgrade.sh does it, so that its engine copies back from them, and leaves them alone
    qvm-clone -q "${Q}" "${C}" </dev/null && qvm-prefs "${C}" autostart False </dev/null && qvm-tags "${C}" add liteqube-rollback </dev/null &&
        qvm-features "${C}" liteqube-rollback-of "${Q}" </dev/null && qvm-features "${C}" prohibit-start "copy for from-098.sh" </dev/null ||
        stop "could not copy ${Q}"
done
F="$(cd / && ls -d etc/qubes-rpc/liteqube.* "${POLICY#/}" "${HOME#/}"/bin/lq-* 2>/dev/null)"
# shellcheck disable=SC2086
sudo tar -C / -cpf "${DIR}/dom0.tar" ${F} || stop "could not save dom0's files"
trap 'exit 1' INT TERM HUP
trap 'FAILED=1 ; way_back' EXIT
list_files before

if ! exists core-sound ; then
    step "Installing 0.98's 7.Audio, without the sound card"
    # the card stays with dom0: this qvm-pci is the one that the installer finds
    mkdir "${DIR}/bin" ; printf '#!/bin/sh\nexit 0\n' > "${DIR}/bin/qvm-pci" ; chmod +x "${DIR}/bin/qvm-pci"
    sed -i 's/^QUBES_WITH_SOUND=.*/QUBES_WITH_SOUND="lq-old-client"/' "${OLD}/7.Audio/settings-installer.sh"
    for Q in $(cat "${DIR}/running") ; do qvm-start -q --skip-if-running "${Q}" </dev/null ; done
    ! exists core-tor || { qvm-start -q --skip-if-running core-tor </dev/null ; until_ok 300 tor || echo "note    no Tor, downloads may fail" ; }
    touch "${DIR}/sound"
    qvm-create --class AppVM --template "$(qubes-prefs default_template)" --label gray lq-old-client </dev/null && qvm-prefs lq-old-client netvm "" </dev/null || exit 1
    if ! ( cd "${OLD}/7.Audio" && PATH="${DIR}/bin:${PATH}" ./install.sh </dev/null ) ; then
        echo "note    0.98's 7.Audio does not install here, so there is no sound to upgrade"
        for Q in lq-old-client core-sound ; do qvm-shutdown --wait "${Q}" </dev/null ; qvm-remove -f "${Q}" </dev/null ; done
        qvm-shutdown --wait debian-core </dev/null
    fi
fi

step "Putting 0.98's files in place"
qvm-start -q debian-core </dev/null
engine detect "${DIR}/state.json" && engine detect-core "${DIR}/state.json" || exit 1
python3 "${HERE}/put-old.py" "${MAIN}" "${OLD}" "${DIR}/state.json" </dev/null || exit 1
qvm-shutdown --wait debian-core </dev/null

STRICT=no
restart_all
look "0.98"
# 0.98 finds the newer files of the installed Liteqube on the private disks. Those alarms are not the upgrade's
for Q in $(sed -n 's/ private$//p' "${DIR}/volumes") ; do
    ! up "${Q}" || in_qube "${Q}" 'chattr -R -f -i /rw/QUARANTINE ; rm -rf /rw/QUARANTINE'
done
STRICT=yes
list_files old

step "THE UPGRADE from 0.98"
cd "${MAIN}" || exit 1
printf 'y\ny\n' | ./upgrade.sh
./upgrade.sh --status
check "the upgrade ended well" grep -qx 'status=upgraded' ~/.liteqube-upgrade/current/meta
[ "${FAILED}" = 0 ] || exit 1
restart_all
look "after the upgrade"
T=300
check "debian-core gets its lists of packages" eval "in_qube debian-core 'apt-get -q update -o APT::Update::Error-Mode=any && echo yes' | tee /dev/stderr | grep -q '^yes$'"
T=60
qvm-shutdown --wait debian-core </dev/null

step "UNDOING THE UPGRADE with upgrade.sh"
./upgrade.sh --rollback --yes
check "the rollback ended well" grep -qx 'status=rolled-back' ~/.liteqube-upgrade/current/meta
[ "${FAILED}" = 0 ] || way_back
echo y | ./upgrade.sh --finalize
list_files undone
check "after the rollback all files are 0.98's again" same old undone
way_back
