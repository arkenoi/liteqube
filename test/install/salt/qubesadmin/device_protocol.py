class DeviceAssignment:
    def __init__(self, backend_domain, port_id, devclass='pci', mode='required', options=None):
        self.backend_domain, self.port_id, self.options = backend_domain, port_id, options or {}

    new = classmethod(lambda cls, **settings: cls(**settings))
