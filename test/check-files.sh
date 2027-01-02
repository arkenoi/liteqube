#!/bin/bash
# Quick checks of the files in this repository, without running any of them: test/check-files.sh
#
# 1. Every script can be parsed by the shell that will run it: sh is bash in dom0 and dash in debian-core.
# 2. Every list of files to install ("permissions") matches its directory. The installers go by the list only: a file
#    that is not in it is left out without a word, and a name without a file stops the installation half way.
# 3. liteqube.conf.example shows settings that exist, with their usual values.

cd "$(dirname "$0")/.." || exit 1
FAILED=0
fail() { echo "FAILED  $*" ; FAILED=1 ; }

# ---- 1. scripts --------------------------------------------------------------

for FILE in $(git ls-files) ; do
    [ -f "${FILE}" ] && [ ! -L "${FILE}" ] || continue
    case "${FILE}" in
        */debian-core/* | */core-*/* | */mail-scripts/*) SH=dash ;;
        *) SH=bash ;;
    esac
    case "$(head -n 1 "${FILE}" | tr -d '\0')" in
        '#!'*/bash*)    bash -n "${FILE}" || fail "${FILE}" ;;
        '#!'*/sh*)      ${SH} -n "${FILE}" || fail "${FILE}" ;;
        '#!'*python3*)  python3 -c 'import ast, sys; ast.parse(open(sys.argv[1]).read())' "${FILE}" || fail "${FILE}" ;;
    esac
done

# ---- 2. lists of files -------------------------------------------------------

# An installer downloads or makes these files just before it goes through the list
made_by_installer()
{
    case "$1" in
        */vm-kernels/*/vmlinuz | 2.Network/default.net-appvm/*/NetworkManager/secret_key) return 0 ;;
        *) return 1 ;;
    esac
}

for LIST in */*/permissions ; do
    DIR="$(dirname "${LIST}")"
    # .lib/make-packages.py goes by these files
    if [[ "${DIR}" = */default* ]] && grep -q "$(printf '\t')\./debian-core/" "${LIST}" && [ ! -e "${DIR}/package" ] ; then
        fail "${DIR} has files for debian-core, but no file named package"
    fi
    LISTED="$(cut -f 4 "${LIST}" | sed "s|^\./|${DIR}/|")"

    while IFS="$(printf '\t')" read -r MODE _ _ NAME ; do
        FILE="${DIR}/${NAME#./}"
        made_by_installer "${FILE}" && continue
        TYPE="-"
        [ ! -d "${FILE}" ] || TYPE="d"
        [ ! -L "${FILE}" ] || TYPE="l"
        [ -e "${FILE}" ] || [ -L "${FILE}" ] || TYPE="nothing"
        [ "${MODE:0:1}" = "${TYPE}" ] || fail "${LIST}: ${NAME} is ${TYPE}, not ${MODE}"
    done < "${LIST}"

    for FILE in $(git ls-files "${DIR}/*/*") ; do
        case "${FILE}" in
            */.gitignore) continue ;;                       # keeps an empty directory in git
            1.Base/custom/dom0/home/user/TEST_FILE) continue ;;    # an example for the user
        esac
        echo "${LISTED}" | grep -qxF "${FILE}" || fail "${LIST}: ${FILE#"${DIR}"/} is missing"
    done
done

# The package of a folder deletes what its list "removed" names
for FILE in $(cat */default*/removed) ; do
    ! grep -q "$(printf '\t')\./debian-core${FILE}\$" */default*/permissions || fail "${FILE} is installed and in a list named removed"
done

# ---- 3. example settings -----------------------------------------------------

# liteqube.conf.example has to show the values that the installers really use
while read -r LINE ; do
    grep -qx -e "#\{0,1\}${LINE#\#}" [0-9]*/install*.sh [0-9]*/settings-installer.sh ||
        fail "liteqube.conf.example: ${LINE#\#} is not in any installer"
done < <(grep '^#[A-Z0-9_]*=' liteqube.conf.example)

[ "${FAILED}" -ne 0 ] || echo "All files are fine"
exit "${FAILED}"
