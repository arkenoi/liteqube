#!/bin/bash
# Does Xfce's panel, the one of dom0, show the icons? It hides some that other trays show.
#
#   test/xfce.sh     needs xvfb, xfce4-panel, dbus-x11, x11-utils and imagemagick; leaves xfce.png in test/

cd "$(dirname "${0}")" || exit 1
export HOME="$(mktemp -d)" DISPLAY=":88"
export XDG_RUNTIME_DIR="${HOME}/run"
CONFIG="${HOME}/.config/xfce4/xfconf/xfce-perchannel-xml"
mkdir -p "${CONFIG}" && mkdir -m 700 "${XDG_RUNTIME_DIR}"

# One panel at the top with nothing but a tray
cat > "${CONFIG}/xfce4-panel.xml" <<EOF
<channel name="xfce4-panel" version="1.0">
  <property name="panels" type="array">
    <value type="int" value="1"/>
    <property name="panel-1" type="empty">
      <property name="position" type="string" value="p=6;x=0;y=0"/>
      <property name="length" type="uint" value="100"/>
      <property name="size" type="uint" value="30"/>
      <property name="plugin-ids" type="array"><value type="int" value="1"/></property>
    </property>
  </property>
  <property name="plugins" type="empty"><property name="plugin-1" type="string" value="systray"/></property>
</channel>
EOF
sed -e 's/^wifi=.*/wifi=core-net/' -e 's/^tor=.*/tor=core-tor/' -e 's/^vpn=.*/vpn=core-vpn/' -e 's/^sound=.*/sound=core-sound/' ../lq-tray.conf > "${HOME}/conf"

Xvfb "${DISPLAY}" -screen 0 800x600x24 >/dev/null 2>&1 & SCREEN=$!
sleep 1
eval "$(dbus-launch --sh-syntax)"
xfce4-panel --disable-wm-check >/dev/null 2>&1 & PANEL=$!
../lq-tray "${HOME}/conf" & ICONS=$!

# The last field is the place on the screen, such as +64+4. A hidden icon is at +-9999.
places() { xwininfo -root -tree | grep -E '"(WiFi|Tor|VPN|Sound)' | awk '{ print $NF }' ; }
# The first start of the panel can take long. An icon that isn't in it yet is at the screen's corner.
for TRY in $(seq 30) ; do
    [ "$(places | grep -cvE '^\+0\+0$|-')" -eq 4 ] && break
    sleep 1
done
import -window root -crop 800x40+0+0 +repage xfce.png

FAILED=0
PLACES="$(places)"
for ICON in 1 2 3 4 ; do
    PLACE="$(echo "${PLACES}" | sed -n "${ICON}p")"
    case "${PLACE}" in
        ""|*-*|+0+0) echo "FAILED  icon ${ICON} is on the panel: ${PLACE}" ; FAILED=1 ;;
        *)      echo "ok      icon ${ICON} is on the panel: ${PLACE}" ;;
    esac
done

kill "${ICONS}" "${PANEL}" "${SCREEN}" "${DBUS_SESSION_BUS_PID}" 2>/dev/null
rm -rf "${HOME}"
exit "${FAILED}"
