# 1.Base, step 2 in debian-core: its files and packages
{% from 'liteqube/files.jinja' import files with context %}
{% set lq = pillar['liteqube'] %}

# At its start debian-core checks its disk, and then makes it writable. Wait for that
the root disk is writable:
  cmd.run:
    - name: systemctl is-system-running --wait ; mount / -o remount,rw
    - unless: findmnt -n -o OPTIONS / | grep -q '^rw'
    - failhard: True

# Only while debian-core is new: later on, Qubes Update does this. It has to come before the files, because one of them
# makes /var/log/xen a link to /tmp, and the packages of Xen change its rights
{% if lq.new %}
all packages are up to date:
  pkg.uptodate:
    - refresh: True
    - dist_upgrade: True
    - failhard: True
{% endif %}

{{ files('1.Base', 'debian-core') }}

{% for name in [lq.VM_CORE, lq.VM_DVM, lq.VM_XORG, lq.VM_KEYS] %}
name {{ name }}:
  file.append:
    - name: /etc/hosts
    - text: "127.0.1.1       {{ name }}"
{% endfor %}

# Qubes' own list of its repositories stays, with those for testing switched on
/etc/apt/sources.list.d/qubes-r4.list:
  file.uncomment:
    - regex: deb .*https:.*testing main
    - backup: False

qubes:
  group.present:
    - addusers: [user]

{% for path in ['/home.orig', '/usr/local.orig', '/lost+found'] %}
{{ path }}:
  file.absent: []
{% endfor %}

{% set needed = ['socat', 'stterm', 'fonts-terminus-otb', 'kmod', 'localepurge', 'parted', 'qubes-vm-dependencies',
                 'netcat-openbsd', 'openssh-client', 'ca-certificates', 'x11-utils', 'dbus-user-session',
                 'qubes-core-agent-passwordless-root', lq.DEFAULT_EDITOR_PKG] %}
packages that debian-core needs:
  pkg.installed:
    - pkgs: {{ needed }}
    - failhard: True

# Only once: later on, another part of Liteqube or you may need one of them
{% if lq.new %}
{% import_text 'liteqube/release/1.Base/packages-removed' as removed %}
packages that debian-core does not need:
  pkg.removed:
    - pkgs: {{ removed.split() | reject('equalto', lq.DEFAULT_EDITOR_PKG) | list }}
    - failhard: True

stand-in for the C preprocessor:
  cmd.script:
    - source: salt://liteqube/release/1.Base/no-cpp.sh
    - cwd: /root      # not in /tmp, programs do not run there
    - failhard: True

dbus-x11:
  pkg.purged: []

# Salt leaves a package alone that is there already. If it only came along with another one, apt would remove it below
apt-mark manual {{ needed | join(' ') }}:
  cmd.run: []

packages that nothing needs any more:
  module.run:
    - pkg.autoremove:
      - purge: True
{% endif %}

# This directory goes together with cron, but Qubes still mounts it from /rw when a qube starts. The root disk is
# read-only then. If the directory is missing, Qubes mounts none of those after it either, such as the WiFi connections
# of core-net.
/var/spool/cron/crontabs:
  file.directory:
    - makedirs: True

liteqube-vm-template:
  service.enabled: []
