"""Read the primary display's reserved top, right and bottom edges in physical pixels."""

import ctypes
import json
from ctypes import wintypes


class MonitorInfo(ctypes.Structure):
    _fields_ = [
        ("size", wintypes.DWORD),
        ("monitor", wintypes.RECT),
        ("work", wintypes.RECT),
        ("flags", wintypes.DWORD),
    ]


def primary_insets():
    user32 = ctypes.WinDLL("user32", use_last_error=True)
    user32.SetThreadDpiAwarenessContext.argtypes = [wintypes.HANDLE]
    user32.SetThreadDpiAwarenessContext.restype = wintypes.HANDLE
    user32.SetThreadDpiAwarenessContext(ctypes.c_void_p(-4))  # Per-monitor DPI awareness v2.
    user32.MonitorFromPoint.argtypes = [wintypes.POINT, wintypes.DWORD]
    user32.MonitorFromPoint.restype = wintypes.HMONITOR
    user32.GetMonitorInfoW.argtypes = [wintypes.HMONITOR, ctypes.POINTER(MonitorInfo)]
    user32.GetMonitorInfoW.restype = wintypes.BOOL

    monitor = user32.MonitorFromPoint(wintypes.POINT(0, 0), 1)
    info = MonitorInfo(size=ctypes.sizeof(MonitorInfo))
    if not user32.GetMonitorInfoW(monitor, ctypes.byref(info)):
        raise ctypes.WinError(ctypes.get_last_error())
    return {
        "top": info.work.top - info.monitor.top,
        "right": info.monitor.right - info.work.right,
        "bottom": info.monitor.bottom - info.work.bottom,
    }


if __name__ == "__main__":
    print(json.dumps(primary_insets()))
