# My Summer Car iOS launcher

This repository contains an iOS launcher shell and separate Windows-side research tools. The launcher imports a legally owned PC game folder or ZIP into its app sandbox, checks all 36 required paths from the Windows preflight contract, and reports missing or empty files and a detected Unity version. This is structural validation only; it does not establish authenticity, compatibility, or playability. The app does **not** run Windows binaries or include a compatible game runtime; Launch is intentionally disabled.

Do not add game executables, DLLs, resources, save files, signing credentials, or other proprietary game content to this repository. Generated local reports under `reports\` remain Git-ignored.

AssetRipper's reconstructed Unity project may be kept under `local\UnityProject\`; `/local/` is Git-ignored because that export contains game-derived resources, assemblies, and scripts. The export is not yet confirmed to import, compile, or run in Unity.

The current local export targets Unity 5.0.0f4 and includes the five serialized build scenes. It is an intermediate asset-reconstruction result, not a playable port or a validated iOS build.

## Launcher

- `ios\MySummerCarLauncher.xcodeproj` is the iPhone app project (iOS 16+); its shared scheme is `Launcher`.
- The app imports folders and ZIP archives through the iOS document picker, copies files into `Application Support`, extracts stored/DEFLATE ZIP entries with CRC verification, rejects unsafe archive paths/symlinks, and stores an installation catalog.
- Structural validation checks all 36 paths defined by the Windows preflight, reports missing/empty files and a detected Unity version, and makes no authenticity or compatibility claim. The static project validator checks that the Swift path list stays in sync with that contract.
- Installed entries can be inspected, revalidated, and deleted. Settings can show the latest 25 entries from a local operation log (retained to 100); it records operation names and summaries, not file contents. No imported binary is loaded or executed, and the launcher has no game runtime.
- Core sources and tests are in `Sources\LauncherCore` and `tests\LauncherCoreTests`; the core uses ZIPFoundation. `.github\workflows\ios.yml` runs Core tests and an unsigned simulator build on macOS. Manually run the workflow with `workflow_dispatch` to build an unsigned device IPA; download `msc-ios-launcher-unsigned-ipa` from the run's Artifacts.
- Run `python .\tools\validate_ios_project.py` on any host for a static check of target/source/resource wiring, deployment settings, privacy manifest, shared scheme, Core test path, and required-path parity.
- Build and test on a Mac with Xcode:

  ```sh
  swift test
  xcodebuild -project ios/MySummerCarLauncher.xcodeproj \
    -scheme Launcher -sdk iphonesimulator \
    -destination 'generic/platform=iOS Simulator' \
    CODE_SIGNING_ALLOWED=NO build
  ```

- The manually built unsigned IPA is not installable on an iPhone as-is. It must first be re-signed with a valid provisioning profile and signing identity. No Apple secrets are required to produce the unsigned artifact. A compatible iOS game runtime is not part of this project.

## Research tools

- The Windows-side `src\GameValidator\validate_install.py` checks a broader set of install paths, Unity version marker, and PE/CLI headers. It is a structural preflight, not an iOS app component, and does not prove authenticity or runtime compatibility.
- `tools\probe_mono.py` initializes the installed Windows Mono and loads managed assembly metadata in an isolated process. It does not execute the game or prove iOS/ARM64 compatibility.
- Read-only tools: `tools\audit_game.py` inventories PE/resource files; `tools\inspect_managed.ps1` reports assembly references and native imports.
- `tools\inspect_unity_assets.py` inventories serialized Unity objects, scene GameObject names, and AudioClip metadata (format, sample rate, duration, and external resource ranges) without exporting or changing installed files. Install its pinned MIT-licensed parser with `python -m pip install -r .\requirements-assets.txt`.
- `tools\inspect_playmaker_fsm.ps1` queries an already-running local AssetRipper 2.0.0 instance (`--headless=true --port=18515`) and extracts FSM state/action summaries for a named GameObject.
- Local FSM summaries cover engine repair, starter/gearbox assembly, engine tuning, and steering-column save/load actions under `reports\playmaker-*.json`. These are serialized action definitions, not proof of runtime execution.
- AssetRipper locally exported one Unity AudioClip as Ogg, verifying an extraction path only; iOS audio playback is not implemented or tested. The inventory JSON records metadata, not audio content.

The evidence and outstanding compatibility blockers are documented in `docs\technical-audit.md`.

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
