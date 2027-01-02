#!/usr/bin/python3
"""Engine of Liteqube's upgrade.sh. Runs in dom0 as the normal user.

Upgrade (the release is the directory above this file):
  detect STATE      Detect installed modules and variants from dom0 metadata
                    and write STATE (JSON). Changes nothing.
  detect-core STATE Add what only debian-core can tell (it must be running).
  plan STATE [--fetch]
                    Work out every change, store it in STATE, print it, and
                    write the differences to plan.diff next to STATE.
                    Changes nothing. With --fetch, files the installers pin
                    by sha256 and the release's download cache lacks are
                    downloaded through core-update into that cache first.
  apply STATE       Apply the stored plan.
  rules-left-out STATE
                    Print the policy rules the upgrade did not add.

Rollback (scoped to what the plan writes):
  snapshot DIR STATE           Record the dom0 files, ~/bin scripts, policy
                               file and features the plan in STATE touches.
  expected-snapshot DIR STATE PRE
                               Write the post-upgrade snapshot from the plan
                               (what a complete apply leaves) when the real
                               one is missing.
  changes PRE POST             List what changed between two snapshots.
  rollback PRE POST [--apply] [--force]
                               Revert what changed between PRE and POST and has
                               not changed again since (three-way). Without
                               --apply, only print the plan. Items changed
                               again after POST are conflicts and are never
                               reverted; with conflicts, --apply changes
                               nothing unless --force is given.
  restore-volume HOLDER VM VOLUME [UUID]
                               Copy VOLUME of rollback holder HOLDER into VM.
  pool-info VM VOLUME          Print the volume's pool, driver, data and
                               metadata percent used, free bytes, the
                               volume's bytes, and whether it is dirty.
  usb-users VM                 List devices VM passes to other qubes.

The upgrade never runs the module installers: they are not safe to repeat on a
working system. The installed system is the only reference; no earlier
release is consulted. For every file a module's permissions files list for
debian-core or dom0 (there only /etc/qubes-rpc/liteqube.*), the release's
version is written when the file is missing or differs, except configuration
you may have tuned (CONFIG_FILES and friends): that is written only when
missing, and kept and listed when it differs. An existing directory, or a path
whose type differs from the release's, is left as it is. Installation data
(checksums of secrets, mail accounts) is never written. The plan saves a
unified diff of every replaced and every kept file.
The Tor unikernel's image in dom0 (TOR_KERNEL_IMAGE, from 2.Network's
USE_MIRAGE_TOR) is replaced when it is installed already and differs: by the
image of your own at MIRAGE_TOR_IMAGE (2.Network/files/qubes-tor.xen) when
the release has one, else by the build MIRAGE_TOR_SHA256 pins: qubes-tor.xen
of the qubes-mirage-tor release MIRAGE_TOR_RELEASE names, kept in
2.Network/files/qubes-tor-<release>.xen and downloaded when it is not there
(so an installed build of your own is replaced too, unless you put it in the
release with its sha256). The upgrade never adds the
image. The firewall unikernel's image (FW_KERNEL_IMAGE) is replaced in the
same way, by the build MIRAGE_SHA256 pins. No firewall is restarted.
Missing packages are installed, a policy rule is added only for a service no
policy line anywhere can decide yet (includes followed, and rules for every
service counted when they can be about its qube; those left out are listed at
the end), and the servicevm and expert-mode features are set.
Two installer steps fetch files pinned by sha256 instead of shipping them:
3.USB's extra p11-kit server build and 2.Network's onion-grater. The upgrade
does their debian-core half for what is installed, with the pins and switches
read from this release's installers (PKCS11_EXTRA_SERVER_VERSION and _DEBS,
WHONIX_WORKSTATIONS and ONION_GRATER_FILES). It never moves Whonix workstations
or touches smartcard client templates; it prints those steps.
Everything debian-core prints is filtered before it reaches the terminal.
"""

import base64
import difflib
import grp
import hashlib
import json
import os
import pwd
import re
import shlex
import shutil
import signal
import subprocess
import sys
import tempfile
import threading

RELEASE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
POLICY_FILE = os.environ.get('LQ_POLICYFILE', '/etc/qubes/policy.d/40-config-liteqube.policy')
POLICY_DIR = '/etc/qubes/policy.d'
# qrexec also reads this one; a file there shadows one of the same name in POLICY_DIR
RUNTIME_POLICY_DIR = '/run/qubes/policy.d'
# per-service files of Qubes 4.0, read through 35-compat.policy's !compat-4.0
LEGACY_POLICY_DIR = '/etc/qubes-rpc/policy'
_VM_DEFAULTS = (
    ('CORE', 'debian-core'), ('DVM', 'core-dvm'), ('XORG', 'core-xorg'),
    ('KEYS', 'core-keys'), ('USB', 'core-usb'), ('NET', 'core-net'),
    ('TOR', 'core-tor'), ('VPN', 'core-vpn'), ('VPN_U', 'core-vpn-u'), ('ISCSI', 'core-iscsi'),
    ('DECRYPT', 'core-decrypt'), ('UPDATE', 'core-update'), ('RDP', 'core-rdp'),
    ('AUDIO', 'core-sound'), ('PRINT', 'core-print'), ('GETMAIL', 'core-getmail'),
    ('SENDMAIL', 'core-sendmail'), ('FW_BASE', 'fw-base'), ('FW_DVM', 'fw-dvm'),
    ('FW_NET', 'fw-net'), ('FW_TOR', 'fw-tor'),
)
# Names come from .lib/lib.sh, which upgrade.sh exports as VM_*.
VM = {key: os.environ.get('VM_' + key, default) for key, default in _VM_DEFAULTS}
MODULES = ('1.Base', '2.Network', '3.USB', '4.VPN', '5.Storage', '6.RDP',
           '7.Audio', '8.Print', '9.Mail')
HOLDER_TAG = 'liteqube-rollback'
HOLDER_FEATURE = 'liteqube-rollback-of'
# Payload files that hold your settings rather than Liteqube's code. They are
# written only when missing; an existing one is never changed, and listed
# when it differs from the release's default.
CONFIG_FILES = (
    '/etc/apt/sources.list', '/etc/protect/settings.debian-core',
    '/etc/usbguard/rules.conf', '/etc/usbguard/usbguard-daemon.conf',
    '/etc/redsocks.conf', '/etc/dnscrypt-proxy/dnscrypt-proxy.toml',
    '/etc/modprobe.d/liteqube-sound.conf',
    '/root/.bashrc', '/root/.profile', '/root/.aptitude/config',
)
CONFIG_PREFIXES = ('/etc/apt/sources.list.d/', '/etc/onion-grater.d/')
CONFIG_SUFFIXES = (
    '/config/suspend-module-blacklist', '/home/user/.bashrc', '/home/user/.profile',
    '/home/user/.config/user-dirs.dirs', '/home/user/.config/user-dirs.locale',
)


def is_config(path):
    return path in CONFIG_FILES or path.startswith(CONFIG_PREFIXES) or path.endswith(CONFIG_SUFFIXES)

# The Tor unikernel (qubes-mirage-tor; 2.Network's USE_MIRAGE_TOR installs it
# as this dom0 kernel, for core-tor-u). Its image and the firewall's are the only dom0 files outside
# /etc/qubes-rpc the upgrade may write, and only when they are installed already.
TOR_KERNEL = 'mirage-tor'
TOR_KERNEL_IMAGE = '/var/lib/qubes/vm-kernels/%s/vmlinuz' % TOR_KERNEL
YOUR_SETTINGS = os.path.expanduser('~/.config/liteqube.conf')     # as in .lib/lib.sh
TOR_KERNEL_SETTINGS = '2.Network/install.sh'           # its MIRAGE_TOR_SHA256 names the build to install
# The firewall's unikernel (USE_MIRAGE), in the same way; its MIRAGE_SHA256 names the build
FW_KERNEL_IMAGE = '/var/lib/qubes/vm-kernels/mirage-firewall/vmlinuz'

# Test hooks: prefixes for paths inside debian-core and in dom0. Always empty
# in real use; the test harness sets them through a wrapper.
CORE_ROOT = ''
DOM0_ROOT = ''


def die(msg, code=1):
    print('upgrade: ' + msg, file=sys.stderr)
    sys.exit(code)


def dom0_path(path):
    return DOM0_ROOT + path


def home_bin():
    return os.path.join(os.path.expanduser('~'), 'bin')


# ---------------------------------------------------------------- helpers ---

def clean(text):
    """Text that came from a qube, safe for the dom0 terminal: everything
    but printable ASCII, tab and newline becomes '_', as qvm-run does."""
    return ''.join(c if ' ' <= c <= '~' or c in '\t\n' else '_' for c in text)


def _feed(pipe, data):
    try:
        pipe.write(data)
        pipe.close()
    except (BrokenPipeError, OSError):
        pass


def run_in_core(script, stream=False):
    """Run a bash script as root in debian-core. Returns its stdout; with
    stream=True, prints its output as it comes instead and returns ''.
    Whatever the qube prints goes through clean() before it is shown.

    The script sees R, the prefix for every path it touches (empty in real
    use). It runs with set -e, so the first failing command stops it."""
    prologue = 'set -e\nR=%s\n' % shlex.quote(CORE_ROOT)
    cmd = ['qrexec-client', '-d', VM['CORE'], 'root:/bin/bash -s']
    data = (prologue + script).encode()
    if stream:
        proc = subprocess.Popen(cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        writer = threading.Thread(target=_feed, args=(proc.stdin, data), daemon=True)
        writer.start()
        for line in iter(proc.stdout.readline, b''):
            sys.stdout.write(clean(line.decode(errors='replace')))
            sys.stdout.flush()
        writer.join()
        returncode, stdout = proc.wait(), b''
    else:
        proc = subprocess.run(cmd, input=data, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        if proc.stderr:
            sys.stderr.write(clean(proc.stderr.decode(errors='replace')))
        returncode, stdout = proc.returncode, proc.stdout
    if returncode != 0:
        raise RuntimeError('command in %s failed (exit %d)' % (VM['CORE'], returncode))
    return stdout.decode(errors='replace')


def load_state(path):
    with open(path) as handle:
        return json.load(handle)


def save_state(path, state):
    tmp = path + '.tmp'
    with open(tmp, 'w') as handle:
        json.dump(state, handle, indent=1, sort_keys=True)
    os.replace(tmp, path)


def mode_from_string(text):
    """'-rwxr-sr-x' (as in the permissions files) to an int mode."""
    bits = text[1:10]
    mode = 0
    for i, char in enumerate(bits):
        if char not in '-ST':
            mode |= 1 << (8 - i)
    if bits[2] in 'sS':
        mode |= 0o4000
    if bits[5] in 'sS':
        mode |= 0o2000
    if bits[8] in 'tT':
        mode |= 0o1000
    return mode


def parse_rules(text):
    """(service, argument, source, target, action) for each rule line."""
    rules = []
    for line in text.splitlines():
        fields = line.split()
        if len(fields) >= 5 and not fields[0].startswith(('#', '!')):
            rules.append((fields[0], fields[1], fields[2], fields[3], ' '.join(fields[4:])))
    return rules


def read_bytes(path):
    try:
        with open(path, 'rb') as handle:
            return handle.read()
    except FileNotFoundError:
        return None
    except PermissionError:
        proc = subprocess.run(['sudo', 'cat', '--', path], stdout=subprocess.PIPE)
        return proc.stdout if proc.returncode == 0 else None


def read_text(path):
    data = read_bytes(path)
    return None if data is None else data.decode(errors='replace')


def file_sha(path):
    try:
        with open(path, 'rb') as handle:
            return hashlib.sha256(handle.read()).hexdigest()
    except OSError:
        return None


def core_states(paths):
    """type/mode/owner/group/sha256 of paths inside debian-core."""
    if not paths:
        return {}
    script = r'''
while IFS= read -r p ; do
    f="$R$p"
    if [ -L "$f" ] ; then printf '%s\tlink\t%s\n' "$p" "$(readlink "$f")"
    elif [ -d "$f" ] ; then printf '%s\tdir\t%s\n' "$p" "$(stat -c '%a %U %G' "$f")"
    elif [ -f "$f" ] ; then printf '%s\tfile\t%s %s\n' "$p" "$(stat -c '%a %U %G' "$f")" "$(sha256sum < "$f" | cut -d' ' -f1)"
    else printf '%s\tmissing\t\n' "$p" ; fi
done <<'LQ_PATHS'
''' + '\n'.join(paths) + '\nLQ_PATHS\n'
    states = {}
    for line in run_in_core(script).splitlines():
        parts = line.split('\t')
        if len(parts) == 3:
            states[parts[0]] = (parts[1], parts[2])
    return states


# ---------------------------------------------------- policy rule files ---

def liteqube_policy_files():
    """Every place a Liteqube release has kept its rules, newest first."""
    found = []
    for path in (POLICY_FILE, POLICY_DIR + '/50-config-liteqube.policy', POLICY_DIR + '/50-liteqube.policy'):
        if os.path.exists(dom0_path(path)):
            found.append(path)
    legacy = dom0_path('/etc/qubes-rpc/policy')
    if os.path.isdir(legacy):
        for name in sorted(os.listdir(legacy)):
            if name.startswith('liteqube.'):
                found.append('/etc/qubes-rpc/policy/' + name)
    return found


def rules_of(path):
    """Rules of one policy file as 5-tuples. Legacy per-service files have
    no service column; it is the file name."""
    data = read_bytes(dom0_path(path))
    if data is None:
        die('cannot read %s' % path)
    text = data.decode(errors='replace')
    if '/etc/qubes-rpc/policy/' in path:
        service = os.path.basename(path)
        rules = []
        for line in text.splitlines():
            fields = line.split()
            if len(fields) >= 3 and not fields[0].startswith('#'):
                rules.append((service, '*', fields[0], fields[1], ' '.join(fields[2:])))
        return rules
    return parse_rules(text)


def _policy_files_in(directory):
    """The files qrexec loads from a policy directory: *.policy, no dot files."""
    real = dom0_path(directory)
    if not os.path.isdir(real):
        return []
    return [os.path.join(directory, name) for name in sorted(os.listdir(real))
            if name.endswith('.policy') and not name.startswith('.') and
            os.path.isfile(os.path.join(real, name))]


def all_policy_files():
    """Every top-level policy file qrexec reads (a file in RUNTIME_POLICY_DIR
    shadows one of the same name in POLICY_DIR), plus Liteqube's legacy files."""
    by_name = {}
    for directory in (POLICY_DIR, RUNTIME_POLICY_DIR):
        for path in _policy_files_in(directory):
            by_name[os.path.basename(path)] = path
    paths = [by_name[name] for name in sorted(by_name)]
    for path in liteqube_policy_files():
        if path not in paths:
            paths.append(path)
    return paths


def services_with_rules(paths):
    """What the policy lines everywhere can decide, as three values:
    the services named by a rule, by an !include-service line, or by a Qubes
    4.0 per-service file (!compat-4.0);
    the rules for every service (*), as {source: reason to print};
    and (service, argument, source, target) of every rule.
    Files pulled in by !include or !include-dir are read too, relative to the
    directory of the top-level file, as qrexec does. A file that cannot be
    read might hold a rule for every service from any qube."""
    services, every, keys, visited = set(), {}, set(), set()

    def scan(path, base, depth):
        real = os.path.realpath(dom0_path(path))
        if real in visited or depth > 10:
            return
        visited.add(real)
        if path.startswith(LEGACY_POLICY_DIR + '/'):
            services.update(r[0] for r in rules_of(path))
            keys.update(r[:4] for r in rules_of(path))
            return
        data = read_bytes(real)
        if data is None:
            every['@anyvm'] = '%s could not be read' % path
            return
        for line in data.decode(errors='replace').splitlines():
            fields = line.split()
            if not fields or fields[0].startswith('#'):
                continue
            if fields[0] == '!include-service' and len(fields) == 4:
                services.add(fields[1])
                if fields[1] == '*':
                    every['@anyvm'] = '%s has a line for every service (*)' % path
            elif fields[0] == '!include' and len(fields) == 2:
                scan(os.path.normpath(os.path.join(base, fields[1])), base, depth + 1)
            elif fields[0] == '!include-dir' and len(fields) == 2:
                for sub in _policy_files_in(os.path.normpath(os.path.join(base, fields[1]))):
                    scan(sub, base, depth + 1)
            elif fields[0] == '!compat-4.0':
                legacy = dom0_path(LEGACY_POLICY_DIR)
                if os.path.isdir(legacy):
                    for name in os.listdir(legacy):
                        if not name.startswith('.'):
                            services.add(name.split('+', 1)[0])
            elif not fields[0].startswith('!') and len(fields) >= 5:
                services.add(fields[0])
                keys.add(tuple(fields[:4]))
                if fields[0] == '*':
                    every.setdefault(fields[2], '%s has a rule for every service (*) from %s' % (path, fields[2]))

    try:
        for path in paths:
            scan(path, os.path.dirname(path), 0)
    except OSError:
        every['@anyvm'] = 'a policy directory could not be listed'
    return services, every, keys


def source_may_be(source, name, tags):
    """False only if SOURCE, the third column of a rule, surely isn't the qube
    NAME: it is another qube's name, or a tag that NAME doesn't have.
    TAGS is {qube: its tags}."""
    if source.startswith('@tag:') and name in tags:
        return source[len('@tag:'):] in tags[name]
    if re.fullmatch('[A-Za-z][A-Za-z0-9_.-]*', source):
        return source == name
    return True


def print_detection(det):
    print('Modules found:    ' + ' '.join(det['modules']))
    if '2.Network' in det['modules']:
        wifi = {True: 'WiFi', False: 'wired', None: 'WiFi or wired: checked once debian-core runs'}[det['net_wifi']]
        print('  2.Network:      firewall %s, %s %s, %s%s' % (
            det['firewall'] or 'none found', det['net_class'] or 'no', VM['NET'], wifi,
            {True: ', torified', False: ', NOT torified', None: ''}[det['torified']]))
    if '3.USB' in det['modules']:
        print('  3.USB:          smartcard support %s' % ('on' if det['smartcard'] else 'off'))
    if '4.VPN' in det['modules']:
        kinds = [k for k, on in (('ssh', det['vpn_ssh']), ('openvpn', det['vpn_ovpn']),
                                   ('wireguard unikernel', det.get('vpn_wg'))) if on]
        print('  4.VPN:          %s' % (' and '.join(kinds) or 'type checked once debian-core runs'))
    if '5.Storage' in det['modules']:
        print('  5.Storage:      iSCSI %s' % ('on' if det['iscsi'] else 'off'))
    if det.get('tor_kernel'):
        print('  Tor unikernel:  kernel %s, used by %s; %s' % (
            TOR_KERNEL, ', '.join(det['tor_kernel_qubes']) or 'no qube',
            ('netvm of %s: %s' % (VM['FW_TOR'], det['fw_tor_netvm'])) if det.get('fw_tor_netvm')
            else ('%s has no netvm' % VM['FW_TOR']) if det.get('fw_tor') else 'no %s' % VM['FW_TOR']))
    old = [p for p in det['policy_files'] if p != POLICY_FILE]
    if old:
        print('  Older policy files (left as they are): ' + ', '.join(old))
    for note in det['notes']:
        print('  Note: ' + note)


# ------------------------------------------------------------ detection ---

def cmd_detect(state_path):
    import qubesadmin
    app = qubesadmin.Qubes()
    qubes = {vm.name: vm for vm in app.domains}

    def exists(key):
        return VM[key] in qubes

    def template_of(key):
        try:
            return str(qubes[VM[key]].template)   # str(QubesVM) is its name
        except Exception:
            return None

    if not exists('CORE'):
        die('%s not found' % VM['CORE'])
    det = {'modules': ['1.Base'], 'notes': []}
    if any(exists(k) for k in ('NET', 'FW_NET', 'TOR', 'UPDATE')):
        det['modules'].append('2.Network')
    for module, keys in (('3.USB', ('USB',)), ('4.VPN', ('VPN', 'VPN_U')), ('5.Storage', ('DECRYPT', 'ISCSI')),
                         ('6.RDP', ('RDP',)), ('7.Audio', ('AUDIO',)), ('8.Print', ('PRINT',)),
                         ('9.Mail', ('GETMAIL', 'SENDMAIL'))):
        if any(exists(k) for k in keys):
            det['modules'].append(module)

    det['firewall'] = None
    for key in ('FW_NET', 'FW_TOR'):
        if exists(key):
            tmpl = template_of(key)
            if tmpl == VM['FW_DVM']:
                det['firewall'] = 'mirage'
            elif tmpl == VM['DVM']:
                det['firewall'] = 'linux'
            else:
                det['notes'].append('%s is based on %s; its firewall files are left alone' % (VM[key], tmpl))
            break
    det['net_class'] = qubes[VM['NET']].klass if exists('NET') else None
    det['smartcard'] = exists('USB') and qubes[VM['USB']].features.get('service.liteqube-pkcs11') == '1'
    rules = [r for path in liteqube_policy_files() for r in rules_of(path)]
    det['vpn_ssh'] = any(r[0] == 'liteqube.SplitSSH' and r[2] == VM['VPN'] for r in rules)
    det['vpn_ovpn'] = any(r[0] == 'liteqube.SplitFile' and r[2] == VM['VPN'] for r in rules)
    # The WireGuard unikernel (4.VPN's VPN_WG), beside core-vpn or alone
    det['vpn_wg'] = exists('VPN_U')
    det['vpn_debian'] = exists('VPN')
    det['iscsi'] = exists('ISCSI')
    try:
        det['tor_ip'] = str(qubes[VM['TOR']].ip) if exists('TOR') else None
    except Exception:
        det['tor_ip'] = None
    det['policy_files'] = liteqube_policy_files()
    # The Tor unikernel counts as installed when its image is in dom0; the
    # qubes using it are found by their kernel, whatever their names.
    image = dom0_path(TOR_KERNEL_IMAGE)
    det['tor_kernel'] = os.path.isfile(image) and not os.path.islink(image)
    det['tor_kernel_qubes'], det['fw_tor_netvm'] = [], None
    det['fw_tor'] = exists('FW_TOR')
    if det['fw_tor']:
        try:
            netvm = qubes[VM['FW_TOR']].netvm
            det['fw_tor_netvm'] = str(netvm) if netvm else None
        except Exception:
            pass
    if det['tor_kernel']:
        det['tor_kernel_qubes'] = tor_kernel_users(qubes.values())
    # Qubes behind fw-tor reach the Tor qube with fw-tor's address, as one client: they share circuits. The
    # installers no longer create fw-tor; they attach torified qubes to the Tor qube directly.
    if det['fw_tor']:
        # the Tor qube behind fw-tor, if it is one: core-tor, or a qube running the Tor unikernel
        tor = det['fw_tor_netvm']
        if tor not in [VM['TOR']] + det['tor_kernel_qubes']:
            tor = VM['TOR']
        users, workstations = [], []
        for name, vm in sorted(qubes.items()):
            try:
                netvm = getattr(vm, 'netvm', None)
                anon = 'anon-vm' in vm.tags
            except Exception:
                netvm, anon = None, False
            # core-update gets a line of its own in the plan
            if netvm and str(netvm) == VM['FW_TOR'] and name not in (VM['FW_TOR'], VM['UPDATE']):
                (workstations if anon else users).append(name)
        if users:
            det['notes'].append('behind %s, and so sharing its circuits (per destination port): %s. This release '
                                'no longer creates %s: a qube attached to the Tor qube directly (qvm-prefs <qube> '
                                'netvm %s) gets circuits of its own. See "Torified qubes" in README.md'
                                % (VM['FW_TOR'], ', '.join(users), VM['FW_TOR'], tor))
        if workstations:
            det['notes'].append('Whonix workstations behind %s: %s. sdwdate needs %s directly (it asks its netvm\'s '
                                'own address): %s' % (VM['FW_TOR'], ', '.join(workstations), VM['TOR'],
                                                      ' ; '.join('qvm-prefs %s netvm %s' % (w, VM['TOR'])
                                                                 for w in workstations)))
    det['net_wifi'] = None      # filled in by detect-core
    det['torified'] = None
    det['core_checked'] = False
    save_state(state_path, {'detect': det})
    print_detection(det)


def cmd_detect_core(state_path):
    """What only debian-core can tell, from its current state alone: WiFi or
    wired (the network stack the installer put in: network-manager for WiFi,
    ifupdown2 for wired), torified apt sources, and the VPN type."""
    state = load_state(state_path)
    det = state['detect']
    out = run_in_core('''
if [ -d "$R/etc/protect/template.core-net" ] ; then echo net_template=1 ; else echo net_template=0 ; fi
if grep -rqs -e 'tor+' -e '[.]onion' "$R/etc/apt/sources.list" "$R/etc/apt/sources.list.d" ; then echo torified=1 ; else echo torified=0 ; fi
for p in redsocks openvpn network-manager ifupdown2 ; do
    if [ "$(dpkg-query -W -f='${db:Status-Status}' "$p" 2>/dev/null)" = installed ] ; then echo "pkg_$p=1" ; else echo "pkg_$p=0" ; fi
done
''')
    facts = dict(line.split('=', 1) for line in out.split() if '=' in line)
    if '2.Network' in det['modules']:
        nm, ifup = facts.get('pkg_network-manager') == '1', facts.get('pkg_ifupdown2') == '1'
        if facts.get('net_template') != '1':
            det['notes'].append('debian-core has no template for %s; its network files are left alone' % VM['NET'])
        elif nm != ifup:
            det['net_wifi'] = nm
        else:
            det['notes'].append('network-manager is %sinstalled and ifupdown2 is %sinstalled in debian-core, so WiFi '
                                'or wired cannot be told; those files are left alone'
                                % ('' if nm else 'not ', '' if ifup else 'not '))
        det['torified'] = facts.get('torified') == '1'
        if not det['torified']:
            det['notes'].append('debian-core apt sources do not look torified; Tor sources and torrc are left alone')
    if '4.VPN' in det['modules'] and det.get('vpn_debian', True) and not (det['vpn_ssh'] or det['vpn_ovpn']):
        det['vpn_ssh'] = facts.get('pkg_redsocks') == '1'
        det['vpn_ovpn'] = facts.get('pkg_openvpn') == '1'
        if not (det['vpn_ssh'] or det['vpn_ovpn']):
            det['notes'].append('could not tell the VPN type; only 4.VPN common files are upgraded')
    det['core_checked'] = True
    save_state(state_path, state)
    print_detection(det)


# ------------------------------------------------------------- payload ---

def classify(target, path):
    """'release' or 'skip:<reason>' for one payload entry."""
    if '/../' in path + '/' or '//' in path:
        return 'skip:unusual path'
    if target == 'dom0':
        name = path[len('/etc/qubes-rpc/'):] if path.startswith('/etc/qubes-rpc/') else ''
        if name.startswith('liteqube.') and '/' not in name:
            return 'release'
        if path.startswith(POLICY_DIR + '/'):
            return 'skip:policy files are updated rule by rule'
        if path.startswith('/etc/qubes-rpc/policy/'):
            return 'skip:legacy policy file'
        if path in (TOR_KERNEL_IMAGE, FW_KERNEL_IMAGE):
            return 'release'
        if path.startswith('/var/lib/qubes/vm-kernels/'):
            return 'skip:only the images of the Tor and firewall unikernels are upgraded in vm-kernels'
        return 'skip:in dom0 only /etc/qubes-rpc/liteqube.* and the unikernel images are written'
    if path.startswith('/etc/protect/checksum.'):
        return 'skip:checksums of installation secrets'
    if path.endswith('/home/user/.msmtprc'):
        return 'skip:mail accounts'
    return 'release'


def read_permissions(path):
    """{'./target/rel': (mode, owner, group)} from a permissions file."""
    entries = {}
    try:
        with open(path) as handle:
            for line in handle.read().splitlines():
                fields = line.split('\t')
                if len(fields) == 4 and fields[3].startswith('./'):
                    entries[fields[3]] = (mode_from_string(fields[0]), fields[1], fields[2])
    except OSError:
        pass
    return entries


def describe_source(src, path, tor_ip):
    """type, link target, sha256 and base64 data of a release file."""
    if os.path.islink(src):
        return {'type': 'link', 'link': os.readlink(src)}
    if os.path.isdir(src):
        return {'type': 'dir'}
    if os.path.isfile(src):
        with open(src, 'rb') as handle:
            data = handle.read()
        if path == '/etc/tor/torrc' and b'512.512.512.512' in data:
            if not tor_ip:
                return {'type': 'file', 'unusable': 'core-tor address unknown'}
            data = data.replace(b'512.512.512.512', tor_ip.encode())
        return {'type': 'file', 'sha256': hashlib.sha256(data).hexdigest(),
                'data': base64.b64encode(data).decode()}
    return None


def payload_entries(det, mods):
    """Every file the installed modules' payload lists for debian-core and
    dom0, later modules overriding earlier ones as in an in-order install."""
    entries, notes = {}, []
    for module in MODULES:
        if module not in mods:
            continue
        for payload in mods[module]['payload']:
            pdir = os.path.join(RELEASE, module, payload)
            perms = read_permissions(os.path.join(pdir, 'permissions'))
            if not perms:
                notes.append('%s/%s has no permissions file' % (module, payload))
                continue
            for rel, (mode, owner, group) in sorted(perms.items()):
                target, _, sub = rel[2:].partition('/')
                if target not in ('debian-core', 'dom0') or not sub:
                    continue
                path = '/' + sub
                # 2.Network owns the apt sources.
                if (module == '1.Base' and '2.Network' in det['modules'] and target == 'debian-core' and
                        path == '/etc/apt/sources.list'):
                    continue
                # Everything 4.VPN has for debian-core is core-vpn's. The WireGuard unikernel needs none of it.
                if module == '4.VPN' and target == 'debian-core' and not det.get('vpn_debian', True):
                    continue
                new = describe_source(os.path.join(pdir, rel[2:]), path, det.get('tor_ip'))
                if new is None:
                    notes.append('%s lists %s, which the release does not contain' % (module, rel))
                    continue
                entry = dict(new, module=module, payload=payload, target=target, path=path,
                             owner=owner, group=group, mode=mode, src=os.path.join(pdir, rel[2:]),
                             cls=classify(target, path))
                if new.get('unusable'):
                    entry['cls'] = 'skip:' + new['unusable']
                entries[(target, path)] = entry
    return list(entries.values()), notes


def dom0_state(path):
    real = dom0_path(path)
    if os.path.islink(real):
        return ('link', os.readlink(real))
    if not os.path.exists(real):
        return ('missing', '')
    st = os.lstat(real)
    try:
        owner = pwd.getpwuid(st.st_uid).pw_name
        group = grp.getgrgid(st.st_gid).gr_name
    except KeyError:
        owner, group = str(st.st_uid), str(st.st_gid)
    meta = '%o %s %s' % (st.st_mode & 0o7777, owner, group)
    if os.path.isdir(real):
        return ('dir', meta)
    if not os.path.isfile(real):
        return ('other', '')
    data = read_bytes(real)
    return ('file', meta + ' ' + (hashlib.sha256(data).hexdigest() if data is not None else '?'))


def _meta(info):
    fields = info.split()
    try:
        return [int(fields[0], 8), fields[1], fields[2]]
    except (IndexError, ValueError):
        return None


def tor_kernel_sha256(strict=False):
    """MIRAGE_TOR_SHA256 from the release's 2.Network/install.sh (its last
    definition, as the shell takes it), lower case, or None when it is not
    set to a sha256. With STRICT, a setting the upgrade cannot read raises
    ValueError instead of counting as not set."""
    try:
        value = _release_setting(TOR_KERNEL_SETTINGS, 'MIRAGE_TOR_SHA256')
    except ValueError:
        if strict:
            raise
        return None
    return value.lower() if value and re.fullmatch(r'[0-9A-Fa-f]{64}', value) else None


def tor_kernel_own_path():
    """MIRAGE_TOR_IMAGE from 2.Network/install.sh (the image of your own;
    files/qubes-tor.xen when it is not set), relative to the release. Raises
    ValueError for a path outside 2.Network."""
    value = _release_setting(TOR_KERNEL_SETTINGS, 'MIRAGE_TOR_IMAGE') or './files/qubes-tor.xen'
    rel = os.path.normpath(os.path.join('2.Network', value))
    if os.path.isabs(value) or not rel.startswith('2.Network' + os.sep) or '..' in rel.split(os.sep):
        raise ValueError('MIRAGE_TOR_IMAGE in %s is not a path inside 2.Network' % TOR_KERNEL_SETTINGS)
    return rel


def tor_kernel_u_name():
    """VM_TOR_U from 2.Network/install.sh: the unikernel's qube."""
    try:
        name = _release_setting(TOR_KERNEL_SETTINGS, 'VM_TOR_U')
    except ValueError:
        name = None
    return name if name and _QUBE_NAME.fullmatch(name) else 'core-tor-u'


def tor_kernel_entry(det, fetched=None):
    """(entry, note) for the Tor unikernel's image. Only an image that is
    installed already is replaced, never added, and only by the build
    MIRAGE_TOR_SHA256 pins: the image of your own at MIRAGE_TOR_IMAGE when the
    release has one, else FETCHED, the pinned release's (fetch_tor_kernel).
    The new image keeps the installed one's owner and mode, so only a
    different build counts as a change."""
    if not det.get('tor_kernel'):
        return None, None
    kind, info = dom0_state(TOR_KERNEL_IMAGE)
    meta = _meta(info) if kind == 'file' else None
    if meta is None:
        return None, '%s is not a regular file now; it is left as it is' % TOR_KERNEL_IMAGE
    installed = info.split()[-1]
    try:
        want = tor_kernel_sha256(strict=True)
    except ValueError as err:
        return None, '%s; the installed Tor unikernel image is left as it is' % err
    if fetched:
        data, label, src = fetched['data'], fetched['label'], fetched['src']
    else:
        try:
            own = tor_kernel_own_path()
        except ValueError as err:
            return None, '%s; the installed Tor unikernel image is left as it is' % err
        src, label = os.path.join(RELEASE, own), own
        data = read_bytes(src) if os.path.isfile(src) and not os.path.islink(src) else None
        if not data:
            if want and installed == want:
                return None, None   # already the build MIRAGE_TOR_SHA256 pins
            if os.path.lexists(src):
                return None, ('%s is empty or not a regular file: delete it to get the pinned release\'s image. '
                              'The installed Tor unikernel image is left as it is' % own)
            return None, ('the Tor unikernel is installed, but this release has neither %s nor a pinned release '
                          'image; its image is left as it is' % own)
    if not data.startswith(b'\x7fELF') or b'Solo5' not in data:
        return None, ('%s is not a Solo5/Xen unikernel; the installed Tor unikernel image is left as it is' % label)
    got = hashlib.sha256(data).hexdigest()
    if got != installed:
        # a different build: only the one install.sh's settings name
        if want is None:
            return None, ('MIRAGE_TOR_SHA256 is not set in %s; the installed Tor unikernel image is left as it is'
                          % TOR_KERNEL_SETTINGS)
        if got != want:
            return None, ('%s has sha256 %s, not MIRAGE_TOR_SHA256 from %s; the installed Tor unikernel image '
                          'is left as it is (delete that file for the pinned release\'s image, or set '
                          'MIRAGE_TOR_SHA256 to its sha256)' % (label, got, TOR_KERNEL_SETTINGS))
    return {'type': 'file', 'sha256': got, 'size': len(data),
            'data': base64.b64encode(data).decode(), 'module': '2.Network', 'payload': 'files',
            'target': 'dom0', 'path': TOR_KERNEL_IMAGE, 'mode': meta[0], 'owner': meta[1], 'group': meta[2],
            'src': src, 'label': label, 'downloaded': bool(fetched), 'cls': classify('dom0', TOR_KERNEL_IMAGE),
            'installed_sha256': info.split()[-1], 'installed_size': os.path.getsize(dom0_path(TOR_KERNEL_IMAGE))}, None


def tor_kernel_users(domains):
    """Names of the qubes whose kernel is the Tor unikernel."""
    out = []
    for vm in domains:
        try:
            if str(vm.kernel) == TOR_KERNEL and HOLDER_TAG not in vm.tags:
                out.append(vm.name)
        except Exception:   # dom0 has no kernel property
            pass
    return sorted(out)


def tor_kernel_restart_note(qubes_using, fw_tor_netvm):
    """How to start the qubes that use the Tor unikernel on a new image."""
    if not qubes_using:
        return 'No qube uses kernel %s now; a qube that does gets the new image when it starts.' % TOR_KERNEL
    names = ' '.join(qubes_using)
    note = 'A running %s keeps the image it started with until it restarts. ' % names
    if fw_tor_netvm in qubes_using:
        return note + ('%s, its downstream, has to go down first, and torified qubes have no network until it is '
                       'back: qvm-shutdown --wait --force %s %s && qvm-start %s. Or reboot.'
                       % (VM['FW_TOR'], VM['FW_TOR'], names, VM['FW_TOR']))
    return note + 'Shut down the qubes that use it as their netvm first, or reboot.'


def tor_kernel_now():
    """(qubes using the Tor unikernel, fw-tor's netvm), read from qubesd now."""
    try:
        import qubesadmin
        app = qubesadmin.Qubes()
        users = tor_kernel_users(app.domains)
        try:
            netvm = app.domains[VM['FW_TOR']].netvm
        except Exception:
            netvm = None
        return users, str(netvm) if netvm else None
    except Exception:
        return [], None


# ----------------------------------------------------- pinned downloads ---
#
# 3.USB's extra p11-kit server build and 2.Network's onion-grater are not in
# the release: the installers download them, pinned by sha256, into a cache in
# the release (files/p11-kit, files/onion-grater). The upgrade reads the pins
# and switches from this release's installers, as it reads MIRAGE_TOR_SHA256,
# and does the debian-core half of those steps for what is installed. A pinned
# file comes from the cache when it holds that build, else it is downloaded
# through core-update when the plan is made (never with --check, never during
# apply), and dom0 uses it only when its sha256 matches. A step is done
# completely or, with a note, not at all.

P11KIT_SETTINGS = '3.USB/install.sh'
P11KIT_CACHE = '3.USB/files/p11-kit'
P11KIT_ROOT = '/opt/liteqube'
OG_SETTINGS = '2.Network/install.sh'
OG_CACHE = '2.Network/files/onion-grater'
OG_PACKAGES = ('python3-stem', 'python3-psutil', 'python3-yaml')
FETCH_MAX_BYTES = 32 * 1024 * 1024
FETCH_SECONDS = 300
FETCH_GRACE = 60       # on top of FETCH_SECONDS before core-update is cut off
_PIN_URL = re.compile(r'https://[A-Za-z0-9.-]+(/[A-Za-z0-9._~%+:@-]+)+')
_PIN_SHA256 = re.compile(r'[0-9a-f]{64}')
_PIN_PATH = re.compile(r'(/[A-Za-z0-9_@+-][A-Za-z0-9._@+-]*)+')
_QUBE_NAME = re.compile(r'[A-Za-z][A-Za-z0-9_.-]{0,30}')


def _release_setting(rel, name):
    """NAME's value in your settings file, else in the release's file REL
    (NAME="..." at the start of a line, possibly over several lines), or None
    when neither sets it. The last definition counts, as when the shell runs
    REL. Raises ValueError when REL cannot be read."""
    try:
        with open(os.path.join(RELEASE, rel), encoding='utf-8', errors='replace') as handle:
            text = handle.read()
        if os.path.exists(YOUR_SETTINGS):
            with open(YOUR_SETTINGS, encoding='utf-8', errors='replace') as handle:
                text += '\n' + handle.read()
    except OSError as err:
        raise ValueError('cannot read %s: %s' % (rel, err.strerror or err))
    plain = list(re.finditer(r'^%s="([^"]*)"' % re.escape(name), text, re.M))
    # A later definition in another form (unquoted, single-quoted, indented, export) is what the shell
    # takes, but not read here: rather than act on an earlier value, refuse
    last = plain[-1].start() if plain else -1
    starts = {m.start() for m in plain}
    for m in re.finditer(r'^[ \t]*(?:export[ \t]+)?%s=' % re.escape(name), text, re.M):
        if m.start() > last and m.start() not in starts:
            raise ValueError('%s sets %s in a form the upgrade does not read (it reads NAME="..." at the start '
                             'of a line)' % (rel, name))
    return plain[-1].group(1) if plain else None


def _pin_name(url):
    return url.rsplit('/', 1)[1]


def _unusable_line(setting, rel, line, shape):
    return ValueError('%s in %s has a line other than "%s": %s' % (setting, rel, shape, clean(line.strip())[:120]))


def p11kit_pins():
    """(version, pins) of the extra p11-kit server build 3.USB/install.sh
    unpacks into debian-core, or ('', []) when PKCS11_EXTRA_SERVER_VERSION is
    empty there. Raises ValueError saying why the settings cannot be used."""
    version = _release_setting(P11KIT_SETTINGS, 'PKCS11_EXTRA_SERVER_VERSION')
    if version is None:
        raise ValueError('%s does not set PKCS11_EXTRA_SERVER_VERSION' % P11KIT_SETTINGS)
    if not version:
        return '', []
    if not re.fullmatch(r'[0-9]+(\.[0-9]+)*', version):
        raise ValueError('PKCS11_EXTRA_SERVER_VERSION in %s is not a version number' % P11KIT_SETTINGS)
    pins = []
    for line in (_release_setting(P11KIT_SETTINGS, 'PKCS11_EXTRA_SERVER_DEBS') or '').splitlines():
        fields = line.split()
        if not fields:
            continue
        if (len(fields) != 2 or not _PIN_URL.fullmatch(fields[0]) or not fields[0].endswith('.deb')
                or not _PIN_SHA256.fullmatch(fields[1].lower())):
            raise _unusable_line('PKCS11_EXTRA_SERVER_DEBS', P11KIT_SETTINGS, line, 'URL sha256')
        pins.append({'url': fields[0], 'sha256': fields[1].lower(),
                     'cache': os.path.join(P11KIT_CACHE, _pin_name(fields[0]))})
    if not pins:
        raise ValueError('PKCS11_EXTRA_SERVER_DEBS in %s lists no .deb' % P11KIT_SETTINGS)
    if len({p['cache'] for p in pins}) != len(pins):
        raise ValueError('PKCS11_EXTRA_SERVER_DEBS in %s lists two files of the same name' % P11KIT_SETTINGS)
    return version, pins


def onion_grater_pins():
    """(on, pins, sys_whonix) from 2.Network/install.sh: whether
    WHONIX_WORKSTATIONS is "True", the ONION_GRATER_FILES it puts into
    debian-core (URL, sha256, path, mode) and its SYS_WHONIX. Raises
    ValueError saying why the settings cannot be used."""
    on = _release_setting(OG_SETTINGS, 'WHONIX_WORKSTATIONS')
    if on is None:
        raise ValueError('%s does not set WHONIX_WORKSTATIONS' % OG_SETTINGS)
    sys_whonix = _release_setting(OG_SETTINGS, 'SYS_WHONIX') or 'sys-whonix'
    if not _QUBE_NAME.fullmatch(sys_whonix):
        raise ValueError('SYS_WHONIX in %s is not a qube name' % OG_SETTINGS)
    if on != 'True':
        return False, [], sys_whonix
    pins = []
    for line in (_release_setting(OG_SETTINGS, 'ONION_GRATER_FILES') or '').splitlines():
        fields = line.split()
        if not fields:
            continue
        if (len(fields) != 4 or not _PIN_URL.fullmatch(fields[0]) or not _PIN_SHA256.fullmatch(fields[1].lower())
                or not _PIN_PATH.fullmatch(fields[2]) or not re.fullmatch(r'0?[0-7]{3}', fields[3])):
            raise _unusable_line('ONION_GRATER_FILES', OG_SETTINGS, line, 'URL sha256 path mode')
        pins.append({'url': fields[0], 'sha256': fields[1].lower(), 'path': fields[2],
                     'mode': int(fields[3], 8), 'cache': os.path.join(OG_CACHE, _pin_name(fields[0]))})
    if not pins:
        raise ValueError('ONION_GRATER_FILES in %s lists no file' % OG_SETTINGS)
    if len({p['cache'] for p in pins}) != len(pins) or len({p['path'] for p in pins}) != len(pins):
        raise ValueError('ONION_GRATER_FILES in %s lists a file name or a path twice' % OG_SETTINGS)
    return True, pins, sys_whonix


def cached_pin(pin):
    """The pinned file's bytes from the release's download cache, when the
    cache holds exactly the pinned build; else None."""
    path = os.path.join(RELEASE, pin['cache'])
    if os.path.islink(path) or not os.path.isfile(path):
        return None
    data = read_bytes(path)
    if data is None or hashlib.sha256(data).hexdigest() != pin['sha256']:
        return None
    return data


_UPDATE_STARTED = []    # core-update, when the upgrade started it to download


def _start_update():
    """Start core-update for a download unless it is running, and remember
    that the upgrade started it. False when it cannot be started."""
    quiet = {'stdin': subprocess.DEVNULL, 'stdout': subprocess.DEVNULL, 'stderr': subprocess.DEVNULL}
    try:
        if subprocess.run(['qvm-check', '--quiet', '--running', VM['UPDATE']], timeout=60, **quiet).returncode == 0:
            return True
    except (OSError, subprocess.SubprocessError):
        return False
    # remembered before the start: a start that is cut short or times out is shut down too
    if not _UPDATE_STARTED:
        _UPDATE_STARTED.append(VM['UPDATE'])
    try:
        subprocess.run(['qvm-start', '--quiet', '--skip-if-running', VM['UPDATE']], check=True, timeout=180, **quiet)
    except (OSError, subprocess.SubprocessError):
        return False
    return True


def stop_update():
    """Shut core-update down again if the upgrade started it. Runs from a
    finally, also on Ctrl-C: the shutdown comes before any output, which may
    go to a pipe that is gone by then."""
    if _UPDATE_STARTED:
        del _UPDATE_STARTED[:]
        try:
            subprocess.run(['qvm-shutdown', '--quiet', '--wait', '--timeout', '60', VM['UPDATE']], timeout=120,
                           stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        except (OSError, subprocess.SubprocessError):
            pass
        try:
            print('Shut down %s again' % VM['UPDATE'], flush=True)
        except OSError:
            pass


def download_pin(pin):
    """(bytes, None) of a pinned file downloaded through core-update, as the
    installers' dom0_download does, or (None, why). Only https, at most
    FETCH_MAX_BYTES; the whole call, waiting for core-update to finish
    included, is bounded in time, and only the last 4000 bytes of its error
    output are kept. dom0 checks the sha256 and only then keeps the file in
    the release's download cache."""
    curl = ('curl --fail --silent --show-error --location --proto =https --proto-redir =https --retry 2 '
            '--max-time %d --max-filesize %d -- %s' % (FETCH_SECONDS, FETCH_MAX_BYTES, shlex.quote(pin['url'])))
    if not _start_update():
        return None, '%s could not be started' % VM['UPDATE']
    proc = subprocess.Popen(['qrexec-client', '-d', VM['UPDATE'], 'user:' + curl],
                            stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    errors, killed = [], []

    def drain():
        tail = b''
        for block in iter(lambda: proc.stderr.read(4096), b''):
            tail = (tail + block)[-4000:]
        errors.append(tail)

    def stop():
        killed.append(True)
        proc.kill()
    reader = threading.Thread(target=drain, daemon=True)
    reader.start()
    timer = threading.Timer(FETCH_SECONDS + FETCH_GRACE, stop)
    timer.start()
    chunks, size, why, code = [], 0, None, None
    try:
        for chunk in iter(lambda: proc.stdout.read(65536), b''):
            size += len(chunk)
            if size > FETCH_MAX_BYTES:
                why = 'it is larger than %d bytes' % FETCH_MAX_BYTES
                proc.kill()
                break
            chunks.append(chunk)
        # still under the timer: a qube that closes its output and goes on is stopped too
        code = proc.wait()
    finally:
        timer.cancel()
        if proc.poll() is None:
            proc.kill()
            proc.wait()
        proc.stdout.close()
        reader.join(5)
    if why is None and killed:
        why = 'the download took longer than %d seconds' % (FETCH_SECONDS + FETCH_GRACE)
    elif why is None and code != 0:
        lines = clean(b''.join(errors).decode(errors='replace')).strip().splitlines()
        said = lines[-1].strip()[:200] if lines else ''
        why = 'the download failed (exit %d%s)' % (code, ', %s said: "%s"' % (VM['UPDATE'], said) if said else '')
    if why:
        return None, why
    data = b''.join(chunks)
    got = hashlib.sha256(data).hexdigest()
    if got != pin['sha256']:
        return None, 'what was downloaded has sha256 %s, not the pinned %s' % (got, pin['sha256'])
    cache = os.path.join(RELEASE, pin['cache'])
    try:
        os.makedirs(os.path.dirname(cache), exist_ok=True)
        with open(cache + '.lq-tmp', 'wb') as handle:
            handle.write(data)
        os.replace(cache + '.lq-tmp', cache)
    except OSError:
        pass    # the plan carries the bytes; only the cache copy is lost
    return data, None


def pinned_files(pins, what, fetch, update_exists):
    """([bytes, ...], None) for every pin, from the cache or, with FETCH,
    downloaded; else (None, (kind, text)) with kind 'pending' (--check: they
    would be downloaded) or 'notes' (they cannot be had, so WHAT is left out)."""
    datas = [cached_pin(pin) for pin in pins]
    missing = [pin for pin, data in zip(pins, datas) if data is None]
    if not missing:
        return datas, None
    if not update_exists:
        return None, ('notes', '%s is left as it is: %s does not exist to download %s'
                      % (what, VM['UPDATE'], ' '.join(p['url'] for p in missing)))
    if not fetch:
        return None, ('pending', '%s: %s, through %s' % (what, ' '.join(p['url'] for p in missing), VM['UPDATE']))
    for i, pin in enumerate(pins):
        if datas[i] is None:
            print('Downloading %s through %s' % (pin['url'], VM['UPDATE']), flush=True)
            datas[i], why = download_pin(pin)
            if datas[i] is None:
                return None, ('notes', '%s is left as it is: %s: %s. To use it without the download, put the file '
                                       'at %s and run the upgrade again' % (what, pin['url'], why, pin['cache']))
    return datas, None


def fetch_tor_kernel(det, qubes, fetch):
    """The pinned release's Tor unikernel image, for tor_kernel_entry, when the
    installed image is not the build MIRAGE_TOR_SHA256 pins and the release has
    no image of your own (MIRAGE_TOR_IMAGE): qubes-tor.xen of the
    qubes-mirage-tor release MIRAGE_TOR_RELEASE names, from the installers'
    cache 2.Network/files/qubes-tor-<release>.xen when it holds that build,
    else downloaded through core-update into it. Returns (fetched, problem,
    pending): fetched is {'data', 'label', 'src'} or None; problem is None or
    (kind, text) as pinned_files gives it; pending says, for --check, what
    the download would replace."""
    if not det.get('tor_kernel'):
        return None, None, None
    want = tor_kernel_sha256()
    kind, info = dom0_state(TOR_KERNEL_IMAGE)
    if not want or kind != 'file' or info.split()[-1] == want:
        return None, None, None     # tor_kernel_entry says why, or it is already that build
    try:
        own = tor_kernel_own_path()
    except ValueError:
        return None, None, None     # tor_kernel_entry says why
    if os.path.lexists(os.path.join(RELEASE, own)):
        return None, None, None     # your own image decides
    what = 'the Tor unikernel image'
    try:
        url = _release_setting(TOR_KERNEL_SETTINGS, 'MIRAGE_TOR_URL') or ''
        release = _release_setting(TOR_KERNEL_SETTINGS, 'MIRAGE_TOR_RELEASE') or ''
    except ValueError as err:
        return None, ('notes', '%s; %s is left as it is' % (err, what)), None
    full = '%s/%s/qubes-tor.xen' % (url[:-1] if url.endswith('/') else url, release)
    if not re.fullmatch(r'[A-Za-z0-9][A-Za-z0-9._-]*', release) or not _PIN_URL.fullmatch(full):
        return None, ('notes', 'MIRAGE_TOR_URL and MIRAGE_TOR_RELEASE in %s do not make a download URL; the '
                               'installed Tor unikernel image is left as it is' % TOR_KERNEL_SETTINGS), None
    cache = '2.Network/files/qubes-tor-%s.xen' % release
    datas, problem = pinned_files([{'url': full, 'sha256': want, 'cache': cache}], '%s %s' % (what, release),
                                  fetch, VM['UPDATE'] in qubes)
    if datas:
        return ({'data': datas[0], 'label': 'release %s (%s)' % (release, full),
                 'src': os.path.join(RELEASE, cache)}, None, None)
    pending = None
    if problem and problem[0] == 'pending':
        pending = {'installed': info.split()[-1], 'pinned': want, 'release': release}
    return None, problem, pending


def firewall_kernel(qubes, fetch):
    """(entry, problem) for the firewall unikernel's image: the build that
    MIRAGE_SHA256 in 2.Network/install.sh pins, from the download cache or
    downloaded. Nothing when no image is installed or it is that build.
    problem is None or (kind, text), as pinned_files gives it."""
    kind, info = dom0_state(FW_KERNEL_IMAGE)
    meta = _meta(info) if kind == 'file' else None
    if meta is None:
        return None, None
    try:
        want, url, release = (_release_setting(TOR_KERNEL_SETTINGS, name) or ''
                              for name in ('MIRAGE_SHA256', 'MIRAGE_URL', 'MIRAGE_RELEASE'))
    except ValueError as err:
        return None, ('notes', '%s; the firewall image is left as it is' % err)
    want, installed = want.lower(), info.split()[-1]
    full = '%s/%s/qubes-firewall.xen' % (url, release)
    if not re.fullmatch(r'[0-9a-f]{64}', want) or not _PIN_URL.fullmatch(full):
        return None, ('notes', 'MIRAGE_SHA256, MIRAGE_URL and MIRAGE_RELEASE in %s do not name an image; the '
                               'firewall image is left as it is' % TOR_KERNEL_SETTINGS)
    if installed == want:
        return None, None
    pin = {'url': full, 'sha256': want, 'cache': '2.Network/files/qubes-firewall-%s.xen' % release}
    what = 'the firewall image (installed sha256 %s, pinned %s)' % (installed, want)
    datas, problem = pinned_files([pin], what, fetch, VM['UPDATE'] in qubes)
    if problem:
        return None, problem
    return {'type': 'file', 'sha256': want, 'size': len(datas[0]),
            'data': base64.b64encode(datas[0]).decode(), 'module': '2.Network', 'payload': 'files',
            'target': 'dom0', 'path': FW_KERNEL_IMAGE, 'mode': meta[0], 'owner': meta[1], 'group': meta[2],
            'src': os.path.join(RELEASE, pin['cache']), 'cls': classify('dom0', FW_KERNEL_IMAGE),
            'installed_sha256': installed, 'url': full}, None


def firewall_restart_note():
    return ('A running %s keeps the image it started with, and the upgrade does not restart it. Every qube behind it '
            'is without network while it restarts, so the simplest way is to reboot.' % VM['FW_NET'])


def _pinned_in_place(state, pin):
    """True when debian-core has the pinned file, root-owned with the pinned mode."""
    if not state or state[0] != 'file':
        return False
    return state[1].split()[-1] == pin['sha256'] and _meta(state[1]) == [pin['mode'], 'root', 'root']


def plan_extras(det, qubes, fetch):
    """The debian-core half of the installers' pinned-download steps for what
    is installed: 3.USB's extra p11-kit server build (with smartcard support)
    and 2.Network's onion-grater (torified, WHONIX_WORKSTATIONS "True").
    Returns entries (onion-grater's files, ordinary plan entries), packages,
    p11kit (the build to unpack, or None), og_user (create onion-grater's user
    and directory), pending (downloads --check leaves out) and notes."""
    out = {'entries': [], 'packages': [], 'p11kit': None, 'og_user': False, 'pending': [], 'notes': [],
           'og_notes': [], 'og_missing': []}
    p11 = og = None
    if '3.USB' in det['modules'] and det.get('smartcard'):
        try:
            version, pins = p11kit_pins()
        except ValueError as err:
            out['notes'].append('%s; the extra p11-kit server build is left as it is' % err)
        else:
            if version:
                p11 = (version, pins)
    if '2.Network' in det['modules'] and det.get('torified') and VM['TOR'] in qubes:
        try:
            on, pins, sys_whonix = onion_grater_pins()
        except ValueError as err:
            out['notes'].append('%s; onion-grater is left as it is' % err)
        else:
            if on:
                og = (pins, sys_whonix)
            else:
                out['notes'].append('WHONIX_WORKSTATIONS is not "True" in %s, so onion-grater is neither '
                                    'installed nor updated in %s' % (OG_SETTINGS, VM['CORE']))
    if not p11 and not og:
        return out
    script = ''
    if p11:
        script += ('if [ -x "$R%s/p11-kit-%s/usr/libexec/p11-kit/p11-kit-remote" ] ; then echo p11kit=1 ; '
                   'else echo p11kit=0 ; fi\n' % (P11KIT_ROOT, p11[0]))
    if og:
        script += r'''if grep -qs '^onion-grater:' "$R/etc/passwd" ; then echo og_user=1 ; else echo og_user=0 ; fi
if grep -qs '^debian-tor:' "$R/etc/group" ; then echo og_group=1 ; else echo og_group=0 ; fi
if grep -qsE '^debian-tor:[^:]*:[^:]*:(.*,)?onion-grater(,|$)' "$R/etc/group" ; then echo og_member=1 ; else echo og_member=0 ; fi
if [ -d "$R/etc/onion-grater.d" ] ; then echo og_dir=1 ; else echo og_dir=0 ; fi
'''
    facts = dict(line.split('=', 1) for line in run_in_core(script).split() if '=' in line)
    update_exists = VM['UPDATE'] in qubes

    if p11 and facts.get('p11kit') != '1':
        version, pins = p11
        datas, problem = pinned_files(pins, 'the p11-kit %s server build' % version, fetch, update_exists)
        if datas:
            out['p11kit'] = {'version': version, 'debs': [
                {'name': _pin_name(pin['url']), 'sha256': pin['sha256'], 'data': base64.b64encode(data).decode()}
                for pin, data in zip(pins, datas)]}
            out['notes'].append('smartcard client templates keep the remote-pkcs11.module they have, which works '
                                'with this build; the one 3.USB/install.sh writes also sends the program name as '
                                'the liteqube.pkcs11 argument (see the README)')
        else:
            out[problem[0]].append(problem[1])

    if og:
        pins, sys_whonix = og
        if facts.get('og_group') != '1':
            out['notes'].append('%s has no debian-tor group (is tor installed?), so onion-grater is left out'
                                % VM['CORE'])
            return out
        # its Python packages first: without them its files are no use
        og_missing, pkg_notes = plan_packages(list(OG_PACKAGES))
        if pkg_notes:
            out['notes'].append('onion-grater is left as it is: %s' % '; '.join(pkg_notes))
            return out
        states = core_states([pin['path'] for pin in pins])
        need = []
        for pin in pins:
            state = states.get(pin['path'])
            if _pinned_in_place(state, pin):
                continue
            if is_config(pin['path']) and state and state[0] != 'missing':
                # existing configuration is never written (see decide), so it is not fetched either
                if not (state[0] == 'file' and state[1].split()[-1] == pin['sha256']):
                    out['og_notes'].append('%s:%s is kept as you have it; the pinned default it differs from is %s'
                                           % (VM['CORE'], pin['path'], pin['url']))
                continue
            need.append(pin)
        if need:
            what = 'onion-grater (%s)' % ', '.join(pin['path'] for pin in need)
            datas, problem = pinned_files(need, what, fetch, update_exists)
            if not datas:
                out[problem[0]].append(problem[1])
                if problem[0] != 'pending':
                    return out
            else:
                for pin, data in zip(need, datas):
                    out['entries'].append({
                        'type': 'file', 'sha256': pin['sha256'], 'data': base64.b64encode(data).decode(),
                        'module': '2.Network', 'payload': 'onion-grater', 'target': 'debian-core',
                        'path': pin['path'], 'mode': pin['mode'], 'owner': 'root', 'group': 'root',
                        'src': os.path.join(RELEASE, pin['cache']), 'cls': 'release'})
        # With --check and files still to download, the rest is listed all the same
        out['packages'] = list(OG_PACKAGES)
        out['og_missing'] = og_missing
        out['og_user'] = not all(facts.get(k) == '1' for k in ('og_user', 'og_member', 'og_dir'))
        if all(states.get(pin['path'], ('missing', ''))[0] == 'missing' for pin in pins):
            out['og_notes'].append('onion-grater gets installed: %s then runs it, a filtered Tor control port on '
                                   'its own address that every qube attached to %s can use, as the installer sets up '
                                   'with WHONIX_WORKSTATIONS="True". To leave it out, set WHONIX_WORKSTATIONS="False" '
                                   'in %s of this release and run the upgrade again' % (VM['TOR'], VM['TOR'], OG_SETTINGS))
        stay = sorted(name for name, vm in qubes.items()
                      if 'anon-vm' in vm.tags and HOLDER_TAG not in vm.tags
                      and str(getattr(vm, 'netvm', None) or '') == sys_whonix)
        if stay:
            out['og_notes'].append('Whonix workstations still use %s: %s. The upgrade does not move qubes. To serve '
                                   'them from %s (directly, not through %s): %s'
                                   % (sys_whonix, ', '.join(stay), VM['TOR'], VM['FW_TOR'],
                                      ' ; '.join('qvm-prefs %s netvm %s' % (n, VM['TOR']) for n in stay)))
    return out


def _extras_script(extras):
    """The debian-core commands of the pinned-download steps, as 3.USB's and
    2.Network's installers run them."""
    lines = []
    build = extras.get('p11kit')
    if build:
        target = '"$R"' + shlex.quote('%s/p11-kit-%s' % (P11KIT_ROOT, build['version']))
        lines.append('echo "Unpacking the p11-kit %s server build"' % build['version'])
        lines.append('rm -rf %s ; mkdir -p %s' % (target, target))
        for deb in build['debs']:
            lines.append('base64 -d > "$R/tmp/liteqube-p11-kit.deb" <<\'LQ_DATA\'\n%s\nLQ_DATA' % deb['data'])
            lines.append('dpkg -x "$R/tmp/liteqube-p11-kit.deb" %s ; rm -f "$R/tmp/liteqube-p11-kit.deb"' % target)
        # only the remote helper and its library are used, see liteqube.pkcs11
        lines.append('rm -rf %s/usr/share %s/usr/bin %s/usr/libexec/p11-kit/p11-kit-server' % (target, target, target))
        lines.append('[ -x %s/usr/libexec/p11-kit/p11-kit-remote ]' % target)
    if extras.get('og_user'):
        lines.append('echo "Adding the onion-grater user"')
        # As in Whonix: a system user that may read Tor's control cookie through group debian-tor
        lines.append("grep -qs '^onion-grater:' \"$R/etc/passwd\" || useradd --system --user-group "
                     "--home-dir /run/onion-grater --no-create-home --shell /usr/sbin/nologin onion-grater")
        lines.append('usermod -a -G debian-tor onion-grater')
        lines.append('mkdir -p "$R/etc/onion-grater.d"')
    return '\n'.join(lines) + '\n'


def decide(entry, state):
    """Decision for one entry against the installed system alone. Returns None
    (already as the release has it), 'file'/'dir'/'link' (write it), or
    'keep:<why>' (leave it)."""
    kind, info = state
    if kind == 'missing':
        return entry['type']
    if kind != entry['type']:
        return 'keep:it is a %s here, the release has a %s' % (kind, entry['type'])
    config = is_config(entry['path'])
    if kind == 'link':
        if info == entry['link']:
            return None
        return 'keep:your configuration points elsewhere' if config else 'link'
    same_meta = _meta(info) == [entry['mode'], entry['owner'], entry['group']]
    if kind == 'dir':
        return None if same_meta else 'keep:owner or mode differs; existing directories are left as they are'
    if info.split()[-1] == entry['sha256']:
        if same_meta:
            return None
        return 'keep:your configuration has another owner or mode' if config else 'file'
    return 'keep:your configuration differs from the release default' if config else 'file'


# ------------------------------------------------------------- manifest ---

def _setup_permissions(vm, *kinds):
    """The rules lib.sh's setup_permissions adds, as (service, source, target, action)."""
    rules = [('liteqube.Message', vm, 'dom0', 'allow'), ('liteqube.Error', vm, 'dom0', 'allow')]
    keys = VM['KEYS']
    for kind in kinds:
        if kind == 'xorg':
            rules.append(('liteqube.SplitXorg', vm, VM['XORG'], 'allow'))
        elif kind == 'file':
            rules.append(('liteqube.SplitFile', vm, keys, 'allow'))
        elif kind == 'password':
            rules.append(('liteqube.SplitPassword', vm, 'dom0', 'ask default_target=dom0'))
            rules.append(('liteqube.SplitPassword', vm, keys, 'ask default_target=' + keys))
        elif kind == 'ssh':
            rules.append(('liteqube.SplitSSH', vm, keys, 'ask default_target=' + keys))
        elif kind == 'serverkey':
            rules.append(('liteqube.KnownServer', vm, keys, 'allow'))
        elif kind == 'gpg':
            rules.append(('liteqube.SplitGPG', vm, keys, 'ask default_target=' + keys))
    return rules


def manifest(det):
    """What each installed module of this release consists of, for the
    detected variant. Mirrors the module installers; keep in step with them.

    payload:  directories whose permissions files list the files to copy
    bins:     scripts installed into ~/bin (from dom0-scripts/ or files/)
    packages: packages the module needs in debian-core
    rules:    policy rules between Liteqube qubes, (service, source, target, action)
    obsolete: rules older releases wrote by mistake, removed when present
    replaced: (service, target, old action, new action), for rules whose action has changed, from any qube
    features: qubes that get servicevm=1 and expert-mode=1 (lib.sh vm_configure)
    prefs:    the installers' (virt_mode, memory), only reported
    post:     steps run in debian-core after the files are copied
    """
    mods = {}

    def module(name):
        mods[name] = {'payload': [], 'bins': [], 'packages': [], 'rules': [], 'obsolete': [], 'replaced': [],
                      'features': [], 'prefs': {}, 'post': []}
        return mods[name]

    m = module('1.Base')
    m['payload'] = ['default']
    m['bins'] = ['lq-xterm', 'lq-addkey']
    m['rules'] = (_setup_permissions(VM['CORE']) + _setup_permissions(VM['XORG']) +
                  _setup_permissions(VM['KEYS']) + _setup_permissions(VM['DVM'], 'xorg') +
                  [('liteqube.ConfirmServer', VM['KEYS'], 'dom0', 'allow')])
    m['features'] = [VM['CORE'], VM['DVM'], VM['XORG'], VM['KEYS']]
    m['prefs'] = {VM['CORE']: ('pvh', 1024), VM['DVM']: ('pvh', 512), VM['XORG']: ('pvh', 512),
                  VM['KEYS']: ('pvh', 160)}

    if '2.Network' in det['modules']:
        m = module('2.Network')
        m['payload'] = ['default.first']
        if det['firewall'] == 'linux':
            m['payload'].append('default.fw-linux')
            m['rules'] += _setup_permissions(VM['FW_NET'], 'xorg')
            if det.get('fw_tor'):
                m['rules'] += _setup_permissions(VM['FW_TOR'], 'xorg')
        if det['net_class'] and det['net_wifi'] is not None:
            kind = 'net' if det['net_wifi'] else 'wired'
            disp = 'dispvm' if det['net_class'] == 'DispVM' else 'appvm'
            m['payload'].append('default.%s-%s' % (kind, disp))
            if det['net_wifi']:
                m['packages'] = ['python3-gi', 'python3-dbus', 'network-manager', 'wpasupplicant',
                                 'qubes-core-agent-dom0-updates', 'tor', 'apt-transport-tor', 'htpdate',
                                 'tinyproxy', 'qubes-core-agent-networking']
                m['post'].append('/usr/lib/qubes/qubes-fix-nm-conf.sh')
            else:
                m['packages'] = ['iproute2', 'libcap2-bin', 'ifupdown2', 'isc-dhcp-client',
                                 'qubes-core-agent-networking', 'python3-gi', 'python3-dbus', 'tinyproxy',
                                 'apt-transport-tor', 'qubes-core-agent-dom0-updates', 'tor', 'htpdate']
        if det['torified']:
            m['payload'].append('default.torify')
        m['bins'] = ['lq-connect', 'lq-update']
        m['rules'] += (_setup_permissions(VM['NET'], 'xorg', 'file') +
                       [('liteqube.SignalWifi', VM['NET'], 'dom0', 'allow')] +
                       _setup_permissions(VM['TOR'], 'xorg') +
                       [('liteqube.SignalTor', VM['TOR'], 'dom0', 'allow'),
                        ('liteqube.TorSetAP', VM['NET'], VM['TOR'], 'allow'),
                        ('liteqube.WifiRequestAP', VM['TOR'], VM['NET'], 'allow')] +
                       _setup_permissions(VM['UPDATE'], 'xorg'))
        m['obsolete'] = [('liteqube.WiFiRequesttAP', VM['TOR'], VM['NET'], 'allow')]
        m['features'] = [VM['NET'], VM['TOR'], VM['UPDATE'], VM['FW_NET'], VM['FW_TOR']]
        # The Tor unikernel's qube (USE_MIRAGE_TOR): VM_TOR_U, and only while its kernel is the unikernel,
        # not some other qube of yours with that kernel. The installer configures it as a service qube and
        # lets it send core-tor's Tor status notices, and messages when it runs low on memory.
        tor_u = tor_kernel_u_name()
        if tor_u in (det.get('tor_kernel_qubes') or []):
            m['rules'] += _setup_permissions(tor_u) + [('liteqube.SignalTor', tor_u, 'dom0', 'allow')]
            # The unikernel keeps no guards per network, so telling core-tor about a new network must not start it
            m['rules'].remove(('liteqube.TorSetAP', VM['NET'], VM['TOR'], 'allow'))
            m['rules'].append(('liteqube.TorSetAP', VM['NET'], VM['TOR'], 'allow autostart=no'))
            m['replaced'] = [('liteqube.TorSetAP', VM['TOR'], 'allow', 'allow autostart=no')]
            m['features'].append(tor_u)
        # as 2.Network/install.sh leaves them: its last step sets core-net, core-tor and (Linux firewall)
        # fw-net and fw-tor to NET_VM_MEMORY, TOR_VM_MEMORY and FW_VM_MEMORY
        m['prefs'] = {VM['NET']: ('hvm', 384), VM['TOR']: ('pvh', 256), VM['UPDATE']: ('pvh', 4096)}
        if det['firewall'] == 'mirage':
            m['features'] += [VM['FW_BASE'], VM['FW_DVM']]
            m['prefs'].update({VM['FW_NET']: (None, 64), VM['FW_TOR']: (None, 64)})
        elif det['firewall'] == 'linux':
            m['prefs'].update({VM['FW_NET']: ('pvh', 184), VM['FW_TOR']: ('pvh', 184)})

    if '3.USB' in det['modules']:
        m = module('3.USB')
        m['payload'] = ['default']
        m['packages'] = ['usbguard', 'qubes-usb-proxy']
        if det['smartcard']:
            # opensc and gnutls-bin only with USB_DEBUG, as the installer
            m['packages'] += ['p11-kit', 'pcscd', 'opensc-pkcs11', 'python3-fido2', 'qubes-ctap']
        m['rules'] = _setup_permissions(VM['USB'], 'xorg') + [('liteqube.SignalStorage', VM['USB'], 'dom0', 'allow')]
        m['features'] = [VM['USB']]
        m['prefs'] = {VM['USB']: ('hvm', 256)}

    if '4.VPN' in det['modules']:
        m = module('4.VPN')
        m['payload'] = ['default']
        m['bins'] = ['lq-vpn']
        if det['vpn_ssh']:
            m['payload'].append('default.ssh')
            m['packages'] += ['redsocks', 'dnscrypt-proxy']
            m['rules'] += _setup_permissions(VM['VPN'], 'xorg', 'ssh')
        if det['vpn_ovpn']:
            m['payload'].append('default.ovpn')
            m['packages'] += ['openvpn']
            m['rules'] += _setup_permissions(VM['VPN'], 'xorg', 'file', 'password')
        if det.get('vpn_debian', True):
            m['rules'] += [('liteqube.SignalVPN', VM['VPN'], 'dom0', 'allow')]
            m['features'] = [VM['VPN']]
            m['prefs'] = {VM['VPN']: ('pvh', 176)}
        # The unikernel's image is not upgraded here: 4.VPN/install.sh installs the one VPN_WG_SHA256 names
        if det.get('vpn_wg'):
            m['rules'] += [('liteqube.SplitFile', VM['VPN_U'], VM['KEYS'], 'allow'),
                           ('liteqube.SignalVPN', VM['VPN_U'], 'dom0', 'allow')]
            m['features'].append(VM['VPN_U'])
            m['prefs'][VM['VPN_U']] = ('pvh', 64)

    if '5.Storage' in det['modules']:
        m = module('5.Storage')
        m['payload'] = ['default']
        m['bins'] = ['lq-storage']
        m['packages'] = ['lvm2', 'cryptsetup-bin']
        m['rules'] = _setup_permissions(VM['DECRYPT'], 'xorg', 'password') + [
            ('liteqube.SignalStorage', VM['DECRYPT'], 'dom0', 'allow')]
        m['features'] = [VM['DECRYPT']]
        m['prefs'] = {VM['DECRYPT']: ('pvh', 1024)}
        if det['iscsi']:
            m['payload'].append('default.iscsi')
            m['packages'] += ['open-iscsi', 'ethtool']
            m['rules'] += _setup_permissions(VM['ISCSI'], 'xorg', 'file') + [
                ('liteqube.SignalStorage', VM['ISCSI'], 'dom0', 'allow')]
            m['features'].append(VM['ISCSI'])
            m['prefs'][VM['ISCSI']] = ('pvh', 256)

    if '6.RDP' in det['modules']:
        m = module('6.RDP')
        m['payload'] = ['default']
        m['bins'] = ['lq-remote']
        m['packages'] = ['freerdp3-x11', 'xtightvncviewer', 'pipewire', 'pipewire-pulse', 'wireplumber',
                         'pipewire-qubes']
        m['rules'] = _setup_permissions(VM['RDP'], 'xorg', 'password', 'ssh', 'serverkey')
        m['features'] = [VM['RDP']]
        m['prefs'] = {VM['RDP']: ('pvh', 384)}

    if '7.Audio' in det['modules']:
        m = module('7.Audio')
        m['payload'] = ['default']
        m['bins'] = ['lq-volume', 'lq-mic']
        # PipeWire. An older release's pulseaudio stays installed (nothing is
        # removed): pipewire-pulse's socket and service conflict with
        # pulseaudio's, so starting PipeWire stops it. AUDIO_FIRMWARE_PACKAGES
        # is not read, as PRINTER_DRIVERS is not.
        m['packages'] = ['pipewire', 'pipewire-pulse', 'wireplumber', 'pulsemixer', 'qubes-audio-daemon']
        m['rules'] = _setup_permissions(VM['AUDIO'], 'xorg') + [
            ('liteqube.SignalSound', VM['AUDIO'], 'dom0', 'allow')] + [
            (svc, VM['AUDIO'], '@adminvm', 'allow target=@adminvm')
            for svc in ('admin.Events', 'admin.vm.List', 'admin.vm.property.Get')]
        m['features'] = [VM['AUDIO']]
        m['prefs'] = {VM['AUDIO']: ('hvm', 208)}

    if '8.Print' in det['modules']:
        m = module('8.Print')
        m['payload'] = ['default']
        m['bins'] = ['lq-printers']
        m['packages'] = ['cups', 'qubes-usb-proxy', 'whiptail', 'zathura-pdf-poppler']
        m['rules'] = _setup_permissions(VM['PRINT'], 'xorg')
        m['features'] = [VM['PRINT']]
        m['prefs'] = {VM['PRINT']: ('pvh', 1024)}

    if '9.Mail' in det['modules']:
        m = module('9.Mail')
        m['payload'] = ['default']
        m['bins'] = ['lq-mail', 'lq-pin-getmailrc']
        m['packages'] = ['getmail6', 'msmtp']
        m['rules'] = (_setup_permissions(VM['GETMAIL'], 'xorg', 'password') +
                      [('liteqube.SignalMail', VM['GETMAIL'], 'dom0', 'allow'),
                       ('liteqube.MailReceive', 'dom0', VM['GETMAIL'], 'allow')] +
                      _setup_permissions(VM['SENDMAIL'], 'xorg', 'password', 'gpg'))
        m['features'] = [VM['GETMAIL'], VM['SENDMAIL']]
        m['prefs'] = {VM['GETMAIL']: ('pvh', 320), VM['SENDMAIL']: ('pvh', 256)}
    return mods


# What the upgrade never copies, and what it only copies when unchanged.


# ---------------------------------------------------------------- plan ----

def plan_bins(mods):
    """~/bin scripts: installed when missing, replaced when they differ. A
    symlink or anything else that is not a plain file is left alone."""
    chosen = {}
    for module in MODULES:
        for name in mods.get(module, {}).get('bins', []):
            for sub in ('dom0-scripts', 'files'):
                src = os.path.join(RELEASE, module, sub, name)
                if os.path.isfile(src):
                    chosen[name] = src
                    break
    actions = []
    for name, src in sorted(chosen.items()):
        dest = os.path.join(home_bin(), name)
        new = file_sha(src)
        if not os.path.lexists(dest):
            actions.append({'name': name, 'src': src, 'sha256': new, 'action': 'install'})
        elif os.path.islink(dest) or not os.path.isfile(dest):
            actions.append({'name': name, 'src': src, 'sha256': new, 'action': 'keep'})
        elif file_sha(dest) != new or not os.stat(dest).st_mode & 0o100:
            # The installers only made them executable (chmod +x under your umask).
            actions.append({'name': name, 'src': src, 'sha256': new, 'action': 'replace'})
    return actions


def lint_text(text):
    """True or False from qubes-policy-lint, None if the tool is missing."""
    tool = shutil.which('qubes-policy-lint')
    if not tool:
        return None
    with tempfile.NamedTemporaryFile('w', suffix='.policy', delete=False) as tmp:
        tmp.write(text)
    try:
        return subprocess.run([tool, tmp.name], stdout=subprocess.DEVNULL).returncode == 0
    finally:
        os.unlink(tmp.name)


def plan_policy(mods, tags):
    """Edit only POLICY_FILE: drop known-bad and dead duplicate Liteqube
    rules, and add a release rule only when no policy line anywhere can
    decide its service for its qube yet (see services_with_rules), so nothing
    you restricted elsewhere is overridden. Everything else stays as it is.
    TAGS is {qube: its tags}."""
    real = dom0_path(POLICY_FILE)
    if os.path.lexists(real):
        data = read_bytes(real)
        if data is None:
            die('cannot read %s' % POLICY_FILE)
        text, created = data.decode(errors='replace'), False
    else:
        text, created = '# Liteqube policy rules. Written by the Liteqube installers and upgrade.sh.\n', True
    try:
        services, every, keys = services_with_rules(all_policy_files())
    except OSError:     # add nothing
        services, every, keys = set(), {'@anyvm': 'a policy directory could not be listed'}, set()
    wanted, order = {}, []
    obsolete = set()
    replaced = {rule[:3]: rule[3] for module in mods.values() for rule in module.get('replaced', [])}
    for module in MODULES:
        for svc, src, dst, action in mods.get(module, {}).get('rules', []):
            key = (svc, '*', src, dst)
            if key not in wanted:
                order.append(key)
            wanted[key] = action
        for svc, src, dst, action in mods.get(module, {}).get('obsolete', []):
            obsolete.add((svc, '*', src, dst, action))
    out, seen, changes, kept, added, missing, left_out = [], set(), [], [], [], [], []
    liteqube_keys = set(wanted) | {o[:4] for o in obsolete}
    for line in text.splitlines():
        rule = parse_rules(line)
        if not rule:
            out.append(line)
            continue
        key, action = rule[0][:4], rule[0][4]
        if rule[0] in obsolete:
            changes.append('- %s   (known-bad rule from an older release)' % line)
            continue
        if key in liteqube_keys and key in seen:
            changes.append('- %s   (duplicate; the first one already decides)' % line)
            continue
        seen.add(key)
        if (key[0], key[3], action) in replaced:
            changes.append('- ' + line)
            action = replaced[(key[0], key[3], action)]
            line = '\t'.join(key + (action,))
            changes.append('+ ' + line)
        if key in wanted and action != wanted[key]:
            kept.append('%s   (this release would use: %s)' % (line, wanted[key]))
        out.append(line)
    for key in order:
        if key in seen or key in keys:
            continue
        line = '\t'.join(key + (wanted[key],))
        reasons = [why for source, why in every.items() if source_may_be(source, key[2], tags)]
        if key[0] in services:
            reasons.insert(0, 'other rules for this service exist')
        if reasons:
            missing.append('%s   (%s)' % (line, reasons[0]))
            left_out.append(line)
        else:
            added.append(line)
            changes.append('+ ' + line)
            out.append(line)
    new_text = '\n'.join(out) + '\n'
    result = {'path': POLICY_FILE, 'created': created, 'changes': changes, 'kept': kept,
              'missing': missing, 'added': added, 'left_out': left_out, 'text': None, 'note': None,
              'sha_before': None if created else hashlib.sha256(data).hexdigest()}
    if changes:
        verdict = lint_text(new_text)
        if verdict:
            result['text'] = new_text
        else:
            result['note'] = ('qubes-policy-lint is missing' if verdict is None else
                              'the edited policy does not pass qubes-policy-lint') + '; the policy is left unchanged'
            result['left_out'] = left_out + added
    return result


def plan_packages(packages):
    """Missing packages that apt can install without removing anything."""
    if not packages:
        return [], []
    quoted = ' '.join(shlex.quote(p) for p in packages)
    out = run_in_core('''
missing=""
for p in %s ; do
    [ "$(dpkg-query -W -f='${db:Status-Status}' "$p" 2>/dev/null)" = installed ] && continue
    c="$(apt-cache policy "$p" 2>/dev/null | sed -n 's/^ *Candidate: //p')"
    if [ -z "$c" ] || [ "$c" = "(none)" ] ; then echo "nocand=$p" ; else missing="$missing $p" ; fi
done
echo "missing=$missing"
if [ -n "$missing" ] ; then
    if apt-get -s -q --no-remove install $missing > /tmp/liteqube-apt-sim 2>&1 ; then echo sim=ok
    else echo sim=fail ; tail -n 3 /tmp/liteqube-apt-sim | sed 's/^/simerr=/' ; fi
    rm -f /tmp/liteqube-apt-sim
fi
''' % quoted)
    # Only names from our own list are taken from the qube's answer.
    notes, missing, sim, errors = [], [], 'ok', []
    for line in out.splitlines():
        if line.startswith('nocand=') and line[7:] in packages:
            notes.append('package %s has no install candidate in debian-core; skipped' % line[7:])
        elif line.startswith('missing='):
            missing = [p for p in line[8:].split() if p in packages]
        elif line.startswith('sim='):
            sim = line[4:]
        elif line.startswith('simerr='):
            errors.append(clean(line[7:]))
    if missing and sim != 'ok':
        notes.append('installing %s would fail or remove packages, so no packages are installed: %s'
                     % (' '.join(missing), ' / '.join(errors)))
        missing = []
    return missing, notes


def release_folders(entries):
    """{folder: its Debian package} for the folders of this release that ENTRIES come from"""
    folders = {}
    for folder in sorted({'%s/%s' % (e['module'], e['payload']) for e in entries if e['target'] == 'debian-core'}):
        about = read_text(os.path.join(RELEASE, folder, 'package'))
        if about:
            folders[folder] = re.search('^Package: (.*)$', about, re.M).group(1)
    return folders


def removed_files(folders):
    """Files of older releases that the packages of FOLDERS delete: those in the files "removed" """
    return [path for folder in folders for path in (read_text(os.path.join(RELEASE, folder, 'removed')) or '').split()]


def _debs_script(folders):
    """Commands that put the packages made from FOLDERS into /tmp/liteqube-packages in debian-core"""
    lines = ['rm -rf /tmp/liteqube-packages ; mkdir /tmp/liteqube-packages']
    with tempfile.TemporaryDirectory() as directory:
        subprocess.run([sys.executable, '-I', os.path.join(RELEASE, '.lib', 'make-packages.py'), release_version(),
                        directory] + folders, stdout=subprocess.DEVNULL, check=True)
        for name in sorted(os.listdir(directory)):
            data = base64.b64encode(read_bytes(os.path.join(directory, name))).decode()
            lines.append("base64 -d > /tmp/liteqube-packages/%s <<'LQ_DATA'\n%s\nLQ_DATA" % (shlex.quote(name), data))
    return '\n'.join(lines) + '\n'


def release_version():
    return read_text(os.path.join(RELEASE, 'VERSION')).strip()


def plan_liteqube_packages(entries, actions):
    """The folders whose Debian packages are to be installed: those whose files the plan writes, and those whose
    package isn't there in this version. Returns (folders, names to print, files they delete, notes)."""
    folders = release_folders(entries)
    there = [path for path, state in core_states(removed_files(folders)).items() if state[0] != 'missing']
    out = run_in_core("dpkg-query -W -f='${Package} ${Version} ${db:Status-Status}\\n' 'liteqube-*' 2>/dev/null || true\n")
    installed = [line.split()[0] for line in out.splitlines() if line.endswith(' %s installed' % release_version())]
    changed = release_folders(actions)
    wanted = [folder for folder, package in folders.items()
              if folder in changed or package not in installed or set(removed_files([folder])) & set(there)]
    if not wanted:
        return [], [], [], []
    out = run_in_core(_debs_script(wanted) + """
apt-get -s -q --no-remove --reinstall install /tmp/liteqube-packages/*.deb 2>&1 && echo sim=ok || true
rm -r /tmp/liteqube-packages
""")
    if 'sim=ok' not in out.splitlines():
        return [], [], [], ['Liteqube\'s files are written, but not as Debian packages, because apt refuses: '
                        + ' / '.join(clean(line) for line in out.splitlines()[-3:])]
    return wanted, re.findall('^Inst ([a-z0-9.+-]+)', out, re.M), there, []


def cmd_plan(state_path, fetch=False):
    import qubesadmin
    state = load_state(state_path)
    det = state['detect']
    if not det.get('core_checked'):
        die('run detect-core first')
    mods = manifest(det)
    entries, notes = payload_entries(det, mods)
    app = qubesadmin.Qubes()
    qubes = {vm.name: vm for vm in app.domains}

    # A closed terminal or a kill must still reach the finally that shuts core-update down
    def _exit(signum, _frame):
        raise SystemExit(128 + signum)
    for sig in (signal.SIGTERM, signal.SIGHUP):
        signal.signal(sig, _exit)
    try:
        fetched, kernel_problem, kernel_pending = fetch_tor_kernel(det, qubes, fetch)
        firewall, firewall_problem = firewall_kernel(qubes, fetch)
        extras = plan_extras(det, qubes, fetch)
    finally:
        stop_update()
    kernel, note = tor_kernel_entry(det, fetched)
    if kernel:
        entries.append(kernel)
    if kernel_problem:
        extras[kernel_problem[0]].append(kernel_problem[1])
        note = None     # it says why instead
    if note:
        notes.append(note)
    if firewall:
        entries.append(firewall)
    if firewall_problem:
        extras[firewall_problem[0]].append(firewall_problem[1])
    entries += extras['entries']
    usable = [e for e in entries if not e['cls'].startswith('skip')]
    cstates = core_states(sorted(e['path'] for e in usable if e['target'] == 'debian-core'))
    actions, skipped, kept, to_diff = [], [], [], []
    for entry in sorted(entries, key=lambda e: (e['target'], e['path'])):
        if entry['cls'].startswith('skip'):
            skipped.append('%s:%s (%s)' % (entry['target'], entry['path'], entry['cls'][5:]))
            continue
        st = cstates.get(entry['path'], ('missing', '')) if entry['target'] == 'debian-core' else dom0_state(entry['path'])
        act = decide(entry, st)
        same_content = st[0] == 'file' and entry['type'] == 'file' and st[1].split()[-1] == entry['sha256']
        if act and act.startswith('keep:'):
            kept.append('%s:%s - %s; this release\'s version: %s' % (
                entry['target'], entry['path'], act[5:], os.path.relpath(entry['src'], RELEASE)))
            if st[0] == 'file' and entry['type'] == 'file' and not same_content:
                to_diff.append((entry, 'kept'))
        elif act:
            entry['action'] = act
            entry['state'] = st[0]
            entry['change'] = 'new' if st[0] == 'missing' else 'mode' if same_content else 'replace'
            actions.append(entry)
            if entry['change'] == 'replace' and entry['type'] == 'file':
                to_diff.append((entry, 'replaced'))

    features, prefs = [], []
    for module in MODULES:
        for name in mods.get(module, {}).get('features', []):
            if name in qubes and HOLDER_TAG not in qubes[name].tags:
                for feat in ('servicevm', 'expert-mode'):
                    if qubes[name].features.get(feat) != '1' and [name, feat] not in features:
                        features.append([name, feat])
        for name, (virt, memory) in sorted(mods.get(module, {}).get('prefs', {}).items()):
            if name in qubes:
                vm = qubes[name]
                if memory and getattr(vm, 'memory', None) != memory:
                    prefs.append('%s memory is %s; this release installs it with %s' % (name, vm.memory, memory))
                if virt and str(getattr(vm, 'virt_mode', '')) != virt:
                    prefs.append('%s virt_mode is %s; this release installs it with %s' % (name, vm.virt_mode, virt))
    # The installer attaches core-update to the Tor qube directly; earlier ones put it behind fw-tor
    if '2.Network' in det['modules'] and VM['UPDATE'] in qubes and HOLDER_TAG not in qubes[VM['UPDATE']].tags:
        netvm = getattr(qubes[VM['UPDATE']], 'netvm', None)
        if netvm and str(netvm) == VM['FW_TOR']:
            tor = getattr(qubes[VM['FW_TOR']], 'netvm', None) if VM['FW_TOR'] in qubes else None
            tor = str(tor) if tor else ''
            # only a Tor qube: core-tor, or a qube running the Tor unikernel
            if tor != VM['TOR'] and not (tor in qubes and str(getattr(qubes[tor], 'kernel', None) or '') == TOR_KERNEL):
                tor = VM['TOR']
            prefs.append('%s has netvm %s, so its downloads share circuits with the qubes behind %s. This release '
                         'attaches it to the Tor qube directly: qvm-prefs %s netvm %s'
                         % (VM['UPDATE'], VM['FW_TOR'], VM['FW_TOR'], VM['UPDATE'], tor))
    # Older 5.Storage installers with iSCSI configured core-decrypt instead of core-iscsi, putting it on fw-net
    if '5.Storage' in det['modules'] and VM['DECRYPT'] in qubes and HOLDER_TAG not in qubes[VM['DECRYPT']].tags:
        netvm = getattr(qubes[VM['DECRYPT']], 'netvm', None)
        if netvm:
            prefs.append('%s has netvm %s, but it decrypts your volumes and this release installs it with none (older '
                         'installers with iSCSI set it by mistake). To take it off the network: qvm-prefs %s netvm ""'
                         % (VM['DECRYPT'], netvm, VM['DECRYPT']))
    wanted_pkgs = []
    for module in MODULES:
        for pkg in mods.get(module, {}).get('packages', []):
            if pkg not in wanted_pkgs:
                wanted_pkgs.append(pkg)
    wanted_pkgs += [pkg for pkg in extras['packages'] if pkg not in wanted_pkgs]
    packages, pkg_notes = plan_packages(wanted_pkgs)
    # onion-grater only together with its packages: when they would not be installed with the rest
    # (apt could not install the whole list), none of it is
    extra_notes = extras['notes'] + extras['og_notes']
    if extras['og_missing'] and not set(extras['og_missing']) <= set(packages):
        actions = [a for a in actions if a.get('payload') != 'onion-grater']
        to_diff = [(e, w) for e, w in to_diff if e.get('payload') != 'onion-grater']
        extras['og_user'] = False
        extra_notes = extras['notes'] + ['onion-grater is left as it is: its packages %s would not be installed '
                                         '(see the note on packages)' % ' '.join(extras['og_missing'])]
    lq_folders, lq_packages, lq_removed, lq_notes = plan_liteqube_packages(entries, actions)
    policy = plan_policy(mods, {name: set(vm.tags) for name, vm in qubes.items()})
    post = [step for module in MODULES for step in mods.get(module, {}).get('post', [])]
    if policy['note']:
        notes.append(policy['note'])
    bins = plan_bins(mods)
    diff_path = os.path.join(os.path.dirname(os.path.abspath(state_path)), 'plan.diff')
    write_diffs(diff_path, to_diff, [b for b in bins if b['action'] == 'replace'])
    tor_kernel = None
    if kernel and any(a is kernel for a in actions):
        tor_kernel = {'qubes': det['tor_kernel_qubes'], 'src': kernel['label'], 'downloaded': kernel['downloaded'],
                      'old_sha256': kernel['installed_sha256'], 'old_size': kernel['installed_size'],
                      'new_sha256': kernel['sha256'], 'new_size': kernel['size']}
    firewall_plan = None
    if firewall and any(a is firewall for a in actions):
        firewall_plan = {key: firewall[key] for key in ('installed_sha256', 'sha256', 'url')}
    state['plan'] = {
        'files': actions, 'skipped': skipped, 'kept': kept,
        'notes': notes + extra_notes + pkg_notes + lq_notes + det['notes'],
        'bins': bins, 'policy': policy, 'features': features, 'prefs': prefs,
        'packages': packages, 'lq_folders': lq_folders, 'lq_packages': lq_packages, 'lq_removed': lq_removed,
        'post': post, 'diff': diff_path, 'tor_kernel': tor_kernel,
        'tor_kernel_pending': kernel_pending, 'firewall_kernel': firewall_plan,
        'extras': {'p11kit': extras['p11kit'], 'og_user': extras['og_user'], 'pending': extras['pending']},
    }
    save_state(state_path, state)
    print_plan(state['plan'])


def core_contents(paths):
    """{path: bytes} of files in debian-core, for the diffs. Unreadable ones are left out."""
    if not paths:
        return {}
    script = r'''
while IFS= read -r p ; do
    printf '%s\t' "$p" ; base64 -w0 < "$R$p" 2>/dev/null || true ; echo
done <<'LQ_PATHS'
''' + '\n'.join(paths) + '\nLQ_PATHS\n'
    wanted, out = set(paths), {}
    for line in run_in_core(script).splitlines():
        path, _, data = line.partition('\t')
        if path in wanted:
            try:
                out[path] = base64.b64decode(data, validate=True)
            except ValueError:
                pass
    return out


def _diff_lines(old, new, label_old, label_new):
    if b'\0' in old or b'\0' in new:
        return ['Binary files %s and %s differ\n' % (label_old, label_new)] + [
            '# %s: sha256 %s, %d bytes\n' % (label, hashlib.sha256(data).hexdigest(), len(data))
            for label, data in ((label_old, old), (label_new, new))]
    lines = difflib.unified_diff(old.decode(errors='replace').splitlines(True),
                                 new.decode(errors='replace').splitlines(True), label_old, label_new)
    return [clean(line if line.endswith('\n') else line + '\n') for line in lines]


def write_diffs(path, entries, bins):
    """A unified diff of every file the plan replaces or keeps, installed
    version first, so the plan can be read line by line before it runs."""
    core = core_contents([e['path'] for e, _ in entries if e['target'] == 'debian-core'])
    out = ['# Liteqube upgrade plan: installed version (---) against this release (+++).\n',
           '# Replaced files get the release version; kept ones stay as they are.\n']
    for entry, what in entries:
        if entry['target'] == 'debian-core':
            cur = core.get(entry['path'])
        else:
            cur = read_bytes(dom0_path(entry['path']))
        new = base64.b64decode(entry['data'])
        out.append('\n# %s %s:%s\n' % (what.upper(), entry['target'], entry['path']))
        if cur is None:
            out.append('# (could not read the installed version)\n')
            continue
        out += _diff_lines(cur, new, '%s:%s' % (entry['target'], entry['path']),
                           os.path.relpath(entry['src'], RELEASE))
    for b in bins:
        dest = os.path.join(home_bin(), b['name'])
        cur, new = read_bytes(dest), read_bytes(b['src'])
        out.append('\n# REPLACED ~/bin/%s\n' % b['name'])
        if cur is not None and new is not None:
            out += _diff_lines(cur, new, '~/bin/' + b['name'], os.path.relpath(b['src'], RELEASE))
    with open(path, 'w') as handle:
        handle.writelines(out)


def print_plan(plan):
    labels = {'new': 'new', 'replace': 'replace', 'mode': 'owner/mode'}
    for target in ('debian-core', 'dom0'):
        acts = [a for a in plan['files'] if a['target'] == target]
        counts = ', '.join('%d %s' % (sum(1 for a in acts if a['change'] == c), labels[c])
                           for c in ('replace', 'new', 'mode') if any(a['change'] == c for a in acts))
        print('%s: %d to write%s' % (target, len(acts), ' (%s)' % counts if counts else ''))
        for a in acts:
            print('  %-10s %s%s' % (labels[a['change']], a['path'], '/' if a['type'] == 'dir' else ''))
    bins = [b for b in plan['bins'] if b['action'] != 'keep']
    if bins:
        print('~/bin:')
        for b in bins:
            print('  %-10s %s' % (b['action'], b['name']))
    pol = plan['policy']
    if pol['text']:
        print('policy %s:%s' % (pol['path'], ' (new file)' if pol['created'] else ''))
        for change in pol['changes']:
            print('  ' + change)
    if plan['packages']:
        print('packages to install in debian-core: ' + ' '.join(plan['packages']))
    if plan['lq_packages']:
        print('then the same files as Debian packages, so that debian-core knows whose they are, with what they need: '
              + ' '.join(plan['lq_packages']))
    for path in plan['lq_removed']:
        print('  they delete %s, which is from an older release' % path)
    extras = plan.get('extras') or {}
    if extras.get('p11kit'):
        build = extras['p11kit']
        print('p11-kit %s server build to unpack into %s/p11-kit-%s in debian-core: %s (sha256 checked)'
              % (build['version'], P11KIT_ROOT, build['version'], ', '.join(d['name'] for d in build['debs'])))
    if extras.get('og_user'):
        print('debian-core: the onion-grater system user (in group debian-tor) and /etc/onion-grater.d to add')
    for line in extras.get('pending', []):
        print('to download when the upgrade runs (not with --check): ' + line)
    if plan['features']:
        print('features to set: ' + ', '.join('%s %s=1' % tuple(f) for f in plan['features']))
    tk = plan.get('tor_kernel')
    if tk:
        print('Tor unikernel image %s, the kernel of %s:' % (TOR_KERNEL_IMAGE, ', '.join(tk['qubes']) or 'no qube'))
        print('  installed  sha256 %s  %d bytes' % (tk['old_sha256'], tk['old_size']))
        if tk.get('downloaded'):
            print('  pinned     sha256 %s  %d bytes  (%s)' % (tk['new_sha256'], tk['new_size'], tk['src']))
            print('  It is the build MIRAGE_TOR_SHA256 in 2.Network/install.sh pins; any installed build that '
                  'differs, your own too, is replaced.')
        else:
            print('  release    sha256 %s  %d bytes  (%s)' % (tk['new_sha256'], tk['new_size'], tk['src']))
            print('  Any build that differs replaces it, an older one too: compare with sha256sum in the build qube.')
    tkp = plan.get('tor_kernel_pending')
    if tkp:
        print('Tor unikernel image %s, sha256 %s: to be replaced by release %s, sha256 %s, once the upgrade has '
              'downloaded it' % (TOR_KERNEL_IMAGE, tkp['installed'], tkp['release'], tkp['pinned']))
    fw = plan.get('firewall_kernel')
    if fw:
        print('FIREWALL image %s, the kernel of %s:' % (FW_KERNEL_IMAGE, VM['FW_NET']))
        print('  installed  sha256 %s' % fw['installed_sha256'])
        print('  pinned     sha256 %s  (%s)' % (fw['sha256'], fw['url']))
        print('  It is the build MIRAGE_SHA256 in 2.Network/install.sh pins; any installed build that differs, your '
              'own too, is replaced. --rollback brings the installed one back, without network, too.')
        print('  ' + firewall_restart_note())
    print('then run in debian-core: ' + ', '.join(plan['post'] + ['/root/post-install.sh']))
    kept_bins = [b for b in plan['bins'] if b['action'] == 'keep']
    if plan['kept'] or kept_bins or pol['kept'] or pol['missing']:
        print('KEPT AS THEY ARE (compare with the release yourself if you want its changes):')
        for line in plan['kept']:
            print('  ' + line)
        for b in kept_bins:
            print('  ~/bin/%s - not a plain file here; this release\'s version: %s'
                  % (b['name'], os.path.relpath(b['src'], RELEASE)))
        for line in pol['kept']:
            print('  policy rule kept with your action: ' + line)
        for line in pol['missing']:
            print('  policy rule not added: ' + line)
    if plan['prefs']:
        print('Not changed, for your information:')
        for line in plan['prefs']:
            print('  ' + line)
    if plan['skipped']:
        print('Never written by the upgrade:')
        for line in plan['skipped']:
            print('  ' + line)
    for note in plan['notes']:
        print('Note: ' + note)
    print('Every replaced or kept file, line by line: ' + plan['diff'])


# --------------------------------------------------------------- apply ----

def _core_write_script(actions):
    lines = []
    for a in actions:
        dest = '"$R"' + shlex.quote(a['path'])
        owner = shlex.quote('%s:%s' % (a['owner'], a['group']))
        mode = '%04o' % a['mode']
        if a['action'] == 'dir':
            lines.append('mkdir -p %s ; chown %s %s ; chmod %s %s' % (dest, owner, dest, mode, dest))
        elif a['action'] == 'link':
            lines.append('mkdir -p "$(dirname %s)" ; rm -f %s ; ln -s %s %s'
                         % (dest, dest, shlex.quote(a['link']), dest))
        elif a['action'] == 'file':
            if a['path'].startswith('/etc/protect/template.'):
                # so that vm-boot-protect.sh tells the old version in a qube from a file somebody changed there.
                # A file that is new for one qube replaces the one the qube had from template.ALL.
                for_all = '"$R"' + shlex.quote(re.sub(r'template\.[^/]*', 'template.ALL', a['path'], count=1))
                lines.append('OLD=%s ; [ -f "$OLD" ] || OLD=%s\n'
                             'if [ -f "$OLD" ] ; then sha256sum < "$OLD" | cut -d" " -f1 >> "$R/etc/protect/replaced" ; fi'
                             % (dest, for_all))
            lines.append('mkdir -p "$(dirname %s)" ; rm -f %s ; base64 -d > %s <<\'LQ_DATA\'\n%s\nLQ_DATA\n'
                         'chown %s %s ; chmod %s %s' % (dest, dest, dest, a['data'], owner, dest, mode, dest))
    return '\n'.join(lines) + '\n'


def _sudo(*args):
    subprocess.run(('sudo',) + args, check=True)


def install_file(src, dest, mode, owner, group):
    """Install SRC as DEST with sudo, in one rename: the new file is first
    written as a dot file next to DEST (qrexec skips dot files, both as
    policy and as services), so nothing ever reads a half-written DEST."""
    staging = os.path.join(os.path.dirname(dest), '.' + os.path.basename(dest) + '.lq-new')
    _sudo('install', '-T', '-m', mode, '-o', str(owner), '-g', str(group), '--', src, staging)
    try:
        _sudo('mv', '-f', '-T', '--', staging, dest)
    except subprocess.CalledProcessError:
        subprocess.run(['sudo', 'rm', '-f', '--', staging])
        raise


def apply_dom0_files(actions):
    for a in actions:
        # Re-check the allow-list right before writing as root.
        if classify('dom0', a['path']) != 'release' or a['action'] != 'file':
            raise RuntimeError('refusing to write dom0 path %s' % a['path'])
        dest = dom0_path(a['path'])
        if os.path.lexists(dest) and not os.path.isfile(dest):
            raise RuntimeError('%s exists and is not a regular file' % a['path'])
        with tempfile.NamedTemporaryFile(delete=False) as tmp:
            tmp.write(base64.b64decode(a['data']))
        try:
            install_file(tmp.name, dest, '%04o' % a['mode'], a['owner'], a['group'])
        finally:
            os.unlink(tmp.name)
        print('  dom0 %s' % a['path'])


def apply_bins(actions):
    os.makedirs(home_bin(), exist_ok=True)
    for b in actions:
        if b['action'] == 'keep':
            continue
        dest = os.path.join(home_bin(), b['name'])
        shutil.copyfile(b['src'], dest + '.lq-tmp')
        os.chmod(dest + '.lq-tmp', 0o755)
        os.replace(dest + '.lq-tmp', dest)
        print('  ~/bin/%s: %s' % (b['name'], b['action']))


def apply_policy(pol):
    if not pol['text']:
        return
    real = dom0_path(pol['path'])
    current = read_bytes(real) if os.path.lexists(real) else None
    now = None if current is None else hashlib.sha256(current).hexdigest()
    if now != pol['sha_before']:
        print('  policy %s changed since the plan; left as it is' % pol['path'])
        pol['left_out'] += pol['added']
        return
    if not lint_text(pol['text']):
        raise RuntimeError('the edited policy no longer passes qubes-policy-lint')
    owner, group, mode = 0, 0, '0644'
    if current is not None:
        st = os.stat(real)
        owner, group, mode = st.st_uid, st.st_gid, '%04o' % (st.st_mode & 0o7777)
    with tempfile.NamedTemporaryFile('w', delete=False) as tmp:
        tmp.write(pol['text'])
    try:
        install_file(tmp.name, real, mode, owner, group)
    finally:
        os.unlink(tmp.name)
    print('  policy %s updated' % pol['path'])


def cmd_apply(state_path):
    import qubesadmin
    state = load_state(state_path)
    plan = state.get('plan') or die('no plan stored; run plan first')
    step = 'start'
    try:
        step = 'remounting the debian-core root read-write'
        run_in_core('mount -o rw,remount /\n', stream=True)
        if plan['packages']:
            step = 'installing packages in debian-core'
            print('Installing in debian-core: ' + ' '.join(plan['packages']))
            run_in_core('export DEBIAN_FRONTEND=noninteractive\napt-get -q update\n'
                        'apt-get -q -y --no-remove -o Dpkg::Options::=--force-confdef '
                        '-o Dpkg::Options::=--force-confold install %s\n'
                        % ' '.join(shlex.quote(p) for p in plan['packages']), stream=True)
        core = [a for a in plan['files'] if a['target'] == 'debian-core']
        if core:
            step = 'writing files in debian-core'
            print('Writing %d entries in debian-core' % len(core))
            run_in_core(_core_write_script(sorted(core, key=lambda a: (a['action'] != 'dir', a['path']))),
                        stream=True)
        extras = plan.get('extras') or {}
        if extras.get('p11kit') or extras.get('og_user'):
            step = 'unpacking and adding what the installers download, in debian-core'
            run_in_core(_extras_script(extras), stream=True)
        if plan['lq_folders']:
            # The files are there already, so this makes them known to dpkg. Settings that the plan keeps stay (confold);
            # dpkg puts the release's version beside them, which must not get into the qubes
            step = "installing Liteqube's packages in debian-core"
            run_in_core('export DEBIAN_FRONTEND=noninteractive\n' + _debs_script(plan['lq_folders']) +
                        'apt-get -q -y --no-remove --reinstall -o Dpkg::Options::=--force-confdef '
                        '-o Dpkg::Options::=--force-confold install /tmp/liteqube-packages/*.deb\n'
                        'rm -r /tmp/liteqube-packages\n'
                        "find /etc/protect -name '*.dpkg-dist' -delete\n", stream=True)
        step = 'post-install steps in debian-core'
        script = ''.join('if [ -x "$R%s" ] ; then "$R%s" ; fi\n' % (p, p) for p in plan['post'])
        script += 'if [ -x "$R/root/post-install.sh" ] ; then "$R/root/post-install.sh" ; fi\n'
        run_in_core(script, stream=True)
        dom0 = [a for a in plan['files'] if a['target'] == 'dom0']
        if dom0:
            step = 'writing dom0 files'
            apply_dom0_files(dom0)
        if plan['bins']:
            step = 'updating ~/bin scripts'
            apply_bins(plan['bins'])
        step = 'updating the policy'
        apply_policy(plan['policy'])
        save_state(state_path, state)   # with the rules it left out
        if plan['features']:
            step = 'setting features'
            app = qubesadmin.Qubes()
            for name, feat in plan['features']:
                app.domains[name].features[feat] = '1'
                print('  %s %s=1' % (name, feat))
    except Exception as err:
        die('failed while %s: %s' % (step, err), 5)
    print('Applied.')
    if plan.get('tor_kernel'):
        print('Note: the Tor unikernel image is replaced. ' + tor_kernel_restart_note(*tor_kernel_now()))
    if plan.get('firewall_kernel'):
        print('Note: the FIREWALL image is replaced. ' + firewall_restart_note())
    return 0


# ----------------------------------------------- rollback (plan-scoped) ---

def scope_of(state):
    """The dom0 files and features the plan in STATE may change."""
    plan = state.get('plan') or {}
    files = [dom0_path(a['path']) for a in plan.get('files', []) if a['target'] == 'dom0']
    if (plan.get('policy') or {}).get('text'):
        files.append(dom0_path(plan['policy']['path']))
    files += [os.path.join(home_bin(), b['name']) for b in plan.get('bins', []) if b['action'] != 'keep']
    return {'files': sorted(set(files)), 'features': [list(f) for f in plan.get('features', [])]}


def _file_record(path, copy_root=None):
    st = os.lstat(path)
    rec = {'mode': '%04o' % (st.st_mode & 0o7777), 'uid': st.st_uid, 'gid': st.st_gid}
    if os.path.islink(path):
        rec.update(type='link', target=os.readlink(path))
        return rec
    if not os.path.isfile(path):
        rec['type'] = 'other'
        return rec
    data = read_bytes(path)
    if data is None:
        raise RuntimeError('cannot read %s' % path)
    rec.update(type='file', sha256=hashlib.sha256(data).hexdigest())
    if copy_root is not None:
        dest = os.path.join(copy_root, path.lstrip('/'))
        os.makedirs(os.path.dirname(dest), exist_ok=True)
        with open(dest, 'wb') as handle:
            handle.write(data)
    return rec


def _features_now(pairs):
    import qubesadmin
    app = qubesadmin.Qubes()
    names = {vm.name for vm in app.domains}
    out = {}
    for name, feat in pairs:
        if name in names:
            out.setdefault(name, {})[feat] = app.domains[name].features.get(feat)
    return out


def cmd_snapshot(directory, state_path):
    """Write the snapshot to DIR.tmp, then rename: a snapshot either exists
    completely or not at all."""
    scope = scope_of(load_state(state_path))
    tmp = directory.rstrip('/') + '.tmp'
    shutil.rmtree(tmp, ignore_errors=True)
    os.makedirs(tmp)
    files = {}
    for path in scope['files']:
        if os.path.lexists(path):
            files[path] = _file_record(path, os.path.join(tmp, 'files'))
    for name, data in (('scope.json', scope), ('files.json', files),
                       ('features.json', _features_now(scope['features']))):
        with open(os.path.join(tmp, name), 'w') as handle:
            json.dump(data, handle, indent=1, sort_keys=True)
    os.rename(tmp, directory)


# -1 for a name dom0 does not know: the apply could not have installed such a
# file, so its record must never match.
def _uid(name):
    try:
        return int(name) if str(name).isdigit() else pwd.getpwnam(name).pw_uid
    except KeyError:
        return -1


def _gid(name):
    try:
        return int(name) if str(name).isdigit() else grp.getgrnam(name).gr_gid
    except KeyError:
        return -1


def cmd_expected_snapshot(directory, state_path, pre_dir):
    """Write a post-upgrade snapshot from the plan instead of from the
    system: each item in scope as a complete apply leaves it. For when the
    real one is missing (power loss, a killed run). Taken from the system
    later, it would hold your own edits made since, and a rollback would
    revert them; this way only items that still hold exactly what the
    upgrade writes are reverted, and anything else is a conflict."""
    state = load_state(state_path)
    plan = state.get('plan') or {}
    pre = _load_snapshot(pre_dir)
    files = {}
    for a in plan.get('files', []):
        if a['target'] == 'dom0':
            files[dom0_path(a['path'])] = {'type': 'file', 'mode': '%04o' % a['mode'], 'uid': _uid(a['owner']),
                                           'gid': _gid(a['group']), 'sha256': a['sha256']}
    pol = plan.get('policy') or {}
    if pol.get('text'):
        path = dom0_path(pol['path'])
        before = pre['files'].get(path) or {'mode': '0644', 'uid': 0, 'gid': 0}
        files[path] = {'type': 'file', 'mode': before['mode'], 'uid': before['uid'], 'gid': before['gid'],
                       'sha256': hashlib.sha256(pol['text'].encode()).hexdigest()}
    for b in plan.get('bins', []):
        if b['action'] != 'keep':
            files[os.path.join(home_bin(), b['name'])] = {'type': 'file', 'mode': '0755', 'uid': os.getuid(),
                                                          'gid': os.getgid(), 'sha256': b['sha256']}
    features = {}
    for name, feat in plan.get('features', []):
        features.setdefault(name, {})[feat] = '1'
    tmp = directory.rstrip('/') + '.tmp'
    shutil.rmtree(tmp, ignore_errors=True)
    os.makedirs(tmp)
    for name, data in (('scope.json', scope_of(state)), ('files.json', files), ('features.json', features),
                       ('expected', {'from': 'plan'})):
        with open(os.path.join(tmp, name), 'w') as handle:
            json.dump(data, handle, indent=1, sort_keys=True)
    os.rename(tmp, directory)


def _load_snapshot(directory):
    out = {}
    for name in ('scope', 'files', 'features'):
        with open(os.path.join(directory, name + '.json')) as handle:
            out[name] = json.load(handle)
    out['expected'] = os.path.exists(os.path.join(directory, 'expected'))
    return out


def _same(a, b):
    if a is None or b is None:
        return a is b
    return all(a.get(k) == b.get(k) for k in ('type', 'mode', 'uid', 'gid', 'target', 'sha256'))


def _verdict(pre, post, cur, same):
    """None: nothing to do (unchanged by the upgrade, or already reverted).
    'conflict': changed again after the upgrade. 'revert': undo it."""
    if same(pre, post) or same(cur, pre):
        return None
    if not same(cur, post):
        return 'conflict'
    return 'revert'


def plan_rollback(pre, post):
    paths = sorted(set(pre['scope']['files']) | set(post['scope']['files']))
    cur_files = {}
    for path in paths:
        if os.path.lexists(path):
            cur_files[path] = _file_record(path)
    pairs = {tuple(p) for p in pre['scope']['features']} | {tuple(p) for p in post['scope']['features']}
    cur_feats = _features_now(sorted(pairs))
    actions, conflicts = [], []
    why = ('differs from both its state before the upgrade and what the upgrade writes' if post['expected']
           else 'changed again after the upgrade')
    for path in paths:
        p, q, c = pre['files'].get(path), post['files'].get(path), cur_files.get(path)
        verdict = _verdict(p, q, c, _same)
        if verdict == 'conflict' or (verdict == 'revert' and ((p or {}).get('type') == 'other' or
                                                            (c or {}).get('type') == 'other')):
            conflicts.append('%s: %s' % (path, why))
        elif verdict == 'revert':
            actions.append(('file', path, p, ('restore %s' % path) if p else ('delete %s (added by the upgrade)' % path)))
    for name, feat in sorted(pairs):
        p = pre['features'].get(name, {}).get(feat)
        q = post['features'].get(name, {}).get(feat)
        c = cur_feats.get(name, {}).get(feat)
        if name not in cur_feats:
            continue
        verdict = _verdict(p, q, c, lambda a, b: a == b)
        if verdict == 'conflict':
            conflicts.append('%s feature %s: %s' % (name, feat, why))
        elif verdict == 'revert':
            actions.append(('feature', name, feat, p, 'revert %s feature %s: %r -> %s' % (name, feat, c, 'unset' if p is None else repr(p))))
    return actions, conflicts


def apply_rollback(actions, copy_root):
    import qubesadmin
    failed = []
    app = None
    for act in actions:
        try:
            if act[0] == 'file':
                _, path, rec, text = act
                if rec is None:
                    if os.path.lexists(path) and (os.path.islink(path) or os.path.isfile(path)):
                        _sudo('rm', '-f', '--', path)
                elif rec['type'] == 'link':
                    _sudo('ln', '-sfnT', '--', rec['target'], path)
                else:
                    src = os.path.join(copy_root, path.lstrip('/'))
                    if not os.path.isfile(src):
                        raise RuntimeError('saved copy missing: ' + src)
                    install_file(src, path, rec['mode'], rec['uid'], rec['gid'])
            else:
                _, name, feat, value, text = act
                app = app or qubesadmin.Qubes()
                feats = app.domains[name].features
                if value is None:
                    del feats[feat]
                else:
                    feats[feat] = value
            print('  done: ' + act[-1])
        except Exception as err:
            failed.append('%s (%s)' % (act[-1], err))
    return failed


def cmd_changes(pre_dir, post_dir):
    pre, post = _load_snapshot(pre_dir), _load_snapshot(post_dir)
    for path in sorted(set(pre['files']) | set(post['files'])):
        p, q = pre['files'].get(path), post['files'].get(path)
        if not _same(p, q):
            print('%s %s' % ('added' if p is None else 'removed' if q is None else 'changed', path))
    for name in sorted(set(pre['features']) | set(post['features'])):
        for feat in sorted(set(pre['features'].get(name, {})) | set(post['features'].get(name, {}))):
            p, q = pre['features'].get(name, {}).get(feat), post['features'].get(name, {}).get(feat)
            if p != q:
                print('%s feature %s: %s -> %s' % (name, feat, 'unset' if p is None else repr(p),
                                                   'unset' if q is None else repr(q)))


def cmd_rollback(pre_dir, post_dir, apply, force):
    pre, post = _load_snapshot(pre_dir), _load_snapshot(post_dir)
    actions, conflicts = plan_rollback(pre, post)
    for text in conflicts:
        print('conflict: ' + text)
    for act in actions:
        print('will ' + act[-1])
    if not apply:
        return 3 if conflicts else 0
    if conflicts and not force:
        die('conflicts found; nothing changed (rerun with --force to apply the rest)', 3)
    failed = apply_rollback(actions, os.path.join(pre_dir, 'files'))
    for text in failed:
        print('FAILED: ' + text)
    restored = [act[1] for act in actions
                if act[0] == 'file' and not any(f.startswith(act[-1] + ' (') for f in failed)]
    if dom0_path(TOR_KERNEL_IMAGE) in restored:
        print('Note: the Tor unikernel image is restored. ' + tor_kernel_restart_note(*tor_kernel_now()))
    if dom0_path(FW_KERNEL_IMAGE) in restored:
        print('Note: the FIREWALL image is restored. ' + firewall_restart_note())
    return 4 if failed else 0


# --------------------------------------------------------------- volumes --

def cmd_restore_volume(holder_name, vm_name, volume, expected_uuid=None):
    """Copy VOLUME of rollback holder HOLDER back into qube VM.

    The direction is the dangerous part: the other way round would overwrite
    the only pre-upgrade copy. So the source must be a tagged holder recorded
    as belonging to VM, the destination must not be a holder, both must be
    halted, VM must still be the qube the holder was made from, and a volume
    left dirty by a crash must not be restored over (on file-reflink the
    next start would bring the crashed image back)."""
    import qubesadmin
    app = qubesadmin.Qubes()
    holder, vm = app.domains[holder_name], app.domains[vm_name]
    if HOLDER_TAG not in holder.tags:
        die('%s is not a rollback holder (no %s tag)' % (holder_name, HOLDER_TAG))
    if holder.features.get(HOLDER_FEATURE) != vm_name:
        die('%s holds a copy of %r, not of %s' % (holder_name, holder.features.get(HOLDER_FEATURE), vm_name))
    if HOLDER_TAG in vm.tags:
        die('refusing to overwrite %s: it is a rollback holder itself' % vm_name)
    if expected_uuid and str(getattr(vm, 'uuid', '')) != expected_uuid:
        die('%s is not the qube the rollback point was made from (uuid changed)' % vm_name)
    if holder.is_running() or vm.is_running():
        die('%s and %s must both be halted' % (holder_name, vm_name))
    target = vm.volumes[volume]
    pool = app.pools[target.pool]
    if volume_dirty(pool, target) == 'yes':
        die('%s:%s was left dirty by a crash. Start %s and shut it down cleanly, then rerun --rollback.'
            % (vm_name, volume, vm_name))
    try:
        target.clone(holder.volumes[volume])
    except Exception as err:   # qubesadmin.exc.QubesException and friends
        die('qubesd did not restore %s:%s: %s\nIf it says the volume is dirty, start %s, shut it down '
            'cleanly, and rerun --rollback.' % (vm_name, volume, clean(str(err)), vm_name))


def volume_dirty(pool, volume):
    """'yes' if a crashed session of the volume is pending (qubesd would
    resume it at the next start), 'no', or '?' when that cannot be told."""
    try:
        if pool.driver == 'lvm_thin':
            # qubes/storage/lvm.py: is_dirty() is "vid-snap exists"
            proc = subprocess.run(['sudo', 'lvs', '--noheadings', '-o', 'lv_name', volume.vid + '-snap'],
                                  stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            if proc.returncode == 0:
                return 'yes'
            # lvs exits 5 for a missing volume; check the volume itself is found
            proc = subprocess.run(['sudo', 'lvs', '--noheadings', '-o', 'lv_name', volume.vid],
                                  stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            return 'no' if proc.returncode == 0 else '?'
        if pool.driver == 'file-reflink':
            # qubes/storage/reflink.py: is_dirty() is "<dir_path>/<vid>-dirty.img exists"
            path = os.path.join(pool.config['dir_path'], volume.vid + '-dirty.img')
            return 'yes' if subprocess.run(['sudo', 'test', '-e', path]).returncode == 0 else 'no'
    except Exception:
        pass
    return '?'


def cmd_pool_info(vm_name, volume):
    """Pool, driver, data percent used, metadata percent used, free bytes,
    bytes the volume uses, and whether the volume is dirty ('?' for what
    the pool does not say)."""
    import qubesadmin
    app = qubesadmin.Qubes()
    vol = app.domains[vm_name].volumes[volume]
    pool = app.pools[vol.pool]
    data = meta = free = used = '?'
    try:
        if int(pool.size):
            data = '%d' % (int(pool.usage) * 100 // int(pool.size))
            free = '%d' % (int(pool.size) - int(pool.usage))
    except Exception:
        pass
    try:
        details = pool.usage_details
        if int(details.get('metadata_size', 0)):
            meta = '%d' % (int(details['metadata_usage']) * 100 // int(details['metadata_size']))
    except Exception:
        pass
    try:
        used = '%d' % int(vol.usage)
    except Exception:
        pass
    print(pool.name, pool.driver, data, meta, free, used, volume_dirty(pool, vol))


def cmd_usb_users(vm_name):
    """Devices that VM passes to other qubes, one 'class:port -> qube' per
    line. Exit 3 when the devices cannot be listed."""
    import qubesadmin
    try:
        vm = qubesadmin.Qubes().domains[vm_name]
        found = []
        for devclass in ('usb', 'block'):
            for dev in vm.devices[devclass].get_exposed_devices():
                if dev.attachment is not None:
                    found.append('%s:%s -> %s' % (devclass, clean(str(dev.port_id)), dev.attachment.name))
    except Exception as err:
        print('cannot list the devices of %s: %s' % (vm_name, clean(str(err))), file=sys.stderr)
        return 3
    for line in found:
        print(line)
    return 0


def main(argv):
    args = argv[1:]
    cmd = args[0] if args else ''
    if cmd == 'detect' and len(args) == 2:
        cmd_detect(args[1])
        return 0
    if cmd == 'detect-core' and len(args) == 2:
        cmd_detect_core(args[1])
        return 0
    if cmd == 'plan' and len(args) in (2, 3) and args[2:] in ([], ['--fetch']):
        cmd_plan(args[1], fetch=args[2:] == ['--fetch'])
        return 0
    if cmd == 'apply' and len(args) == 2:
        return cmd_apply(args[1])
    if cmd == 'rules-left-out' and len(args) == 2:
        for line in load_state(args[1])['plan']['policy']['left_out']:
            print(line)
        return 0
    if cmd == 'snapshot' and len(args) == 3:
        cmd_snapshot(args[1], args[2])
        return 0
    if cmd == 'expected-snapshot' and len(args) == 4:
        cmd_expected_snapshot(args[1], args[2], args[3])
        return 0
    if cmd == 'changes' and len(args) == 3:
        cmd_changes(args[1], args[2])
        return 0
    if cmd == 'rollback' and len(args) >= 3:
        extra = set(args[3:])
        if not extra <= {'--apply', '--force'}:
            die('unknown option: ' + ' '.join(sorted(extra - {'--apply', '--force'})))
        return cmd_rollback(args[1], args[2], '--apply' in extra, '--force' in extra)
    if cmd == 'restore-volume' and len(args) in (4, 5):
        cmd_restore_volume(args[1], args[2], args[3], args[4] if len(args) == 5 else None)
        return 0
    if cmd == 'pool-info' and len(args) == 3:
        cmd_pool_info(args[1], args[2])
        return 0
    if cmd == 'usb-users' and len(args) == 2:
        return cmd_usb_users(args[1])
    print(__doc__, file=sys.stderr)
    return 2


if __name__ == '__main__':
    sys.exit(main(sys.argv))
