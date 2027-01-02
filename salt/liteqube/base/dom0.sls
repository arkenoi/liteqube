# 1.Base, step 1 in dom0: what the qubes need there, and the template debian-core
{% from 'liteqube/files.jinja' import files with context %}
{% from 'liteqube/qubes.jinja' import lq, qube, rules with context %}

packages for dom0:
  pkg.installed:
    - pkgs: [zenity, parted, gdisk, e2fsprogs]

# The policy file collects the rules of all parts, so it must not be overwritten
{{ files('1.Base', 'dom0', once=[lq.LQ_POLICYFILE]) }}

{{ rules(lq.VM_CORE) }}
{{ rules(lq.VM_XORG) }}
{{ rules(lq.VM_KEYS, [('ConfirmServer', 'dom0')]) }}
{{ rules(lq.VM_DVM, [('SplitXorg', lq.VM_XORG)]) }}
{{ rules(lq.VM_GUI) }}

/home/{{ lq.user }}/bin:
  file.directory:
    - user: {{ lq.user }}
    - group: {{ lq.user }}

{% for command in ['lq-xterm', 'lq-addkey'] %}
/home/{{ lq.user }}/bin/{{ command }}:
  file.managed:
    - source: salt://liteqube/release/1.Base/files/{{ command }}
    - user: {{ lq.user }}
    - group: {{ lq.user }}
    - mode: '0755'
{% endfor %}

{{ lq.VM_BASE }}:
  qvm.template_installed: []

{{ qube(lq.VM_CORE, 1024, 'qvm.clone', [{'source': lq.VM_BASE}]) }}
