# 2.Network, step 3 in dom0: core-net takes over the network card, and Tor and updates go through Liteqube's qubes
{% from 'liteqube/qubes.jinja' import lq, qube, first_start, no_disks, ready with context %}
{% set net = lq.network %}

# Only once: what belongs to Qubes OS or to your own qubes. Later on it is yours
{% if net.new %}
{% for name in net.old_qubes %}
{{ name }} is off:
  qvm.shutdown:
    - name: {{ name }}
    - flags: [force, wait]
    - failhard: True

{{ name }} does not start by itself:
  qvm.prefs:
    - name: {{ name }}
    - autostart: '*default*'
{% endfor %}
{% endif %}

{% if net.cards %}
network cards for {{ lq.VM_NET }}:
  qvm.devices:
    - name: {{ lq.VM_NET }}
    - attach:
{% for card in net.cards %}
      - pci:{{ card }}: {{ [{'no-strict-reset': 'true'}] if lq.NET_NO_STRICT_RESET == 'True' else [] }}
{% endfor %}
    - failhard: True
{% endif %}

{{ lq.VM_NET }} starts with the computer:
  qvm.prefs:
    - name: {{ lq.VM_NET }}
    - autostart: True

{{ first_start(lq.VM_NET, shrink='vm_resize_private "${VM_NET}" "${PRIVATE_DISK_MB}"', more=True) if lq.NETVM_DISPOSABLE != 'True' }}

{{ qube(lq.VM_TOR, lq.TOR_VM_MEMORY, 'qvm.present',
        [{'class': 'AppVM'}, {'template': lq.VM_CORE}, {'label': lq.COLOR_WORKERS}],
        prefs={'netvm': lq.VM_FW_NET, 'provides-network': True}) }}
{{ first_start(lq.VM_TOR, shrink='vm_resize_private "${VM_TOR}" "${PRIVATE_DISK_MB}"') }}

{% if lq.USE_MIRAGE_TOR == 'True' %}
# The Tor unikernel. Its kernelopts may hold a guard that you have chosen, so they are only set when it is made
{{ qube(lq.VM_TOR_U, lq.MIRAGE_TOR_MEM, 'qvm.present', [{'class': 'StandaloneVM'}, {'label': lq.COLOR_WORKERS}],
        prefs={'kernel': 'mirage-tor', 'netvm': lq.VM_FW_NET, 'provides-network': True},
        features=['no-default-kernelopts', 'skip-update']) }}
no options for the kernel of {{ lq.VM_TOR_U }}:
  qvm.prefs:
    - name: {{ lq.VM_TOR_U }}
    - kernelopts: ''
    - onlyif: qvm-features {{ lq.VM_TOR_U }} liteqube-new
{{ no_disks(lq.VM_TOR_U) }}
{% endif %}

{% if net.fw_tor %}
{% set mirage = lq.USE_MIRAGE == 'True' %}
{{ qube(lq.VM_FW_TOR, lq.MIRAGE_MEM if mirage else lq.FW_VM_MEMORY, 'qvm.present',
        [{'class': 'DispVM'}, {'template': lq.VM_FW_DVM if mirage else lq.VM_DVM}, {'label': lq.COLOR_WORKERS}],
        prefs={'netvm': net.tor, 'provides-network': True}, prepare=False) }}
{% endif %}

# It provides network so that Qubes Global Config accepts it
{{ qube(lq.VM_UPDATE, 4096, 'qvm.present',
        [{'class': 'DispVM'}, {'template': lq.VM_DVM}, {'label': lq.COLOR_WORKERS}],
        prefs={'netvm': net.tor, 'provides-network': True, 'vcpus': 2}, prepare=False) }}

{% if net.new %}
/etc/qubes/policy.d/50-config-updates.policy:
  file.managed:
    - contents:
      - "qubes.UpdatesProxy\t*\t@tag:whonix-updatevm\t@default\tallow target={{ lq.VM_UPDATE }}"
      - "qubes.UpdatesProxy\t*\t@type:TemplateVM\t@default\tallow target={{ lq.VM_UPDATE }}"

{% for setting, name in {'default_netvm': lq.VM_FW_NET, 'updatevm': lq.VM_UPDATE, 'clockvm': lq.VM_TOR}.items() %}
{{ setting }} is {{ name }}:
  cmd.run:
    - name: qubes-prefs --quiet --set {{ setting }} {{ name }}
    - unless: test "$(qubes-prefs --get {{ setting }})" = {{ name }}
{% endfor %}

# Qubes' file has the onion address of each repository too, as a comment: that one counts from now on
{% for pattern, repl in {'^metalink = https://yum\.qubes-os\.org/': '#\g<0>',
                         '^#(baseurl = http://yum\.[a-z0-9]*\.onion/)': '\g<1>'}.items() %}
dom0 gets its updates from an onion address, {{ loop.index }}:
  file.replace:
    - name: /etc/yum.repos.d/qubes-dom0.repo
    - pattern: '{{ pattern }}'
    - repl: '{{ repl }}'
    - backup: False
{% endfor %}

{% for name in net.whonix_templates %}
{{ name }} accepts {{ lq.VM_UPDATE }}:
  qvm.service:
    - name: {{ name }}
    - enable: [skip-torified-updates-proxy-check]
{% endfor %}
{% endif %}

# dom0's dnf talks to Tor itself. The address is that of the qube with Tor: core-tor, or the unikernel's
proxy for dom0:
  cmd.run:
    - name: >-
        sed -i -E '/^proxy=socks5h:\/\/[0-9.]+:9050$/d' /etc/dnf/dnf.conf ;
        echo "proxy=socks5h://$(qvm-prefs {{ net.tor }} ip):9050" >> /etc/dnf/dnf.conf
    - unless: grep -qxF "proxy=socks5h://$(qvm-prefs {{ net.tor }} ip):9050" /etc/dnf/dnf.conf

{% if net.new %}
{% set workstations = net.workstations if lq.WHONIX_WORKSTATIONS == 'True' else [] %}
{# a workstation that runs can only move to a qube that runs, too #}
{% for name in [lq.VM_NET, lq.VM_FW_NET] + ([lq.VM_TOR] if workstations else []) %}
{{ name }} runs:
  qvm.start:
    - name: {{ name }}
    - failhard: True
{% endfor %}

{% for name in workstations %}
{{ name }} moves from {{ lq.SYS_WHONIX }} to {{ lq.VM_TOR }}:
  qvm.prefs:
    - name: {{ name }}
    - netvm: {{ lq.VM_TOR }}
{% endfor %}

{{ ready(lq.VM_NET) }}
{% endif %}
