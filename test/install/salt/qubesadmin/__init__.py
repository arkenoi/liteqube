"""Stands in for dom0's library qubesadmin in the rehearsal with Salt, as far as Qubes' Salt modules use it. The qubes
are the same directories in /qubes, and containers, that ../../dom0-commands works with."""
import os
import subprocess

from . import device_protocol, exc

QUBES = '/qubes'
NO_TEXT = ('netvm', 'audiovm', 'guivm', 'template')


def call(*command, **options):
    return subprocess.run(command, check=True, **options)


class Features:
    def __init__(self, name):
        self.path = '%s/%s/feature-' % (QUBES, name)

    def get(self, name, default=None):
        try:
            with open(self.path + name) as file:
                return file.read().rstrip('\n')
        except FileNotFoundError:
            return default

    def items(self):
        folder, start = os.path.split(self.path)
        return [(name[len(start):], self.get(name[len(start):])) for name in os.listdir(folder)
                if name.startswith(start)]

    def __setitem__(self, name, value):
        with open(self.path + name, 'w') as file:
            file.write('%s\n' % ('1' if value is True else value or ''))

    def __delitem__(self, name):
        os.unlink(self.path + name)


class Cards:
    """The PCI devices of a qube, from the list that qvm-pci works with"""

    def __init__(self, app, name):
        self.app, self.name = app, name

    def get_assigned_devices(self, required_only=False):
        with open('/qubes.pci') as file:
            cards = [line.split()[0] for line in file if line.split()[-1] == self.name]
        return [device_protocol.DeviceAssignment(self.app.domains[qube], port)
                for qube, port in (card.split(':') for card in cards)]

    def assign(self, card):
        call('qvm-pci', 'attach', self.name, '%s:%s' % (card.backend_domain, card.port_id))


class Qube:
    """Properties are read and written with qvm-prefs, so that it can refuse the same things"""
    qid = 1

    def __init__(self, app, name):
        self.__dict__.update(app=app, name=name, features=Features(name), devices={'pci': Cards(app, name)})

    def __str__(self):
        return self.name

    @property
    def klass(self):
        with open('%s/%s/class' % (QUBES, self.name)) as file:
            return file.read().strip()

    @property
    def tags(self):
        try:
            with open('%s/%s/tags' % (QUBES, self.name)) as file:
                return set(file.read().split())
        except FileNotFoundError:
            return set()

    @property
    def ip(self):
        return subprocess.check_output(['qvm-prefs', self.name, 'ip'], text=True).strip()

    def property_is_default(self, name):
        return not os.path.exists('%s/%s/%s' % (QUBES, self.name, name))

    def __getattr__(self, name):
        if name == 'management_dispvm':
            return self.app.domains['default-mgmt-dvm']
        if self.property_is_default(name):
            raise AttributeError(name)
        with open('%s/%s/%s' % (QUBES, self.name, name)) as file:
            value = file.read().strip()
        if name in NO_TEXT:
            return self.app.domains[value] if value else None
        return {'True': True, 'False': False}.get(value, int(value) if value.isdigit() else value)

    def __setattr__(self, name, value):
        call('qvm-prefs', self.name, name, '' if value is None else str(value))

    def __delattr__(self, name):
        call('qvm-prefs', '--default', self.name, name)

    def is_running(self):
        return os.path.exists('%s/%s/running' % (QUBES, self.name))

    def get_power_state(self):
        return 'Running' if self.is_running() else 'Halted'

    def shutdown(self):
        call('qvm-shutdown', self.name)


class Dom0(Qube):
    qid = 0
    klass = 'AdminVM'
    devices = {'pci': []}

    def __init__(self, app, name):
        self.__dict__.update(app=app, name=name, features={}, tags=set())

    def property_is_default(self, name):
        return True


class ManagementQube:
    """The disposable in which qubesctl runs salt-ssh for a template: the container lq-mgmt"""

    def __init__(self, name):
        self.name = name
        self.features = {}

    def is_running(self):
        return False

    def start(self):
        call('docker', 'start', 'lq-mgmt', stdout=subprocess.DEVNULL)

    def kill(self):
        call('docker', 'stop', '--time', '0', 'lq-mgmt', stdout=subprocess.DEVNULL)

    def run_service(self, service, user=None, localcmd=None):
        pipes = {'stdin': subprocess.PIPE, 'stdout': subprocess.PIPE, 'stderr': subprocess.PIPE}
        if service == 'qubes.Filecopy':
            folder = localcmd.split()[-1]
            return subprocess.Popen('docker exec lq-mgmt sh -c "rm -rf /home/user/QubesIncoming ; mkdir -p '
                                    '/home/user/QubesIncoming/dom0" && docker cp -q %s lq-mgmt:/home/user/'
                                    'QubesIncoming/dom0/' % folder, shell=True, **pipes)
        command = {'qubes.VMRootShell': '/bin/bash', 'qubes.SaltLinuxVM': '/etc/qubes-rpc/qubes.SaltLinuxVM'}[service]
        return subprocess.Popen(['docker', 'exec', '-i', 'lq-mgmt', command], **pipes)


class Domains(dict):
    """Made anew at each look, because qubes come and go"""

    def __init__(self, app):
        super().__init__({name: Qube(app, name) for name in sorted(os.listdir(QUBES))})
        self['dom0'] = Dom0(app, 'dom0')

    def __iter__(self):
        return iter(self.values())


class Qubes:
    @property
    def domains(self):
        return Domains(self)

    def add_new_vm(self, klass, template, label, name):
        return ManagementQube(name)
