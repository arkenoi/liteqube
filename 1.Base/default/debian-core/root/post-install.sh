#!/bin/sh

# An update of xen-utils-common sets the owner and mode of /var/log/xen. That is a link to /tmp here, and without
# this no other user could write to /tmp until the next start, so that apt and other programs fail
chown root:root /tmp
chmod a=rwx,g-s,+t /tmp

NEWLINE="
"
OLD_IFS="${IFS}"
IFS="${NEWLINE}"
# Remove every unit link in /etc/systemd/system except the ones listed here. Among them:
# - qubes-bind-dirs.service: since Qubes 4.3 it runs bind-dirs and is the only unit that mounts
#   /home and /usr/local from /rw
# - qubes-firewall.service: applies the qvm-firewall rules in qubes that provide network; the
#   ones whose rc.local doesn't start it would otherwise forward without them
# - pcscd.service: 3.USB hooks it to smartcard.target
for FILE in $(find /etc/systemd/system -mindepth 2 | grep -v -e qubes-sync-time.timer -e xendriverdomain.service -e qubes-mount-dirs.service -e qubes-bind-dirs.service -e qubes-firewall.service -e pcscd.service -e qubes-misc-post.service -e qubes-qrexec-agent.service -e systemd-pstore.service -e liteqube-vm-template.service -e qubes-sysinit.service -e qubes-db.service -e getty@tty1.service) ; do
    IFS="${OLD_IFS}"
    SERVICE="$(basename ${FILE})"
    rm -f "${FILE}"
    if [ "${SERVICE}" = "cron.service" ] || [ "${SERVICE}" = "qubes-meminfo-writer.service" ] || [ "${SERVICE}" = "remote-fs.target" ] || [ "${SERVICE}" = "systemd-timesyncd.service" ] || [ "${SERVICE}" = "systemd-fsck-root.service" ] || [ "${SERVICE}" = "systemd-journal-flush.service" ] || [ "${SERVICE}" = "systemd-update-utmp.service" ] || [ "${SERVICE}" = "systemd-tmpfiles-clean.service" ] || [ "${SERVICE}" = "dev-xvdc1-swap.service" ] || [ "${SERVICE}" = "systemd-update-utmp-runlevel.service" ] || [ "${SERVICE}" = "systemd-rfkill.service" ] ; then
        systemctl mask "${SERVICE}" 2>/dev/null
    fi
    IFS="${NEWLINE}"
done

IFS="${OLD_IFS}"
for SERVICE in "cron.service" "qubes-meminfo-writer.service" "remote-fs.target" "systemd-timesyncd.service" "systemd-fsck-root.service" "systemd-journal-flush.service" "systemd-update-utmp.service" "systemd-tmpfiles-clean.service" "dev-xvdc1-swap.service" "systemd-update-utmp-runlevel.service" "systemd-rfkill.service" "htpdate.service" ; do
    [ -e "/etc/systemd/system/${SERVICE}" ] || systemctl mask "${SERVICE}" 2>/dev/null
done
# Remove the masks that earlier versions of this script created under misspelled names
for SERVICE in "qubes-mminfo-writer.service" "remote-fs.service" "systemd-jornal-flush.service" "systemd-update-umtp.service" "systemd-update-umtp-runlevel.service" ; do
    [ "$(readlink "/etc/systemd/system/${SERVICE}")" = "/dev/null" ] && rm -f "/etc/systemd/system/${SERVICE}"
done
# Restore links that earlier versions of this script removed. Each is a no-op once the link
# exists, or when the unit isn't installed.
systemctl enable qubes-bind-dirs 2>/dev/null
systemctl enable qubes-firewall 2>/dev/null
systemctl add-wants smartcard.target pcscd.service 2>/dev/null
# gui-core is a clone of debian-core for qubes with windows: there the GUI agent starts by itself
[ ! -d /etc/protect/template.gui-dvm ] || systemctl enable qubes-gui-agent 2>/dev/null

IFS="${NEWLINE}"
for TIMER in $(systemctl list-units | grep '\.timer' | cut -d' ' -f3 | grep -v "qubes-sync-time.timer") ; do
    systemctl stop "${TIMER}" 2>/dev/null
    systemctl disable "${TIMER}" 2>/dev/null
    systemctl mask "${TIMER}" 2>/dev/null
done
IFS="${OLD_IFS}"

for AUTOSTART in /etc/xdg/autostart/* ; do
    NAME="$(basename "${AUTOSTART}")"
    case "$NAME" in
        qrexec-policy-agent.desktop)
            continue
            ;;
        qubes-qrexec-fork-server.desktop)
            continue
            ;;
        *)
            if ! [ -e "/etc/protect/template.ALL/home/user/.config/autostart/${NAME}" ] ; then
                cp "${AUTOSTART}" "/etc/protect/template.ALL/home/user/.config/autostart/${NAME}"
                sed -i 's/^Exec/;Exec/g' "/etc/protect/template.ALL/home/user/.config/autostart/${NAME}"
            fi
            ;;
    esac
done

if ! grep "qubes-gui-agent" < "/usr/bin/qubes-set-monitor-layout" >/dev/null 2>&1 ; then
    sed -i '3igrep qubes-gui-agent </rw/config/rc.local >/dev/null 2>/dev/null || exit 0' "/usr/bin/qubes-set-monitor-layout"
fi

if [ -e /lib/systemd/system/NetworkManager.service.d/30_qubes.conf ] ; then
    rm -f /lib/systemd/system/NetworkManager.service.d/30_qubes.conf >/dev/null 2>&1
fi

fstrim --quiet /
exit 0
