"""Lists the processor of every program file in a folder or package. python check-architecture.py <folder or .msix> <x64|arm64>
Managed files marked "any" fit both. Fails when a file belongs to another processor."""
import collections, io, os, struct, sys, zipfile
NAMES = {0x8664: 'x64', 0xAA64: 'arm64', 0x14C: 'x86'}
def kind(b):
    if b[:2] != b'MZ' or len(b) < 0x100: return None
    pe = struct.unpack_from('<I', b, 0x3C)[0]
    if pe + 0x100 > len(b) or b[pe:pe + 4] != b'PE\0\0': return None
    machine, opt = struct.unpack_from('<H', b, pe + 4)[0], pe + 24; plus = struct.unpack_from('<H', b, opt)[0] == 0x20B
    clr = struct.unpack_from('<I', b, opt + (112 if plus else 96) + 14 * 8)[0]
    # Precompiled managed files name the processor mixed with a system number; for Windows the number is 0.
    return 'any' if clr and machine == 0x14C else NAMES.get(machine, hex(machine))
def files(place):
    if os.path.isfile(place):
        with zipfile.ZipFile(place) as z:
            for n in z.namelist():
                if n.lower().endswith(('.exe', '.dll', '.sys', '.winmd')): yield n, z.read(n)
    else:
        for d, _, names in os.walk(place):
            for n in names:
                if n.lower().endswith(('.exe', '.dll', '.sys', '.winmd')): yield os.path.relpath(os.path.join(d, n), place), open(os.path.join(d, n), 'rb').read()
place, want = sys.argv[1:3]; count = collections.Counter(); wrong = []
for name, data in files(place):
    k = kind(data); count[k] += 1
    if k not in (want, 'any'): wrong.append((name, k))
print(dict(count)); [print('WRONG', n, k) for n, k in wrong]; sys.exit(bool(wrong))
