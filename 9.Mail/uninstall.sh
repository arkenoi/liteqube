#!/bin/sh

. ../.lib/lib.sh
. ./settings-installer.sh

#set -x

message "DELETE ${YELLOW}MAIL QUBES"
qvm-shutdown --quiet --wait --force "${VM_GETMAIL}" "${VM_SENDMAIL}" 2>/dev/null
vm_exists "${VM_GETMAIL}" && qvm-remove --force "${VM_GETMAIL}" 2>/dev/null
vm_exists "${VM_SENDMAIL}" && qvm-remove --force "${VM_SENDMAIL}" 2>/dev/null

message "CLEANUP ${YELLOW}${VM_CORE}"
push_command "${VM_CORE}" "rm -rf /etc/protect/template.${VM_GETMAIL} 2>/dev/null 1>&2"
push_command "${VM_CORE}" "rm -rf /etc/protect/template.${VM_SENDMAIL} 2>/dev/null 1>&2"
push_command "${VM_CORE}" "rm -rf /etc/protect/checksum.${VM_GETMAIL} 2>/dev/null 1>&2"
push_command "${VM_CORE}" "rm -rf /etc/protect/whitelist.${VM_GETMAIL} 2>/dev/null 1>&2"
push_command "${VM_CORE}" "rm -rf /etc/protect/whitelist.${VM_SENDMAIL} 2>/dev/null 1>&2"
purge_packages "${VM_CORE}" getmail6 msmtp
qvm-shutdown --quiet --wait --force "${VM_CORE}" 2>/dev/null

message "CLEANUP ${YELLOW}${MAIL_QUBE}"
# Only the adapter goes: the mail it received stays in /home/user/.mail. The qube is shut down again
# only if this started it.
MAIL_QUBE_WAS_RUNNING=""
qvm-check --quiet --running "${MAIL_QUBE}" 2>/dev/null && MAIL_QUBE_WAS_RUNNING="yes"
push_command "${MAIL_QUBE}" "rm -f /home/user/.mail/lq-mailer ; rmdir /home/user/.mail 2>/dev/null" || true
[ -n "${MAIL_QUBE_WAS_RUNNING}" ] || qvm-shutdown --quiet --wait "${MAIL_QUBE}" 2>/dev/null
message "MAIL RECEIVED IN ${YELLOW}${MAIL_QUBE}${PREFIX} STAYS IN /home/user/.mail THERE"

message "CLEANUP ${YELLOW}dom0"
rm -f ~/bin/lq-mail ~/bin/lq-pin-getmailrc 2>/dev/null
# lq-addkey is 4.VPN's too
vm_exists "${VM_VPN}" || rm -f ~/bin/lq-addkey 2>/dev/null
[ ! -d ~/bin ] || rmdir ~/bin 2>/dev/null || true
systemctl --user stop liteqube-checkmail 2>/dev/null
systemctl --user disable liteqube-checkmail 2>/dev/null
sudo rm -f /lib/systemd/user/liteqube-checkmail.service
sudo rm -f /etc/qubes-rpc/liteqube.SignalMail 2>/dev/null

if [ -d /tmp/liteqube-rollback.9 ] ; then
    message "ROLLBACK DIRECTORY FOUND, RESTORING STATE"
    qvm-shutdown --force --wait ${VM_CORE}
    sudo cp /tmp/liteqube-rollback.9/40-config-liteqube.policy /etc/qubes/policy.d/
    qvm-volume revert "${VM_CORE}:root" `cat /tmp/liteqube-rollback.9/snapshot-${VM_CORE}-root.id`
    qvm-volume revert "${VM_CORE}:private" `cat /tmp/liteqube-rollback.9/snapshot-${VM_CORE}-private.id`
else
    message "ROLLBACK DIRECTORY NOT FOUND"
fi
# The rules 9.Mail wrote all name core-getmail or core-sendmail, also those of your mail qube and dom0
remove_permissions_of "${VM_GETMAIL}" "${VM_SENDMAIL}"


message "DONE"
exit 0
