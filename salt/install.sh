#!/bin/bash
#
# Install Liteqube with Salt, the configuration management that comes with Qubes OS. Run it in dom0 as your normal user:
#
#   salt/install.sh              1.Base
#   salt/install.sh network      1.Base and 2.Network
#
# So far there are only states for these two, see README.md in this folder.
# You can run it again at any time: Salt only changes what is not as it should be.

cd "$(dirname "${0}")/.." || exit 1
. .lib/lib.sh

case "$*" in
    "" | base) PARTS="1.Base" ;;
    network | "base network") PARTS="1.Base 2.Network" ;;
    *) echo "So far there are only base and network" ; exit 1 ;;
esac

# step SLS [TEMPLATE]: bring dom0, or a template, into the state that the file SLS describes
step()
{
    message "SALT: ${YELLOW}${1}"
    if [ -z "${2}" ] ; then
        sudo qubesctl state.apply "liteqube.${1}"
    else
        sudo qubesctl --skip-dom0 --show-output --targets="${2}" state.apply "liteqube.${1}"
    fi || { message "THIS STEP FAILED. When the cause is gone, run this again." ; exit 1 ; }
}

# network COMMAND: run it in the folder 2.Network, with the settings of install.sh there and its shared.sh
network()
{
    (
        cd 2.Network || exit 1
        eval "$(sed '/Do not edit code below/,$d' install.sh)"
        [ ! -f "${LQ_SETTINGS}" ] || . "${LQ_SETTINGS}"
        . ./shared.sh
        set -e
        eval "${1}"
    ) || { message "THIS STEP FAILED. When the cause is gone, run this again." ; exit 1 ; }
}

# In an installation that exists already, a new rule must not go unnoticed. Say so at the end, also when a step fails
RULES_BEFORE="$(sudo cat "${LQ_POLICYFILE}" 2>/dev/null)"
show_new_rules()
{
    NEW_RULES="$(sudo cat "${LQ_POLICYFILE}" 2>/dev/null | grep -vxF "${RULES_BEFORE}")"
    [ -n "${RULES_BEFORE}" ] && [ -n "${NEW_RULES}" ] || return
    message "ATTENTION: THESE RULES ARE NEW IN ${YELLOW}${LQ_POLICYFILE}"
    echo "${NEW_RULES}"
    notify-send --urgency critical "Liteqube: new rules in dom0" "${NEW_RULES}" 2>/dev/null
}
trap show_new_rules EXIT

# install.sh looks for problems, in the parts that are not there yet
TO_CHECK=""
vm_exists "${VM_CORE}" || TO_CHECK="base"
if [[ "${PARTS}" = *2.Network* ]] ; then
    vm_exists "${VM_NET}" || TO_CHECK="${TO_CHECK} network"
fi
[ -z "${TO_CHECK}" ] || ./install.sh --check ${TO_CHECK} || exit 1

# All downloads and questions come first: nothing has changed until they are done
if [[ "${TO_CHECK}" = *network ]] ; then
    network '[ x"${USE_MIRAGE}" != x"True" ] || [ -e /var/lib/qubes/vm-kernels/mirage-firewall/vmlinuz ] || download_firewall_image'
    network '[ x"${NETVM_WIFI}" != x"True" ] || read_wifi_networks'
fi
if [[ "${PARTS}" = *2.Network* ]] ; then
    network '[ x"${USE_MIRAGE_TOR}" != x"True" ] || copy_mirage_tor_image'
    network '[ x"${WHONIX_WORKSTATIONS}" != x"True" ] || download_onion_grater'
fi

message "COPYING LITEQUBE TO ${YELLOW}/srv"
NEW="$(mktemp -d)"
cp -r salt/liteqube "${NEW}/"
mkdir "${NEW}/liteqube/release"
cp -r --parents .lib/lib.sh ${PARTS} "${NEW}/liteqube/release"
# To set up a template, qubesctl copies all of /srv into other qubes. So no WiFi networks and other secrets go there
rm -rf "${NEW}"/liteqube/release/2.Network/{files/{AccessPoints,AccessPoints-secure,RandomSeed},default.net-appvm/core-net}
# It stops at a link that leads nowhere, so a list goes there instead of links
for FOLDER in "${NEW}"/liteqube/release/[0-9]*/{default*,custom} ; do
    ( cd "${FOLDER}" && find . -type l -printf '%p\t%l\n' > links && find . -type l -delete )
done
sudo rm -rf /srv/salt/liteqube /srv/pillar/liteqube
sudo cp -r "${NEW}/liteqube" /srv/salt/
sudo cp -r salt/pillar /srv/pillar/liteqube
rm -rf "${NEW}"
sudo qubesctl top.enable liteqube.settings pillar=True >/dev/null || exit 1

step base.dom0
step base.debian-core "${VM_CORE}"
step base.qubes
step base.gui-core "${VM_GUI}"
step base.gui-dvm

if [[ "${PARTS}" = *2.Network* ]] ; then
    [[ "${TO_CHECK}" != *network ]] || network save_settings
    step network.debian-core "${VM_CORE}"
    step network.qubes
    # core-net is marked as new until the network has been handed over to it
    if qvm-features "${VM_NET}" liteqube-new >/dev/null 2>&1 ; then
        # Not with Salt, because of the passwords
        network '[ x"${NETVM_WIFI}" != x"True" ] || store_wifi_networks ; vm_shutdown "${VM_CORE}" ; vm_shutdown "${VM_KEYS}"'
    fi
    step network.handover
    network '[ x"${USE_MIRAGE_TOR}" != x"True" ] || VM_TOR="${VM_TOR_U}"
             message "TO TORIFY A QUBE, SET ITS NETVM TO ${YELLOW}${VM_TOR}${PREFIX}: IT GETS CIRCUITS OF ITS OWN"'
fi

message "DONE!"
