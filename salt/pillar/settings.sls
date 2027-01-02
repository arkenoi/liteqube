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
FILES = ['.lib/lib.sh', '1.Base/install.sh', '1.Base/install-gui.sh']


def read(path):
    """Lines like NAME="value", as the function setting() in lib.sh reads them. Not those with a $ in them"""
    return dict(re.findall(r'''^([A-Z][A-Z0-9_]*)=["']?([^"'$\n]*)["']?$''', path.read_text(), re.M))


def rules(part, settings):
    """The policy rules of a part, as add_rules() in lib.sh reads them: [[SERVICE, FROM, TO, PERMISSION], ...]"""
    text = string.Template((RELEASE / part / 'rules').read_text()).substitute(settings)
    return [shlex.split(line) for line in text.splitlines() if line and not line.startswith('#')]


def run():
    settings = {}
    for file in FILES:
        settings.update(read(RELEASE / file))
    user = grp.getgrnam('qubes').gr_mem[0]
    yours = pathlib.Path('/home', user, '.config/liteqube.conf')
    if yours.exists():
        settings.update({name: value for name, value in read(yours).items() if name in settings})

    # Only dom0 and the two templates have states
    minion = __opts__['id']
    if minion not in ('dom0', settings['VM_CORE'], settings['VM_GUI']):
        return {}
    if minion == 'dom0':
        settings['rules'] = {'1.Base': rules('1.Base', settings)}
    settings['user'] = user
    qube = qubesadmin.Qubes().domains[minion]
    settings['new'] = bool(qube.features.get('liteqube-new'))
    return {'liteqube': settings}
