#!/bin/bash
# Makes the rehearsal's dom0 look as whole44.sh leaves it. Runs there as root.
set -e
# 2.Network has just sent dom0's dnf through Tor, which isn't there
cp /etc/dnf/dnf.conf /tmp/dnf.conf ; sed -i '/^proxy=/d' /etc/dnf/dnf.conf
dnf -q -y install python3 procps-ng diffutils util-linux tar gzip findutils
cp /tmp/dnf.conf /etc/dnf/dnf.conf

# Liteqube's stand-ins for Qubes' commands go to /base, and some of them get "front" before them
mkdir /base
cp -p /home/user/liteqube/test/install/dom0-commands /base/dom0-commands
for F in /usr/bin/* ; do
    case "$(readlink "${F}")" in */dom0-commands) rm "${F}" ; ln -s dom0-commands "/base/${F##*/}" ; ln -s "/base/${F##*/}" "${F}" ;; esac
done
# the stand-in for the module qubesadmin calls docker and so on by itself, which has nothing to do with the guard
sed -i "s|\['sudo'|['/usr/bin/sudo'|" "$(python3 -I -c 'import qubesadmin; print(qubesadmin.__file__)')"
chmod +x /drafts/front /drafts/*.sh
for C in qvm-kill qvm-ls qvm-run qvm-start qrexec-client ; do ln -sf /drafts/front "/usr/bin/${C}" ; done

OURS="debian-core core-dvm core-xorg core-keys gui-core gui-dvm core-net core-tor core-tor-u core-update core-usb
      core-vpn core-vpn-u core-iscsi core-decrypt core-rdp core-print core-getmail core-sendmail fw-base fw-dvm fw-net fw-tor"
NOT_OURS="$(ls /qubes | grep -vxFf <(printf '%s\n' ${OURS}))"
# the installers moved qubes of this dom0 behind Liteqube's. There the guard doesn't let them
for Q in ${NOT_OURS} ; do
    N="$(cat "/qubes/${Q}/netvm" 2>/dev/null || true)"
    ! grep -qx -- "${N:-none}" <(printf '%s\n' ${OURS}) || { echo "${Q} was behind ${N}" ; qvm-shutdown "${Q}" || true ; echo > "/qubes/${Q}/netvm" ; }
done
rm -f /qubes/*/tags

W=/home/user/lq-whole
mkdir -p "${W}/bin"
printf '%s\n' ${NOT_OURS} > "${W}/foreign"
cp /drafts/guard.py "${W}/" ; chmod +x "${W}/guard.py"
for C in qvm-{check,clone,create,features,firewall,ls,pci,pool,prefs,remove,run,service,shutdown,start,tags,template,volume} qrexec-client sudo ; do
    ln -s ../guard.py "${W}/bin/${C}"
done
cp -R /home/user/liteqube "${W}/liteqube"
qvm-create --class AppVM --template debian-13-xfce --label gray lq-try-old
qvm-create --class AppVM --template debian-13-xfce --label gray lq-try-app
cat >> /home/user/.config/liteqube.conf <<'END'
SYS_NET="lq-try-old"
SYS_FIREWALL="lq-try-old"
SYS_USB="lq-try-old"
SYS_WHONIX="lq-try-none"
QUBES_SMARTCARD_CLIENTS=""
MAIL_QUBE="lq-try-app"
END
sed -i 's/^QUBES_ALLOWED_TO_PRINT=.*/QUBES_ALLOWED_TO_PRINT=""/' /home/user/.config/liteqube.conf
chown -R user:user /home/user
