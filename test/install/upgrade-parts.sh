#!/bin/bash
# Upgrades with upgrade.sh, in the container that stands for dom0, where all parts are installed. Before that it makes
# the installation look like an old one: dpkg knows nothing of Liteqube's files, some of them are older, and some are
# changed by you.

cd "$(dirname "$0")/../.." || exit 1
FAILED=0
LOG=/tmp/upgrade.log
PROGRAM=/etc/qubes-rpc/liteqube.MailCount
MISSING=/etc/protect/template.core-getmail/config/rc.local
DROPPED="$(cat [0-9]*/default*/removed | xargs)"       # by this release
YOURS="/etc/protect/template.ALL/home/user/.bashrc /etc/usbguard/rules.conf"

# result WHAT LINES: fine if there are no LINES
result()
{
    if [ -z "$2" ] ; then
        echo "ok      $1"
    else
        echo "FAILED  $1"
        echo "$2" | sed 's/^/        /'
        FAILED=1
    fi
}

in_core() { qvm-start debian-core ; qrexec-client -d debian-core root:"$1" </dev/null ; }
packages() { in_core "dpkg-query -W -f='\${db:Status-Status} \${Package}\n' 'liteqube-*'" | sed -n 's/^installed //p' | sort ; }

# all files in debian-core and dom0 that an upgrade may touch, with their checksums
files()
{
    local FIND='find $DIRS -type f ! -name hosts ! -name hostname ! -name resolv.conf -exec sha256sum {} +'
    in_core "DIRS='/etc /root /usr /opt /var/lib/dpkg' ; ${FIND}" | sort -k 2
    sudo sh -c "DIRS='/etc/qubes /etc/qubes-rpc /home/user/bin /var/lib/qubes/vm-kernels' ; ${FIND}" | sort -k 2
}

# upgrade ANSWERS OPTION...: GitHub shows the output folded up under one line
upgrade()
{
    local ANSWERS="$1"
    shift
    qvm-shutdown debian-core
    echo "::group::./upgrade.sh $*"
    printf "${ANSWERS}" | ./upgrade.sh "$@" 2>&1 | tee "${LOG}"
    RESULT="${PIPESTATUS[1]}"
    echo "::endgroup::"
    result "upgrade.sh $* ends well" "$([ "${RESULT}" -eq 0 ] || tail -n 5 "${LOG}")"
}

packages > /tmp/packages.installed
in_core "
    for PACKAGE in \$(dpkg-query -W -f='\${Package} ' 'liteqube-*') ; do
        # 1.Base always made this one, in place of a package of Debian
        [ \$PACKAGE != liteqube-no-cpp ] || continue
        sed -i \"/^Package: \$PACKAGE\$/,/^\$/d\" /var/lib/dpkg/status
        rm /var/lib/dpkg/info/\$PACKAGE.*
    done
    echo '# old' >> ${PROGRAM}
    rm ${MISSING}
    for FILE in ${DROPPED} ; do echo '# dropped' > \$FILE ; done
    for FILE in ${YOURS} ; do echo '# yours' >> \$FILE ; done"
result "before: dpkg doesn't know Liteqube" "$(packages | grep -vx liteqube-no-cpp)"
FIREWALL=/var/lib/qubes/vm-kernels/mirage-firewall/vmlinuz
SUM="$(sed -n 's/^MIRAGE_SHA256="\(.*\)"/\1/p' 2.Network/install.sh)"
firewall() { sha256sum < "${FIREWALL}" | cut -d ' ' -f 1 ; }
result "install.sh installed the pinned firewall image" "$([ "$(firewall)" = "${SUM}" ] || firewall)"
echo old | sudo tee "${FIREWALL}" >/dev/null
sha256sum /var/lib/qubes/vm-kernels/*/vmlinuz
files > /tmp/files.before

upgrade '' --check
result "--check names the firewall image" "$(grep -q 'firewall image.*through core-update' "${LOG}" || cat "${LOG}")"

upgrade 'y\ny\n'
result "Liteqube's packages are installed, all that install.sh installs" "$(packages | comm -3 /tmp/packages.installed -)"
result "an old program and a missing file are as in the release" "$(
    for FILE in ${PROGRAM} ${MISSING} ; do
        in_core "cat ${FILE}" | comm -3 --nocheck-order - "9.Mail/default/debian-core${FILE}"
    done)"
result "files that this release doesn't have any more are gone" "$(in_core "ls ${DROPPED} 2>/dev/null")"
result "the firewall image is the pinned one" "$([ "$(firewall)" = "${SUM}" ] || firewall)"
result "the upgrade says it loudly" "$(grep -q 'FIREWALL image is replaced' "${LOG}" && grep -q 'FIREWALL image was replaced' "${LOG}" || tail -n 30 "${LOG}")"
result "the settings that you changed are still yours" "$(in_core "grep -L '^# yours' ${YOURS}")"
result "no second copy of them gets into the qubes" "$(in_core "find /etc/protect -name '*.dpkg-*'")"

upgrade 'y\n' --rollback
files > /tmp/files.after
result "after --rollback all files are as before" "$(comm -3 /tmp/files.before /tmp/files.after | head -n 20)"
upgrade 'y\n' --finalize

upgrade 'y\ny\n'
upgrade 'y\n' --finalize
upgrade '' --check
result "a second upgrade has nothing to do in debian-core" \
    "$(grep -q 'debian-core: 0 to write' "${LOG}" && ! grep 'as Debian packages' "${LOG}" || cat "${LOG}")"
test/install/check.sh "the upgrade" || FAILED=1
rm -r ~/.liteqube-upgrade       # the records of the upgrades
exit "${FAILED}"
