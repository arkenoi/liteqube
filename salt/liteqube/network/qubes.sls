# 2.Network, step 2 in dom0: files, rules, core-net and the firewalls. The old network still runs
{% from 'liteqube/files.jinja' import files with context %}
{% from 'liteqube/qubes.jinja' import lq, qube, no_disks, rules with context %}
{% set mirage = lq.USE_MIRAGE == 'True' %}

# The firewall's image is only installed once, because upgrade.sh replaces it
{{ files('2.Network', 'dom0', folders=['default.first'] + (['default.fw-mirage'] if mirage else [])
         + (['default.tor-mirage'] if lq.USE_MIRAGE_TOR == 'True' else []),
         once=['/var/lib/qubes/vm-kernels/mirage-firewall/vmlinuz']) }}

{% for command in ['lq-connect', 'lq-update'] %}
/home/{{ lq.user }}/bin/{{ command }}:
  file.managed:
    - source: salt://liteqube/release/2.Network/files/{{ command }}
    - user: {{ lq.user }}
    - group: {{ lq.user }}
    - mode: '0755'
{% endfor %}

# This rule differs with the Tor unikernel. Change the one that is there, so that there are not two
rule for liteqube.TorSetAP:
  file.replace:
    - name: {{ lq.LQ_POLICYFILE }}
    - pattern: ^(liteqube\.TorSetAP\t.*\t)allow.*$
    - repl: \g<1>{{ lq.TOR_SET_AP }}
    - backup: False

{{ rules('2.Network') }}
{% if not mirage %}
{{ rules('2.Network', 'rules.fw-linux') }}
{{ rules('2.Network', 'rules.fw-tor-linux') if lq.network.fw_tor }}
{% endif %}
{{ rules('2.Network', 'rules.tor-mirage') if lq.USE_MIRAGE_TOR == 'True' }}

# core-net stays marked as new until step 3 has handed the network over to it
{% set core_net = [{'class': 'DispVM'}, {'template': lq.VM_DVM}] if lq.NETVM_DISPOSABLE == 'True' else
                  [{'class': 'AppVM'}, {'template': lq.VM_CORE}] %}
{{ qube(lq.VM_NET, lq.NET_VM_MEMORY, 'qvm.present', core_net + [{'label': lq.COLOR_WORKERS}],
        prefs={'virt-mode': 'hvm', 'provides-network': True}) }}

{% if mirage %}
{{ qube(lq.VM_FW_BASE, lq.MIRAGE_MEM, 'qvm.present', [{'class': 'TemplateVM'}, {'label': lq.COLOR_TEMPLATE}],
        prefs={'kernel': 'mirage-firewall', 'kernelopts': ''},
        features=['no-default-kernelopts', 'qubes-firewall', 'skip-update']) }}
{{ no_disks(lq.VM_FW_BASE) }}

{{ qube(lq.VM_FW_DVM, lq.MIRAGE_MEM, 'qvm.present',
        [{'class': 'AppVM'}, {'template': lq.VM_FW_BASE}, {'label': lq.COLOR_WORKERS}], prefs={'template-for-dispvms': True}) }}
{{ no_disks(lq.VM_FW_DVM) }}
{% endif %}

{{ qube(lq.VM_FW_NET, lq.MIRAGE_MEM if mirage else lq.FW_VM_MEMORY, 'qvm.present',
        [{'class': 'DispVM'}, {'template': lq.VM_FW_DVM if mirage else lq.VM_DVM}, {'label': lq.COLOR_WORKERS}],
        prefs={'netvm': lq.VM_NET, 'provides-network': True}, prepare=False) }}
