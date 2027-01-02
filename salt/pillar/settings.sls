#!py
"""Liteqube's settings for the states, from where install.sh has them: .lib/lib.sh, the top of each part's install
scripts, and your liteqube.conf. Of the latter only settings that one of those files has, so that for example the
password of a VPN doesn't reach a qube whose states don't use it."""

import grp
import pathlib
import re
import shlex
import string

import qubesadmin

RELEASE = pathlib.Path('/srv/salt/liteqube/release')
PARTS = {'1.Base': ['install.sh', 'install-gui.sh'], '2.Network': ['install.sh']}


def read(path):
    """Lines like NAME="value", as the function setting() in lib.sh reads them, and values of several lines. Not those
    with a $ in them"""
    lines = re.findall(r'''^([A-Z][A-Z0-9_]*)=(?:"([^"$]*)"|'([^'$]*)'|([^"'$#\n]*?))[ \t]*(?:#.*)?$''', path.read_text(), re.M)
    return {name: ''.join(value) for name, *value in lines}


def rules(path, settings):
    """A file of policy rules, as add_rules() in lib.sh reads it: [[SERVICE, FROM, TO, PERMISSION], ...]"""
    text = string.Template(path.read_text()).substitute(settings)
    return [shlex.split(line) for line in text.splitlines() if line and not line.startswith('#')]


def network(settings, qubes):
    """What 2.Network needs to know about the qubes that are there"""
    name = settings['VM_TOR_U' if settings['USE_MIRAGE_TOR'] == 'True' else 'VM_TOR']
    found = {
        # fw-tor of an earlier installation is kept for the qubes behind it
        'fw_tor': settings['USE_FW_TOR'] == 'True' or settings['VM_FW_TOR'] in qubes,
        'tor': name,
        'tor_ip': str(qubes[name].ip) if name in qubes else '',
        # True until core-net has taken over from the old network qube
        'new': settings['VM_NET'] not in qubes or bool(qubes[settings['VM_NET']].features.get('liteqube-new')),
        'old_qubes': [settings[old] for old in ('SYS_WHONIX', 'SYS_FIREWALL', 'SYS_NET') if settings[old] in qubes],
        'whonix_templates': [str(qube) for qube in qubes if re.match('whonix-(workstation|gateway)-', str(qube))],
        'workstations': [str(qube) for qube in qubes
                         if 'anon-vm' in qube.tags and str(qube.netvm) == settings['SYS_WHONIX']],
    }
    cards = {qube: [f'{card.backend_domain}:{card.port_id}' for card in qubes[qube].devices['pci'].get_assigned_devices()]
             for qube in (settings['SYS_NET'], settings['VM_NET']) if qube in qubes}
    found['cards'] = [card for card in cards.get(settings['SYS_NET'], []) if card not in cards.get(settings['VM_NET'], [])]
    return found


def run():
    parts = [part for part in PARTS if (RELEASE / part).is_dir()]
    settings = read(RELEASE / '.lib/lib.sh')
    for part in parts:
        for file in PARTS[part]:
            settings.update(read(RELEASE / part / file))
    user = grp.getgrnam('qubes').gr_mem[0]
    yours = pathlib.Path('/home', user, '.config/liteqube.conf')
    if yours.exists():
        settings.update({name: value for name, value in read(yours).items() if name in settings})

    # Only dom0 and the two templates have states
    minion = __opts__['id']
    if minion not in ('dom0', settings['VM_CORE'], settings['VM_GUI']):
        return {}
    qubes = qubesadmin.Qubes().domains
    settings['new'] = bool(qubes[minion].features.get('liteqube-new'))
    settings['user'] = user
    if '2.Network' in parts:
        settings['TOR_SET_AP'] = 'allow autostart=no' if settings['USE_MIRAGE_TOR'] == 'True' else 'allow'
        settings['network'] = network(settings, qubes)
        settings['firmware'] = [file.name for file in (RELEASE / '2.Network/files/Firmware').glob('[!.]*')]
    if minion == 'dom0':
        settings['rules'] = {f'{file.parent.name}/{file.name}': rules(file, settings)
                             for part in parts for file in (RELEASE / part).glob('rules*')}
    return {'liteqube': settings}
