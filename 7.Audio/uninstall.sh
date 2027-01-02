#!/bin/sh

. ./settings-installer.sh
. ../.lib/lib.sh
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
if vm_before_gui "${VM_RDP}" ; then
    message "${VM_RDP} STILL USES PIPEWIRE, KEEPING ITS PACKAGES AND liteqube-pipewire.service"
    purge_packages "${VM_CORE}" pulsemixer qubes-audio-daemon
else
    push_command "${VM_CORE}" "rm -f /lib/systemd/system/liteqube-pipewire.service 2>/dev/null 1>&2"
    purge_packages "${VM_CORE}" pipewire pipewire-pulse wireplumber pulsemixer qubes-audio-daemon
fi
qvm-shutdown --quiet --wait --force "${VM_CORE}" 2>/dev/null

message "CLEANUP ${YELLOW}dom0"
sudo rm -f /etc/qubes-rpc/liteqube.SignalSound 2>/dev/null
rm -f ~/bin/lq-volume ~/bin/lq-mic 2>/dev/null
[ ! -d ~/bin ] || rmdir ~/bin 2>/dev/null || true

# The rules 7.Audio wrote: core-sound's own, and its admin.* rules for the qubes it serves
remove_permissions_of "${VM_AUDIO}"

message "DONE"
exit 0
