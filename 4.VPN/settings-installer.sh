#!/bin/sh

# If not empty, vpn over ssh will be installed
VPN_SSH="True"

# If not empty, OpenVpn will be installed
VPN_OVPN="True"

# EXPERIMENTAL. If not empty, the WireGuard unikernel (qubes-mirage-vpn) will be
# installed as core-vpn-u, a qube of its own beside core-vpn. Nothing of the
# qubes behind it leaves outside the tunnel: without one, they have no network.
VPN_WG=""
# The unikernel's image is yours to put at VPN_WG_IMAGE. It is installed only if
# its sha256 is VPN_WG_SHA256; for another build, set that to its sha256.
VPN_WG_IMAGE="./files.wg/qubes-vpn.xen"
VPN_WG_SHA256="559eaf3f96c4d38f88e96d6eda5b4f44cd8f7a2807b295536dc71e32f1fd4b54"
VPN_WG_MEM=64
# The profile to connect to whenever the qube starts: NAME, for NAME.conf in
# ./files.wg. Leave empty to connect with 'lq-vpn wg NAME' only.
VPN_WG_PROFILE=""
