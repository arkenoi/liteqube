#!/bin/sh

chmod +x ../.lib/lib.sh
. ../.lib/lib.sh
SYS_NET="$(setting SYS_NET ./install.sh)"
SYS_FIREWALL="$(setting SYS_FIREWALL ./install.sh)"
SYS_WHONIX="$(setting SYS_WHONIX ./install.sh)"
# The Tor unikernel's qube (USE_MIRAGE_TOR), as install.sh names it
VM_TOR_U="$(setting VM_TOR_U ./install.sh)"
VM_TOR_U="${VM_TOR_U:-core-tor-u}"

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

BEFORE="${LQ_BEFORE}/2.Network"
UPDATES_POLICY="/etc/qubes/policy.d/50-config-updates.policy"
if [ -d "${BEFORE}" ] ; then
    message "RESTORING ${YELLOW}dom0${PREFIX} SETTINGS FROM ${YELLOW}${BEFORE}"
    [ ! -s "${BEFORE}/updatevm" ] || qubes-prefs --quiet --set updatevm "$(cat "${BEFORE}/updatevm")"
    # Not if you have written rules of your own there since
    if [ -e "${BEFORE}/50-config-updates.policy" ] && ! grep -v "target=${VM_UPDATE}" "${UPDATES_POLICY}" | grep -q '^[^#]' ; then
        sudo cp "${BEFORE}/50-config-updates.policy" "${UPDATES_POLICY}"
    fi
    rm -r "${BEFORE}"
    rmdir "${LQ_BEFORE}" 2>/dev/null
else
    message "${YELLOW}${BEFORE}${PREFIX} NOT FOUND. CHECK THE QUBE FOR dom0 UPDATES IN Qubes Global Config"
fi
# An installation made before these settings were kept has nothing to restore, so the clean-ups below run either way.
# dom0's dnf went through the SOCKS port of core-tor or core-tor-u, which go now
sudo sed -i -E '/^proxy=socks5h:\/\/[0-9.]+:9050$/d' /etc/dnf/dnf.conf
# Without Tor, dom0's updates need the ordinary addresses again
sudo sed -i -e 's|^#\(metalink = https://yum.qubes-os.org/\)|\1|' \
            -e 's|^baseurl = http://yum\.[a-z0-9]*\.onion/|#&|' /etc/yum.repos.d/qubes-dom0.repo
case "$(qubes-prefs --get updatevm 2>/dev/null)" in
    "${VM_UPDATE}"|"${VM_FW_TOR}"|"${VM_TOR}"|"${VM_TOR_U}"|"${VM_FW_NET}"|"${VM_NET}")
        qubes-prefs --quiet --set updatevm "${SYS_WHONIX}" ;;
esac
remove_permissions_of "${VM_NET}" "${VM_TOR}" "${VM_TOR_U}" "${VM_UPDATE}" "${VM_FW_NET}" "${VM_FW_TOR}" "${VM_FW_DVM}" "${VM_FW_BASE}"
# install.sh pointed the templates' update proxy at core-update in the Global Config file: drop those
# rules so that the Qubes defaults apply again
if grep -qsE "target=${VM_UPDATE}([[:space:]]|\$)" "${UPDATES_POLICY}" ; then
    remove_redirects_to "${UPDATES_POLICY}" "${VM_UPDATE}"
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

message "CLEANUP ${YELLOW}${VM_CORE}"
push_command "${VM_CORE}" "cd /etc/protect && rm -rf template.${VM_NET} template.${VM_TOR} template.${VM_UPDATE} template.${VM_FW_NET} template.${VM_FW_TOR} checksum.${VM_NET} whitelist.${VM_NET} whitelist.${VM_TOR}"
push_command "${VM_CORE}" "rm -f /etc/qubes-rpc/liteqube.Tor* /etc/qubes-rpc/liteqube.Wifi* /etc/qubes/suspend-post.d/liteqube-wifi.sh /lib/systemd/system/liteqube-tor-monitor.service /lib/systemd/system/liteqube-wifi-monitor-*.service"
push_command "${VM_CORE}" "rm -rf /usr/lib/onion-grater /etc/onion-grater.d /lib/systemd/system/onion-grater.service /lib/systemd/system/onion-grater.service.d"
push_command "${VM_CORE}" "rm -f /usr/lib/NetworkManager/dispatcher.d/30-liteqube /usr/lib/NetworkManager/conf.d/30-liteqube.conf"
# The other packages of 2.Network stay: other qubes based on debian-core may use them
purge_packages "${VM_CORE}" liteqube-torify liteqube-firewall liteqube-core-net-wifi-appvm liteqube-core-net-wifi-dispvm \
    liteqube-core-net-wired-appvm liteqube-core-net-wired-dispvm liteqube-network \
    apt-transport-tor tor htpdate network-manager
push_command "${VM_CORE}" "rm -rf /etc/tor /var/lib/NetworkManager"
# Without Tor, apt needs the ordinary addresses again. Older releases of Liteqube had Qubes' repositories in
# sources.list, and no qubes-r4.list
ONION="tor+http://deb[.a-z0-9]*\.onion/"
push_command "${VM_CORE}" "[ -e /etc/apt/sources.list.d/qubes-r4.list ] ||
    grep '^deb .*${ONION}' /etc/apt/sources.list > /etc/apt/sources.list.d/qubes-r4.list"
push_command "${VM_CORE}" "sed -i 's|${ONION}|https://deb.qubes-os.org/|' /etc/apt/sources.list.d/qubes-*"
file_to_vm "../1.Base/default/debian-core/etc/apt/sources.list" "${VM_CORE}" "/etc/apt/sources.list"
qvm-shutdown --quiet --wait --force "${VM_CORE}"

# The Tor unikernel's kernel, once no qube uses it (only when qvm-ls could tell)
if [ -d /var/lib/qubes/vm-kernels/mirage-tor ] ; then
    if KERNELS="$(qvm-ls --raw-data --fields NAME,KERNEL)" && ! echo "${KERNELS}" | cut -d'|' -f2 | grep -qx mirage-tor ; then
        sudo rm -rf /var/lib/qubes/vm-kernels/mirage-tor
    fi
fi

sudo rm -f /etc/qubes-rpc/liteqube.SignalTor /etc/qubes-rpc/liteqube.SignalWifi
rm -f ~/bin/lq-connect ~/bin/lq-update 2>/dev/null
[ ! -d ~/bin ] || rmdir ~/bin 2>/dev/null || true
message "WIFI PASSWORDS, IF YOU HAD ANY, STAY IN ${YELLOW}${VM_KEYS}${PREFIX}, IN /home/user/${VM_NET}"
