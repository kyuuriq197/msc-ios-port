# My Summer Car iOS port research

This is a separate engineering workspace inside the game installation folder. The original executable, managed assemblies, plugins, and game data are read-only inputs; this project does not copy or modify them.

Generated local reports under `reports\` are excluded from Git because they contain data derived from the installed game. Never add the game executable, DLLs, resources, save files, or signing credentials to the repository.

AssetRipper's reconstructed Unity project may be kept under `local\UnityProject\`; `/local/` is Git-ignored because that export contains game-derived resources, assemblies, and scripts. The export is not yet confirmed to import, compile, or run in Unity.

The current local export targets Unity 5.0.0f4 and includes the five serialized build scenes. It is an intermediate asset-reconstruction result, not a playable port or a validated iOS build.

## Status

- Stage 1: local inventory and compatibility assessment recorded in `docs\technical-audit.md`.
- The Windows-side `src\GameValidator\validate_install.py` checks the expected install files, Unity version marker, and PE/CLI headers. It is a structural preflight only; it is not an iOS app component and does not prove file authenticity or runtime compatibility.
- Windows preflight: `tools\probe_mono.py` initializes the installed Windows Mono and loads managed assembly metadata in an isolated process. This does not execute the game or prove iOS/ARM64 compatibility.
- Read-only tools: `tools\audit_game.py` inventories PE/resource files; `tools\inspect_managed.ps1` reports assembly references and native imports.
- `tools\inspect_unity_assets.py` inventories serialized Unity objects, scene GameObject names, and AudioClip metadata (format, sample rate, duration, and external resource ranges) without exporting or changing installed files. Install its pinned MIT-licensed parser with `python -m pip install -r .\requirements-assets.txt`.
- `tools\inspect_playmaker_fsm.ps1` queries an already-running local AssetRipper 2.0.0 instance (`--headless=true --port=18515`) and extracts FSM state/action summaries for a named GameObject.
- Local FSM summaries currently cover engine repair, starter/gearbox assembly, engine tuning, and steering-column save/load actions under `reports\playmaker-*.json`. These are serialized action definitions, not proof of runtime execution.
- Runtime, rendering, and game systems are not implemented. Empty component folders are organizational boundaries, not claims of working functionality.
- AssetRipper locally exported one Unity AudioClip as Ogg, verifying an extraction path only; iOS audio playback is not implemented or tested. The inventory JSON records metadata, not audio content.
- Stage 2 needs a macOS host with Xcode and an ARM64 iOS device. This Windows host has neither `xcodebuild` nor an iOS SDK, so it cannot produce or sign an iOS runtime prototype.

## Intended component boundaries

`src\` is organized around MSCLauncher, GameImporter, GameValidator, MSCRuntime, MonoBridge, GraphicsBackend, InputManager, SaveManager, and AudioBackend. No original game content belongs in source control or an app bundle until its import and redistribution requirements are resolved.

## Repeat the local inventory

From this directory, run:

```powershell
python .\tools\audit_game.py --game-root ..
.\tools\inspect_managed.ps1
python .\tools\probe_mono.py
python .\tools\inspect_unity_assets.py --game-root ..
python .\src\GameValidator\validate_install.py --game-root ..
python -m unittest discover -s .\tests -v
```

To keep a UTF-8 JSON inventory locally:

```powershell
python .\tools\inspect_unity_assets.py --game-root .. --output .\reports\unity-assets-inventory.json
```

For PlayMaker data, start the official AssetRipper 2.0.0 Windows release with `--headless=true --port=18515`, then run:

```powershell
.\tools\inspect_playmaker_fsm.ps1 -GameObjectName EngineFix -OutputPath reports\playmaker-enginefix.json
```

The tools only read local files. Add `--json` to either command for machine-readable output.
