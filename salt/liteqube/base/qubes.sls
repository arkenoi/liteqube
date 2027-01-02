# 1.Base, step 3 in dom0: the qubes based on debian-core, and the template gui-core
{% from 'liteqube/qubes.jinja' import lq, qube, first_start with context %}

{{ first_start(lq.VM_CORE, shrink='vm_resize_private "${VM_CORE}" "${PRIVATE_DISK_MB}" ; vm_resize_root "${VM_CORE}" "${ROOT_DISK_MB}"') }}

{{ qube(lq.VM_DVM, lq.VM_DVM_MEMORY, 'qvm.present',
        [{'class': 'AppVM'}, {'template': lq.VM_CORE}, {'label': lq.COLOR_WORKERS}], prefs=[{'template-for-dispvms': True}]) }}
{{ first_start(lq.VM_DVM, disposables=True, shrink='vm_resize_private "${VM_DVM}" "${PRIVATE_DISK_MB}"') }}

{{ qube(lq.VM_XORG, lq.VM_XORG_MEMORY, 'qvm.present',
        [{'class': 'DispVM'}, {'template': lq.VM_DVM}, {'label': lq.COLOR_WORKERS}], prepare=False) }}

{{ qube(lq.VM_KEYS, lq.VM_KEYS_MEMORY, 'qvm.present',
        [{'class': 'AppVM'}, {'template': lq.VM_CORE}, {'label': lq.COLOR_WORKERS}]) }}
{{ first_start(lq.VM_KEYS, shrink='vm_resize_private "${VM_KEYS}" "${PRIVATE_DISK_MB}"') }}

{{ qube(lq.VM_GUI, lq.VM_GUI_MEMORY, 'qvm.clone', [{'source': lq.VM_CORE}, {'flags': ['shutdown']}]) }}
