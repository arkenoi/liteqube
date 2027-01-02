# The parts of Liteqube, for install.sh and remove.sh. A part is a folder with a file named component

FOLDERS="$(ls -d [0-9]*/component | sort -n | sed 's|/component$||')"
PROBLEMS=0

# Holds the name of the part being installed, so that the next run can tell a part that was cut off
UNFINISHED="${HOME}/.liteqube-unfinished"

### What the component files use ###

# The value of setting $1 in file $2, a line like NAME="value"
setting()
{
    sed -n "s/^${1}=\"\{0,1\}\([^\"]*\)\"\{0,1\}\$/\1/p" "${2}" | tail -n 1
}

# Something that has to be put right before the installation
problem()
{
    echo "  ${YELLOW}PROBLEM${POSTFIX} ${1}"
    PROBLEMS=$(( PROBLEMS + 1 ))
}

# Something to know before you say yes
note()
{
    echo "  ${1}"
}

# Is a PCI device assigned to qube $1?
has_pci_device()
{
    qvm-pci list --assignments 2>/dev/null | grep -qw -- "${1}"
}

### Parts ###

# The folder of part $1: "usb" is 3.USB
folder_of()
{
    for FOLDER in ${FOLDERS} ; do
        [ "$(name_of "${FOLDER}")" != "${1}" ] || echo "${FOLDER}"
    done
}

name_of()
{
    echo "${1#*.}" | tr 'A-Z' 'a-z'
}

# Read the component file of folder $1: sets TITLE, NEEDS and QUBES, defines component_check
# and component_remove_check
load()
{
    TITLE="" ; NEEDS="" ; QUBES=""
    component_check() { : ; }
    component_remove_check() { : ; }
    cd "${1}" || exit 1
    . ./component
    cd ..
}

# A part is installed when one of its qubes exists
is_installed()
{
    load "${1}"
    for QUBE in ${QUBES} ; do
        vm_exists "${QUBE}" && return 0
    done
    return 1
}

is_chosen()
{
    [[ " ${CHOSEN} " = *" ${1} "* ]]
}

# The parts in CHOSEN in the order of their numbers, one per line
by_number()
{
    for FOLDER in ${FOLDERS} ; do
        PART="$(name_of "${FOLDER}")"
        is_chosen "${PART}" && echo "${PART}"
    done
}

# Ask question $1, with a list of all parts. Sets PARTS
ask_parts()
{
    message "${1}"
    for FOLDER in ${FOLDERS} ; do
        STATE="" ; is_installed "${FOLDER}" && STATE=" (installed)"
        printf '  %-9s%s%s\n' "$(name_of "${FOLDER}")" "${TITLE}" "${STATE}"
    done
    read -r -p "Names, separated by spaces: " PARTS
}

# Are there names in PARTS, and is each one a part?
check_names()
{
    [ -n "${PARTS}" ] || exit 1
    for PART in ${PARTS} ; do
        if [ -z "$(folder_of "${PART}")" ] ; then
            echo "There is no part named ${PART}."
            exit 1
        fi
    done
}

in_dom0()
{
    command -v qvm-create >/dev/null && [ -e /etc/qubes-release ] && [ "$(id -u)" -ne 0 ] && return 0
    echo "Run this in dom0, as your normal user."
    return 1
}
