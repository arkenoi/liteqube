#!/bin/sh

. ../.lib/lib.sh
. ./settings-installer.sh
#set -x



message "UNSET ${YELLOW}${VM_VPN}${PREFIX} AS NETVM"
# Every qube using it, disposables included, gets the default netvm back. ${VM_VPN}-ssh is the
# SSH VPN qube of older releases.
for VPN in "${VM_VPN}" "${VM_VPN}-ssh" ; do
    vm_exists "${VPN}" || continue
    qvm-shutdown --quiet --wait --force "${VPN}" 2>/dev/null
    vm_release_netvm "${VPN}"
done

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
remove_permissions_of "${VM_VPN}" "${VM_VPN}-ssh"

message "DONE"
exit 0
