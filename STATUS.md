# LockReader status

## M0 spike

The iOS 17 test app, rectangular Lock Screen widget and Live Activity use one shared sample. Each button changes that sample. The app publishes the sample to the widget and any active Live Activity. The App Group status reports when the widget has read the shared sample.

The GitHub Actions workflow is configured to package a re-signable IPA and then run unit and UI tests in an iPhone 16 simulator. It ad-hoc signs the app and extension with their App Group entitlements for the Windows sideloader to provision and re-sign.

## Verification

Windows checks passed for the YAML configuration, Bash workflow syntax and original handoff documents.

GitHub Actions passed on the Intel macOS 15 runner with Xcode 16.4. The run built and uploaded the device IPA and passed three unit tests and the simulator UI test. The downloaded IPA contains both the app and its WidgetKit extension. [Green run](https://github.com/ayanre-dev/LockReader/actions/runs/51663949190) · [IPA artifact](https://github.com/ayanre-dev/LockReader/actions/runs/51663949190/artifacts/17798799769)

Use iLoader on Windows to import the IPA directly onto an iPhone with iOS 17 or later. Start the Live Activity, then press each of the three buttons in turn and confirm the app, widget and Live Activity show the same sample. Authenticate before pressing either Lock Screen button. Record the App Group status before and after the widget press. For the re-signing check, import the same IPA over the existing installation using the same Apple Account and leave the existing app installed. Check whether app and widget text persist. If iOS clears the Live Activity during re-signing, start it again and retest the button. [iLoader documentation](https://github.com/nab138/iloader#how-to-use)

Phone acceptance for M0 is pending.

Apple documents that `staleDate` marks content stale. It does not end a Live Activity. An activity can remain visible on the Lock Screen for up to four hours after its eight-hour active limit. M0 does not schedule activity endings.

## Build tool pins and licenses

- Xcode 16.4 on macOS 15, Apple proprietary.
- XcodeGen 2.44.1, MIT.
- GitHub Actions checkout 4.2.2 and upload-artifact 4.6.2, MIT, pinned by commit.
- No third-party app libraries.
