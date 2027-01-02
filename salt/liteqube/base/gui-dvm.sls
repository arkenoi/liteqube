# 1.Base, step 5 in dom0: the disposables with windows, based on gui-core
{% from 'liteqube/qubes.jinja' import lq, qube, first_start with context %}

{{ first_start(lq.VM_GUI) }}

{{ qube(lq.VM_GUI_DVM, lq.VM_GUI_DVM_MEMORY, 'qvm.present',
        [{'class': 'AppVM'}, {'template': lq.VM_GUI}, {'label': lq.COLOR_WORKERS}], prefs=[{'template-for-dispvms': True}]) }}
{{ first_start(lq.VM_GUI_DVM, disposables=True) }}

{% if lq.TERMINALS_READY != '0' %}
terminals ready:
  qvm.features:
    - name: {{ lq.VM_GUI_DVM }}
    - set:
      - preload-dispvm-max: '{{ lq.TERMINALS_READY }}'
{% endif %}
