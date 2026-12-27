# Photo picker fallback QA

The regular CI suite skips this opt-in interaction test because it changes a
simulator's photo library. On a dedicated disposable Passo QA iPhone 17 Pro /
iOS 26.5 simulator **only**, use a single synthetic image (e.g. plain blue box)
without text or codes. Load it with `xcrun simctl addmedia <QA-UDID> image.png`.
Set `TEST_RUNNER_PASSO_PHOTO_QA=1` and run
`PassoUITests/PassoUITests/testPhotoPickerSyntheticFixture` on that exact simulator.
The test opens the real Photos picker, selects the fixture, verifies explicit
manual recognition and saves locally. It records screenshots; verify the system
picker screenshot if the remote sheet does not expose accessible thumbnails.
Never perform this on a user's device or photo library.
