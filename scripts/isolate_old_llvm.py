#!/usr/bin/env python3
"""Isolate the embedded LLVM 14 frameworks from ToolchainKit (Swift 6.4).

Studio loads libLLVM (needed framework, at launch) plus clang/lld, and
dlopens ToolchainKit for Swift builds. The two LLVM generations export
tens of thousands of identically named symbols, including ~1,400 weak
(coalesced) definitions and dozens of strong-over-weak collisions.
dyld coalesces weak definitions process-wide, first loaded image wins,
so ToolchainKit's frontend binds parts of itself to LLVM 14 code with
incompatible ABI and crashes at the start of compilation on device
(builds 69/70, ~55%). Appwright works because it loads ToolchainKit
alone.

Fix: rename the old frameworks' symbol namespace in place, same length
(llvm->llvn, clang->clanf, lld->llc, LLVM->LLVN, Clang->Clanf) in
  * the LC_SYMTAB string table,
  * the chained-fixups import symbol pool,
  * a rebuilt LC_DYLD_EXPORTS_TRIE (labels fragment names, so a byte
    replace there is not enough),
so no exported or weak symbol name can collide with ToolchainKit.
Import names that resolve to system libraries are untouched in
practice: the old frameworks import no llvm/clang/lld symbols from
system images (verified against the shipped binaries); every such
import resolves to libLLVM/clang/lld themselves, which are renamed
consistently. Callers that dlsym old-LLVM entries use the renamed
names (see App/main.m).
"""
import pathlib
import struct
import sys

RENAMES = [(b"llvm", b"llvn"), (b"clang", b"clanf"), (b"lld", b"llc"),
           (b"LLVM", b"LLVN"), (b"Clang", b"Clanf"),
           # Remaining identically named exports without those substrings
           # (verified against the shipped build-70 binaries).
           (b"LiveDebugValues", b"LiveDebugValuez"),
           (b"PreservedCFGCheckerAnalysis", b"PreservedCFGCheckerAnalysiz"),
           (b"3ICF", b"3ICG"),
           (b"RematWeight", b"RematWeighu"), (b"CopyWeight", b"CopyWeighu"),
           (b"LoadWeight", b"LoadWeighu"), (b"StoreWeight", b"StoreWeighu"),
           (b"EnableAArch64ELFLocalDynamicTLSGeneration",
            b"EnabIeAArch64ELFLocalDynamicTLSGeneration"),
           (b"EnableHomogeneousPrologEpilog", b"EnabIeHomogeneousPrologEpilog"),
           (b"MachineRegionInfoPassID", b"MachineRegionInfoPassIE"),
           (b"MemOPOptMemcmpBcmp", b"MemOPOptMemcmpBcmo"),
           (b"ScalePartialSampleProfileWorkingSetSize",
            b"ScalePartialSampleProfileWorkingSetSizf"),
           (b"getGatherVecOpcode", b"getGatherVecOpcodf"),
           (b"getNonFlagSettingVariant", b"getNonFlagSettingVarianu"),
           (b"getSignExtendedGatherOpcode", b"getSignExtendedGatherOpcodf"),
           (b"__jit_debug", b"__jit_debuh")]


def rename_bytes(data: bytes) -> bytes:
    for old, new in RENAMES:
        data = data.replace(old, new)
    return data


def rename_name(name: str) -> str:
    for old, new in RENAMES:
        name = name.replace(old.decode(), new.decode())
    return name


def uleb(data, pos):
    result = shift = 0
    while True:
        byte = data[pos]
        pos += 1
        result |= (byte & 0x7F) << shift
        if not byte & 0x80:
            return result, pos
        shift += 7


def parse_export_trie(data, base, size):
    entries = {}

    def walk(pos, prefix):
        term, pos = uleb(data, pos)
        if term:
            entries[prefix] = data[pos:pos + term]
            pos += term
        children = data[pos]
        pos += 1
        for _ in range(children):
            end = data.index(b"\x00", pos)
            label = data[pos:end].decode()
            pos = end + 1
            child, pos = uleb(data, pos)
            walk(base + child, prefix + label)

    walk(base, "")
    return entries


def build_export_trie(entries):
    """entries: {name: terminal_bytes}. Returns trie bytes."""
    # Build a prefix tree, compressing single-child chains.
    class Node:
        __slots__ = ("terminal", "children")

        def __init__(self):
            self.terminal = None
            self.children = {}

    root = Node()
    for name, terminal in entries.items():
        node = root
        for ch in name:
            node = node.children.setdefault(ch, Node())
        node.terminal = terminal

    def compress(node):
        # Merge chains: child label becomes multi-char when possible.
        merged = {}
        for ch, child in node.children.items():
            label = ch
            while child.terminal is None and len(child.children) == 1:
                (next_ch, next_child), = child.children.items()
                label += next_ch
                child = next_child
            merged[label] = compress(child)
        node.children = merged
        return node

    root = compress(root)

    def uleb_bytes(value):
        out = bytearray()
        while True:
            byte = value & 0x7F
            value >>= 7
            if value:
                out.append(byte | 0x80)
            else:
                out.append(byte)
                return bytes(out)

    # Serialize bottom-up with placeholder offsets, iterating until
    # offsets stabilize (uleb widths can grow).
    order = []

    def collect(node):
        order.append(node)
        for child in node.children.values():
            collect(child)

    collect(root)
    offsets = {id(node): 0 for node in order}
    for _ in range(16):
        pos = 0
        blobs = {}
        for node in order:
            blob = bytearray()
            if node.terminal is None:
                blob += uleb_bytes(0)
            else:
                blob += uleb_bytes(len(node.terminal))
                blob += node.terminal
            blob.append(len(node.children))
            for label, child in sorted(node.children.items()):
                blob += label.encode() + b"\x00"
                blob += uleb_bytes(offsets[id(child)])
            blobs[id(node)] = bytes(blob)
            offsets[id(node)] = pos
            pos += len(blob)
        # Recompute with fresh offsets; stable when sizes stop changing.
        total = pos
        pos = 0
        stable = True
        for node in order:
            if offsets[id(node)] != pos:
                stable = False
            blob = bytearray()
            if node.terminal is None:
                blob += uleb_bytes(0)
            else:
                blob += uleb_bytes(len(node.terminal))
                blob += node.terminal
            blob.append(len(node.children))
            for label, child in sorted(node.children.items()):
                blob += label.encode() + b"\x00"
                blob += uleb_bytes(offsets[id(child)])
            blobs[id(node)] = bytes(blob)
            pos += len(blob)
        if stable and pos == total:
            out = bytearray(total)
            for node in order:
                start = offsets[id(node)]
                out[start:start + len(blobs[id(node)])] = blobs[id(node)]
            return bytes(out)
    raise SystemExit("export trie layout did not stabilize")


def isolate(path: pathlib.Path):
    data = bytearray(path.read_bytes())
    magic, = struct.unpack_from("<I", data, 0)
    if magic != 0xFEEDFACF:
        raise SystemExit(f"{path}: not a 64-bit Mach-O")
    ncmds, = struct.unpack_from("<I", data, 16)
    off = 32
    symtab = exports = chained = None
    exports_cmd_off = None
    for _ in range(ncmds):
        cmd, cmdsize = struct.unpack_from("<II", data, off)
        if cmd == 0x2:  # LC_SYMTAB
            symtab = struct.unpack_from("<IIII", data, off + 8)
        elif cmd == 0x80000033:  # LC_DYLD_EXPORTS_TRIE
            exports = struct.unpack_from("<II", data, off + 8)
            exports_cmd_off = off
        elif cmd == 0x80000034:  # LC_DYLD_CHAINED_FIXUPS
            chained = struct.unpack_from("<II", data, off + 8)
        off += cmdsize
    if not (symtab and exports and chained):
        raise SystemExit(f"{path}: missing symtab/exports/chained-fixups")

    # 1. Symbol string table.
    _, _, stroff, strsize = symtab
    data[stroff:stroff + strsize] = rename_bytes(bytes(data[stroff:stroff + strsize]))

    # 2. Chained-fixups import symbol pool.
    coff, csize = chained
    symbols_off, = struct.unpack_from("<I", data, coff + 12)
    pool_start = coff + symbols_off
    pool_end = coff + csize
    data[pool_start:pool_end] = rename_bytes(bytes(data[pool_start:pool_end]))

    # 3. Rebuilt export trie with renamed names.
    eoff, esize = exports
    entries = parse_export_trie(bytes(data), eoff, esize)
    renamed = {}
    for name, terminal in entries.items():
        new = rename_name(name)
        if new in renamed:
            raise SystemExit(f"{path}: rename collision on {new}")
        renamed[new] = terminal
    trie = build_export_trie(renamed)
    if len(trie) > esize:
        raise SystemExit(f"{path}: rebuilt export trie {len(trie)} > allocation {esize}")
    data[eoff:eoff + esize] = trie + b"\x00" * (esize - len(trie))

    # Verify: reparse and confirm no colliding names remain.
    check = parse_export_trie(bytes(data), eoff, esize)
    if set(check) != set(renamed):
        raise SystemExit(f"{path}: export trie verification failed")
    leftovers = [n for n in check if any(o.decode() in n for o, _ in RENAMES)]
    if leftovers:
        raise SystemExit(f"{path}: unrenamed exports remain: {leftovers[:5]}")
    path.write_bytes(bytes(data))
    print(f"isolated {path.name}: {len(entries)} exports renamed, "
          f"trie {len(trie)}/{esize} bytes")


if __name__ == "__main__":
    for arg in sys.argv[1:]:
        isolate(pathlib.Path(arg))
