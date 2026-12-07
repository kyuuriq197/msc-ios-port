#!/usr/bin/env python3
"""Read-only inventory of a Unity Windows game installation."""

import argparse
import json
import re
import struct
from pathlib import Path


MACHINE_NAMES = {
    0x014C: "x86",
    0x8664: "x86_64",
    0x01C0: "ARM",
    0x01C4: "ARMv7",
    0xAA64: "ARM64",
}


def rva_to_offset(data, sections, rva):
    for virtual_address, virtual_size, raw_offset, raw_size in sections:
        span = max(virtual_size, raw_size)
        if virtual_address <= rva < virtual_address + span:
            offset = raw_offset + rva - virtual_address
            if offset < len(data):
                return offset
    return None


def inspect_pe(path):
    data = path.read_bytes()
    if len(data) < 0x40 or data[:2] != b"MZ":
        return {"format": "not-PE", "size": len(data)}

    pe_offset = struct.unpack_from("<I", data, 0x3C)[0]
    if pe_offset + 24 > len(data) or data[pe_offset:pe_offset + 4] != b"PE\0\0":
        return {"format": "invalid-PE", "size": len(data)}

    machine, section_count = struct.unpack_from("<HH", data, pe_offset + 4)
    optional_size = struct.unpack_from("<H", data, pe_offset + 20)[0]
    optional_offset = pe_offset + 24
    if optional_offset + optional_size > len(data):
        return {"format": "truncated-PE", "size": len(data)}

    magic = struct.unpack_from("<H", data, optional_offset)[0]
    if magic == 0x10B:
        directory_offset, directory_count_offset = 96, 92
        pe_format = "PE32"
    elif magic == 0x20B:
        directory_offset, directory_count_offset = 112, 108
        pe_format = "PE32+"
    else:
        return {"format": "unknown-PE", "size": len(data), "machine": hex(machine)}

    directory_count = struct.unpack_from(
        "<I", data, optional_offset + directory_count_offset
    )[0]
    sections = []
    section_offset = optional_offset + optional_size
    for index in range(section_count):
        header = section_offset + index * 40
        if header + 40 > len(data):
            break
        virtual_size, virtual_address, raw_size, raw_offset = struct.unpack_from(
            "<IIII", data, header + 8
        )
        sections.append((virtual_address, virtual_size, raw_offset, raw_size))

    result = {
        "format": pe_format,
        "size": len(data),
        "machine": MACHINE_NAMES.get(machine, hex(machine)),
        "cli": False,
    }

    cli_directory = optional_offset + directory_offset + 14 * 8
    if directory_count > 14 and cli_directory + 8 <= optional_offset + optional_size:
        cli_rva, cli_size = struct.unpack_from("<II", data, cli_directory)
        cli_offset = rva_to_offset(data, sections, cli_rva) if cli_rva else None
        if cli_size >= 20 and cli_offset is not None and cli_offset + 20 <= len(data):
            flags = struct.unpack_from("<I", data, cli_offset + 16)[0]
            result.update({
                "cli": True,
                "il_only": bool(flags & 0x00000001),
                "32bit_required": bool(flags & 0x00000002),
                "32bit_preferred": bool(flags & 0x00020000),
            })
    return result


def unity_markers(path):
    if not path.is_file():
        return []
    data = path.read_bytes()
    candidates = []
    for value in re.findall(rb"[ -~]{4,}", data):
        text = value.decode("ascii", "replace")
        if "Unity" in text or re.search(r"\b\d+\.\d+\.\d+[a-z]\d*\b", text):
            if text not in candidates:
                candidates.append(text)
    return candidates[:30]


def make_report(game_root):
    game_root = game_root.resolve()
    data_root = game_root / "mysummercar_Data"
    if not data_root.is_dir():
        raise FileNotFoundError(f"Unity data directory not found: {data_root}")

    binaries = []
    for path in sorted(game_root.rglob("*")):
        if path.is_file() and path.suffix.lower() in {".exe", ".dll"}:
            relative = str(path.relative_to(game_root))
            info = inspect_pe(path)
            info["path"] = relative
            binaries.append(info)

    extensions = {}
    total_bytes = 0
    file_count = 0
    for path in data_root.rglob("*"):
        if path.is_file():
            extension = path.suffix.lower() or "[no extension]"
            bucket = extensions.setdefault(extension, {"files": 0, "bytes": 0})
            bucket["files"] += 1
            bucket["bytes"] += path.stat().st_size
            total_bytes += path.stat().st_size
            file_count += 1

    version_files = [
        game_root / "mysummercar.exe",
        data_root / "mainData",
        data_root / "globalgamemanagers",
    ]
    versions = {
        str(path.relative_to(game_root)): unity_markers(path)
        for path in version_files
        if path.is_file()
    }

    return {
        "game_root": str(game_root),
        "unity_data_root": str(data_root),
        "resource_file_count": file_count,
        "resource_total_bytes": total_bytes,
        "resource_extensions": dict(sorted(extensions.items())),
        "pe_binaries": binaries,
        "unity_version_markers": versions,
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--game-root",
        type=Path,
        default=Path(".."),
        help="directory containing mysummercar_Data (default: parent of tools)",
    )
    parser.add_argument("--json", action="store_true", help="emit JSON")
    args = parser.parse_args()
    report = make_report(args.game_root)

    if args.json:
        print(json.dumps(report, indent=2))
        return

    print(f"Game root: {report['game_root']}")
    print(f"Unity data files: {report['resource_file_count']}")
    print(f"Unity data bytes: {report['resource_total_bytes']}")
    print("Resource types:")
    for extension, summary in report["resource_extensions"].items():
        print(f"  {extension}: {summary['files']} files, {summary['bytes']} bytes")
    print("PE binaries:")
    for item in report["pe_binaries"]:
        details = f"{item['format']} {item.get('machine', 'unknown')}"
        if item.get("cli"):
            flags = []
            if item.get("il_only"):
                flags.append("IL-only")
            if item.get("32bit_required"):
                flags.append("32-bit-required")
            details += f" CLI ({', '.join(flags) or 'flags not set'})"
        print(f"  {item['path']}: {details}")
    print("Unity version markers:")
    for path, markers in report["unity_version_markers"].items():
        print(f"  {path}: {'; '.join(markers) or 'none found'}")


if __name__ == "__main__":
    main()
