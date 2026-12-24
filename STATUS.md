# LockReader status

## M0 spike

The iOS 17 test app and Live Activity use one persisted sample. Both buttons change that sample. The app sends updates to ActivityKit. The bundled WidgetKit extension hosts the Live Activity presentation.

GitHub Actions ad-hoc signs the app and Live Activity extension for iLoader to re-sign, uploads the IPA, and runs unit and UI tests on an iPhone 16 simulator.

## Verification

Windows checks passed for the YAML configuration, Bash workflow syntax and original handoff documents.

The Live Activity-only build needs CI and device verification.

Use iLoader on Windows to import the IPA over the existing install with the same Apple Account. Open LockReader and start the Live Activity. Change the sample in the app, then authenticate and change it from the Live Activity. Check that both screens show the same sample after each change. Import the same IPA again with the app still installed and confirm the sample persists. If iOS clears the Live Activity during re-signing, start it again and retest the button. [iLoader documentation](https://github.com/nab138/iloader#how-to-use)

On the earlier spike IPA, the owner confirmed app-to-Live Activity sync and sample persistence after re-signing. The rectangular widget button updated the app and Live Activity, but the widget display stayed stale. The App Group probe remained inconclusive. The revised M0 scope focuses on the Live Activity and removes the widget and its App Group capability.

Apple documents that `staleDate` marks content stale. It does not end a Live Activity. An activity can remain visible on the Lock Screen for up to four hours after its eight-hour active limit. M0 does not schedule activity endings.

## Build tool pins and licenses

- Xcode 16.4 on macOS 15, Apple proprietary.
- XcodeGen 2.44.1, MIT.
- GitHub Actions checkout 4.2.2 and upload-artifact 4.6.2, MIT, pinned by commit.
- No third-party app libraries.
