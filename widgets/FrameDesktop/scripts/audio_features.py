"""Analyze local WASAPI loopback for the five-degree circle."""

import ctypes as ct
import json
import math
import time
import uuid
from collections import deque
from functools import lru_cache

WINDOW = 2048
TRANSIENT_WINDOW = 512
LEVEL_INTERVAL = 0.024


def clamp(value):
    return max(0.0, min(1.0, value))


@lru_cache(maxsize=2)
def fft_plan(size):
    reverse = [0] * size
    for i in range(1, size):
        reverse[i] = (reverse[i >> 1] >> 1) | ((i & 1) * (size >> 1))
    window = [0.5 - 0.5 * math.cos(math.tau * i / (size - 1)) for i in reverse]
    twiddles = [complex(math.cos(-math.tau * i / size), math.sin(-math.tau * i / size))
                for i in range(size // 2)]
    return reverse, window, twiddles


def spectrum(mid, side):
    # Pack the two real signals into one FFT, then recover their summed power.
    size = len(mid)
    reverse, window, twiddles = fft_plan(size)
    bins = [complex(mid[index], side[index]) * weight for index, weight in zip(reverse, window)]
    span = 2
    while span <= size:
        half = span // 2
        stride = size // span
        for offset in range(half):
            weight = twiddles[offset * stride]
            for i in range(offset, size, span):
                other = bins[i + half] * weight
                bins[i], bins[i + half] = bins[i] + other, bins[i] - other
        span *= 2
    return [math.hypot(abs(bins[i]), abs(bins[-i])) / (math.sqrt(2) * size)
            for i in range(size // 2)]


def chroma(bins, rate):
    notes = [0.0] * 12
    spacing = rate / WINDOW
    start = max(2, math.ceil(45 / spacing))
    stop = min(len(bins) - 1, math.floor(2400 / spacing))
    band = bins[start:stop]
    floor = max(max(band) * 0.045, sum(band) / len(band) * 4)
    peaks = []
    for i in range(start, stop):
        left, peak, right = bins[i - 1:i + 2]
        if peak <= floor or peak <= left or peak <= right:
            continue
        a, b, c = (math.log(max(1e-12, value)) for value in (left, peak, right))
        frequency = (i + 0.5 * (a - c) / (a - 2 * b + c)) * spacing
        midi = 69 + 12 * math.log2(frequency / 440)
        note = round(midi)
        tuning = math.cos(math.pi * (midi - note)) ** 2
        notes[note % 12] += peak * tuning / math.sqrt(max(1.0, frequency / 180))
        peaks.append(peak * peak)
    total_power = sum(value * value for value in band)
    return notes if sum(peaks) > 0.16 * total_power and max(notes) > 0 else [0.0] * 12


class Features:
    def __init__(self):
        self.time = 0.0
        self.pitch_age = 1.0
        self.previous = None
        self.novelty = 0.0
        self.last_onset = -1.0
        self.onsets = deque()
        self.rms_peak = 0.08
        self.bass_peak = 0.025
        self.flux = 0.0
        self.notes = [0.0] * 12
        self.silent = 0.0

    def update(self, mid, side, rate, delta):
        self.time += delta
        short_mid = mid[-TRANSIENT_WINDOW:]
        short_side = side[-TRANSIENT_WINDOW:]
        rms = math.sqrt(sum(m * m + s * s for m, s in zip(short_mid, short_side)) / TRANSIENT_WINDOW)
        self.silent = self.silent + delta if rms < 0.002 else 0.0
        if self.silent >= 0.30:
            self.previous = None
            self.novelty = self.flux = 0.0
            self.last_onset = -1.0
            self.onsets.clear()
            self.notes = [0.0] * 12
            self.pitch_age = 1.0
            return {"playing": False, "chroma": self.notes, "bass": 0.0, "activity": 0.0, "onset": 0.0}

        bins = spectrum(short_mid, short_side)
        self.pitch_age += delta
        if self.pitch_age >= 0.064:
            self.notes = chroma(spectrum(mid, side), rate)
            self.pitch_age = 0.0

        spacing = rate / TRANSIENT_WINDOW
        bass_range = slice(math.ceil(32 / spacing), math.ceil(170 / spacing))
        bass = math.sqrt(sum(value * value for value in bins[bass_range]))
        logged = [math.log1p(value * 800) for value in bins[:math.ceil(2400 / spacing)]]
        novelty = 0.0
        if self.previous is not None:
            rises = [max(0.0, value - previous) for value, previous in zip(logged, self.previous)]
            low = rises[bass_range]
            novelty = 0.6 * sum(low) / len(low) + 0.4 * sum(rises) / len(rises)
        threshold = max(0.031, 2.3 * self.novelty)
        onset = 0.0
        if rms >= 0.003 and novelty > threshold and self.time - self.last_onset >= 0.11:
            onset = clamp(novelty / (max(0.035, self.novelty) * 5))
            self.last_onset = self.time
            self.onsets.append(self.time)
        while self.onsets and self.time - self.onsets[0] > 2.5:
            self.onsets.popleft()

        self.previous = logged
        self.novelty += (novelty - self.novelty) * (1 - math.exp(-delta / 0.45))
        instant_flux = clamp(novelty / max(0.075, 3.2 * self.novelty))
        self.flux = max(instant_flux, self.flux * math.exp(-delta / 0.40))
        self.rms_peak = max(0.08, rms, self.rms_peak * math.exp(-delta / 8))
        self.bass_peak = max(0.025, bass, self.bass_peak * math.exp(-delta / 5))

        total = sum(self.notes)
        entropy = -sum((value / total) * math.log(value / total)
                       for value in self.notes if value > 0) / math.log(12)
        onset_density = clamp(len(self.onsets) / 12.5)
        activity = (0.50 * onset_density + 0.20 * self.flux
                    + 0.20 * clamp(rms / self.rms_peak) + 0.10 * entropy)
        return {"playing": True, "chroma": self.notes if rms >= 0.002 else [0.0] * 12,
                "bass": clamp(bass / self.bass_peak), "activity": activity, "onset": onset}


class WaveFormat(ct.Structure):
    _pack_ = 1
    _fields_ = [("tag", ct.c_uint16), ("channels", ct.c_uint16), ("rate", ct.c_uint32),
                ("bytes_per_second", ct.c_uint32), ("alignment", ct.c_uint16),
                ("bits", ct.c_uint16), ("extension_size", ct.c_uint16)]


def guid(value):
    return (ct.c_ubyte * 16).from_buffer_copy(uuid.UUID(value).bytes_le)


def check(status):
    if status < 0:
        raise OSError(f"WASAPI HRESULT 0x{status & 0xffffffff:08x}")


def com_call(interface, slot, result, parameters, *args):
    table = ct.cast(interface, ct.POINTER(ct.POINTER(ct.c_void_p))).contents
    procedure = ct.WINFUNCTYPE(result, ct.c_void_p, *parameters)(table[slot])
    return procedure(interface, *args)


class Loopback:
    def __init__(self):
        self.client = ct.c_void_p()
        self.capture = ct.c_void_p()
        self.enumerator = ct.c_void_p()
        self.device = ct.c_void_p()
        self.mix = ct.c_void_p()
        self.started = False

    def call(self, interface, slot, parameters, *args):
        check(com_call(interface, slot, ct.c_long, parameters, *args))

    def open(self, ole):
        pointer = ct.c_void_p
        dword = ct.c_uint32
        ole.CoCreateInstance.argtypes = [pointer, pointer, dword, pointer, ct.POINTER(pointer)]
        check(ole.CoCreateInstance(guid("BCDE0395-E52F-467C-8E3D-C4579291692E"), None, 23,
                                    guid("A95664D2-9614-4F35-A746-DE8DB63617E6"), ct.byref(self.enumerator)))
        self.call(self.enumerator, 4, [ct.c_int, ct.c_int, ct.POINTER(pointer)], 0, 1, ct.byref(self.device))
        self.call(self.device, 3, [pointer, dword, pointer, ct.POINTER(pointer)],
                  guid("1CB9AD4C-DBFA-4c32-B178-C2F568A703B2"), 23, None, ct.byref(self.client))
        self.call(self.client, 8, [ct.POINTER(pointer)], ct.byref(self.mix))
        self.format = ct.cast(self.mix, ct.POINTER(WaveFormat)).contents
        self.tag = self.format.tag
        if self.tag == 0xfffe:
            self.tag = int.from_bytes(ct.string_at(self.mix.value + 24, 4), "little")
        self.call(self.client, 3, [ct.c_int, dword, ct.c_int64, ct.c_int64, pointer, pointer],
                  0, 0x00020000, 1_000_000, 0, self.mix, None)
        self.call(self.client, 14, [pointer, ct.POINTER(pointer)],
                  guid("C8ADBD64-E71E-48a0-A4DE-185C395CD317"), ct.byref(self.capture))
        self.call(self.client, 10, [])
        self.started = True

    def packets(self):
        dword = ct.c_uint32
        length = dword()
        while True:
            self.call(self.capture, 5, [ct.POINTER(dword)], ct.byref(length))
            if length.value == 0:
                return
            buffer = ct.c_void_p()
            flags = dword()
            self.call(self.capture, 3,
                      [ct.POINTER(ct.c_void_p), ct.POINTER(dword), ct.POINTER(dword), ct.c_void_p, ct.c_void_p],
                      ct.byref(buffer), ct.byref(length), ct.byref(flags), None, None)
            try:
                if flags.value & 2:
                    yield length.value, b""
                else:
                    yield length.value, ct.string_at(buffer, length.value * self.format.alignment)
            finally:
                self.call(self.capture, 4, [dword], length)

    def downmix(self, frames, data):
        if not data:
            return [0.0] * frames, [0.0] * frames
        channels = self.format.channels
        bits = self.format.bits
        size = bits // 8
        if self.tag == 3 and bits == 32:
            values = memoryview(data).cast("f")
            unit = 1
        elif self.tag == 1 and size in (2, 3, 4):
            if size in (2, 4):
                values = memoryview(data).cast("h" if size == 2 else "i")
            else:
                values = [int.from_bytes(data[i:i + size], "little", signed=True)
                          for i in range(0, len(data), size)]
            unit = 1 / (1 << (bits - 1))
        else:
            raise OSError("Unsupported WASAPI mix format")

        offsets = range(0, len(values), channels)
        mid = [sum(values[i:i + channels]) * unit / channels for i in offsets]
        side = [(values[i] - values[i + 1]) * unit * 0.5 for i in offsets] if channels > 1 else [0.0] * frames
        return mid, side


    def close(self, ole):
        if self.started:
            com_call(self.client, 11, ct.c_long, [])
        for interface in (self.capture, self.client, self.device, self.enumerator):
            if interface:
                com_call(interface, 2, ct.c_ulong, [])
        if self.mix:
            ole.CoTaskMemFree(self.mix)


def stream(ole):
    capture = Loopback()
    try:
        capture.open(ole)
        divisor = max(1, round(capture.format.rate / 6000))
        rate = capture.format.rate / divisor
        buffers = [deque(maxlen=WINDOW), deque(maxlen=WINDOW)]
        remainders = [[], []]
        features = Features()
        last = time.monotonic()
        packet_at = last
        idle_sent = False
        buffer_cleared = False
        while True:
            for length, data in capture.packets():
                packet_at = time.monotonic()
                buffer_cleared = False
                mid, side = capture.downmix(length, data)
                for channel, samples in enumerate((mid, side)):
                    current = remainders[channel] + samples
                    retained = len(current) // divisor * divisor
                    buffers[channel].extend(sum(current[i:i + divisor]) / divisor
                                            for i in range(0, retained, divisor))
                    remainders[channel] = current[retained:]
            now = time.monotonic()
            if now - last >= LEVEL_INTERVAL:
                if now - packet_at > 0.12 and not buffer_cleared:
                    for buffer in buffers:
                        buffer.extend([0.0] * WINDOW)
                    buffer_cleared = True
                if len(buffers[0]) == WINDOW:
                    features_data = features.update(list(buffers[0]), list(buffers[1]), rate, now - last)
                    # Preserve every active feature frame, but publish silence only on transition.
                    if features_data["playing"] or not idle_sent:
                        print(json.dumps(features_data, allow_nan=False), flush=True)
                    idle_sent = not features_data["playing"]

                last = now
            time.sleep(0.016 if idle_sent and now - packet_at > 1.0 else 0.008)
    finally:
        capture.close(ole)


def main():
    ole = ct.WinDLL("ole32")
    check(ole.CoInitializeEx(None, 0))
    try:
        while True:
            try:
                stream(ole)
            except OSError as error:
                print(json.dumps({"error": str(error)}), flush=True)
                time.sleep(1)
    except (BrokenPipeError, KeyboardInterrupt):
        return
    finally:
        ole.CoUninitialize()


if __name__ == "__main__":
    main()
