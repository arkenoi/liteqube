#!/bin/bash
# Looks at the result of the rehearsal, in the container that stands for dom0: check.sh PART...

FAILED=0
# check WHAT QUBE COMMAND: the command must succeed in the qube
check()
{
    if OUTPUT="$(qrexec-client -d "$2" root:"$3" 2>&1 </dev/null)" ; then
        echo "ok      $1"
    else
        echo "FAILED  $1"
        echo "${OUTPUT}" | sed 's/^/        /'
        FAILED=1
    fi
}

qvm-start debian-core

check "debian-core: no package is broken or half installed" debian-core \
    'dpkg --audit && [ -z "$(dpkg --audit)" ] && apt-get check'

case " $* " in *" 2.Network "*)
    check "onion-grater: program, service and profile are there" debian-core \
        'ls /usr/lib/onion-grater /lib/systemd/system/onion-grater.service /etc/onion-grater.d/30_whonix-default.yml'
esac

case " $* " in *" 3.USB "*)
    check "p11-kit for newer smartcard clients: helper and library are there" debian-core \
        'cd /opt/liteqube/p11-kit-*/usr && ls libexec/p11-kit/p11-kit-remote lib/x86_64-linux-gnu/libp11-kit.so.0'
esac

qvm-shutdown debian-core

exit "${FAILED}"
