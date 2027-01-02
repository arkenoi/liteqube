#!/bin/bash
# The part of packages.sh that runs in the template

cd /liteqube || exit 1
export DEBIAN_FRONTEND=noninteractive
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

# apt ARGUMENTS: GitHub shows the output folded up under one line
apt()
{
    echo "::group::apt-get $*"
    apt-get -q -y --no-install-recommends -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold "$@"
    RESULT=$?
    echo "::endgroup::"
    [ "${RESULT}" -eq 0 ] || { echo "FAILED  apt-get $*" ; exit 1 ; }
}

# The files that the packages made from folders $* should have put here: MODE OWNER GROUP PATH SOURCE
files_of()
{
    for FOLDER in "$@" ; do
        sed -n 's/\t\.\/debian-core\//\t\//p' "${FOLDER}/permissions" | while read -r MODE OWNER GROUP FILE ; do
            # the names under Left-Out stand alone on their lines, or behind it
            grep -qE "^(Left-Out:)? ${FILE}\$" "${FOLDER}/package" && continue
            [ "${MODE:0:1}" = d ] || echo "${MODE} ${OWNER} ${GROUP} ${FILE} ${FOLDER}/debian-core${FILE}"
        done
    done
}

# Two of the four kinds of core-net are tried below, one after the other. default.gui is for another template
FOLDERS="$(ls -d [0-9]*/default*/package | sed 's|/package$||' | grep -v -e 'default\.net-' -e 'default\.wired-' -e 'default\.gui')"
WIFI=2.Network/default.net-dispvm
CABLE=2.Network/default.wired-appvm
deb_of() { for FOLDER in "$@" ; do echo "/packages/release1/$(sed -n 's/^Package: //p' "${FOLDER}/package")_1_all.deb" ; done ; }

apt update
apt install $(deb_of ${FOLDERS} ${WIFI})
result "all files are there, with their owners, modes and contents" "$(files_of ${FOLDERS} ${WIFI} |
    while read -r MODE OWNER GROUP FILE SOURCE ; do
        [ ! -L "${SOURCE}" ] || MODE=lrwxrwxrwx          # Linux knows no other mode for a link
        [ "$(stat -c '%A %U %G' "${FILE}")" = "${MODE} ${OWNER} ${GROUP}" ] ||
            echo "${FILE} is $(stat -c '%A %U %G' "${FILE}"), not ${MODE} ${OWNER} ${GROUP}"
        if [ -L "${SOURCE}" ] ; then
            [ "$(readlink "${FILE}")" = "$(readlink "${SOURCE}")" ] || echo "${FILE} is another link"
        else
            cmp "${FILE}" "${SOURCE}" 2>&1
        fi
    done)"

echo "--- An update, after you changed the start script of core-sendmail"
YOURS=/etc/protect/template.core-sendmail/config/rc.local
OTHER=/etc/protect/template.core-getmail/config/rc.local
echo "# yours" >> "${YOURS}"
OLD="$(sha256sum < "${OTHER}" | cut -d' ' -f1)"
apt install /packages/release2/liteqube-mail_2_all.deb
result "your change is still there" "$(grep -q '^# yours' "${YOURS}" || cat "${YOURS}")"
result "the new version is next to it" "$(grep -q '^# release 2' "${YOURS}.dpkg-dist" || ls -l "${YOURS}"*)"
result "a setting that you did not change is new" "$(grep -q '^# release 2' "${OTHER}" || cat "${OTHER}")"
result "a program is new" "$(grep -L '^# release 2' /etc/qubes-rpc/liteqube.MailCount)"
result "a program that the release doesn't have any more is gone" "$(ls /etc/qubes-rpc/liteqube.MailRead 2>/dev/null)"
result "a setting that it doesn't have any more is gone" \
    "$(ls /etc/protect/whitelist.core-getmail/home/user/getmail/.any_dir 2>/dev/null)"
result "vm-boot-protect.sh can tell the old version of a start script" \
    "$(grep -qxF "${OLD}" /etc/protect/replaced || cat /etc/protect/replaced)"

echo "--- core-net with a cable instead of WiFi"
apt --purge install $(deb_of ${CABLE})
result "the files for WiFi are gone, the others are there" "$(
    files_of ${CABLE} | while read -r _ _ _ FILE SOURCE ; do cmp "${FILE}" "${SOURCE}" 2>&1 ; done
    files_of ${WIFI} | while read -r _ _ _ FILE _ ; do
        files_of ${CABLE} | grep -q " ${FILE} " || ls -d "${FILE}" 2>/dev/null
    done)"

echo "--- Without Liteqube"
apt purge $(dpkg-query -W -f='${Package} ' 'liteqube-*')
result "no file of the packages is left" "$(files_of ${FOLDERS} ${WIFI} ${CABLE} |
    while read -r _ _ _ FILE _ ; do ls -d "${FILE}" 2>/dev/null ; done)"
exit "${FAILED}"
