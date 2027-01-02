class QubesException(Exception):
    pass


class QubesVMNotStartedError(QubesException):
    pass


class QubesDaemonNoResponseError(QubesException):
    pass


class DeviceAlreadyAssigned(QubesException):
    pass
