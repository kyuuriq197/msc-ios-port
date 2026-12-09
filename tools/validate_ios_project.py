#!/usr/bin/env python3
"""Validate the iOS Xcode target, Swift package, and privacy-resource wiring."""

import ast
import plistlib
from pathlib import Path
import re
import sys
import xml.etree.ElementTree as ET


ROOT = Path(__file__).resolve().parents[1]
PROJECT = ROOT / "ios" / "MySummerCarLauncher.xcodeproj" / "project.pbxproj"
SCHEME = ROOT / "ios" / "MySummerCarLauncher.xcodeproj" / "xcshareddata" / "xcschemes" / "Launcher.xcscheme"
APP = ROOT / "ios" / "Launcher"
SWIFT_VALIDATOR = ROOT / "Sources" / "LauncherCore" / "InstallationValidator.swift"
PYTHON_VALIDATOR = ROOT / "src" / "GameValidator" / "validate_install.py"
SWIFT_SOURCES = {
    "LauncherApp.swift",
    "LauncherModel.swift",
    "LauncherView.swift",
    "InstallationDetailsView.swift",
    "SettingsView.swift",
}


def fail(message):
    raise ValueError(message)


def remove_comments(text):
    return re.sub(r"/\*.*?\*/|//[^\r\n]*", "", text, flags=re.S)


def extract_block(text, opening_index):
    depth = 0
    quoted = False
    escaped = False
    for index in range(opening_index, len(text)):
        character = text[index]
        if quoted:
            if escaped:
                escaped = False
            elif character == "\\":
                escaped = True
            elif character == '"':
                quoted = False
            continue
        if character == '"':
            quoted = True
        elif character == "{":
            depth += 1
        elif character == "}":
            depth -= 1
            if depth == 0:
                return text[opening_index + 1:index]
    fail("Unclosed object in project.pbxproj")


def parse_project_objects(text):
    objects = {}
    pattern = re.compile(r"(?m)^\s*([A-F0-9]{24})\s*=\s*\{")
    for match in pattern.finditer(text):
        brace_index = text.find("{", match.start(), match.end())
        body = extract_block(text, brace_index)
        isa = re.search(r"\bisa\s*=\s*([A-Za-z0-9]+)\s*;", body)
        if not isa:
            continue
        object_id = match.group(1)
        if object_id in objects:
            fail(f"Duplicate project object ID: {object_id}")
        objects[object_id] = {"isa": isa.group(1), "body": body}
    references = set(re.findall(r"\b[A-F0-9]{24}\b", text))
    missing = references - set(objects)
    if missing:
        fail(f"Unresolved project object references: {', '.join(sorted(missing))}")
    return objects


def property_value(body, name):
    match = re.search(rf"\b{re.escape(name)}\s*=\s*(\"(?:[^\"\\]|\\.)*\"|[^;]+);", body)
    if not match:
        return None
    value = match.group(1).strip()
    return value[1:-1] if value.startswith('"') and value.endswith('"') else value


def list_values(body, name):
    match = re.search(rf"\b{re.escape(name)}\s*=\s*\((.*?)\);", body, flags=re.S)
    return set(re.findall(r"\b[A-F0-9]{24}\b", match.group(1))) if match else set()


def parse_required_paths():
    swift_source = SWIFT_VALIDATOR.read_text(encoding="utf-8")
    swift_list = re.search(r"requiredPaths\s*=\s*\[(.*?)\n\s*\]", swift_source, flags=re.S)
    if not swift_list:
        fail("Could not find InstallationValidator.requiredPaths.")
    swift_paths = re.findall(r'"([^"]+)"', swift_list.group(1))

    python_tree = ast.parse(PYTHON_VALIDATOR.read_text(encoding="utf-8"))
    python_paths = None
    for node in ast.walk(python_tree):
        if isinstance(node, ast.Assign) and any(
            isinstance(target, ast.Name) and target.id == "REQUIRED_FILES"
            for target in node.targets
        ):
            python_paths = ast.literal_eval(node.value)
            break
    if python_paths is None:
        fail("Could not find the Windows preflight REQUIRED_FILES contract.")
    authoritative_paths = [path.replace("\\", "/") for path in python_paths]
    if len(authoritative_paths) != 36:
        fail(f"Expected 36 authoritative required paths, found {len(authoritative_paths)}.")
    if swift_paths != authoritative_paths:
        fail("Swift required paths do not exactly match the Windows preflight contract.")


def validate():
    if not PROJECT.is_file() or not SCHEME.is_file():
        fail("The Xcode project or shared Launcher scheme is missing.")
    parse_required_paths()

    raw_project = PROJECT.read_text(encoding="utf-8")
    project_text = remove_comments(raw_project)
    objects = parse_project_objects(project_text)

    app_targets = [
        item for item in objects.values()
        if item["isa"] == "PBXNativeTarget" and property_value(item["body"], "name") == "Launcher"
    ]
    if len(app_targets) != 1:
        fail("Expected exactly one native app target named Launcher.")
    app_target = app_targets[0]["body"]
    phase_ids = list_values(app_target, "buildPhases")
    phases = {objects[item]["isa"]: objects[item]["body"] for item in phase_ids}
    for phase_type in ("PBXSourcesBuildPhase", "PBXFrameworksBuildPhase", "PBXResourcesBuildPhase"):
        if phase_type not in phases:
            fail(f"Launcher target is missing its {phase_type} build phase.")

    file_paths = {
        object_id: property_value(item["body"], "path")
        for object_id, item in objects.items()
        if item["isa"] == "PBXFileReference"
    }
    build_files = {
        object_id: item["body"]
        for object_id, item in objects.items()
        if item["isa"] == "PBXBuildFile"
    }
    source_files = set()
    resource_files = set()
    framework_product_refs = set()
    for build_file_id in list_values(phases["PBXSourcesBuildPhase"], "files"):
        file_ref = property_value(build_files[build_file_id], "fileRef")
        if file_ref in file_paths and file_paths[file_ref]:
            source_files.add(file_paths[file_ref])
    for build_file_id in list_values(phases["PBXResourcesBuildPhase"], "files"):
        file_ref = property_value(build_files[build_file_id], "fileRef")
        if file_ref in file_paths and file_paths[file_ref]:
            resource_files.add(file_paths[file_ref])
    for build_file_id in list_values(phases["PBXFrameworksBuildPhase"], "files"):
        product_ref = property_value(build_files[build_file_id], "productRef")
        if product_ref:
            framework_product_refs.add(product_ref)

    if source_files != SWIFT_SOURCES:
        fail(f"Launcher Swift source wiring mismatch: {sorted(source_files)}")
    for filename in SWIFT_SOURCES:
        if not (APP / filename).is_file():
            fail(f"Missing app source file: {filename}")
    if "PrivacyInfo.xcprivacy" not in resource_files:
        fail("PrivacyInfo.xcprivacy is not included in the app Resources phase.")

    package_products = {
        object_id: item for object_id, item in objects.items()
        if item["isa"] == "XCSwiftPackageProductDependency"
        and property_value(item["body"], "productName") == "LauncherCore"
    }
    if len(package_products) != 1:
        fail("LauncherCore must be declared as a Swift package product.")
    package_product_id, package_product = next(iter(package_products.items()))
    if package_product_id not in framework_product_refs:
        fail("LauncherCore is not linked by the app Frameworks phase.")
    if package_product_id not in list_values(app_target, "packageProductDependencies"):
        fail("LauncherCore is not attached to the Launcher app target.")
    package_ref = property_value(package_product["body"], "package")
    if not package_ref or objects.get(package_ref, {}).get("isa") != "XCLocalSwiftPackageReference":
        fail("LauncherCore must use the repository's local Swift package.")
    if not (ROOT / "Package.swift").is_file():
        fail("The local Swift package manifest is missing.")

    build_settings = "\n".join(
        item["body"] for item in objects.values() if item["isa"] == "XCBuildConfiguration"
    )
    expected_settings = (
        "IPHONEOS_DEPLOYMENT_TARGET = 16.0",
        'TARGETED_DEVICE_FAMILY = "1"',
        'SUPPORTED_PLATFORMS = "iphoneos iphonesimulator"',
    )
    for setting in expected_settings:
        if setting not in build_settings:
            fail(f"Missing iPhone/iOS build setting: {setting}")

    with (APP / "Info.plist").open("rb") as info_file:
        info = plistlib.load(info_file)
    if info.get("CFBundleExecutable") != "$(EXECUTABLE_NAME)":
        fail("Info.plist is missing the executable substitution.")
    if info.get("MinimumOSVersion") != "$(IPHONEOS_DEPLOYMENT_TARGET)":
        fail("Info.plist minimum OS version does not follow the deployment target.")
    with (APP / "PrivacyInfo.xcprivacy").open("rb") as privacy_file:
        privacy = plistlib.load(privacy_file)
    accessed_api = privacy.get("NSPrivacyAccessedAPITypes", [])
    if not any(
        item.get("NSPrivacyAccessedAPIType") == "NSPrivacyAccessedAPICategoryUserDefaults"
        and "CA92.1" in item.get("NSPrivacyAccessedAPITypeReasons", [])
        for item in accessed_api
    ):
        fail("Privacy manifest does not declare the app's UserDefaults reason.")

    scheme = ET.parse(SCHEME).getroot()
    scheme_target = scheme.find(".//BuildableReference")
    target_id = next(
        object_id for object_id, item in objects.items()
        if item["isa"] == "PBXNativeTarget" and item["body"] == app_target
    )
    if scheme_target is None or scheme_target.get("BlueprintIdentifier") != target_id:
        fail("Shared Launcher scheme does not reference the app target.")

    manifest = (ROOT / "Package.swift").read_text(encoding="utf-8")
    if 'path: "tests/LauncherCoreTests"' not in manifest:
        fail("Swift package test target path is missing or incorrect.")
    if not (ROOT / "tests" / "LauncherCoreTests" / "LauncherCoreTests.swift").is_file():
        fail("Swift Core test source is missing.")


def main():
    try:
        validate()
    except (OSError, ValueError, KeyError, StopIteration, ET.ParseError) as error:
        print(f"iOS project validation failed: {error}", file=sys.stderr)
        return 1
    print("iOS project target, source/resource/package wiring, deployment settings, privacy manifest, scheme, and test path are valid.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
