#!/bin/bash
# Quick checks of the files in this repository, without running any of them: test/check-files.sh
#
# 1. Every script can be parsed by the shell that will run it: dom0's sh is bash, debian-core's sh is dash.
# 2. Every "permissions" list matches its directory: the installers push what the list names, so a file that is not
#    in it is silently left out, and a name without a file stops the installation half way.

cd "$(dirname "$0")/.." || exit 1
FAILED=0
fail() { echo "FAILED  $*" ; FAILED=1 ; }

# ---- 1. scripts --------------------------------------------------------------

for FILE in $(git ls-files) ; do
    [ -f "${FILE}" ] && [ ! -L "${FILE}" ] || continue
    IN_QUBE="no"
    case "${FILE}" in
        */debian-core/* | */core-*/* | */mail-scripts/*) IN_QUBE="yes" ;;
    esac
    case "${IN_QUBE} $(head -n 1 "${FILE}" | tr -d '\0')" in
        "yes #!/bin/sh"* | "yes #!/usr/bin/sh"*) dash -n "${FILE}" || fail "${FILE}" ;;
        "no #!/bin/sh"* | *"/bash"*)             bash -n "${FILE}" || fail "${FILE}" ;;
        *python3*) python3 -c 'import ast, sys; ast.parse(open(sys.argv[1]).read())' "${FILE}" || fail "${FILE}" ;;
    esac
done

# ---- 2. permissions lists ------------------------------------------------------

for LIST in */*/permissions ; do
    DIR="$(dirname "${LIST}")"
    SEEN=" "
    while IFS="$(printf '\t')" read -r MODE _ _ NAME ; do
        FILE="${DIR}/${NAME#./}"
        case "${MODE}" in
            l*) [ -L "${FILE}" ] ;;
            d*) [ -d "${FILE}" ] && [ ! -L "${FILE}" ] ;;
            -*) [ -f "${FILE}" ] && [ ! -L "${FILE}" ] ;;
            *)  false ;;
        esac || fail "${LIST}: ${MODE} ${NAME}: there is no such file, directory or link"
        SEEN="${SEEN}${FILE} "
    done < "${LIST}"
    for FILE in $(git ls-files "${DIR}/*/*" | grep -v '/\.gitignore$') ; do
        case "${SEEN}" in
            *" ${FILE} "*) ;;
            *) fail "${LIST}: ${FILE#"${DIR}"/} is not in it" ;;
        esac
    done
done

[ "${FAILED}" -eq 0 ] && echo "All files are fine"
exit "${FAILED}"
