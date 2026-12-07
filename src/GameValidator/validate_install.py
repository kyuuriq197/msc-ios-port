#!/usr/bin/env python3
"""Validate the structure of a local My Summer Car Windows installation."""

import argparse
import json
from pathlib import Path
import re
import sys

TOOLS_DIRECTORY = Path(__file__).resolve().parents[2] / "tools"
sys.path.insert(0, str(TOOLS_DIRECTORY))

from audit_game import inspect_pe


EXPECTED_UNITY_VERSION = "5.0.0f4"
REQUIRED_FILES = (
    "mysummercar.exe",
    "mysummercar_Data\\mainData",
    "mysummercar_Data\\Mono\\mono.dll",
    "mysummercar_Data\\level0",
    "mysummercar_Data\\level1",
    "mysummercar_Data\\level2",
    "mysummercar_Data\\level3",
    "mysummercar_Data\\resources.assets",
    "mysummercar_Data\\resources.resource",
    "mysummercar_Data\\sharedassets0.assets",
    "mysummercar_Data\\sharedassets1.assets",
    "mysummercar_Data\\sharedassets1.resource",
    "mysummercar_Data\\sharedassets2.assets",
    "mysummercar_Data\\sharedassets2.resource",
    "mysummercar_Data\\sharedassets3.assets",
    "mysummercar_Data\\sharedassets3.resource",
    "mysummercar_Data\\sharedassets4.assets",
    "mysummercar_Data\\sharedassets4.resource",
    "mysummercar_Data\\Managed\\Assembly-CSharp.dll",
    "mysummercar_Data\\Managed\\Assembly-CSharp-firstpass.dll",
    "mysummercar_Data\\Managed\\Assembly-UnityScript.dll",
    "mysummercar_Data\\Managed\\Assembly-UnityScript-firstpass.dll",
    "mysummercar_Data\\Managed\\Boo.Lang.dll",
    "mysummercar_Data\\Managed\\cInput.dll",
    "mysummercar_Data\\Managed\\ES2.dll",
    "mysummercar_Data\\Managed\\HOTween.dll",
    "mysummercar_Data\\Managed\\Mono.Security.dll",
    "mysummercar_Data\\Managed\\MoodkieSecurity.dll",
    "mysummercar_Data\\Managed\\mscorlib.dll",
    "mysummercar_Data\\Managed\\PlayMaker.dll",
    "mysummercar_Data\\Managed\\System.Core.dll",
    "mysummercar_Data\\Managed\\System.dll",
    "mysummercar_Data\\Managed\\System.Drawing.dll",
    "mysummercar_Data\\Managed\\UnityEngine.dll",
    "mysummercar_Data\\Managed\\UnityEngine.UI.dll",
    "mysummercar_Data\\Managed\\UnityScript.Lang.dll",
)

MANAGED_ASSEMBLIES = tuple(
    path for path in REQUIRED_FILES if "\\Managed\\" in path
)
WINDOWS_BINARIES = ("mysummercar.exe", "mysummercar_Data\\Mono\\mono.dll")


def extract_unity_versions(data):
    """Return Unity-style full version strings found in a byte sequence."""
    matches = re.findall(rb"(?<![A-Za-z0-9])\d+\.\d+\.\d+f\d+(?!\d)", data)
    return list(dict.fromkeys(match.decode("ascii") for match in matches))


def validate_installation(game_root):
    root = Path(game_root).resolve()
    issues = []
    required_files = []
    native_binaries = []
    managed_assemblies = []

    def add_issue(severity, code, message, path=None):
        issue = {"severity": severity, "code": code, "message": message}
        if path is not None:
            issue["path"] = path
        issues.append(issue)

    if not root.is_dir():
        add_issue("error", "game_root_missing", "Game root directory does not exist.")
        return {
            "game_root": str(root),
            "complete": False,
            "expected_unity_version": EXPECTED_UNITY_VERSION,
            "unity_versions": [],
            "required_files": required_files,
            "managed_assemblies": managed_assemblies,
            "windows_binaries": native_binaries,
            "issues": issues,
            "scope": "Filesystem and PE structure only; this does not validate iOS runtime compatibility.",
        }

    for relative_path in REQUIRED_FILES:
        path = root / relative_path
        exists = path.is_file()
        size = path.stat().st_size if exists else 0
        required_files.append(
            {"path": relative_path, "exists": exists, "size_bytes": size}
        )
        if not exists:
            add_issue("error", "required_file_missing", "Required installation file is missing.", relative_path)
        elif size == 0:
            add_issue("error", "required_file_empty", "Required installation file is empty.", relative_path)

    main_data = root / "mysummercar_Data" / "mainData"
    unity_versions = extract_unity_versions(main_data.read_bytes()) if main_data.is_file() else []
    if EXPECTED_UNITY_VERSION not in unity_versions:
        add_issue(
            "warning",
            "unity_version_mismatch",
            f"Expected Unity {EXPECTED_UNITY_VERSION}; detected {', '.join(unity_versions) or 'no version marker'}.",
            "mysummercar_Data\\mainData",
        )

    for relative_path in WINDOWS_BINARIES:
        path = root / relative_path
        if not path.is_file():
            continue
        info = inspect_pe(path)
        info["path"] = relative_path
        native_binaries.append(info)
        if info.get("format") != "PE32+" or info.get("machine") != "x86_64":
            add_issue(
                "warning",
                "windows_binary_architecture",
                "Windows runtime binary is not PE32+ x86_64.",
                relative_path,
            )

    for relative_path in MANAGED_ASSEMBLIES:
        path = root / relative_path
        if not path.is_file():
            continue
        info = inspect_pe(path)
        info["path"] = relative_path
        managed_assemblies.append(info)
        if not info.get("cli") or not info.get("il_only"):
            add_issue(
                "error",
                "managed_assembly_invalid",
                "Required managed assembly is not a valid IL-only CLI assembly.",
                relative_path,
            )
        if info.get("32bit_required") or info.get("32bit_preferred"):
            add_issue(
                "warning",
                "managed_assembly_32bit_flag",
                "Managed assembly has a 32-bit execution flag.",
                relative_path,
            )

    return {
        "game_root": str(root),
        "complete": not any(issue["severity"] == "error" for issue in issues),
        "expected_unity_version": EXPECTED_UNITY_VERSION,
        "unity_versions": unity_versions,
        "required_files": required_files,
        "managed_assemblies": managed_assemblies,
        "windows_binaries": native_binaries,
        "issues": issues,
        "scope": "Filesystem and PE structure only; this does not validate iOS runtime compatibility.",
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--game-root",
        type=Path,
        default=Path(__file__).resolve().parents[3],
        help="directory containing mysummercar_Data",
    )
    parser.add_argument("--json", action="store_true", help="emit JSON")
    args = parser.parse_args()
    report = validate_installation(args.game_root)

    if args.json:
        print(json.dumps(report, indent=2))
    else:
        print(f"Installation complete: {report['complete']}")
        print(f"Unity version: {', '.join(report['unity_versions']) or 'unknown'}")
        print(
            f"Required files present: "
            f"{sum(item['exists'] for item in report['required_files'])}/"
            f"{len(report['required_files'])}"
        )
        print(f"Managed assemblies inspected: {len(report['managed_assemblies'])}")
        for issue in report["issues"]:
            print(f"{issue['severity'].upper()} {issue['code']}: {issue['message']}")
        print(report["scope"])

    return 0 if report["complete"] else 2


if __name__ == "__main__":
    raise SystemExit(main())
