# System Share extension QA

This opt-in acceptance test is separate from the deterministic queue UI tests in CI.
It requires a **dedicated, disposable iPhone 17 Pro simulator running iOS 26.5** named
with `Passo-QA` in its name. The script installs a local ad-hoc-signed synthetic
fixture app, presents the **actual system share sheet**, shares a generated QR
image and a non-routable URL, then opens Passo manually, interrupts confirmation,
saves both, relaunches, and verifies exactly one row per barcode plus thumbnail
association and an empty App Group queue using the isolated test store.
It neither reads the user's Photos library nor changes signing settings.

Run: `scripts/qa/system-share/run.sh <sandbox-simulator-UDID>`

If the system's sharing UI does not expose the extension button to accessibility,
the iPhone 17 Pro screenshot-confirmed coordinate is used and an XCTest screenshot
is retained. System sheet layout can change on other OS/device/locale combinations;
inspect screenshots and update the fixture rather than assuming another model is
compatible. The script refuses existing pending items; use a fresh QA simulator
rather than clearing unknown data.
