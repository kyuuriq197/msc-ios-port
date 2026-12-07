#!/usr/bin/env python3
"""Load the installed managed assemblies in the game's bundled Windows Mono."""

import argparse
import ctypes
import os
from pathlib import Path
import subprocess
import sys


def run_child(game_root):
    data_root = game_root / "mysummercar_Data"
    managed_root = data_root / "Managed"
    mono_path = data_root / "Mono" / "mono.dll"
    if not managed_root.is_dir() or not mono_path.is_file():
        raise FileNotFoundError("Expected Managed assemblies and bundled Mono under mysummercar_Data")

    dll_directory = os.add_dll_directory(str(mono_path.parent))
    runtime = ctypes.CDLL(str(mono_path))
    runtime.mono_set_dirs.argtypes = [ctypes.c_char_p, ctypes.c_char_p]
    runtime.mono_set_dirs.restype = None
    runtime.mono_set_assemblies_path.argtypes = [ctypes.c_char_p]
    runtime.mono_set_assemblies_path.restype = None
    runtime.mono_jit_init_version.argtypes = [ctypes.c_char_p, ctypes.c_char_p]
    runtime.mono_jit_init_version.restype = ctypes.c_void_p
    runtime.mono_domain_assembly_open.argtypes = [ctypes.c_void_p, ctypes.c_char_p]
    runtime.mono_domain_assembly_open.restype = ctypes.c_void_p
    runtime.mono_jit_cleanup.argtypes = [ctypes.c_void_p]
    runtime.mono_jit_cleanup.restype = None

    runtime.mono_set_dirs(
        str(managed_root).encode(),
        str(data_root / "Mono" / "etc").encode(),
    )
    runtime.mono_set_assemblies_path(str(managed_root).encode())
    domain = runtime.mono_jit_init_version(
        b"msc-windows-managed-load-probe", b"v2.0.50727"
    )
    if not domain:
        raise RuntimeError("Bundled Mono failed to initialize a managed domain")

    loaded = []
    failures = []
    try:
        for assembly_path in sorted(managed_root.glob("*.dll")):
            assembly = runtime.mono_domain_assembly_open(
                domain, str(assembly_path).encode()
            )
            if assembly:
                loaded.append(assembly_path.name)
            else:
                failures.append(assembly_path.name)
    finally:
        runtime.mono_jit_cleanup(domain)
        dll_directory.close()

    print(f"Bundled Windows Mono initialized; loaded {len(loaded)} assemblies.")
    for name in loaded:
        print(f"  LOADED {name}")
    for name in failures:
        print(f"  FAILED {name}")
    print("This probe loads metadata only; it does not execute game code or test iOS.")
    return 1 if failures else 0


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--game-root",
        type=Path,
        default=Path(__file__).resolve().parents[2],
        help="directory containing mysummercar_Data",
    )
    parser.add_argument("--child", action="store_true", help=argparse.SUPPRESS)
    args = parser.parse_args()
    game_root = args.game_root.resolve()

    if args.child:
        return run_child(game_root)

    command = [
        sys.executable,
        str(Path(__file__).resolve()),
        "--child",
        "--game-root",
        str(game_root),
    ]
    result = subprocess.run(command, capture_output=True, text=True)
    if result.stdout:
        print(result.stdout, end="")
    if result.stderr:
        print(result.stderr, end="", file=sys.stderr)
    if result.returncode != 0:
        print(f"Isolated Mono probe failed with exit code {result.returncode}.")
    return result.returncode


if __name__ == "__main__":
    raise SystemExit(main())
