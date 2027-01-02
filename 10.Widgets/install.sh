#!/bin/sh

# Where the tray icons for WiFi, Tor, VPN and sound run: "core-control", a disposable qube of their
# own, or "dom0", which needs less memory. Only for the first installation: lq-widgets changes it later.
WIDGETS="core-control"

# Where to get the program. The file has to be the one that lq-tray/lq-tray.sha256 names. If you
# would rather build it yourself, run lq-tray/build.sh and put the result at files/lq-tray.
LQ_TRAY_URL="https://github.com/arkenoi/liteqube/releases/download/lq-tray-0.4.1/lq-tray"


#########################################################################
#       Do not edit code below unless you know what you are doing       #
#########################################################################

# dom0 changes:
# puts lq-tray and lq-tray-call into /usr/local/bin, lq-widgets into ~/bin
# creates /etc/liteqube with their files; lq-tray.conf there is kept if it exists, but for the font
# creates the qube $VM_CONTROL
# lq-widgets then switches the icons on: a file in /etc/qubes/policy.d or in /etc/xdg/autostart

. ../.lib/lib.sh
set -e

COLOR_CONTROL="purple"
CONTROL_CONFIG="/etc/protect/template.${VM_CONTROL}/config/lq-tray.conf"

is_our_build()
{
    [ x"$(sha256sum < files/lq-tray)" = x"$(cut -d' ' -f1 lq-tray/lq-tray.sha256)  -" ]
}

# The first of the given qubes that exists
first_qube()
{
    for VM in "$@" ; do
        vm_exists "${VM}" && echo "${VM}" && return
    done
    true
}

# All of the given qubes that exist
every_qube()
{
    for VM in "$@" ; do
        vm_exists "${VM}" && printf '%s ' "${VM}"
    done
    true
}

# lq-tray.conf with this computer's qubes. The unikernels come first: where one is installed, it is
# the one in use.
settings()
{
    sed -e "s/^wifi=.*/wifi=$(first_qube core-net)/" \
        -e "s/^tor=.*/tor=$(every_qube core-tor-u core-tor)/" \
        -e "s/^vpn=.*/vpn=$(first_qube core-vpn-u core-vpn)/" \
        -e "s/^sound=.*/sound=$(first_qube core-sound)/" \
        "$@" lq-tray/lq-tray.conf
}

# The font that dom0's desktop uses: FONT_FILE, and FONT_SIZE in pixels
find_font()
{
    FONT="$(xfconf-query -c xsettings -p /Gtk/FontName 2>/dev/null || echo "Sans 10")"
    DPI="$(xfconf-query -c xsettings -p /Xft/DPI 2>/dev/null || echo 96)"
    ZOOM="$(xfconf-query -c xsettings -p /Gdk/WindowScalingFactor 2>/dev/null || echo 1)"
    # -1: nothing chosen, then it is 96
    [ "${DPI}" -gt 0 ] || DPI=96
    # "Noto Sans 10": the last word is the size in points, 72 to an inch
    FONT_FILE="$(fc-match -f '%{file}' "${FONT% *}")"
    FONT_SIZE="$(echo "${FONT##* } ${DPI} ${ZOOM}" | awk '{ printf "%.1f", $1 * $2 / 72 * $3 }')"
}

if [ x"${WIDGETS}" = x"core-control" ] && ! vm_exists "${VM_GUI}" ; then
    message "ERROR: ${YELLOW}${VM_GUI}${PREFIX} NOT FOUND, RUN ${YELLOW}install-gui.sh${PREFIX} IN 1.Base FIRST"
    exit 1
fi

if [ ! -e files/lq-tray ] ; then
    message "DOWNLOADING ${YELLOW}lq-tray"
    dom0_download "${LQ_TRAY_URL}" files/lq-tray
fi
if ! is_our_build ; then
    message "ERROR: ${YELLOW}files/lq-tray${PREFIX} IS NOT THE BUILD THAT ${YELLOW}lq-tray/lq-tray.sha256${PREFIX} NAMES, EXITING"
    exit 1
fi

message "CONFIGURING ${YELLOW}dom0"
push_files "dom0"
sudo install -m 755 files/lq-tray /usr/local/bin/lq-tray
[ -e /etc/liteqube/lq-tray.conf ] || settings | sudo tee /etc/liteqube/lq-tray.conf >/dev/null
find_font
sudo sed -i -e "s|^font=.*|font=${FONT_FILE}|" -e "s|^font-size=.*|font-size=${FONT_SIZE}|" /etc/liteqube/lq-tray.conf
dom0_install_command lq-widgets

if vm_exists "${VM_GUI}" ; then
    message "CONFIGURING ${YELLOW}${VM_GUI}"
    qvm-start --quiet --skip-if-running "${VM_GUI}"
    push_command "${VM_GUI}" "mount / -o rw,remount"
    push_files "${VM_GUI}"
    push_command "${VM_GUI}" "cat > /usr/bin/lq-tray && chmod 755 /usr/bin/lq-tray" < files/lq-tray
    settings -e "s/^notify=.*/notify=yes/" -e "s/^ascii=.*/ascii=no/" | \
        push_command "${VM_GUI}" "[ -e ${CONTROL_CONFIG} ] && cat >/dev/null || cat > ${CONTROL_CONFIG} ; chmod 644 ${CONTROL_CONFIG}"
    push_command "${VM_GUI}" "mkdir -p /usr/share/lq-tray && cat > /usr/share/lq-tray/font && chmod 644 /usr/share/lq-tray/font" < "${FONT_FILE}"
    push_command "${VM_GUI}" "sed -i -e 's|^font=.*|font=/usr/share/lq-tray/font|' -e 's|^font-size=.*|font-size=${FONT_SIZE}|' ${CONTROL_CONFIG}"
    add_line "${VM_GUI}" "/etc/hosts" "127.0.1.1       ${VM_CONTROL}"
    vm_shutdown "${VM_GUI}"

    if ! vm_exists "${VM_CONTROL}" ; then
        message "CREATING ${YELLOW}${VM_CONTROL}"
        qvm-create --class DispVM --template "${VM_GUI_DVM}" --label "${COLOR_CONTROL}" "${VM_CONTROL}"
    fi
    # 200 is enough on a screen of 2048x1536, 180 is not. A larger screen needs some more
    vm_configure "${VM_CONTROL}" 'pvh' 240 '' ''
    setup_permissions "${VM_CONTROL}"
fi

# Icons that are in use stay where they are
IN_USE="$(~/bin/lq-widgets)"
[ x"${IN_USE}" = x"none" ] || WIDGETS="${IN_USE}"
message "SWITCHING ON THE ICONS IN ${YELLOW}${WIDGETS}"
~/bin/lq-widgets "${WIDGETS}"

message "DONE!"
echo "Settings: /etc/liteqube/lq-tray.conf for icons in dom0, ${CONTROL_CONFIG} in ${VM_GUI} for ${VM_CONTROL}."
exit 0
