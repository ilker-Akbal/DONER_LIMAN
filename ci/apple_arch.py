"""Inspect real Mach-O members. The simulator XCFramework plist alone is misleading."""
from pathlib import Path
from collections import Counter
import hashlib
import json
import re
import platform as host
import struct
import subprocess
import sys

ARM64 = 0x0100000C
X64 = 0x01000007


def inspect(path):
    # Accept only single-architecture ar inputs. A fat archive must be thinned first.
    data = path.read_bytes()
    if not data.startswith(b"!<arch>\n"):
        raise ValueError("expected a thin static archive")
    pos = 8
    cpus, platforms = Counter(), Counter()
    while pos < len(data):
        hdr = data[pos:pos+60]
        if hdr[58:60] != b"\x60\n":
            raise ValueError("invalid ar header")
        size = int(hdr[48:58])
        start = pos + 60
        end = start + size
        pos = end + (size & 1)
        if hdr.startswith(b"#1/"):
            start += int(hdr[3:16])
        if data[start:start+4] != b"\xcf\xfa\xed\xfe":
            continue  # BSD symbol table, padding
        cpu, _, kind, count = struct.unpack_from("<4I", data, start + 4)
        if kind != 1 or end > len(data):
            raise ValueError("malformed Mach-O object")
        cpus[cpu] += 1
        at = start + 32
        for _ in range(count):
            cmd, length = struct.unpack_from("<II", data, at)
            if length < 8 or at + length > end:
                raise ValueError("invalid Mach-O load command")
            if cmd == 0x32:  # LC_BUILD_VERSION
                platforms[struct.unpack_from("<I", data, at + 8)[0]] += 1
            at += length
    return cpus, platforms, hashlib.sha256(data).hexdigest()


def xcrun(*args):
    return subprocess.run(["xcrun", *args], check=True, capture_output=True, text=True).stdout


def check(base, out):
    sim = base.name == "sim"
    platform = 7 if sim else 2
    arch = host.machine() if sim else "arm64"
    cpu = {"arm64": ARM64, "x86_64": X64}[arch]
    folder = "ios-arm64_x86_64-simulator" if sim else "ios-arm64"
    archive = base / "DonerLiman.xcframework" / folder / "libgodot.a"
    molten = base / "MoltenVK.xcframework" / folder / "libMoltenVK.a"
    archs = xcrun("lipo","-archs",archive).split()
    metal_archs = xcrun("lipo","-archs",molten).split()
    if arch not in archs or arch not in metal_archs:
        raise RuntimeError(f"{base.name} CPU mismatch: Godot {archs}, MoltenVK {metal_archs}")
    if len(archs)>1:
        thin = base / "engine-check.a"
        xcrun("lipo",archive,"-thin",arch,"-output",thin)
    else:
        thin = archive
    cpus, platforms, digest = inspect(thin)
    if set(cpus)!={cpu} or set(platforms)!={platform} or sum(platforms.values())!=sum(cpus.values()):
        raise ValueError(f"{base.name} invalid CPU or platform: {cpus}, {platforms}")
    syms = xcrun("nm","-arch",arch,"-gU",thin)
    if not re.search(r"(?m)\b[Tt]\s+_main\s*$",syms):
        raise ValueError(f"{base.name} {arch} entry point missing")
    evidence = dict(target=base.name, platform=platform, godotArchitectures=archs,
                    moltenVKArchitectures=metal_archs, architecture=arch,
                    entryPoint="_main")
    evidence[arch+"Objects"] = cpus[cpu]
    evidence[arch+"ArchiveSha256"] = digest
    print(json.dumps(evidence))
    (out/f"architecture-{base.name}.json").write_text(json.dumps(evidence,indent=2)+"\n")


if __name__=="__main__":
    check(Path(sys.argv[1]), Path(sys.argv[2]))
