#!/bin/bash
# Uninstalls parts 3 to 9 and then 2.Network, one after the other, in the container that stands for dom0. After each
# one: its own files and policy rules are gone, and everything that the other parts need is still there. 6.RDP and
# 7.Audio share PipeWire, 3.USB and 5.Storage share three files: of each pair, the one that is uninstalled first has
# to leave them.

cd "$(dirname "$0")/../.." || exit 1
. .lib/lib.sh
POLICY=/etc/qubes/policy.d/40-config-liteqube.policy
FAILED=0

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

# files_of PART...: what these parts put into debian-core, by their lists
files_of()
{
    local PART LIST FILE
    for PART in "$@" ; do
        for LIST in "${PART}"/default*/permissions ; do
            sed -n 's/.*\t\.\/debian-core\//\//p' "${LIST}" | while read -r FILE ; do
                [ ! -f "${LIST%/permissions}/debian-core${FILE}" ] || echo "${FILE}"
            done
        done
    done | sort -u
}

# Which of the files named on stdin are in debian-core?
present() { in_core "for F in $(xargs) ; do [ ! -e \"\$F\" ] || echo \"\$F\" ; done" | sort ; }
packages() { in_core "dpkg-query -W -f='\${db:Status-Abbrev} \${Package}\n'" | sed -n 's/^ii *//p' | sort ; }
# The lines in which these parts name the packages they install
named_by() { cat $(printf '%s/install*.sh ' "$@") | grep -E 'install_packages|^[A-Z_]*(PACKAGES|DRIVERS|APPS|PREVIEW|PKG)=' ; }
qubes_of() { ( cd "$1" && note() { : ; } && setting() { echo True ; } && . ./component && echo ${QUBES} ) ; }

./remove.sh network audio > /tmp/remove.log
grep -q "vpn needs network" /tmp/remove.log && grep -q "NOTHING WAS CHANGED" /tmp/remove.log
result "remove.sh doesn't remove the network while other parts need it" "$([ $? -eq 0 ] || cat /tmp/remove.log)"

INSTALLED="1.Base 2.Network 3.USB 4.VPN 5.Storage 6.RDP 7.Audio 8.Print 9.Mail"
for PART in 3.USB 6.RDP 4.VPN 9.Mail 7.Audio 5.Storage 8.Print 2.Network ; do
    OTHERS="$(echo "${INSTALLED}" | tr ' ' '\n' | grep -vx "${PART}" | xargs)"
    files_of ${OTHERS} | present > /tmp/files.before
    packages > /tmp/packages.before
    cp "${POLICY}" /tmp/policy.before
    QUBES="$(qubes_of "${PART}" | tr ' ' '|')"

    PART_NAME="$(echo "${PART#*.}" | tr 'A-Z' 'a-z')"
    echo "::group::./remove.sh ${PART_NAME}"
    ./remove.sh "${PART_NAME}" </dev/null
    echo "::endgroup::"

    result "${PART} uninstalled: no file of another part is missing" \
        "$(files_of ${OTHERS} | present | comm -23 /tmp/files.before -)"
    # 5.Storage needs three files of 3.USB, so they stay as long as it is installed
    KEPT="$([ "${PART}" != 3.USB ] || echo 'liteqube.StorageConfig|liteqube-amount')"
    # This one belongs to a package of Qubes that stays
    [ "${PART}" != 2.Network ] || KEPT="qubes-fix-nm-conf.sh"
    result "${PART} uninstalled: its own files are gone" \
        "$(files_of "${PART}" | comm -23 - <(files_of ${OTHERS}) | present | grep -vE "/(99-)?(${KEPT:-nothing})")"
    result "${PART} uninstalled: the rules of other parts are as before, its own are gone" \
        "$(comm -3 <(grep -vwE "${QUBES}" /tmp/policy.before | sort) <(sort "${POLICY}"))"
    result "${PART} uninstalled: no package that another part installs is missing" \
        "$(packages | comm -23 /tmp/packages.before - | while read -r PACKAGE ; do
            named_by ${OTHERS} | grep -qwF -- "${PACKAGE}" && echo "${PACKAGE}"
        done)"
    INSTALLED="${OTHERS}"
done

result "all uninstalled: what 3.USB left for 5.Storage is gone" \
    "$(files_of 3.USB | comm -23 - <(files_of 1.Base) | present)"
result "all uninstalled: only the commands of 1.Base are left in ~/bin" "$(ls ~/bin | grep -vxFf <(ls 1.Base/files))"
LISTS="/etc/apt/sources.list /etc/apt/sources.list.d/qubes-r4.list"
result "all uninstalled: apt has the sources.list of 1.Base again" \
    "$(in_core "cat /etc/apt/sources.list" | sort | comm -3 - <(sort 1.Base/default/debian-core/etc/apt/sources.list))"
result "all uninstalled: apt and dom0 get Qubes' updates from the ordinary address" \
    "$(in_core "grep '^deb .*onion' ${LISTS} ; grep -L '^deb .*https://deb.qubes-os.org/' /etc/apt/sources.list.d/qubes-r4.list"
       grep '^baseurl.*onion' /etc/yum.repos.d/qubes-dom0.repo ; grep -L ^metalink /etc/yum.repos.d/qubes-dom0.repo)"
result "all uninstalled: dom0 has its settings from before, and no copies of them are left" \
    "$(sudo grep -l core-update /etc/qubes/policy.d/* ; grep 9050 /etc/dnf/dnf.conf ; ls -d ~/.liteqube-before 2>&1 | grep -v 'No such')"
qvm-shutdown debian-core
test/install/check.sh "the other parts" || FAILED=1

echo "::group::./remove.sh all"
./remove.sh all </dev/null
echo "::endgroup::"
result "all of Liteqube removed: no qube, policy file or command of it is left" \
    "$(ls /var/lib/qubes/appvms /var/lib/qubes/vm-templates | grep -E '^(core|fw)-|^debian-core$' ; ls ${POLICY} /etc/qubes-rpc/liteqube.* ~/bin/lq-* ~/.liteqube-* 2>/dev/null)"
exit "${FAILED}"
