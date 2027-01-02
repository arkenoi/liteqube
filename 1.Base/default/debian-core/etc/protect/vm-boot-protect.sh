#!/bin/sh

# Options that are not supposed to be user-configurable
PATH="/bin:/usr/bin"
VM="$(xenstore-read name)"
BASEDIR="$(realpath $(dirname "${0}"))"
DEVICE="/dev/xvdb"
MOUNTPOINT="/mnt"
QUARANTINE_DIR="${MOUNTPOINT}/QUARANTINE"
IFS="
"


### SETTINGS ###
################

# "True", "true", "Yes", "yes", "Y", "y" and "1" enable the option
# Empty or unset, "False", "false", "No", "no", "N", "n" and "0" disable the option

# Enabled
ACTIVE="Yes"

# Debug to syslog
DEBUG="No"

# Shutdown cube on mount failure
POWEROFF="No"

# Quarantine files that fail checks, otherwise delete
QUARANTINE="Yes"

# Allow files that are not listed, otherwise quarantine or delete
ALLOW_ROGUE="No"

# Deploy missing files
DEPLOY_MISSING="Yes"

# Erase /etc/protect when done
OBSCURE="No"

# Load vm-specific settings
[ -f "$BASEDIR/settings.$VM" ] && . "$BASEDIR/settings.$VM"



### SUPPORT FUNCTIONS ###
#########################

# Check if var is active
check(){
    __CHK_VAR__="${1}"
    [ -z "${__CHK_VAR__}" ] && return 1
    case "${__CHK_VAR__}" in
        [Tt]rue|[Yy]es|[Yy1] ) return 0 ;;
        [Ff]alse|[Nn]o|[Nn0] ) return 1 ;;
        * ) error "ERROR: Unknown setting value: ${__CHK_VAR__}" ; return 1 ;;
    esac
}

# Report error to syslog (and dom0)
error(){
    __ERR_MESSAGE__="${1}"
    __ERR_EXIT__="${2}"
    echo "${__ERR_MESSAGE__}"
    # Makes /etc/rc.local tell dom0
    : > /run/liteqube-protect-failed
    #/usr/bin/qrexec-client-vm dom0 "liteqube.Error+${__ERR_MESSAGE__}"
    [ -z "${__ERR_EXIT__}" ] || exit 1
}

# Find file in two dirs, return the first file found
find_file(){
    __FND_FILE__="${1}"
    __FND_DIR1__="${2}"
    __FND_DIR2__="${3}"
    __FND_VAR__="${4}"
    [ -e "${__FND_DIR1__}/${__FND_FILE__}" ] || [ -L "${__FND_DIR1__}/${__FND_FILE__}" ] && eval ${__FND_VAR__}="'${__FND_DIR1__}'" && return 0
    [ -e "${__FND_DIR2__}/${__FND_FILE__}" ] || [ -L "${__FND_DIR2__}/${__FND_FILE__}" ] && eval ${__FND_VAR__}="'${__FND_DIR2__}'" && return 0
    return 1
}

# Quarantine doesn't work, for example because the disk is full. Rename the file so that nothing uses it,
# to a short name if the long one doesn't fit
set_aside(){
    error "ERROR: Failed to quarantine ${1}"
    printf '%s\n' "${1}" | grep -qE '\.[0-9]{19}$' && return 0
    __SAS_TIME__="$(date +%s%N)"
    mv -T "${1}" "${1}.${__SAS_TIME__}" || mv -T "${1}" "${1%/*}/renamed.${__SAS_TIME__}" ||
        { UNSAFE="Yes" ; return 1 ; }
}

# The private disk can't be checked or cleaned: start the qube without it. /rw gets only our own files, in
# memory, so that for example core-tor still has its firewall rules
withhold(){
    error "ERROR: ${1}, starting without ${DEVICE}. It is now ${DEVICE}.unsafe"
    mv "${DEVICE}" "${DEVICE}.unsafe"
    check "${POWEROFF}" && systemctl poweroff
    mount -t tmpfs -o nosuid,nodev tmpfs /rw
    for __WTH_DIR__ in "${BASEDIR}/template.ALL" "${BASEDIR}/template.${VM}" ; do
        [ ! -d "${__WTH_DIR__}" ] || cp -a "${__WTH_DIR__}/." /rw/
    done
    chown root:root /rw
    chmod 755 /rw
}

# Quarantine file
quarantine(){
    __QRN_FILE__="${1}"
    __QRN_TARGET__="${QUARANTINE_DIR}/$(basename "${__QRN_FILE__}")"
    check "$QUARANTINE" || return 1
    if [ ! -d "${QUARANTINE_DIR}" ] ; then
        if ! mkdir -p "${QUARANTINE_DIR}" ; then
            set_aside "${__QRN_FILE__}"
            return
        fi
    fi
    find "${__QRN_FILE__}" | xargs chattr -d -f -i
    if [ -e "${__QRN_TARGET__}" ] ; then
        if ! mv "${__QRN_TARGET__}" "${__QRN_TARGET__}.$(date +%s%N)" ; then
            set_aside "${__QRN_FILE__}"
            return
        fi
    fi
    if mv "${__QRN_FILE__}" "${QUARANTINE_DIR}" ; then
        echo "Quarantined ${__QRN_FILE__}"
        # Makes /etc/rc.local tell dom0
        : > /run/liteqube-quarantined
        return 0
    else
        set_aside "${__QRN_FILE__}"
        return
    fi
}

# Is this file an old version of ours? When an update replaces or deletes a file in template.*, it adds the
# SHA256 of the version before to the file "replaced"
replaced_by_update(){
    [ -f "${1}" ] && [ ! -L "${1}" ] && [ -f "${BASEDIR}/replaced" ] || return 1
    grep -qxF "$(sha256sum < "${1}" | cut -d" " -f1)" "${BASEDIR}/replaced"
}

# Deploy file
deploy(){
    __DPL_SOURCE__="${1}"
    __DPL_TARGET__="${2}"
    if [ -e "${__DPL_TARGET__}" ] || [ -L "${__DPL_TARGET__}" ] ; then
        find "${__DPL_TARGET__}" | xargs chattr -d -f -i
        # Nothing was tampered with, so no quarantine and no alarm
        if replaced_by_update "${__DPL_TARGET__}" && rm -f "${__DPL_TARGET__}" ; then
            echo "Updating ${__DPL_TARGET__}"
        elif ! quarantine "${__DPL_TARGET__}" ; then
            if ! mv "${__DPL_TARGET__}" "${__DPL_TARGET__}.$(date +%s%N)" ; then
                error "ERROR: Failed to deploy ${__DPL_TARGET__}"
                UNSAFE="Yes"
                return
            fi
        fi
    fi
    if cp -a "${__DPL_SOURCE__}" "${__DPL_TARGET__}" ; then
        echo "Deployed ${__DPL_TARGET__}"
    else
        error "ERROR: Failed to deploy ${__DPL_TARGET__}"
        UNSAFE="Yes"
    fi
}

# Copy permissions
permissions(){
    __PRM_SOURCE__="${1}"
    __PRM_TARGET__="${2}"
    [ "$(ls -ld "${__PRM_TARGET__}" | cut -d" " -f1,3,4)" != "$(ls -ld "${__PRM_SOURCE__}" | cut -d" " -f1,3,4)" ] || return
    [ "$(lsattr -d "${__PRM_TARGET__}" | cut -c5)" != "-" ] && chattr -d -f -i "${__PRM_TARGET__}"
    if  chmod --reference="${__PRM_SOURCE__}" "${__PRM_TARGET__}" && chown --reference="${__PRM_SOURCE__}" "${__PRM_TARGET__}" ; then
        echo "Fixed permissions of ${__PRM_TARGET__}"
    else
        error "ERROR: Failed to fix permissions of ${__PRM_TARGET__}"
    fi
}

# Make file immutable
immutable(){
    __IMT_FILE__="${1}"
    if [ -f "${__IMT_FILE__}" ] && [ x"$(lsattr -d "${__IMT_FILE__}" | cut -c5)" = x"-" ] ; then
        if chattr -d -f +i "${__IMT_FILE__}"; then
            echo "File ${__IMT_FILE__} is now immutable"
        else
            error "ERROR: Failed to immute ${__IMT_FILE__}"
        fi
    fi
}



### MAIN ###
############

# We shouldn't operate on this template
check "${ACTIVE}" || exit 0

# Turn on debug if required
check "${DEBUG}" && set -x

# Only once in each start of the qube. Later the disk is in use, which would look like a broken disk here, and
# withhold() would take /rw away from the running qube. /run is empty at every start, whatever is on the disk
if [ -e /run/liteqube-boot-check-done ] ; then
    echo "The check has already run in this start of the qube"
    exit 1
fi
: > /run/liteqube-boot-check-done

# Mount private volume
[ -b "${DEVICE}" ] || error "ERROR: Block device ${DEVICE} not found" exit
[ -d "${MOUNTPOINT}" ] || mkdir -p "${MOUNTPOINT}" || error "ERROR: Cannot create mountpoint ${MOUNTPOINT}" exit

# Qubes makes a file system on an empty disk later. This is how it tells that a disk is empty
if cmp -s -n 10485760 "${DEVICE}" /dev/zero && ! /sbin/blkid -p "${DEVICE}" >/dev/null ; then
    echo "First boot initialization"
    check ${POWEROFF} && shutdown +1
    exit 0
fi

# Qubes repairs the disk before it mounts /rw. Repair it here first, or we would check something else.
# From 4 on there is damage left, and that can hide files from the check. Mount it exactly as /etc/fstab does:
# a disk that mounts only one way would be checked and then not used, or the other way round
/sbin/fsck.ext4 -f -p "${DEVICE}"
if [ "${?}" -lt 4 ] && mount -t ext4 -o noatime,nosuid,nodev,discard,commit=300 "${DEVICE}" "${MOUNTPOINT}" ; then
    echo "Device ${DEVICE} mounted"
else
    withhold "Mounting ${DEVICE} failed"
    exit 1
fi


# Set if the disk can't be made as it should be
UNSAFE=""

# Files that can't be changed can't be quarantined. immutable() below sets the flag again
chattr -R -f -i -a "${MOUNTPOINT}"
# This fails too if the disk can't be changed at all
chown root:root "${MOUNTPOINT}" && chmod 755 "${MOUNTPOINT}" || UNSAFE="Yes"

# The quarantine has to be a real folder
if [ -L "${QUARANTINE_DIR}" ] || [ -e "${QUARANTINE_DIR}" -a ! -d "${QUARANTINE_DIR}" ] ; then
    error "ERROR: ${QUARANTINE_DIR} is not a folder"
    rm -f "${QUARANTINE_DIR}"
fi

# The loop below reads one name per line, so rename files with a line break in the name
if [ -n "$(find "${MOUNTPOINT}" -name "*${IFS}*")" ] ; then
    error "ERROR: Renaming files with a line break in the name"
    find "${MOUNTPOINT}" -depth -name "*${IFS}*" -print -exec sh -c 'mv -T "${1}" "${1%/*}/renamed.$(date +%s%N)"' sh {} \;
    [ -z "$(find "${MOUNTPOINT}" -name "*${IFS}*")" ] || UNSAFE="Yes"
fi

# Iterate over /rw files
set -f
EXCLUDE="$(basename "${QUARANTINE_DIR}")"
FILES="$(find -P "${MOUNTPOINT}" -mindepth 1 -path "${MOUNTPOINT}/${EXCLUDE}" -prune -o -printf '%P\n')" || UNSAFE="Yes"
for FILE in ${FILES} ; do

    # Gone already, together with its folder
    [ -e "${MOUNTPOINT}/${FILE}" ] || [ -L "${MOUNTPOINT}/${FILE}" ] || continue

    # A link where a file or folder belongs can lead to anything, and the checks below would follow it
    if [ -L "${MOUNTPOINT}/${FILE}" ] ; then
        if find_file "${FILE}" "${BASEDIR}/template.${VM}" "${BASEDIR}/template.ALL" "SOURCE" ; then
            if [ ! -L "${SOURCE}/${FILE}" ] ; then
                deploy "${SOURCE}/${FILE}" "${MOUNTPOINT}/${FILE}"
                continue
            fi
        elif find_file "${FILE}" "${BASEDIR}/checksum.${VM}" "${BASEDIR}/checksum.ALL" "SOURCE" ; then
            quarantine "${MOUNTPOINT}/${FILE}"
            continue
        elif find_file "${FILE}" "${BASEDIR}/whitelist.${VM}" "${BASEDIR}/whitelist.ALL" "SOURCE" ; then
            # Allowed, but not in place of a folder
            [ ! -d "${SOURCE}/${FILE}" ] || quarantine "${MOUNTPOINT}/${FILE}"
            continue
        fi
    fi

    # Templates
    if find_file "${FILE}" "${BASEDIR}/template.${VM}" "${BASEDIR}/template.ALL" "SOURCE" ; then
        # Symbolic link
        if [ -L "${SOURCE}/${FILE}" ] ; then
            if [ ! -L "${MOUNTPOINT}/${FILE}" ] || [ "$(readlink "${MOUNTPOINT}/${FILE}")" != "$(readlink "${SOURCE}/${FILE}")" ] ; then
                deploy "${SOURCE}/${FILE}" "${MOUNTPOINT}/${FILE}"
            fi
        # Directory
        elif [ -d "${SOURCE}/${FILE}" ] ; then
            if [ -d "${MOUNTPOINT}/${FILE}" ] ; then
                permissions "${SOURCE}/${FILE}" "${MOUNTPOINT}/${FILE}"
            else
                deploy "${SOURCE}/${FILE}" "${MOUNTPOINT}/${FILE}"
            fi
            immutable "${MOUNTPOINT}/${FILE}"
        # Socket
        elif [ -S "${SOURCE}/${FILE}" ] ; then
            if [ -S "${MOUNTPOINT}/${FILE}" ] ; then
                permissions "${SOURCE}/${FILE}" "${MOUNTPOINT}/${FILE}"
            else
                deploy "${SOURCE}/${FILE}" "${MOUNTPOINT}/${FILE}"
            fi
        # Regular file
        elif [ -f "${SOURCE}/${FILE}" ] ; then
            if [ -f "${MOUNTPOINT}/${FILE}" ] && diff "${SOURCE}/${FILE}" "${MOUNTPOINT}/${FILE}" 1>/dev/null 2>&1 ; then
                permissions "${SOURCE}/${FILE}" "${MOUNTPOINT}/${FILE}"
            else
                echo "ERROR: ${MOUNTPOINT}/${FILE} is different, here is the log:"
                [ -f "${MOUNTPOINT}/${FILE}" ] && diff -Naur "${SOURCE}/${FILE}" "${MOUNTPOINT}/${FILE}"
                deploy "${SOURCE}/${FILE}" "${MOUNTPOINT}/${FILE}"
            fi
            immutable "${MOUNTPOINT}/${FILE}"
        fi

    # Checksums
    elif find_file "${FILE}" "${BASEDIR}/checksum.${VM}" "${BASEDIR}/checksum.ALL"  "SOURCE" ; then
        # Regular files
        if [ -f "${SOURCE}/${FILE}" ] ; then
            if [ -f "${MOUNTPOINT}/${FILE}" ] && [ "$(head -n 1 < "${SOURCE}/${FILE}")" = "$(sha256sum "${MOUNTPOINT}/${FILE}" | cut -d" " -f1)" ] && [ "$(tail -n 1 < "${SOURCE}/${FILE}")" = "$(sha512sum "${MOUNTPOINT}/${FILE}" | cut -d" " -f1)" ] ; then
                permissions "${SOURCE}/${FILE}" "${MOUNTPOINT}/${FILE}"
                immutable "${MOUNTPOINT}/${FILE}"
            else
                quarantine "${MOUNTPOINT}/${FILE}"
            fi
        # Dirs
        elif [ -d "${SOURCE}/${FILE}" ] ; then
            if [ -d "${MOUNTPOINT}/${FILE}" ] ; then
                permissions "${SOURCE}/${FILE}" "${MOUNTPOINT}/${FILE}"
            else
                quarantine "${MOUNTPOINT}/${FILE}"
            fi
        else
            quarantine "${MOUNTPOINT}/${FILE}"
        fi

    # Explicitly whitelisted files and dirs
    elif find_file "${FILE}" "${BASEDIR}/whitelist.${VM}" "${BASEDIR}/whitelist.ALL" "SOURCE" ; then
        if [ -f "${SOURCE}/${FILE}" -a -f "${MOUNTPOINT}/${FILE}" ] || [ -d "${SOURCE}/${FILE}" -a -d "${MOUNTPOINT}/${FILE}" ] ; then
            permissions "${SOURCE}/${FILE}" "${MOUNTPOINT}/${FILE}"
        else
            quarantine "${MOUNTPOINT}/${FILE}"
        fi

    else
        DIR="$(dirname -- "${FILE}")"

        # Files in dirs with .any_file
        if [ -f "${MOUNTPOINT}/${FILE}" ] && find_file "${DIR}/.any_file" "${BASEDIR}/whitelist.$VM" "${BASEDIR}/whitelist.ALL" "SOURCE" ; then
            continue
        fi

        # Dirs in dirs with .any_dir
        if [ -d "${MOUNTPOINT}/${FILE}" ] && find_file "${DIR}/.any_dir" "${BASEDIR}/whitelist.$VM" "${BASEDIR}/whitelist.ALL" "SOURCE" ; then
            continue
        fi

        # Anything in dirs above with .any_dir
        until [ "${DIR}" = "." ] ; do
            DIR="$(dirname -- "${DIR}")"
            find_file "${DIR}/.any_dir" "${BASEDIR}/whitelist.$VM" "${BASEDIR}/whitelist.ALL" "SOURCE" && continue 2
        done

        # Anything else
        check "${ALLOW_ROGUE}" && continue
        # A file that an update took out of template.*
        if replaced_by_update "${MOUNTPOINT}/${FILE}" && rm -f "${MOUNTPOINT}/${FILE}" ; then
            echo "Deleted ${MOUNTPOINT}/${FILE}, which is from an older release"
        else
            quarantine "${MOUNTPOINT}/${FILE}"
        fi
    fi

done

# Iterate over template files
if check "${DEPLOY_MISSING}" ; then
    for FILE in $( [ -d "${BASEDIR}/template.${VM}" ] && cd "${BASEDIR}/template.${VM}" && find . -mindepth 1 ; [ -d "${BASEDIR}/template.ALL" ] && cd "${BASEDIR}/template.ALL" && find . -mindepth 1 | sort | uniq | cut -d'/' -f 2-) ; do
        find_file "${FILE}" "${BASEDIR}/template.${VM}" "${BASEDIR}/template.ALL" "SOURCE"
        [ -e "${MOUNTPOINT}/${FILE}" ] || [ -L "${MOUNTPOINT}/${FILE}" ] || deploy "${SOURCE}/${FILE}" "${MOUNTPOINT}/${FILE}"
    done
fi

# Remove /etc/protect if requested
check "${OBSCURE}" && rm -rf "${BASEDIR}"

[ -z "${UNSAFE}" ] || withhold "Cannot clean ${DEVICE}"

# Unmount private volume
if umount -lf "${MOUNTPOINT}" ; then
    echo "Unmounted ${MOUNTPOINT}"
else
    error "ERROR: Filed to unmount ${MOUNTPOINT}" exit
fi

# We're done
exit 0
