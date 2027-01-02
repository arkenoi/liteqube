# 1.Base, step 4 in gui-core: what it has in addition to debian-core
{% from 'liteqube/files.jinja' import files, packages with context %}
{% set lq = pillar['liteqube'] %}

the root disk is writable:
  cmd.run:
    - name: systemctl is-system-running --wait ; mount / -o remount,rw
    - unless: findmnt -n -o OPTIONS / | grep -q '^rw'
    - failhard: True

{% if lq.new %}
files of other qubes are gone:
  cmd.script:
    - source: salt://liteqube/release/1.Base/forget-qubes.sh
    - cwd: /root      # not in /tmp, programs do not run there
    - failhard: True
{% endif %}

{{ files('1.Base', 'gui-core', folders=['default.gui']) }}

# After each change apt runs /root/post-install.sh, which switches off what debian-core doesn't need. In gui-core it
# leaves the GUI agent on, because template.gui-dvm is there
packages that gui-core needs:
  pkg.installed:
    - pkgs: {{ packages('1.Base', ['default.gui']).split() }}
    - refresh: {{ lq.new }}

qubes-gui-agent:
  service.enabled: []

{% for name in [lq.VM_GUI, lq.VM_GUI_DVM] %}
name {{ name }}:
  file.append:
    - name: /etc/hosts
    - text: "127.0.1.1       {{ name }}"
{% endfor %}
