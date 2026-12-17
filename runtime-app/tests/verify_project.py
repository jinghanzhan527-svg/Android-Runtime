"""Structural project validation (not a substitute for Xcode parsing/build)."""
from pathlib import Path
import re
import xml.etree.ElementTree as ET

root=Path(__file__).resolve().parents[1]
project=(root/"AndroidRuntime.xcodeproj/project.pbxproj").read_text()
ids=re.findall(r"^\s*(A[0-9A-F]{23})\s*=\s*\{",project,re.M)
assert len(ids)==len(set(ids)) and len(ids)>=20
assert set(re.findall(r"\bA[0-9A-F]{23}\b",project))==set(ids)
assert project.count("productName = RuntimeAppUI;")==1
assert 'relativePath = "."' in project
assert "MARKETING_VERSION = 0.0.47" in project
for item in ("AndroidRuntimeApp.swift","RuntimeAppBackend.c","RuntimeAppBackend.h"):
    assert (root/"App"/item).is_file() and item in project
assert "RUNTIME_QEMU_LINKED=1" not in project
scheme=ET.parse(root/"AndroidRuntime.xcodeproj/xcshareddata/xcschemes/AndroidRuntime.xcscheme")
for ref in scheme.findall(".//BuildableReference"):
    assert ref.attrib["BlueprintIdentifier"] in ids
for module in ("runtime-storage","runtime-vm-config","runtime-vm-lifecycle","runtime-vm-diagnostics","runtime-android-images","runtime-display"):
    assert f'.package(path: "../{module}")' in (root/"Package.swift").read_text()
print("PASS: Xcode project IDs, App source references, local packages, build scheme and default unlinked mode")
