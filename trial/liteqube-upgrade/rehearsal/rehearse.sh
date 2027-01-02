#!/bin/bash
# Runs d18.sh as a user would, in the rehearsal's dom0, and looks at what it did.
FAILED=0
NET="core-net-u fw-net core-tor-u fw-tor"
POLICY=/etc/qubes/policy.d/40-config-liteqube.policy
mkdir -p ~/lq-trial ; cp /rig/d18.sh ~/lq-trial/

check() { local WHAT="$1" ; shift ; if "$@" ; then echo "ok      ${WHAT}" ; else echo "FAILED  ${WHAT}" ; FAILED=1 ; fi ; }
d18() { echo ; echo "##### d18.sh $*" ; bash ~/lq-trial/d18.sh "$@" ; }
# a terminal, for "usb", which wants to hear from the keyboard
d18_usb() { echo ; echo "##### d18.sh usb" ; script -qec "bash $HOME/lq-trial/d18.sh usb" /dev/null ; }
# all files of debian-core, and dom0's
state()
{
    sudo docker rm -f lq-look >/dev/null 2>&1
    qvm-start debian-core ; qvm-shutdown debian-core
    sudo docker rmi -f lq-look >/dev/null 2>&1
    sudo docker commit lq-debian-core lq-look >/dev/null
    sudo docker run --rm lq-look sh -c 'find / -xdev \( -path /proc -o -path /sys -o -path /dev -o -path /run -o -path /tmp -o -path /etc/hosts -o -path /etc/hostname -o -path /etc/resolv.conf \) -prune -o \
        \( -type f -printf "%m %u %g %p " -exec sha256sum {} \; \) -o \( -type l -printf "link %p %l\n" \)' | sort > "$1.core"
    sudo find /etc/qubes /etc/qubes-rpc /var/lib/qubes/vm-kernels ~/bin -type f -printf '%m %u %g ' -exec sha256sum {} \; | sort -k5 > "$1.dom0"
    ( cd /qubes && grep -r . . --exclude=running --exclude=changed ) | sort > "$1.qubes"
}
same() { diff "$1.core" "$2.core" && diff "$1.dom0" "$2.dom0" && diff "$1.qubes" "$2.qubes" ; }
network_untouched()
{
    local Q
    for Q in ${NET} ; do
        [ -e "/qubes/${Q}/running" ] || { echo "${Q} is off" ; return 1 ; }
        ! grep -E "^qvm-(shutdown|start|kill|remove) .*\b${Q}( |$)" /qubes.log || return 1
    done
    ! [ -e /qubes/core-net/running ] || { echo "core-net was started" ; return 1 ; }
}
is_new() { [ "$(sudo docker run --rm lq-look sha256sum "$1" | cut -d' ' -f1)" = "$(sha256sum < "$2" | cut -d' ' -f1)" ] ; }

state ~/before
: > /qubes.log

d18 </dev/null
check "looking: ends well" [ $? = 0 ]
state ~/looked
check "looking: nothing changed" same ~/before ~/looked
check "looking: network untouched" network_untouched

echo y | { d18 go ; } ; check "one yes only: stops" [ $? != 0 ]
check "one yes only: no copy left" [ ! -d /qubes/lq-rollback-debian-core ]
state ~/cancelled
check "one yes only: nothing changed" same ~/before ~/cancelled

printf 'y\ny\n' | d18 go
check "go: ends well" [ "${PIPESTATUS[1]}" = 0 ]
check "go: network untouched" network_untouched
state ~/went
R="$(ls -d ~/lq-trial/liteqube-*/)"
check "go: the hand-changed boot check is the release's" is_new /etc/protect/vm-boot-protect.sh "${R}1.Base/default/debian-core/etc/protect/vm-boot-protect.sh"
check "go: missing rules were added" grep -q '^liteqube.SignalStorage' "${POLICY}"
check "go: the misspelt rule is gone" bash -c "! grep -q WiFiRequesttAP ${POLICY}"
check "go: the policy passes Qubes' check" qubes-policy-lint "${POLICY}"

( echo y ; python3 -c 'import time; time.sleep(150)' ) | d18_usb
check "usb, no answer: undone" grep -q '^status=rolled-back' ~/.liteqube-upgrade/current/meta
echo y | d18 keep
check "usb, no answer: the copy is gone" [ ! -d /qubes/lq-rollback-debian-core ]
state ~/usb
check "usb, no answer: all as before" same ~/before ~/usb

printf 'y\ny\n' | d18 go
check "go again: ends well" [ "${PIPESTATUS[1]}" = 0 ]
( echo y ; python3 -c 'import time; time.sleep(15)' ; echo ) | d18_usb
check "usb, Enter: kept" grep -q '^status=upgraded' ~/.liteqube-upgrade/current/meta
echo y | d18 restart
check "restart: ends well" [ "${PIPESTATUS[1]}" = 0 ]
check "restart: network untouched" network_untouched
for Q in core-keys core-xorg core-usb core-sound ; do [ ! -d "/qubes/${Q}" ] || check "restart: ${Q} runs" [ -e "/qubes/${Q}/running" ] ; done

echo y | d18 back
check "back: ends well" [ "${PIPESTATUS[1]}" = 0 ]
echo y | d18 restart
check "back, restart: ends well" [ "${PIPESTATUS[1]}" = 0 ]
echo y | d18 keep
state ~/back
check "back: all as before" same ~/before ~/back
check "back: network untouched" network_untouched

[ "${FAILED}" = 0 ] && echo "ALL PASSED" || { echo "SOMETHING FAILED" ; exit 1 ; }
