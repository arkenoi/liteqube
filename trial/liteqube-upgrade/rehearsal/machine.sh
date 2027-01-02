#!/bin/bash
# Turns the rehearsal's dom0, with all of Liteqube installed, into something like a machine with unikernels. Runs there as root.
set -e
cd /rig
# 2.Network has just sent dom0's dnf through Tor, which isn't there
cp /etc/dnf/dnf.conf /tmp/dnf.conf ; sed -i '/^proxy=/d' /etc/dnf/dnf.conf
dnf -q -y install python3 procps-ng less diffutils util-linux tar gzip findutils
cp /tmp/dnf.conf /etc/dnf/dnf.conf
echo "Qubes release 4.3 (R4.3)" > /etc/qubes-release

# Qubes' commands: the installers' stand-ins move to /base, this folder's come first
mkdir /base
for F in /usr/bin/* ; do
    case "$(readlink "${F}")" in */dom0-commands) mv "${F}" /base/ ;; esac
done
for C in qvm-check qvm-clone qvm-features qvm-ls qvm-prefs qvm-run qvm-volume qvm-start qvm-shutdown qvm-remove qvm-tags \
         qrexec-client qubes-prefs ; do ln -s /rig/commands "/usr/bin/${C}" ; done
for F in /base/* ; do [ -e "/usr/bin/${F##*/}" ] || ln -s "${F}" /usr/bin/ ; done
chmod +x /rig/commands
touch /qubes.log ; chmod 0666 /qubes.log
# with -I, as upgrade.sh runs it, Fedora's python3 leaves /usr/local out
SITE="$(python3 -I -c 'import site; print(site.getsitepackages()[-1])')"
mkdir -p "${SITE}" ; cp qubesadmin.py "${SITE}/" ; cp -R qrexec "${SITE}/"
printf '#!/bin/sh\nexec python3 -m qrexec.tools.qubes_policy_lint "$@"\n' > /usr/bin/qubes-policy-lint
chmod +x /usr/bin/qubes-policy-lint
su user -c "python3 -I -c 'import qubesadmin, qrexec.tools.qubes_policy_lint'"

create() { /base/qvm-create --class "$1" ${3:+--template "$3"} --label black "$2" ; }
for Q in core-net-u core-tor-u ; do create StandaloneVM "${Q}" ; done
[ -d /qubes/fw-tor ] || create DispVM fw-tor fw-dvm
create TemplateVM gvp-template
create AppVM gvp-dvm gvp-template
create AppVM gvp-backend gvp-template
create AppVM fata-morgana gvp-template
echo gvp-proxy > /qubes/fata-morgana/tags
set_prefs() { local Q="$1" ; shift ; while [ $# -gt 0 ] ; do echo "$2" > "/qubes/${Q}/$1" ; shift 2 ; done ; }
set_prefs core-net-u kernel mirage-net-7cbe7be provides_network True
set_prefs fw-net     kernel mirage-firewall-d90a13a provides_network True netvm core-net-u
set_prefs core-tor-u kernel mirage-tor-4250a80 provides_network True netvm fw-net
set_prefs fw-tor     kernel mirage-firewall-d90a13a provides_network True netvm core-tor-u
set_prefs core-update netvm fw-tor
set_prefs anon-whonix netvm core-tor-u
set_prefs personal netvm fw-net
echo debian > /qubes/debian-core/feature-os-distribution
echo 13 > /qubes/debian-core/feature-os-version

# an image from the first trials, that nothing uses any more, beside the one core-tor-u runs
for K in mirage-tor mirage-tor-4250a80 ; do
    mkdir -p "/var/lib/qubes/vm-kernels/${K}" ; echo "${K}" > "/var/lib/qubes/vm-kernels/${K}/vmlinuz"
done

P=/etc/qubes/policy.d
sed 's/@TORVM@/core-tor-u/; s/@AGAIN@//' 30-gvpool.policy.in > "${P}/30-gvpool.policy"
cp 31-gvpool.policy "${P}/"
# an older Liteqube had fewer rules, and one with a misspelt name
sed -i '/^liteqube\.\(SignalTor\|SignalStorage\)\t/d' "${P}/40-config-liteqube.policy"
printf 'liteqube.WiFiRequesttAP\t*\tcore-tor\tcore-net\tallow\n' >> "${P}/40-config-liteqube.policy"

# ... and older files, wherever both releases have one
qvm-shutdown debian-core ; qvm-start debian-core
for D in old/*/default*/debian-core ; do
    tar -c -C "${D}" . | docker exec -i lq-debian-core sh -c '
        rm -rf /tmp/old ; mkdir /tmp/old ; tar -x -C /tmp/old ; cd /tmp/old
        find . -type f | while read -r F ; do [ ! -f "/$F" ] || [ -L "/$F" ] || cat "$F" > "/$F" ; done'
done
docker exec lq-debian-core sh -c 'rm -rf /tmp/old ; echo "# changed by hand" >> /etc/protect/vm-boot-protect.sh'
qvm-shutdown debian-core

/base/qvm-prefs core-net netvm "" 2>/dev/null || true
for Q in core-net core-tor core-update core-dvm fw-net fw-tor core-tor-u ; do qvm-shutdown "${Q}" ; done
for Q in core-net-u fw-net core-tor-u fw-tor core-keys core-xorg core-usb core-sound ; do [ ! -d "/qubes/${Q}" ] || qvm-start "${Q}" ; done
