# LockReader status

## M0 spike

Implemented the iOS 17 test app, rectangular Lock Screen widget and one Live Activity. Each has a text-changing button. The app displays whether it can read a sample written by the widget. The Live Activity carries its own state.

The GitHub Actions workflow is configured to run unit and UI tests in an iPhone 16 simulator and package a re-signable IPA. It ad-hoc signs the app and extension with their App Group entitlements for the Windows sideloader to provision and re-sign.

## Verification

Windows checks passed for the YAML configuration, Bash workflow syntax and original handoff documents.

The Windows handoff contained only the project documents and had no Git repository or CI run. The Xcode build, simulator tests, artifact upload and phone acceptance are pending. If CI fails, paste the full log of the first failing step from **Actions → LockReader M0 → m0**.

Use iLoader on Windows to import the IPA directly onto an iPhone with iOS 17 or later. Test both Lock Screen buttons after Face ID or passcode authentication. Record the App Group status before and after the widget press. For the re-signing check, import the same IPA over the existing installation using the same Apple Account and leave the existing app installed. Check whether app and widget text persist. If iOS clears the Live Activity during re-signing, start it again and retest the button. [iLoader documentation](https://github.com/nab138/iloader#how-to-use)

Next gate: green CI and phone acceptance for M0.

Apple documents that `staleDate` marks content stale. It does not end a Live Activity. An activity can remain visible on the Lock Screen for up to four hours after its eight-hour active limit. M0 does not schedule activity endings.

## Build tool pins and licenses

- Xcode 16.4 on macOS 15, Apple proprietary.
- XcodeGen 2.44.1, MIT.
- GitHub Actions checkout 4.2.2 and upload-artifact 4.6.2, MIT, pinned by commit.
- No third-party app libraries.
