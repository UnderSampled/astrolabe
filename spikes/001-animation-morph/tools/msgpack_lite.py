"""Minimal MessagePack reader (build-side only) for inspecting Rete assets.

Rete assets are one MessagePack value per file. This reader covers the types the
Rust serializer emits; it exists so the spike can cross-check its asset-level
vertex correspondence against the source model's original point/UV indices
without building or depending on the (currently dirty) converter source.
"""
import struct


def unpack(data):
    value, offset = _read(data, 0)
    if offset != len(data):
        raise ValueError(f"trailing MessagePack bytes: {len(data) - offset}")
    return value


def _read(data, o):
    b = data[o]
    o += 1
    if b <= 0x7F:
        return b, o
    if 0x80 <= b <= 0x8F:
        return _map(data, o, b & 0x0F)
    if 0x90 <= b <= 0x9F:
        return _array(data, o, b & 0x0F)
    if 0xA0 <= b <= 0xBF:
        n = b & 0x1F
        return data[o:o + n].decode("utf-8", "replace"), o + n
    if b >= 0xE0:
        return b - 0x100, o
    if b == 0xC0:
        return None, o
    if b == 0xC2:
        return False, o
    if b == 0xC3:
        return True, o
    if b in (0xC4, 0xC5, 0xC6):
        size = {0xC4: 1, 0xC5: 2, 0xC6: 4}[b]
        n = int.from_bytes(data[o:o + size], "big")
        o += size
        return bytes(data[o:o + n]), o + n
    if b == 0xCA:
        return struct.unpack_from(">f", data, o)[0], o + 4
    if b == 0xCB:
        return struct.unpack_from(">d", data, o)[0], o + 8
    if b in (0xCC, 0xCD, 0xCE, 0xCF):
        size = 1 << (b - 0xCC)
        return int.from_bytes(data[o:o + size], "big"), o + size
    if b in (0xD0, 0xD1, 0xD2, 0xD3):
        size = 1 << (b - 0xD0)
        return int.from_bytes(data[o:o + size], "big", signed=True), o + size
    if b in (0xD9, 0xDA, 0xDB):
        size = {0xD9: 1, 0xDA: 2, 0xDB: 4}[b]
        n = int.from_bytes(data[o:o + size], "big")
        o += size
        return data[o:o + n].decode("utf-8", "replace"), o + n
    if b in (0xDC, 0xDD):
        size = 2 if b == 0xDC else 4
        n = int.from_bytes(data[o:o + size], "big")
        return _array(data, o + size, n)
    if b in (0xDE, 0xDF):
        size = 2 if b == 0xDE else 4
        n = int.from_bytes(data[o:o + size], "big")
        return _map(data, o + size, n)
    if b in (0xD4, 0xD5, 0xD6, 0xD7, 0xD8, 0xC7, 0xC8, 0xC9):
        if b >= 0xD4:
            n = 1 << (b - 0xD4)
        else:
            size = 1 << (b - 0xC7)
            n = int.from_bytes(data[o:o + size], "big")
            o += size
        return ("ext", data[o], bytes(data[o + 1:o + 1 + n])), o + 1 + n
    raise ValueError(f"unsupported MessagePack byte 0x{b:02x}")


def _array(data, o, n):
    out = []
    for _ in range(n):
        value, o = _read(data, o)
        out.append(value)
    return out, o


def _map(data, o, n):
    out = {}
    for _ in range(n):
        key, o = _read(data, o)
        value, o = _read(data, o)
        out[key if not isinstance(key, list) else tuple(key)] = value
    return out, o
