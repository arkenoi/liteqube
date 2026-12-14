#!/bin/sh

. ../.lib/lib.sh
. ./settings-installer.sh
# set -x

message "SET ${YELLOW}${ORIGINAL_VM_AUDIO}${PREFIX} AS AUDIO VM"
for VM in ${QUBES_WITH_SOUND} ; do
    vm_exists "${VM}" && qvm-prefs "${VM}" audiovm "${ORIGINAL_VM_AUDIO}"
done

message "DELETE ${YELLOW}${VM_AUDIO}"
qvm-shutdown --quiet --wait --force "${VM_AUDIO}" 2>/dev/null
qvm-remove --force "${VM_AUDIO}" 2>/dev/null

message "CLEANUP ${YELLOW}${VM_CORE}"
push_command "${VM_CORE}" "rm -rf /etc/protect/template.${VM_AUDIO} 2>/dev/null 1>&2"
push_command "${VM_CORE}" "rm /etc/modprobe.d/liteqube-sound.conf 2>/dev/null 1>&2"
push_command "${VM_CORE}" "rm /etc/qubes-rpc/liteqube.SoundVolume 2>/dev/null 1>&2"
push_command "${VM_CORE}" "rm -f /lib/systemd/system/liteqube-pulseaudio-*.service /lib/systemd/system/liteqube-sound-*.service 2>/dev/null 1>&2"
if vm_exists "${VM_RDP}" ; then
    message "${VM_RDP} STILL USES PIPEWIRE, KEEPING ITS PACKAGES AND liteqube-pipewire.service"
    push_command "${VM_CORE}" "apt-get -q -y purge --autoremove pulsemixer qubes-audio-daemon"
else
    push_command "${VM_CORE}" "rm -f /lib/systemd/system/liteqube-pipewire.service 2>/dev/null 1>&2"
    push_command "${VM_CORE}" "apt-get -q -y purge --autoremove pipewire pipewire-pulse wireplumber pulsemixer qubes-audio-daemon"
fi
qvm-shutdown --quiet --wait --force "${VM_CORE}" 2>/dev/null

message "CLEANUP ${YELLOW}dom0"
sudo rm -f /etc/qubes-rpc/liteqube.SignalSound 2>/dev/null
rm -f ~/bin/lq-volume ~/bin/lq-mic 2>/dev/null
[ ! -d ~/bin ] || rmdir ~/bin 2>/dev/null || true

if [ -d /tmp/liteqube-rollback.7 ] ; then
    message "ROLLBACK DIRECTORY FOUND, RESTORING STATE"
    qvm-shutdown --force --wait ${VM_CORE}
    sudo cp /tmp/liteqube-rollback.7/40-config-liteqube.policy /etc/qubes/policy.d/
    qvm-volume revert "${VM_CORE}:root" `cat /tmp/liteqube-rollback.7/snapshot-${VM_CORE}-root.id`
    qvm-volume revert "${VM_CORE}:private" `cat /tmp/liteqube-rollback.7/snapshot-${VM_CORE}-private.id`
else
    message "ROLLBACK DIRECTORY NOT FOUND"
fi
# The rules 7.Audio wrote: core-sound's own, and its admin.* rules for the qubes it serves
remove_permissions_of "${VM_AUDIO}"

message "DONE"
exit 0
