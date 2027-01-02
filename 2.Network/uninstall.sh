#!/bin/sh

chmod +x ../.lib/lib.sh
. ../.lib/lib.sh
SYS_NET="sys-net"
SYS_FIREWALL="sys-firewall"
SYS_WHONIX="sys-whonix"
# The Tor unikernel's qube (USE_MIRAGE_TOR), as install.sh names it
VM_TOR_U="$(sed -n 's/^VM_TOR_U="\(.*\)"$/\1/p' ./install.sh | tail -n 1)"
VM_TOR_U="${VM_TOR_U:-core-tor-u}"

#sudo cp ./qubes-dom0.repo /etc/yum.repos.d
#sudo vi /etc/yum.repos.d/qubes-templates.repo

# core-net-bsd (install-openbsd-net.sh): back to core-net first, then away with it
if vm_exists core-net-bsd ; then
    [ ! -x ~/bin/lq-openbsd-net ] || ~/bin/lq-openbsd-net rollback
    ./install-openbsd-net.sh remove
fi

qvm-shutdown --quiet --wait --force "${VM_UPDATE}"
qvm-shutdown --quiet --wait --force "${VM_FW_TOR}" 2>/dev/null
qvm-shutdown --quiet --wait --force "${VM_TOR_U}" 2>/dev/null
qvm-shutdown --quiet --wait --force "${VM_TOR}"
qvm-shutdown --quiet --wait --force "${VM_FW_NET}"
qvm-shutdown --quiet --wait --force "${VM_NET}"
qvm-shutdown --quiet --wait --force "${VM_FW_DVM}"
qvm-shutdown --quiet --wait --force "${VM_FW_BASE}"
qvm-shutdown --quiet --wait --force "${VM_CORE}"

qvm-start --quiet --skip-if-running "${SYS_FIREWALL}"
qubes-prefs --quiet --set default_netvm "${SYS_FIREWALL}"
qubes-prefs --quiet --set updatevm "${SYS_WHONIX}"
qubes-prefs --quiet --set clockvm "${SYS_FIREWALL}"

qvm-prefs --set "${SYS_NET}" autostart True
qvm-prefs --set "${SYS_FIREWALL}" autostart True

if [ -d /tmp/liteqube-rollback.2 ] ; then
    [ ! -e /tmp/liteqube-rollback.2/50-config-updates.policy ] || sudo cp /tmp/liteqube-rollback.2/50-config-updates.policy /etc/qubes/policy.d/
    sudo cp /tmp/liteqube-rollback.2/40-config-liteqube.policy /etc/qubes/policy.d/
    qubes-prefs --quiet --set updatevm `cat /tmp/liteqube-rollback.2/updatevm`
    sudo cp /tmp/liteqube-rollback.2/qubes-dom0.repo /etc/yum.repos.d
    [ ! -e /tmp/liteqube-rollback.2/dnf.conf ] || sudo cp /tmp/liteqube-rollback.2/dnf.conf /etc/dnf/dnf.conf
    qvm-volume revert "${VM_CORE}:root" `cat /tmp/liteqube-rollback.2/snapshot-${VM_CORE}-root.id`
    qvm-volume revert "${VM_CORE}:private" `cat /tmp/liteqube-rollback.2/snapshot-${VM_CORE}-private.id`
else
    message "ROLLBACK DIRECTORY NOT FOUND"
fi
# The rollback copy may come from a re-run of install.sh, so it may hold Liteqube's state too: the
# clean-ups below run either way.
# dom0's dnf went through the SOCKS port of core-tor or core-tor-u, which go now
sudo sed -i -E '/^proxy=socks5h:\/\/[0-9.]+:9050$/d' /etc/dnf/dnf.conf
case "$(qubes-prefs --get updatevm 2>/dev/null)" in
    "${VM_UPDATE}"|"${VM_FW_TOR}"|"${VM_TOR}"|"${VM_TOR_U}"|"${VM_FW_NET}"|"${VM_NET}")
        qubes-prefs --quiet --set updatevm "${SYS_WHONIX}" ;;
esac
remove_permissions_of "${VM_NET}" "${VM_TOR}" "${VM_TOR_U}" "${VM_UPDATE}" "${VM_FW_NET}" "${VM_FW_TOR}" "${VM_FW_DVM}" "${VM_FW_BASE}"
# install.sh pointed the templates' update proxy at core-update in the Global Config file: drop those
# rules so that the Qubes defaults apply again
if grep -qsE "target=${VM_UPDATE}([[:space:]]|\$)" /etc/qubes/policy.d/50-config-updates.policy ; then
    remove_redirects_to /etc/qubes/policy.d/50-config-updates.policy "${VM_UPDATE}"
    message "CHECK THE UPDATE PROXY OF YOUR TEMPLATES IN ${YELLOW}Qubes Global Config"
fi

message "MOVING WHONIX WORKSTATIONS BACK TO ${YELLOW}${SYS_WHONIX}"
qvm-ls --raw-data --tags anon-vm --fields NAME,NETVM 2>/dev/null | while IFS='|' read -r VM NETVM ; do
    case "${NETVM}" in
        "${VM_TOR}"|"${VM_FW_TOR}")
            message "SETTING NETVM OF ${YELLOW}${VM}${PREFIX} TO ${YELLOW}${SYS_WHONIX}"
            qvm-prefs --quiet --set "${VM}" netvm "${SYS_WHONIX}" 2>/dev/null || qvm-prefs --quiet --set "${VM}" netvm '' 2>/dev/null || true
            ;;
    esac
done

message "RESETTING NETVM OF QUBES STILL USING LITEQUBE NETWORK QUBES"
# Qubes behind the Tor qubes get no network instead of the clearnet default
for VM in "${VM_FW_TOR}" "${VM_TOR_U}" "${VM_TOR}" ; do
    vm_release_netvm "${VM}" ""
done
for VM in "${VM_UPDATE}" "${VM_FW_NET}" "${VM_NET}" ; do
    vm_release_netvm "${VM}"
done

qvm-remove --force "${VM_UPDATE}"
vm_exists "${VM_FW_TOR}" && qvm-remove --force "${VM_FW_TOR}"
vm_exists "${VM_TOR_U}" && qvm-remove --force "${VM_TOR_U}"
qvm-remove --force "${VM_TOR}"
qvm-remove --force "${VM_FW_NET}"
qvm-remove --force "${VM_NET}"
qvm-remove --force "${VM_FW_DVM}"
qvm-remove --force "${VM_FW_BASE}"

# The Tor unikernel's kernel, once no qube uses it (only when qvm-ls could tell)
if [ -d /var/lib/qubes/vm-kernels/mirage-tor ] ; then
    if KERNELS="$(qvm-ls --raw-data --fields NAME,KERNEL)" && ! echo "${KERNELS}" | cut -d'|' -f2 | grep -qx mirage-tor ; then
        sudo rm -rf /var/lib/qubes/vm-kernels/mirage-tor
    fi
fi
