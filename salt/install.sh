#!/bin/bash
#
# Install Liteqube with Salt, the configuration management that comes with Qubes OS. Run it in dom0 as your normal user.
# So far there are only states for 1.Base, see README.md in this folder.
#
# You can run it again at any time: Salt only changes what is not as it should be.

cd "$(dirname "${0}")/.." || exit 1
. .lib/lib.sh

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

vm_exists "${VM_CORE}" || ./install.sh --check base || exit 1

message "COPYING LITEQUBE TO ${YELLOW}/srv"
NEW="$(mktemp -d)"
cp -r salt/liteqube "${NEW}/"
mkdir "${NEW}/liteqube/release"
cp -r --parents .lib/lib.sh 1.Base "${NEW}/liteqube/release"
# To set up a template, qubesctl copies all of /srv, and stops at a link that leads nowhere. So none go there, but a list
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

message "DONE!"
