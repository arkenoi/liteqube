#!/bin/bash
# Run lq-tray on a virtual screen with a small tray, send it statuses and look at the icons.
#
#   test/run.sh     needs xvfb, stalonetray and imagemagick; leaves pictures in test/

cd "$(dirname "${0}")" || exit 1
DIR="$(mktemp -d)"
cp ../lq-tray "${DIR}/lq-tray"
export DISPLAY=":87" XDG_RUNTIME_DIR="${DIR}/run"
mkdir -m 700 "${XDG_RUNTIME_DIR}"
rm -f ./*.png
FAILED=0

# In place of qrexec: write down each call, and answer as the qubes do
cat > "${DIR}/lq-tray-call" <<EOF
#!/bin/sh
echo "\$*" >> "${DIR}/calls"
[ "\$2" != "liteqube.VpnStatus" ] || echo "disconnected: no profile"
[ "\$1" != "core-tor" ]
EOF
chmod +x "${DIR}/lq-tray-call"
printf 'wifi=core-net\ntor=core-tor\nvpn=core-vpn-u\nsound=core-sound\nnotify=yes\nforeground=#ffffff\nbackground=#303030\n' > "${DIR}/conf"

check() { if "${@:2}" ; then echo "ok      ${1}" ; else echo "FAILED  ${1}" ; FAILED=1 ; fi ; }
signal() { "${DIR}/lq-tray" signal "$@" ; }
called() { grep -qxF "$1" "${DIR}/calls" ; }
picture() { sleep 0.5 ; import -window root -crop 192x48+0+0 +repage "$1.png" ; }
# Each icon has 48 x 48 pixels: how many of icon $2 (0 to 3) in picture $1 have the colour $3?
pixels() { convert "$1.png" -crop "48x48+$(( $2 * 48 ))+0" +repage -fill black +opaque "$3" -fill white -opaque "$3" -format '%[fx:int(mean*w*h+0.5)]' info: ; }
lit() { [ "$(pixels "$1" "$2" '#ffffff')" -gt 100 ] ; }
dark() { [ "$(pixels "$1" "$2" '#ffffff')" -eq 0 ] && [ "$(pixels "$1" "$2" '#303030')" -lt 2200 ] ; }
start_tray() { stalonetray --geometry 4x1+0+0 --icon-size 48 --slot-size 48 --background '#303030' --window-type normal >/dev/null 2>&1 & TRAY=$! ; }

Xvfb "${DISPLAY}" -screen 0 800x600x24 >/dev/null 2>&1 & SCREEN=$!
sleep 1
"${DIR}/lq-tray" "${DIR}/conf" & ICONS=$!
sleep 0.5
start_tray
picture 1-start
for SERVICE in "core-net liteqube.WifiMonitor" "core-tor liteqube.TorMonitor" "core-vpn-u liteqube.VpnStatus" "core-sound liteqube.SoundVolume+NOOP" ; do
    check "asks at the start: ${SERVICE}" called "${SERVICE}"
done
check "a tray that starts later gets the icons, grey" dark 1-start 0
check "VPN is not connected: the line across" lit 1-start 2
check "the icons name their smallest size" sh -c 'xprop -id "$(xwininfo -root -tree | grep -o "0x[0-9a-f]* \"Tor: " | cut -d" " -f1)" WM_NORMAL_HINTS | grep -q "minimum size: 22 by 22"'

signal SignalWifi EN-1 ; signal SignalWifi "AP-My_net" ; signal SignalWifi ST-100 ; signal SignalWifi SI-60
signal SignalTor 60 ; signal SignalVPN connected ; signal SignalSound U40
picture 2-connected
for ICON in 0 1 2 3 ; do check "icon ${ICON} is lit" lit 2-connected "${ICON}" ; done
check "says that the VPN is connected" called "dom0 liteqube.Message+VPN_connected"

kill "${TRAY}" ; sleep 0.5 ; start_tray ; sleep 0.5
picture 3-new-tray
check "a new tray gets the same icons" lit 3-new-tray 0
check "only one lq-tray at a time" eval '! "${DIR}/lq-tray" "${DIR}/conf" 2>/dev/null'
kill "${SCREEN}" ; sleep 0.5
check "ends together with the screen" eval '! kill -0 "${ICONS}" 2>/dev/null'

kill "${TRAY}" "${ICONS}" 2>/dev/null
rm -r "${DIR}"
exit "${FAILED}"
