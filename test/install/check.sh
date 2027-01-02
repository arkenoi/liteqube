#!/bin/bash
# Looks at debian-core after an installer has run, in the container that stands for dom0: check.sh PART

FAILED=0
# check WHAT COMMAND...: the command must succeed
check()
{
    local WHAT="$1" OUTPUT
    shift
    if OUTPUT="$("$@" 2>&1 </dev/null)" ; then
        echo "ok      ${WHAT}"
    else
        echo "FAILED  ${WHAT}"
        echo "${OUTPUT}" | sed 's/^/        /'
        FAILED=1
    fi
}
in_core() { qrexec-client -d debian-core root:"$1" ; }

qvm-start debian-core

check "debian-core: no package is broken or half installed" \
    in_core 'dpkg --audit && [ -z "$(dpkg --audit)" ] && apt-get check'

# What an installer downloads and puts in place file by file
case "$1" in
    1.Base)
        qvm-start gui-core
        check "gui-core: what a terminal needs is installed" \
            qrexec-client -d gui-core root:'command -v xterm && command -v socat'
        check "gui-core has the X server, debian-core has none" \
            qrexec-client -d gui-core root:'ls /usr/bin/qubes-gui /usr/lib/xorg/Xorg && command -v xwininfo'
        qvm-shutdown gui-core
        check "debian-core has no X server, and what its qubes need is still there" in_core \
            '! ls /usr/bin/qubes-gui /usr/lib/xorg/Xorg 2>/dev/null && ls /usr/lib/qubes/qrexec-agent &&
                command -v sudo && command -v socat && systemctl --version'
        ;;
    2.Network)
        check "onion-grater: program, service and profile are there" in_core \
            'ls /usr/lib/onion-grater /etc/onion-grater.d/30_whonix-default.yml \
                /lib/systemd/system/onion-grater.service'
        check "dom0 takes its updates from Qubes' onion address only" \
            bash -c 'grep -q "^baseurl = http://.*\.onion/" "$0" && ! grep -q ^metalink "$0"' \
                /etc/yum.repos.d/qubes-dom0.repo
        ;;
    3.USB)
        check "p11-kit for newer smartcard clients: helper and library are there" in_core \
            'cd /opt/liteqube/p11-kit-*/usr && ls libexec/p11-kit/p11-kit-remote lib/x86_64-linux-gnu/libp11-kit.so.0'
        ;;
    6.RDP)
        qvm-start gui-core
        check "gui-core: what core-rdp needs is installed" qrexec-client -d gui-core root:'
            command -v xfreerdp3 && command -v vncviewer && command -v ssh && ls /usr/lib/qubes/setup-ip &&
            python3 -c "import socket, ssl"'
        qvm-shutdown gui-core
        ;;
    8.Print)
        qvm-start gui-core
        check "gui-core: what core-print needs is installed" qrexec-client -d gui-core root:'
            ls /usr/sbin/cupsd /usr/lib/qubes/setup-ip && command -v zathura && command -v whiptail'
        qvm-shutdown gui-core
        ;;
esac

# At its start, a qube mounts directories from /rw over those of the template: Qubes' own list, and Liteqube's in
# qubes-bind-dirs.d. The template's root is read-only, so each directory has to be there already. If one is missing,
# those after it are not mounted either. This fills /rw as Liteqube does and runs Qubes' script: TEMPLATE QUBE
mount_directories()
{
    sudo docker run --rm --read-only --tmpfs /run --tmpfs /tmp --tmpfs /rw --cap-add SYS_ADMIN \
        --security-opt apparmor=unconfined --security-opt seccomp=unconfined "lq-$1" \
        /bin/bash -c '
            cp -a /etc/protect/template.ALL/. /rw/
            [ ! -d "/etc/protect/template.$0" ] || cp -a "/etc/protect/template.$0/." /rw/
            /usr/lib/qubes/init/bind-dirs.sh' "$2"
}
qubes_with_list() { qrexec-client -d "$1" root:'cd /etc/protect && ls -d template.*/config/qubes-bind-dirs.d 2>/dev/null' | cut -d/ -f1 ; }

QUBES_WITH_LIST="$(qubes_with_list debian-core)"
qvm-shutdown debian-core
qvm-start core-keys     # saves debian-core's present state as the image that mount_directories uses
for TEMPLATE in ${QUBES_WITH_LIST:-template.core-keys} ; do
    QUBE="${TEMPLATE#template.}"
    check "${QUBE}: directories from /rw can be mounted" mount_directories debian-core "${QUBE}"
done
qvm-shutdown core-keys

qvm-start gui-core
QUBES_WITH_LIST="$(qubes_with_list gui-core)"
qvm-shutdown gui-core
qvm-start gui-dvm       # the same for gui-core
for TEMPLATE in ${QUBES_WITH_LIST} ; do
    QUBE="${TEMPLATE#template.}"
    check "${QUBE}: directories from /rw can be mounted" mount_directories gui-core "${QUBE}"
done

exit "${FAILED}"
