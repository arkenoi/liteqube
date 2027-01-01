#!/bin/bash
# Run lq-tray on a virtual screen with a small tray, send it statuses and look at the icons.
#
#   test/run.sh     needs xvfb, stalonetray, xdotool and imagemagick; leaves pictures in test/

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
case "\$2" in
    liteqube.VpnStatus) echo "disconnected: no profile" ;;
    liteqube.WifiList)
        echo "4d79206e6574 73 wpa-psk 11111111-2222-3333-4444-555555555555 yes"
        echo "4f66666963652032 40 sae aaaaaaaa-2222-3333-4444-555555555555 no"
        echo "4361666520d09cd0b8d180 88 open - no"
        echo "4e65696768626f7572 55 wpa-psk - no"
        echo "656475726f616d 20 wpa-eap - no" ;;
    liteqube.WifiConnect*) exit 1 ;;
    liteqube.WifiNew) cat > "${DIR}/new" ;;
    liteqube.SoundVolume+*) sleep 0.3 ;;
esac
[ "\$1" != "core-tor" ] || exit "\$(cat "${DIR}/tor")"
EOF
echo 126 > "${DIR}/tor"   # not running
chmod +x "${DIR}/lq-tray-call"
printf 'wifi=core-net\ntor=core-tor-u core-tor\nvpn=core-vpn-u\nsound=core-sound\nvpn-profiles=home work\nnotify=yes\nforeground=#ffffff\nbackground=#303030\nfont-size=26\npictures=%s\n' "${DIR}" > "${DIR}/conf"

check() { if "${@:2}" ; then echo "ok      ${1}" ; else echo "FAILED  ${1}" ; FAILED=1 ; fi ; }
signal() { QREXEC_REMOTE_DOMAIN="${FROM:-core-tor}" "${DIR}/lq-tray" signal "$@" ; }
called() { grep -qxF "$1" "${DIR}/calls" ; }
picture() { sleep 0.5 ; import -window root -crop 192x48+0+0 +repage "$1.png" ; }
# Each icon has 48 x 48 pixels: how many of icon $2 (0 to 3) in picture $1 have the colour $3?
pixels() { convert "$1.png" -crop "48x48+$(( $2 * 48 ))+0" +repage -fill black +opaque "$3" -fill white -opaque "$3" -format '%[fx:int(mean*w*h+0.5)]' info: ; }
lit() { [ "$(pixels "$1" "$2" '#ffffff')" -gt 100 ] ; }
dark() { [ "$(pixels "$1" "$2" '#ffffff')" -eq 0 ] && [ "$(pixels "$1" "$2" '#303030')" -lt 2200 ] ; }
# Click on icon $1 with button $2 (1 is the left one, 4 and 5 are the wheel), or on row $2 of menu $1.
# The title is row 0; the line below it is counted in. With letters of 26 pixels, menus have twice the usual size.
icon() { xdotool mousemove "$(( $1 * 48 + 24 ))" 24 click "${2:-1}" ; sleep 0.3 ; }
row() { xdotool mousemove --window "$(xdotool search --name "^$1\$" | tail -1)" "${3:-60}" "$(( 2 * (4 + $2 * 27 + 13 + 9) ))" click 1 ; sleep 0.3 ; }
window() { sleep 0.5 ; import -window "$(xdotool search --name "^$1\$" | tail -1)" "$2.png" ; }
open() { [ "$(xdotool search --name "^$1\$" | wc -l)" -eq 1 ] ; }
start_tray() { stalonetray --geometry 4x1+0+0 --icon-size 48 --slot-size 48 --background '#303030' --window-type normal >/dev/null 2>&1 & TRAY=$! ; }

Xvfb "${DISPLAY}" -screen 0 800x600x24 >/dev/null 2>&1 & SCREEN=$!
sleep 1
"${DIR}/lq-tray" "${DIR}/conf" & ICONS=$!
sleep 0.5
start_tray
picture 1-start
for SERVICE in "core-net liteqube.WifiMonitor" "core-tor liteqube.TorMonitor" "core-tor-u liteqube.TorMonitor" "core-vpn-u liteqube.VpnStatus" "core-sound liteqube.SoundVolume+NOOP" ; do
    check "asks at the start: ${SERVICE}" called "${SERVICE}"
done
check "a tray that starts later gets the icons, grey" dark 1-start 0
check "VPN is not connected: the line across" lit 1-start 2

# a moment for the program to hear the signal
title() { sleep 0.3 ; xwininfo -root -tree | grep -qF "\"$1\"" ; }
check "Tor's qube isn't running: inactive, the line across" eval 'title "Tor is inactive" && lit 1-start 1'

# KDE with Wayland shows what the X server itself paints, so that has to be the icon, too
kill -STOP "${ICONS}"
BAR="$(xdotool search --class stalonetray | tail -1)"
xdotool windowunmap --sync "${BAR}" windowmap --sync "${BAR}"
picture painted
kill -CONT "${ICONS}"
check "the X server paints the icon without lq-tray's help" lit painted 1
rm painted.png

# Pictures from files: a green one, the same with a line missing, and one that is too big for the tray
xpm() { echo "/* XPM */ static char *a[] = {" ; echo "\"$1 $1 1 1\", \"x c #00ff00\"," ; for LINE in $(seq "$2") ; do printf '"%*s",\n' "$1" "" | tr ' ' x ; done ; echo "};" ; }
green() { xpm "$1" "$2" > "${DIR}/wifi-unknown.xpm" ; signal SignalWifi nothing-new ; picture files ; [ "$(pixels files 0 '#00ff00')" -eq "$3" ] ; }
check "a picture from a file is the icon" green 22 22 484
check "a broken file: our own icon" eval 'green 22 21 0 && dark files 0'
check "a picture that doesn't fit: our own icon" eval 'green 60 60 0 && dark files 0'
rm files.png "${DIR}/wifi-unknown.xpm"

echo 1 > "${DIR}/tor" ; icon 1 ; icon 1
check "it runs, but the call fails: no answer" title "Tor: no answer"
echo 0 > "${DIR}/tor" ; icon 1 ; icon 1
check "it answers without a state: inactive" title "Tor is inactive"
echo 126 > "${DIR}/tor" ; FROM=core-tor-u signal SignalTor 100 ; icon 1 ; icon 1
check "the other Tor qube is connected: that is enough" title "Tor is connected"
FROM=core-tor-u signal SignalTor 200
check "until that one isn't either" title "Tor is inactive"
FROM=other signal SignalTor 100
check "a qube that isn't in the settings doesn't count" title "Tor is inactive"

BEFORE="$(grep -c WifiMonitor "${DIR}/calls")"
signal SignalWifi EN-1 ; signal SignalWifi "AP-My_net" ; signal SignalWifi ST-100
picture 9-no-level
check "no level has come yet: grey, and no percentage" eval 'dark 9-no-level 0 && title "WiFi: My_net"'
check "and core-net was asked for it once" [ "$(grep -c WifiMonitor "${DIR}/calls")" -eq "$(( BEFORE + 1 ))" ]
signal SignalWifi SI-60
signal SignalTor 60 ; signal SignalVPN connected ; signal SignalSound U40
picture 2-connected
for ICON in 0 1 2 3 ; do check "icon ${ICON} is lit" lit 2-connected "${ICON}" ; done
check "says that the VPN is connected" called "dom0 liteqube.Message+VPN_connected"

signal SignalWifi LN-1
picture 10-wired
check "the cable is in use: the icon and the text say so" eval 'lit 10-wired 0 && title "Wired network, WiFi: My_net, 60 %"'
signal SignalWifi LN-0
check "and WiFi again when it is pulled out" title "WiFi: My_net, 60 %"

xdotool mousemove 24 24 ; sleep 0.8
check "resting on an icon shows its state" open Wifi
check "and that is just one row" [ "$(xdotool search --name '^Wifi$' getwindowgeometry | awk '/Geometry/ { print $2 }' | cut -dx -f2)" -eq 70 ]
window Wifi 8-wifi-state
check "but doesn't look for networks" eval '! grep -q WifiList "${DIR}/calls"'
xdotool mousemove 72 24 ; sleep 0.8
check "the next icon shows its own" eval 'open Tor && ! open Wifi'
xdotool mousemove 400 400 ; sleep 0.3
check "it closes when the pointer leaves" eval '! open Tor'
xdotool mousemove 24 24 ; sleep 0.1 ; xdotool mousemove 400 400 ; sleep 0.6
check "passing over an icon shows nothing" eval '! open Wifi'

icon 0
window Wifi 4-wifi
check "a menu stays open when the pointer leaves the icon" open Wifi
check "a click opens the WiFi menu" open Wifi
row Wifi 1
check "no call for the network in use" eval '! grep -q WifiConnect "${DIR}/calls"'
row Wifi 2
check "a click on a saved network connects" called "core-net liteqube.WifiConnect+aaaaaaaa-2222-3333-4444-555555555555"
window Wifi 5-wifi-failed
row Wifi 7   # there is a second line, but only a third of a row high
check "WiFi off" called "core-net liteqube.WifiSetState+off"
xdotool key Escape ; sleep 0.3
check "Escape closes the menu" eval '! open Wifi'
icon 0
sleep 0.5 ; row Wifi 4
check "for a new network, dom0 asks for the password" [ "$(cat "${DIR}/new")" = "$(printf '4e65696768626f7572\nwpa-psk')" ]
check "and the menu makes room for that" eval '! open Wifi'
icon 2
window Vpn 6-vpn
row Vpn 2
check "connects the VPN" called "core-vpn-u liteqube.VpnConnect+work"
icon 3
check "another icon closes the menu of the first" eval '! open Vpn'
window Sound 7-sound
row Sound 1 270
check "the slider sets the volume" called "core-sound liteqube.SoundVolume+50"
sleep 0.5 ; for STEP in 1 2 3 4 5 6 ; do xdotool mousemove 168 24 click 4 ; done ; sleep 1
check "the wheel ends at the right volume" called "core-sound liteqube.SoundVolume+80"
check "but not with a call for each step" [ "$(grep -c 'SoundVolume+[5-8]' "${DIR}/calls")" -lt 7 ]
icon 3
check "a second click closes the menu" eval '! open Sound'
icon 3 ; xdotool windowfocus "$(xdotool search --class stalonetray | head -1)" ; sleep 0.3
check "a click elsewhere closes the menu" eval '! open Sound'
icon 3 2
check "the middle button mutes" called "core-sound liteqube.SoundVolume+MUTE"

kill "${TRAY}" ; sleep 0.5 ; start_tray ; sleep 0.5
picture 3-new-tray
check "a new tray gets the same icons" lit 3-new-tray 0
check "only one lq-tray at a time" eval '! "${DIR}/lq-tray" "${DIR}/conf" 2>/dev/null'
kill "${SCREEN}" ; sleep 0.5
check "ends together with the screen" eval '! kill -0 "${ICONS}" 2>/dev/null'

kill "${TRAY}" "${ICONS}" 2>/dev/null
rm -r "${DIR}"
exit "${FAILED}"
