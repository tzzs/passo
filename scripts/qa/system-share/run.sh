#!/usr/bin/env bash
# Real OS Share extension test with a generated QR and non-routable URL.
# Uses only a dedicated iPhone 17 Pro / iOS 26.5 simulator. No Apple account,
# physical device, personal library, or production data is required.
set -euo pipefail
cd "$(dirname "$0")/../../.."
UDID=${1:?Supply an isolated iPhone 17 Pro simulator UDID named *Passo-QA*}
xcrun simctl list devices available -j | python3 -c '
import json, sys
device = next(((runtime,d) for runtime, devices in json.load(sys.stdin)["devices"].items() for d in devices if d["udid"] == sys.argv[1]), None)
assert device is not None, "Unknown/unavailable simulator"
runtime,d=device
assert "Passo-QA" in d["name"] and d["deviceTypeIdentifier"].endswith(".iPhone-17-Pro") and runtime.endswith(".iOS-26-5"), "Use a dedicated Passo-QA iPhone 17 Pro / iOS 26.5 simulator; system sheet coordinates are device-specific"
' "$UDID"
OUT=$(mktemp -d "${TMPDIR:-/tmp}/passo-system-share.XXXXXX")
APP="$OUT/PassoShareFixture.app"
mkdir "$APP"
cp scripts/qa/system-share/Info.plist "$APP/"
SDK=$(xcrun --sdk iphonesimulator --show-sdk-path)
xcrun --sdk iphonesimulator swiftc -target arm64-apple-ios17.0-simulator \
  -sdk "$SDK" -module-cache-path "$OUT/ModuleCache" -parse-as-library \
  scripts/qa/system-share/Fixture.swift -o "$APP/PassoShareFixture"
codesign --force --sign - "$APP"
xcrun simctl bootstatus "$UDID" -b
xcrun simctl install "$UDID" "$APP"
# The dedicated QA simulator must not have pending share items from an interrupted
# run. Never erase/clear an existing queue automatically.
GROUP=$(xcrun simctl get_app_container "$UDID" com.passo.app group.com.passo.app 2>/dev/null || true)
if [[ -n "$GROUP" ]]; then
  python3 - "$GROUP" <<'PY'
from pathlib import Path
import sys
root=Path(sys.argv[1])
assert not list((root/"pending_imports").glob("*.json")), "Pending share items exist; use a fresh QA simulator"
assert not (root/"pending_import.json").exists(), "Legacy pending share exists; use a fresh QA simulator"
PY
fi
TEST_RUNNER_PASSO_SYSTEM_SHARE_QA=1 xcodebuild test -project Passo.xcodeproj \
  -scheme Passo -configuration Debug -destination "platform=iOS Simulator,id=$UDID" \
  -derivedDataPath "$OUT/DerivedData" -resultBundlePath "$OUT/Result.xcresult" \
  -parallel-testing-enabled NO \
  -only-testing:PassoUITests/PassoUITests/testRealSystemShareFixture \
  CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO
DATA=$(xcrun simctl get_app_container "$UDID" com.passo.app data)
GROUP=$(xcrun simctl get_app_container "$UDID" com.passo.app group.com.passo.app)
python3 - "$DATA" "$GROUP" <<'PY'
import pathlib, sqlite3, sys
store=pathlib.Path(sys.argv[1])/"Library/Application Support/Passo/UITestSystemShare/UITest.store"
with sqlite3.connect(store.as_uri()+"?mode=ro",uri=True) as connection:
    rows=connection.execute("SELECT ZBARCODEVALUE, ZTITLE, length(ZTHUMBNAILDATA), count(*) FROM ZTICKET GROUP BY ZBARCODEVALUE, ZTITLE, length(ZTHUMBNAILDATA)").fetchall()
expected={
    "PAS-REAL-SHARE-IMAGE-QA": ("Synthetic image ticket", True),
    "https://example.invalid/PAS-REAL-SHARE-URL-QA": ("QA URL ticket", False)
}
assert len(rows)==2, "Expected exactly two saved items"
for barcode,title,thumb,count in rows:
    exp_title, has_thumbnail=expected[barcode]
    assert title.lower()==exp_title.lower() and count==1 and bool(thumb)==has_thumbnail
    print(f"Verified {title}: one saved item, thumbnail {bool(thumb)}")
assert not list((pathlib.Path(sys.argv[2])/"pending_imports").glob("*.json")), "Queue was not fully acknowledged"
print("Verified: both system shares saved once; queue empty")
PY
echo "XCTest result: $OUT/Result.xcresult"
