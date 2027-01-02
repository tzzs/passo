# OS Photos → Passo share QA

This synthetic fixture contains a QR with the non-sensitive string
`PAS-PHOTOS-SHARE-QA`, title "Synthetic Photos ticket", IMAX label and a
future date/time. Use ONLY the dedicated iPhone 17 Pro / iOS 26.5 simulator
named Passo-QA. Never add synthetic media to a user's physical device/library.

1. Run the regular suite and existing blue-photo + companion-share fixtures
   first; the stock Photos test adds a second image and therefore changes the
   picker ordering.
2. Add this fixture using `xcrun simctl addmedia <dedicated QA UDID> scripts/qa/photos-share/synthetic-ticket.png`.
3. Run `TEST_RUNNER_PASSO_PHOTOS_SHARE_QA=1 xcodebuild test ... -only-testing:PassoUITests/PassoUITests/testPhotosAppShareSyntheticTicket`
   on the dedicated simulator, with ad-hoc simulator signing as used by
   `scripts/qa/system-share/run.sh`.
4. The real Photos app shares the synthetic ticket into Passo. The user opens
   Passo manually, verifies the parsed editable draft and saves only after
   confirmation. Reopening should not present the same draft again.
5. Verify the isolated SwiftData store read-only contains exactly one row with
   the synthetic barcode and a thumbnail, and App Group pending imports are empty.

Coordinates if required are specific to the dedicated simulated OS/device.
Do not use this test against real personal Photos, iCloud, Wallet or accounts.
