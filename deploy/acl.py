#!/usr/bin/env python3
"""Small macOS POSIX ACL helpers that operate on open file descriptors."""

from __future__ import annotations

import ctypes
import errno
import os
import sys


class AclError(RuntimeError):
    pass


if sys.platform == "darwin":
    _libc = ctypes.CDLL("/usr/lib/libSystem.B.dylib", use_errno=True)
    _libc.acl_get_fd.argtypes = [ctypes.c_int]
    _libc.acl_get_fd.restype = ctypes.c_void_p
    _libc.acl_get_entry.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.POINTER(ctypes.c_void_p)]
    _libc.acl_get_entry.restype = ctypes.c_int
    _libc.acl_init.argtypes = [ctypes.c_int]
    _libc.acl_init.restype = ctypes.c_void_p
    _libc.acl_set_fd.argtypes = [ctypes.c_int, ctypes.c_void_p]
    _libc.acl_set_fd.restype = ctypes.c_int
    _libc.acl_free.argtypes = [ctypes.c_void_p]
    _libc.acl_free.restype = ctypes.c_int
    _ACL_FIRST_ENTRY = 0


def has_acl_fd(descriptor: int) -> bool:
    if sys.platform != "darwin":
        return False
    acl = _libc.acl_get_fd(descriptor)
    if not acl:
        error = ctypes.get_errno()
        if error in {errno.ENOENT, errno.EOPNOTSUPP}:
            return False
        raise AclError(f"acl_get_fd failed: errno={error}")
    try:
        entry = ctypes.c_void_p()
        ctypes.set_errno(0)
        result = _libc.acl_get_entry(acl, _ACL_FIRST_ENTRY, ctypes.byref(entry))
        if result == 0:
            return True
        error = ctypes.get_errno()
        if error in {0, errno.EINVAL}:
            return False
        raise AclError(f"acl_get_entry failed: errno={error}")
    finally:
        _libc.acl_free(acl)


def clear_acl_fd(descriptor: int) -> None:
    if sys.platform != "darwin":
        return
    empty = _libc.acl_init(0)
    if not empty:
        raise AclError(f"acl_init failed: errno={ctypes.get_errno()}")
    try:
        if _libc.acl_set_fd(descriptor, empty) != 0:
            raise AclError(f"acl_set_fd failed: errno={ctypes.get_errno()}")
    finally:
        _libc.acl_free(empty)
