#!/usr/bin/env python3
"""Prüft, ob eine Windows-Exe wirklich die Bilder einer ICO-Datei als Icon trägt.

    python3 tools/icon_pruefen.py build/windows/MongoParty.exe icon.ico

Liest die Icon-Ressourcen aus der Exe und vergleicht sie Byte für Byte. Exit-Code 0 = stimmt.
Godot übernimmt beim Export nur die Größen aus EXPORTED, 24 px lässt es weg.
"""
import struct
import sys

RT_ICON, RT_GROUP_ICON = 3, 14
EXPORTED = {16, 32, 48, 64, 128, 256}


def resources(exe):
    """Alle Ressourcen der Exe: { (Typ, Nummer): Daten }"""
    pe = struct.unpack_from("<I", exe, 0x3C)[0]
    if exe[:2] != b"MZ" or exe[pe:pe + 4] != b"PE\0\0":
        raise ValueError("keine Windows-Exe")
    count, opt_size = struct.unpack_from("<H", exe, pe + 6)[0], struct.unpack_from("<H", exe, pe + 20)[0]
    opt = pe + 24
    dirs = opt + (112 if struct.unpack_from("<H", exe, opt)[0] == 0x20B else 96)
    rsrc = struct.unpack_from("<I", exe, dirs + 2 * 8)[0]
    sections = [struct.unpack_from("<IIII", exe, opt + opt_size + 40 * i + 8) for i in range(count)]

    def at(rva):
        for size, start, raw_size, raw in sections:
            if start <= rva < start + max(size, raw_size):
                return raw + rva - start
        raise ValueError("Ressource zeigt ins Leere")

    base = at(rsrc)
    found = {}

    def walk(offset, path):
        named, ids = struct.unpack_from("<HH", exe, base + offset + 12)
        for i in range(named + ids):
            name, target = struct.unpack_from("<II", exe, base + offset + 16 + 8 * i)
            if target & 0x80000000:
                walk(target & 0x7FFFFFFF, path + [name])
            else:
                rva, size = struct.unpack_from("<II", exe, base + target)
                start = at(rva)
                found[(path[0], path[1])] = exe[start:start + size]

    walk(0, [])
    return found


def main():
    with open(sys.argv[1], "rb") as f:
        res = resources(f.read())
    with open(sys.argv[2], "rb") as f:
        ico = f.read()
    want = {}
    for i in range(struct.unpack_from("<H", ico, 4)[0]):
        width, size, offset = struct.unpack_from("<B7xII", ico, 6 + 16 * i)
        want[width or 256] = ico[offset:offset + size]
    # Windows nimmt die erste Icon-Gruppe der Exe
    groups = [data for (kind, _), data in res.items() if kind == RT_GROUP_ICON]
    have = {}
    for i in range(struct.unpack_from("<H", groups[0], 4)[0] if groups else 0):
        width, number = struct.unpack_from("<B11xH", groups[0], 6 + 14 * i)
        have[width or 256] = res.get((RT_ICON, number))
    if len(groups) == 1 and EXPORTED <= set(have) and all(want.get(w) == data for w, data in have.items()):
        print("Icon stimmt: " + ", ".join(map(str, sorted(have))) + " px")
        return 0
    print("Icon falsch: Exe hat %s px (%d Icon-Gruppen), erwartet %s px mit den Bildern aus %s"
          % (sorted(have), len(groups), sorted(EXPORTED), sys.argv[2]), file=sys.stderr)
    return 1


if __name__ == "__main__":
    sys.exit(main())
