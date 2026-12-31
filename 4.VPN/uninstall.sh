#!/bin/sh

. ../.lib/lib.sh
. ./settings-installer.sh
#set -x



# The profiles in core-keys may be the only copies, so this doesn't delete them but tells you about them at the end.
# Looked up now: once debian-core is restored below, core-keys moves them away when it starts.
WITH_PROFILES=""
for VPN in "${VM_VPN}" "${VM_VPN_U}" ; do
    if vm_exists "${VM_KEYS}" && push_command "${VM_KEYS}" "[ -d /home/user/${VPN} ]" ; then
        WITH_PROFILES="${WITH_PROFILES} ${VPN}"
    fi
done

message "UNSET ${YELLOW}${VM_VPN}${PREFIX} AS NETVM"
# Every qube using it, disposables included, gets the default netvm back. ${VM_VPN}-ssh is the
# SSH VPN qube of older releases.
for VPN in "${VM_VPN}" "${VM_VPN}-ssh" ; do
    vm_exists "${VPN}" || continue
    qvm-shutdown --quiet --wait --force "${VPN}" 2>/dev/null
    vm_release_netvm "${VPN}"
done

# Qubes behind the WireGuard unikernel get no network instead of the clearnet default
if vm_exists "${VM_VPN_U}" ; then
    qvm-shutdown --quiet --wait --force "${VM_VPN_U}" 2>/dev/null
    vm_release_netvm "${VM_VPN_U}" ""
    message "DELETE ${YELLOW}${VM_VPN_U}"
    qvm-remove --force "${VM_VPN_U}"
fi

message "DELETE ${YELLOW}${VM_VPN}"
vm_exists "${VM_VPN}" && qvm-remove --force "${VM_VPN}" 2>/dev/null
vm_exists "${VM_VPN}-ssh" && qvm-remove --force "${VM_VPN}-ssh" 2>/dev/null

message "CLEANUP ${YELLOW}${VM_CORE}"
push_command "${VM_CORE}" "rm -rf /etc/protect/template.${VM_VPN} 2>/dev/null 1>&2"
push_command "${VM_CORE}" "rm -rf /etc/protect/template.${VM_VPN}-ssh 2>/dev/null 1>&2"
purge_packages "${VM_CORE}" dnscrypt-proxy redsocks openvpn
push_command "${VM_CORE}" "rm /etc/redsocks.conf 2>/dev/null 1>&2"
push_command "${VM_CORE}" "rm /etc/dnscrypt-proxy/dnscrypt-proxy.toml 2>/dev/null 1>&2"
push_command "${VM_CORE}" "rm /lib/systemd/system/liteqube-vpn*.service 2>/dev/null 1>&2"
qvm-shutdown --quiet --wait --force "${VM_CORE}" 2>/dev/null

message "CLEANUP ${YELLOW}dom0"
# The WireGuard unikernel's kernel, once no qube uses it (only when qvm-ls could tell)
if [ -d /var/lib/qubes/vm-kernels/mirage-vpn ] ; then
    if KERNELS="$(qvm-ls --raw-data --fields NAME,KERNEL)" && ! echo "${KERNELS}" | cut -d'|' -f2 | grep -qx mirage-vpn ; then
        sudo rm -rf /var/lib/qubes/vm-kernels/mirage-vpn
    fi
fi
sudo rm -f /etc/qubes-rpc/liteqube.SignalVPN 2>/dev/null
rm -f ~/bin/lq-vpn 2>/dev/null
# lq-addkey is 9.Mail's too
vm_exists "${VM_GETMAIL}" || vm_exists "${VM_SENDMAIL}" || rm -f ~/bin/lq-addkey 2>/dev/null
[ ! -d ~/bin ] || rmdir ~/bin 2>/dev/null || true

# Redundant
#
if [ -d /tmp/liteqube-rollback.4 ] ; then
    message "ROLLBACK DIRECTORY FOUND, RESTORING STATE"
    sudo cp /tmp/liteqube-rollback.4/40-config-liteqube.policy /etc/qubes/policy.d/
    qvm-volume revert "${VM_CORE}:root" `cat /tmp/liteqube-rollback.4/snapshot-${VM_CORE}-root.id`
    qvm-volume revert "${VM_CORE}:private" `cat /tmp/liteqube-rollback.4/snapshot-${VM_CORE}-private.id`
else
    message "ROLLBACK DIRECTORY NOT FOUND"
fi
remove_permissions_of "${VM_VPN}" "${VM_VPN}-ssh" "${VM_VPN_U}"

for VPN in ${WITH_PROFILES} ; do
    message "THE PROFILES OF ${YELLOW}${VPN}${PREFIX} STAY IN ${YELLOW}${VM_KEYS}${PREFIX}, PRIVATE KEYS INCLUDED. README.md SAYS WHERE, AND HOW TO DELETE THEM"
done

message "DONE"
exit 0
