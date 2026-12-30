#!/bin/sh

# Tray icons for WiFi, Tor, VPN and sound in dom0's panel

# Where to get the program. The file has to be the one that lq-tray/lq-tray.sha256 names. If you
# would rather build it yourself, run lq-tray/build.sh and put the result at files/lq-tray.
LQ_TRAY_URL="https://github.com/arkenoi/liteqube/releases/download/lq-tray-0.1.0/lq-tray"


#########################################################################
#       Do not edit code below unless you know what you are doing       #
#########################################################################

# dom0 changes:
# puts lq-tray and lq-tray-call into /usr/local/bin
# creates /etc/liteqube/lq-tray.conf, if there is none
# starts lq-tray at login (/etc/xdg/autostart)

. ../.lib/lib.sh
set -e

CONFIG="/etc/liteqube/lq-tray.conf"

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
if [ ! -e "${CONFIG}" ] ; then
    sudo mkdir -p /etc/liteqube
    # The unikernels come first: where one is installed, it is the one in use
    sed -e "s/^wifi=.*/wifi=$(first_qube core-net)/" \
        -e "s/^tor=.*/tor=$(first_qube core-tor-u core-tor)/" \
        -e "s/^vpn=.*/vpn=$(first_qube core-vpn-u core-vpn)/" \
        -e "s/^sound=.*/sound=$(first_qube core-sound)/" \
        lq-tray/lq-tray.conf | sudo tee "${CONFIG}" >/dev/null
fi

message "STARTING ${YELLOW}lq-tray"
pkill -u "$(id -u)" -x lq-tray || true
[ -z "${DISPLAY}" ] || nohup /usr/local/bin/lq-tray "${CONFIG}" >/dev/null 2>&1 &

message "DONE! The settings are in ${CONFIG}"
exit 0
