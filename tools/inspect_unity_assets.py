#!/usr/bin/env python3
"""Inventory serialized Unity assets without exporting or modifying game files."""

import argparse
from collections import Counter
import json
from pathlib import Path
import re
import sys

try:
    import UnityPy
except ImportError as error:
    raise SystemExit(
        "UnityPy is required. Install iOSPort\\requirements-assets.txt first."
    ) from error


def serialized_files(data_root):
    return sorted(
        path
        for path in data_root.rglob("*")
        if path.is_file()
        and (path.suffix.lower() == ".assets" or re.fullmatch(r"level\d+", path.name))
    )


def inspect_file(path, game_root, max_names):
    environment = UnityPy.load(str(path))
    type_counts = Counter()
    game_objects = []
    parse_errors = []
    mono_scripts = Counter()
    mono_script_errors = []
    mono_behaviour_type_tree = Counter()
    audio_clips = []
    audio_parse_errors = []

    for obj in environment.objects:
        type_name = obj.type.name
        type_counts[type_name] += 1
        if type_name == "MonoBehaviour":
            has_type_tree = bool(
                getattr(getattr(obj, "serialized_type", None), "nodes", None)
            )
            mono_behaviour_type_tree[
                "with_nodes" if has_type_tree else "without_nodes"
            ] += 1
        if type_name == "MonoScript":
            try:
                script = obj.read()
                identity = (
                    script.m_AssemblyName or "",
                    script.m_Namespace or "",
                    script.m_ClassName or "",
                )
                mono_scripts[identity] += 1
            except (AttributeError, KeyError, TypeError, ValueError, UnicodeError) as error:
                mono_script_errors.append(f"path_id={obj.path_id}: {error}")
        if type_name == "AudioClip":
            try:
                clip = obj.read()
                resource = getattr(clip, "m_Resource", None)
                audio_clips.append({
                    "path_id": obj.path_id,
                    "name": clip.m_Name,
                    "channels": getattr(clip, "m_Channels", None),
                    "frequency_hz": getattr(clip, "m_Frequency", None),
                    "duration_seconds": getattr(clip, "m_Length", None),
                    "compression_format": getattr(clip, "m_CompressionFormat", None),
                    "resource_source": getattr(resource, "m_Source", None),
                    "resource_offset": getattr(resource, "m_Offset", None),
                    "resource_size": getattr(resource, "m_Size", None),
                })
            except (AttributeError, KeyError, TypeError, ValueError, UnicodeError) as error:
                audio_parse_errors.append(f"path_id={obj.path_id}: {error}")
        if type_name != "GameObject" or len(game_objects) >= max_names:
            continue
        try:
            game_objects.append(obj.read().m_Name)
        except (AttributeError, KeyError, TypeError, ValueError, UnicodeError) as error:
            parse_errors.append(f"{type_name} path_id={obj.path_id}: {error}")

    version = None
    for asset_file in environment.files.values():
        version = getattr(asset_file, "version", None)
        if version:
            break

    return {
        "path": str(path.relative_to(game_root)),
        "unity_version": str(version) if version else None,
        "object_count": sum(type_counts.values()),
        "type_counts": dict(sorted(type_counts.items())),
        "game_object_names_sample": game_objects,
        "game_object_names_sample_limit": max_names,
        "game_object_parse_errors": parse_errors,
        "mono_script_records": sum(mono_scripts.values()),
        "mono_script_identities": [
            {
                "assembly": assembly,
                "namespace": namespace,
                "class_name": class_name,
                "copies": copies,
            }
            for (assembly, namespace, class_name), copies in sorted(mono_scripts.items())
        ],
        "mono_script_parse_errors": mono_script_errors,
        "mono_behaviour_type_tree": dict(mono_behaviour_type_tree),
        "audio_clip_count": len(audio_clips),
        "audio_clips": audio_clips,
        "audio_parse_errors": audio_parse_errors,
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--game-root",
        type=Path,
        default=Path(__file__).resolve().parents[2],
        help="directory containing mysummercar_Data",
    )
    parser.add_argument(
        "--max-names",
        type=int,
        default=100,
        help="maximum GameObject names to retain per file (default: 100)",
    )
    parser.add_argument("--json", action="store_true", help="emit JSON")
    parser.add_argument(
        "--output",
        type=Path,
        help="write the full JSON report to this UTF-8 file",
    )
    args = parser.parse_args()
    if args.max_names < 0:
        parser.error("--max-names must be non-negative")

    game_root = args.game_root.resolve()
    data_root = game_root / "mysummercar_Data"
    if not data_root.is_dir():
        raise FileNotFoundError(f"Unity data directory not found: {data_root}")

    files = serialized_files(data_root)
    if not files:
        raise FileNotFoundError(f"No serialized Unity asset files found under {data_root}")

    results = []
    for path in files:
        print(f"Reading {path.relative_to(game_root)}...", file=sys.stderr, flush=True)
        results.append(inspect_file(path, game_root, args.max_names))

    report = {
        "game_root": str(game_root),
        "files_scanned": len(results),
        "object_count": sum(result["object_count"] for result in results),
        "files": results,
    }
    script_counts = Counter()
    script_records = Counter()
    for result in results:
        for script in result["mono_script_identities"]:
            script_counts[script["assembly"]] += 1
            script_records[script["assembly"]] += script["copies"]
    report["mono_scripts_by_assembly"] = [
        {
            "assembly": assembly,
            "unique_identities": script_counts[assembly],
            "serialized_records": script_records[assembly],
        }
        for assembly in sorted(script_counts)
    ]
    report["mono_behaviour_type_tree"] = {
        "with_nodes": sum(
            result["mono_behaviour_type_tree"].get("with_nodes", 0)
            for result in results
        ),
        "without_nodes": sum(
            result["mono_behaviour_type_tree"].get("without_nodes", 0)
            for result in results
        ),
    }
    all_audio_clips = [
        clip for result in results for clip in result["audio_clips"]
    ]
    audio_channels = Counter(str(clip["channels"]) for clip in all_audio_clips)
    audio_rates = Counter(str(clip["frequency_hz"]) for clip in all_audio_clips)
    audio_formats = Counter(str(clip["compression_format"]) for clip in all_audio_clips)
    audio_sources = Counter()
    for clip in all_audio_clips:
        source = clip["resource_source"]
        if source:
            audio_sources[source] += clip["resource_size"] or 0
    report["audio_summary"] = {
        "clip_count": len(all_audio_clips),
        "total_duration_seconds": sum(
            clip["duration_seconds"] or 0 for clip in all_audio_clips
        ),
        "channel_counts": dict(sorted(audio_channels.items())),
        "frequency_counts_hz": dict(sorted(audio_rates.items())),
        "compression_format_counts": dict(sorted(audio_formats.items())),
        "external_resource_bytes_by_source": dict(sorted(audio_sources.items())),
        "parse_error_count": sum(len(result["audio_parse_errors"]) for result in results),
    }
    if args.output:
        args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_text(
            json.dumps(report, indent=2, ensure_ascii=False) + "\n",
            encoding="utf-8",
        )
        print(f"Wrote {args.output}", file=sys.stderr)
        return
    if args.json:
        print(json.dumps(report, indent=2, ensure_ascii=False))
        return

    print(f"Serialized files scanned: {report['files_scanned']}")
    print(f"Unity objects indexed: {report['object_count']}")
    print("MonoScript records by assembly:")
    for item in report["mono_scripts_by_assembly"]:
        print(
            f"  {item['assembly']}: {item['unique_identities']} unique, "
            f"{item['serialized_records']} records"
        )
    print(
        "MonoBehaviour type trees: "
        f"{report['mono_behaviour_type_tree']['with_nodes']} with nodes, "
        f"{report['mono_behaviour_type_tree']['without_nodes']} without nodes"
    )
    print(
        f"Audio clips: {report['audio_summary']['clip_count']}; "
        f"external resources: {report['audio_summary']['external_resource_bytes_by_source']}"
    )
    for result in results:
        print(
            f"{result['path']}: Unity {result['unity_version'] or 'unknown'}, "
            f"{result['object_count']} objects"
        )
        for type_name, count in result["type_counts"].items():
            print(f"  {type_name}: {count}")
        if result["game_object_names_sample"]:
            print("  GameObjects: " + ", ".join(result["game_object_names_sample"]))
        for error in result["game_object_parse_errors"]:
            print(f"  GameObject parse warning: {error}")


if __name__ == "__main__":
    main()
