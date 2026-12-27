#!/usr/bin/env python3
"""Validate release version source and generated bundle metadata."""
import json
import plistlib
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
version = (ROOT / "version.txt").read_text().strip()
manifest = json.loads((ROOT / ".release-please-manifest.json").read_text())
config = (ROOT / "Config/Version.xcconfig").read_text()
assert manifest["."] == version, "Release Please manifest and version.txt differ"
assert re.search(rf"^MARKETING_VERSION\s*=\s*{re.escape(version)}\s+// x-release-please-version$", config, re.MULTILINE), "Shared marketing version differs"
for name in ("Passo", "PassoShareExtension", "PassoWidget", "PassoWatch"):
    with (ROOT / name / "Info.plist").open("rb") as stream:
        plist = plistlib.load(stream)
    assert plist["CFBundleShortVersionString"] == "$(MARKETING_VERSION)", f"{name}: use shared version"
    if name == "PassoWatch":
        assert plist["WKCompanionAppBundleIdentifier"] == "com.passo.app", "Watch companion ID must match Passo"
print(f"Shared release version {version}: all four bundles and Watch companion ID validated")
