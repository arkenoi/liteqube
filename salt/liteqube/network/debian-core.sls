# 2.Network, step 1 in debian-core: packages, files and services for the network qubes, and apt through Tor
{% from 'liteqube/files.jinja' import files, packages with context %}
{% set lq = pillar['liteqube'] %}
{% set wifi = lq.NETVM_WIFI == 'True' %}
{% set core_net = 'default.' ~ ('net' if wifi else 'wired') ~ ('-dispvm' if lq.NETVM_DISPOSABLE == 'True' else '-appvm') %}

the root disk is writable:
  cmd.run:
    - name: systemctl is-system-running --wait ; mount / -o remount,rw
    - unless: findmnt -n -o OPTIONS / | grep -q '^rw'
    - failhard: True

# Before the files: some of them belong to debian-tor, and others replace those of a package
packages for the network:
  pkg.installed:
    - pkgs: {{ (packages('2.Network', ['default.first', core_net])
                ~ (' ' ~ lq.FIRMWARE_PACKAGES if wifi) ~ (' ' ~ lq.DEBUG_PACKAGES if lq.NET_DEBUG == 'True')
                ~ (' ' ~ lq.ONION_GRATER_PACKAGES if lq.WHONIX_WORKSTATIONS == 'True')).split() }}
    - failhard: True

# The checksum of the WiFi cards' random addresses belongs to the seed that core-net got when it was new
{{ files('2.Network', 'debian-core', folders=['default.first'] + (['default.fw-linux'] if lq.USE_MIRAGE != 'True' else [])
         + [core_net, 'default.torify'],
         once=[] if lq.network.new else ['/etc/protect/checksum.core-net/bind-dirs/var/lib/NetworkManager/secret_key']) }}

{% for name in lq.firmware if wifi %}
/lib/firmware/{{ name }}:
  file.managed:
    - source: salt://liteqube/release/2.Network/files/Firmware/{{ name }}
{% endfor %}

{% if wifi %}
# Keeps NetworkManager away from the interfaces of other qubes
/usr/lib/qubes/qubes-fix-nm-conf.sh settings:
  cmd.run:
    - name: /usr/lib/qubes/qubes-fix-nm-conf.sh
    - onchanges:
      - file: /usr/lib/qubes/qubes-fix-nm-conf.sh

NetworkManager-dispatcher:
  service.enabled: []
{% endif %}

{% for name in [lq.VM_NET, lq.VM_TOR, lq.VM_UPDATE] %}
name {{ name }}:
  file.append:
    - name: /etc/hosts
    - text: "127.0.1.1       {{ name }}"
{% endfor %}

no directory /etc/network/interfaces.d:
  file.absent:
    - name: /etc/network/interfaces.d
    - unless: test -L /etc/network/interfaces.d

/etc/network/interfaces.d:
  file.symlink:
    - target: /run/interfaces.d

services that only some qubes start:
  service.disabled:
    - names: {{ lq.SERVICES_OFF.split() }}

qubes-firewall:
  service.enabled: []

# Qubes' own list of its repositories stays, with the same repositories at Qubes' onion address
/etc/apt/sources.list.d/qubes-r4.list:
  file.replace:
    - pattern: https://deb\.qubes-os\.org/
    - repl: {{ lq.QUBES_ONION }}
    - backup: False

{% if lq.WHONIX_WORKSTATIONS == 'True' %}
# As in Whonix: a system user that may read Tor's control cookie through group debian-tor
onion-grater:
  user.present:
    - system: True
    - usergroup: True
    - home: /run/onion-grater
    - createhome: False
    - shell: /usr/sbin/nologin
    - groups: [debian-tor]
    - remove_groups: False

{% for url, sha256, path, mode in lq.ONION_GRATER_FILES.split() | batch(4) %}
{{ path }}:
  file.managed:
    - source: salt://liteqube/release/2.Network/files/onion-grater/{{ url.split('/') | last }}
    - source_hash: {{ sha256 }}
    - mode: '{{ mode }}'
    - makedirs: True
{% endfor %}
{% endif %}
