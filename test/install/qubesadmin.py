"""Stands in for dom0's Python module qubesadmin in the rehearsal (see run.sh), as far as upgrade.sh needs it.

A qube is a directory in /qubes with one file for each property, as in dom0-commands."""
import os
import subprocess

ROOT = '/qubes'


def _read(path):
    try:
        with open(path) as handle:
            return handle.read().strip()
    except OSError:
        return None


class _Features:
    def __init__(self, name):
        self._base = '%s/%s/feature-' % (ROOT, name)

    def get(self, key, default=None):
        value = _read(self._base + key)
        return default if value is None else value

    def __setitem__(self, key, value):
        subprocess.run(['sudo', 'tee', self._base + key], input=str(value).encode(), stdout=subprocess.DEVNULL, check=True)

    def __delitem__(self, key):
        subprocess.run(['sudo', 'rm', self._base + key], check=True)


class _Volume:
    pool, usage = 'vm-pool', 2 ** 30

    def __init__(self, name, volume):
        self.name, self.volume, self.vid = name, volume, 'vm-%s-%s' % (name, volume)

    def clone(self, source):
        if self.volume != 'root':       # part of the same image here
            return
        subprocess.run(['sudo', 'docker', 'rm', '--force', 'lq-' + self.name], stdout=subprocess.DEVNULL, check=False)
        subprocess.run(['sudo', 'docker', 'tag', 'lq-' + source.name, 'lq-' + self.name], check=True)
        subprocess.run(['sudo', 'rm', '-f', '%s/%s/changed' % (ROOT, self.name)], check=True)


class _Devices:
    def get_exposed_devices(self):
        return []


class _Qube:
    def __init__(self, name):
        self.name = name
        self.features = _Features(name)
        self.volumes = {v: _Volume(name, v) for v in ('root', 'private')}
        self.devices = {'usb': _Devices(), 'block': _Devices()}

    def __str__(self):
        return self.name

    @property
    def klass(self):
        return _read('%s/%s/class' % (ROOT, self.name))

    @property
    def tags(self):
        return set((_read('%s/%s/tags' % (ROOT, self.name)) or '').split())

    def is_running(self):
        return os.path.exists('%s/%s/running' % (ROOT, self.name))

    def __getattr__(self, prop):
        value = _read('%s/%s/%s' % (ROOT, self.name, prop))
        if prop in ('netvm', 'template') and value:
            return _Qube(value)
        if prop == 'memory':
            return int(value or 400)
        if prop in ('netvm', 'kernel', 'virt_mode'):
            return value or None
        if prop == 'ip':
            return '10.137.0.99'
        if prop == 'uuid':
            return 'uuid-of-' + self.name
        raise AttributeError(prop)


class _Dom0:
    name, klass, tags, features = 'dom0', 'AdminVM', set(), {}

    def __str__(self):
        return 'dom0'


class _Domains:
    def __iter__(self):
        return iter([_Dom0()] + [_Qube(n) for n in sorted(os.listdir(ROOT))])

    def __contains__(self, name):
        return os.path.isdir('%s/%s' % (ROOT, name))

    def __getitem__(self, name):
        if name not in self:
            raise KeyError(name)
        return _Qube(name)


class _Pool:
    name, driver, config = 'vm-pool', 'file-reflink', {'dir_path': '/var/lib/qubes'}
    size, usage, usage_details = 10 ** 12, 10 ** 11, {}


class Qubes:
    def __init__(self):
        self.domains = _Domains()
        self.pools = {'vm-pool': _Pool()}
