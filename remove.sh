#!/bin/bash
#
# Remove parts of Liteqube, or all of it. Run it in dom0 as your normal user.
#
#   ./remove.sh                     Ask which parts to remove.
#   ./remove.sh mail print          Remove these parts.
#   ./remove.sh all                 Remove all of Liteqube.
#   ./remove.sh --check PART...     Only tell what would be removed.
#
# Each part is removed by the uninstall.sh in its folder, the last one first.
# A part that another installed part needs stays, unless you remove both.
# Nothing is changed until all checks have passed and you have said yes.

cd "$(dirname "${0}")" || exit 1
. ./.lib/lib.sh
. ./.lib/parts.sh

check_parts()
{
    for FOLDER in ${FOLDERS} ; do
        PART="$(name_of "${FOLDER}")"
        is_installed "${FOLDER}" || continue
        if ! is_chosen "${PART}" ; then
            # is_installed has loaded the component file of this part, so NEEDS is its own
            for NEED in ${NEEDS} ; do
                ! is_chosen "${NEED}" || problem "${PART} needs ${NEED}. Remove both, or none"
            done
            continue
        fi
        message "CHECKING ${YELLOW}${FOLDER}"
        for QUBE in ${QUBES} ; do
            ! vm_exists "${QUBE}" || note "${QUBE} will be deleted, with everything in it"
        done
        cd "${FOLDER}" || exit 1
        component_remove_check
        cd ..
    done
}

remove_part()
{
    FOLDER="$(folder_of "${1}")"
    message "REMOVING ${YELLOW}${FOLDER}"
    ( cd "${FOLDER}" && ./uninstall.sh )
    if is_installed "${FOLDER}" ; then
        message "${YELLOW}${FOLDER}${PREFIX} IS STILL THERE IN PART, THE REASON IS ABOVE"
        exit 1
    fi
    [ x"$(cat "${UNFINISHED}" 2>/dev/null)" != x"${1}" ] || rm -f "${UNFINISHED}"
}

### Main ###

CHECK_ONLY="" ; PARTS="" ; CHOSEN=""

for ARG in "$@" ; do
    case "${ARG}" in
        --check) CHECK_ONLY="yes" ;;
        -*) sed -n '3,12s/^# \{0,1\}//p' remove.sh ; exit 2 ;;
        *) PARTS="${PARTS} ${ARG}" ;;
    esac
done

in_dom0 || exit 1

[ -n "${PARTS}" ] || ask_parts "WHICH PARTS OF LITEQUBE DO YOU WANT TO REMOVE?"
if [ "$(echo ${PARTS})" = "all" ] ; then
    PARTS="$(for FOLDER in ${FOLDERS} ; do name_of "${FOLDER}" ; done)"
fi
check_names
for PART in ${PARTS} ; do
    if is_installed "$(folder_of "${PART}")" ; then
        CHOSEN="${CHOSEN} ${PART}"
    else
        echo "${PART} is not installed."
    fi
done
# The last one first: a part only ever needs parts with lower numbers
CHOSEN="$(by_number | tac | xargs)"
[ -n "${CHOSEN}" ] || exit 1

check_parts
if [ "${PROBLEMS}" -gt 0 ] ; then
    message "NOTHING WAS CHANGED. PROBLEMS TO SOLVE FIRST: ${PROBLEMS}"
    exit 1
fi

message "THESE PARTS WILL BE REMOVED: ${YELLOW}${CHOSEN}"
[ -z "${CHECK_ONLY}" ] || exit 0
read -r -p "Go on? [y/N] " ANSWER
[ x"${ANSWER}" = x"y" ] || { echo "Nothing was changed." ; exit 1 ; }

for PART in ${CHOSEN} ; do
    remove_part "${PART}"
done
message "DONE. REMOVED: ${YELLOW}${CHOSEN}"
