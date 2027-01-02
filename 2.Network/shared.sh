# Steps of 2.Network that install.sh and salt/install.sh share. Both read the settings at the top of install.sh and
# .lib/lib.sh first, and call this from the folder 2.Network

# What uninstall.sh needs to go back: the state of debian-core, and dom0's settings for updates
save_settings()
{
    mkdir -p /tmp/liteqube-rollback.2
    qvm-shutdown --force --wait "${VM_CORE}"
    qvm-volume config "${VM_CORE}:root" revisions_to_keep 10
    qvm-volume config "${VM_CORE}:private" revisions_to_keep 10
    message "RECORDING SNAPSHOT FOR ${YELLOW}${VM_CORE}"
    qvm-volume info "${VM_CORE}:root" revisions|tail -1 >"/tmp/liteqube-rollback.2/snapshot-${VM_CORE}-root.id"
    qvm-volume info "${VM_CORE}:private" revisions|tail -1 >"/tmp/liteqube-rollback.2/snapshot-${VM_CORE}-private.id"
    message "MAKING ${YELLOW}dom0 ${PREFIX}CONFIG BACKUPS"
    qubes-prefs --quiet --get updatevm >/tmp/liteqube-rollback.2/updatevm
    [ ! -e /etc/qubes/policy.d/50-config-updates.policy ] || cp /etc/qubes/policy.d/50-config-updates.policy /tmp/liteqube-rollback.2/
    cp /etc/dnf/dnf.conf /tmp/liteqube-rollback.2
}

# The firewall unikernel's image, into the folder that is copied to dom0
download_firewall_image()
{
    message "DOWNLOADING MIRAGE-FIREWALL"
    MIRAGE_IMAGE="./default.fw-mirage/dom0/var/lib/qubes/vm-kernels/mirage-firewall/vmlinuz"
    dom0_download "${MIRAGE_URL}/${MIRAGE_RELEASE}/qubes-firewall.xen" "${MIRAGE_IMAGE}"
    if ! echo "${MIRAGE_SHA256}  ${MIRAGE_IMAGE}" | sha256sum --check --status ; then
        rm -f "${MIRAGE_IMAGE}"
        message "ERROR: THE DOWNLOADED MIRAGE-FIREWALL IS NOT THE ONE THAT MIRAGE_SHA256 NAMES, EXITING"
        exit 1
    fi
}

# The Tor unikernel's image, in MIRAGE_TOR_FILE: present, ELF and Solo5 (the
# same check as upgrade.sh and lq-mirage-tor.sh), and the build
# MIRAGE_TOR_SHA256 names
check_mirage_tor_image()
{
    MIRAGE_TOR_FILE="${MIRAGE_TOR_IMAGE}"
    # An image of your own at MIRAGE_TOR_IMAGE is used as it is (it must pass
    # the checks below). Otherwise the pinned release's: from files/ when an
    # earlier run kept it there under its release's name, else downloaded
    # through core-update (as mirage-firewall is). It is moved into place only
    # with the pinned sha256, so nothing half-downloaded is ever used.
    if ! [ -e "${MIRAGE_TOR_IMAGE}" ] && [ -n "${MIRAGE_TOR_SHA256}" ] ; then
        MIRAGE_TOR_FILE="./files/qubes-tor-${MIRAGE_TOR_RELEASE}.xen"
        if ! echo "${MIRAGE_TOR_SHA256}  ${MIRAGE_TOR_FILE}" | sha256sum --check --status 2>/dev/null ; then
            _MT_URL="${MIRAGE_TOR_URL%/}/${MIRAGE_TOR_RELEASE}/qubes-tor.xen"
            message "DOWNLOADING THE TOR UNIKERNEL ${YELLOW}${MIRAGE_TOR_RELEASE}"
            rm -f "${MIRAGE_TOR_FILE}.lq-tmp"
            dom0_download "${_MT_URL}" "${MIRAGE_TOR_FILE}.lq-tmp" || true
            if ! echo "${MIRAGE_TOR_SHA256}  ${MIRAGE_TOR_FILE}.lq-tmp" | sha256sum --check --status 2>/dev/null ; then
                rm -f "${MIRAGE_TOR_FILE}.lq-tmp"
                message "ERROR: ${YELLOW}${_MT_URL}${PREFIX} COULD NOT BE DOWNLOADED OR IS NOT THE BUILD MIRAGE_TOR_SHA256 NAMES. PUT IT AT ${YELLOW}${MIRAGE_TOR_FILE}${PREFIX} BY HAND, OR RETRY. EXITING"
                exit 1
            fi
            mv -f "${MIRAGE_TOR_FILE}.lq-tmp" "${MIRAGE_TOR_FILE}"
        fi
    fi
    if ! [ -s "${MIRAGE_TOR_FILE}" ] ; then
        message "USE_MIRAGE_TOR IS SET BUT ${YELLOW}${MIRAGE_TOR_FILE}${PREFIX} IS MISSING, EXITING"
        exit 1
    fi
    if [ "$(head -c 4 "${MIRAGE_TOR_FILE}" | od -An -tx1 | tr -d ' \n')" != "7f454c46" ] || \
       ! grep -q -a Solo5 "${MIRAGE_TOR_FILE}" ; then
        message "${YELLOW}${MIRAGE_TOR_FILE}${PREFIX} IS NOT A SOLO5/XEN UNIKERNEL, EXITING"
        exit 1
    fi
    if [ -z "${MIRAGE_TOR_SHA256}" ] ; then
        message "SET ${YELLOW}MIRAGE_TOR_SHA256${PREFIX} TO THE SHA256 OF ${YELLOW}${MIRAGE_TOR_FILE}${PREFIX}, EXITING"
        exit 1
    fi
    _MT_GOT="$(sha256sum < "${MIRAGE_TOR_FILE}" | cut -d' ' -f1)"
    if [ "${_MT_GOT}" != "$(printf '%s' "${MIRAGE_TOR_SHA256}" | tr 'A-F' 'a-f')" ] ; then
        message "${YELLOW}${MIRAGE_TOR_FILE}${PREFIX} HAS SHA256 ${_MT_GOT}, NOT MIRAGE_TOR_SHA256, EXITING"
        exit 1
    fi
}

# The same image, into the folder that is copied to dom0
copy_mirage_tor_image()
{
    check_mirage_tor_image
    cp "${MIRAGE_TOR_FILE}" "./default.tor-mirage/dom0/var/lib/qubes/vm-kernels/mirage-tor/vmlinuz"
}

# onion-grater's files, into files/onion-grater
download_onion_grater()
{
    mkdir -p ./files/onion-grater
    # the list is read from descriptor 3: the commands below would eat it from stdin
    while read -r OG_URL OG_SHA256 OG_TARGET OG_MODE <&3 ; do
        [ -n "${OG_URL}" ] || continue
        OG_FILE="./files/onion-grater/$(basename "${OG_URL}")"
        if ! echo "${OG_SHA256}  ${OG_FILE}" | sha256sum --check --status 2>/dev/null ; then
            message "DOWNLOADING ${YELLOW}$(basename "${OG_URL}")"
            dom0_download "${OG_URL}" "${OG_FILE}"
            if ! echo "${OG_SHA256}  ${OG_FILE}" | sha256sum --check --status ; then
                rm -f "${OG_FILE}"
                message "ERROR: CHECKSUM MISMATCH FOR ${YELLOW}${OG_URL}${PREFIX}, NOT INSTALLING IT"
                exit 1
            fi
        fi
    done 3<<<"${ONION_GRATER_FILES}"
}

# The WiFi networks that the old network qube knows, into files/. Those with a password are kept apart
read_wifi_networks()
{
    message "READING ACCESSPOINTS FROM ${YELLOW}${SYS_NET}"
    push_command "${SYS_NET}" "ls -1 /etc/NetworkManager/system-connections/" | while IFS= read -r FILE ; do
        # ${SYS_NET} gives the names, and they become files here in dom0
        case "${FILE}" in
            */*|*[[:cntrl:]]*)
                echo "Skipping a network with an unusable file name"
                continue ;;
        esac
        if [ -e "./files/AccessPoints/${FILE}" ] || [ -e "./files/AccessPoints-secure/${FILE}" ] ; then
            echo "Skipping ${FILE}"
            continue
        fi
        echo "Fetching ${FILE}"
        push_command "${SYS_NET}" "cat /etc/NetworkManager/system-connections/$(printf '%q' "${FILE}")" </dev/null | grep -v "^interface-name=" > "./files/AccessPoints/${FILE}"
        if grep -q "psk=" "./files/AccessPoints/${FILE}" ; then
            echo "Safeguarding ${FILE}"
            mv "./files/AccessPoints/${FILE}" "./files/AccessPoints-secure/"
        fi
    done

    message "PLEASE PUT:"
    message "    ANY ADDITIONAL NETWORKMANAGER ACCESSPOINT FILES INTO ${YELLOW}files/AccessPoints${PREFIX} FOLDER"
    if [ x"${NETVM_DISPOSABLE}" = x"True" ] ; then
        message "    PUT NETWORKMANAGER ACCESSPOINT FILES CONTAINING PASSWORDS INTO ${YELLOW}files/AccessPoints-secure${PREFIX} FOLDER"
    fi
    message "    NETWORKMANAGER RANDOM SEED (512 BYTES) IN ${YELLOW}files/RandomSeed${PREFIX} FILE, SKIP FOR AUTO-GENERATION"
    message "    FIRMWARE IN ${YELLOW}files/Firmware${PREFIX} FOLDER IF NEEDED"
    message "PRESS ENTER WHEN READY"
    read INPUT
    if ! [ x"$(du -b ./files/RandomSeed | cut -f1)" = x"512" ] ; then
        dd if=/dev/urandom of=./files/RandomSeed bs=512 count=1
    fi
    if [ x"${NETVM_DISPOSABLE}" != x"True" ] ; then
        mkdir -p "default.net-appvm/core-net/rw/bind-dirs/var/lib/NetworkManager" \
                 "default.net-appvm/debian-core/etc/protect/checksum.core-net/bind-dirs/var/lib/NetworkManager"
        cat ./files/RandomSeed > "default.net-appvm/core-net/rw/bind-dirs/var/lib/NetworkManager/secret_key"
        sha256sum -b ./files/RandomSeed | cut -d' ' -f1 > "default.net-appvm/debian-core/etc/protect/checksum.core-net/bind-dirs/var/lib/NetworkManager/secret_key"
        sha512sum -b ./files/RandomSeed | cut -d' ' -f1 >> "default.net-appvm/debian-core/etc/protect/checksum.core-net/bind-dirs/var/lib/NetworkManager/secret_key"
    fi
}

# The WiFi networks from files/ into the template, and those with a password into core-keys. If core-net is not a
# disposable, all of them go into core-net
store_wifi_networks()
{
    qvm-start --quiet --skip-if-running "${VM_CORE}"
    qvm-start --quiet --skip-if-running "${VM_KEYS}"
    if [ x"${NETVM_DISPOSABLE}" = x"True" ] ; then
        checksum_to_vm "./files/RandomSeed" "${VM_KEYS}" "/home/user/${VM_NET}/secret_key"
        for AP in ./files/AccessPoints/* ; do
            if [ -e "${AP}" ] ; then
                NAME="$(basename "${AP}")"
                file_to_vm "${AP}" "${VM_CORE}" "/etc/protect/template.${VM_NET}/bind-dirs/etc/NetworkManager/system-connections/${NAME}"
            fi
        done
        for AP in ./files/AccessPoints-secure/* ; do
            if [ -e "${AP}" ] ; then
                 NAME="$(basename "${AP}")"
                 # core-net asks core-keys for this name through qrexec, which allows only some characters, and "." is replaced, too
                 KEYS_NAME="$(printf "%s" "${NAME}" | LC_ALL=C tr -c "A-Za-z0-9+-" "_")"
                 checksum_to_vm "${AP}" "${VM_KEYS}" "/home/user/${VM_NET}/${KEYS_NAME}"
                 push_command "${VM_CORE}" "cd /etc/protect/template.${VM_NET}/bind-dirs/etc/NetworkManager/system-connections && ln -sf $(printf '%q' "/run/liteqube/${NAME}") ./$(printf '%q' "${NAME}")"
            fi
        done
        push_command "${VM_CORE}" "chmod 0600 /etc/NetworkManager/system-connections/* || true"
        push_command "${VM_CORE}" "chown -R user:user /etc/protect/checksum.${VM_KEYS}/home/user || true"
    else
        qvm-start --quiet --skip-if-running "${VM_NET}"
        push_from_dir "./default.net-appvm" "${VM_NET}"
        push_command "${VM_NET}" "rm -rf /rw/QUARANTINE"
        push_command "${VM_NET}" "mkdir -p /rw/bind-dirs//etc/NetworkManager/system-connections || true"
        for AP in ./files/AccessPoints/* ; do
            if [ -e "${AP}" ] ; then
                NAME="$(basename "${AP}")"
                file_to_vm "${AP}" "${VM_NET}" "/rw/bind-dirs/etc/NetworkManager/system-connections/${NAME}"
            fi
        done
        for AP in ./files/AccessPoints-secure/* ; do
           if [ -e "${AP}" ] ; then
                NAME="$(basename "${AP}")"
                file_to_vm "${AP}" "${VM_NET}" "/rw/bind-dirs/etc/NetworkManager/system-connections/${NAME}"
           fi
        done
        push_command "${VM_NET}" "chmod 0600 /rw/bind-dirs/etc/NetworkManager/system-connections/* >/dev/null 2>&1"
    fi
}
