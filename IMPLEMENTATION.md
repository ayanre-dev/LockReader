# IMPLEMENTATION.md

## Layout
- `App/` SwiftUI screens, reader web view.
- `Widget/` Live Activity presentation in the WidgetKit extension required by ActivityKit.
- `Shared/` reading intent and ActivityKit attributes. The historical sample attributes remain available to dismiss activities created by earlier installs.
- `Core/` Swift package: models, EPUB parsing, sources, pagination of lock screen lines, storage. No UIKit, so it is easy to test.
- `.github/workflows/build.yml`, `project.yml`, `Tests/Fixtures/`.

## Reader engine
- First choice: **foliate-js** (MIT) bundled locally inside WKWebView, pinned to a commit. Its API is not stable. In M1 verify vertical paging on iOS.
- Fallback if it fails M1: our own CSS multi-column paginator.
- Readium Swift was rejected for v1: its 3.0 release forces scrolling for vertical text. Recheck its current release before M1.
- Block remote requests and scripts from book content. Allow only our bundled reader script.
- Reject `encryption.xml` entries that indicate DRM (font obfuscation alone is fine).
- Guard against zip path traversal and unreasonable unpacked sizes.

## Lessons from Manatan (MIT, github.com/KolbyML/Manatan)
Based on a third-party summary of its reader (deepwiki.com/KolbyML/Manatan), not a code audit. Reader code is under `WebUI/src/features/ln/reader/`.
- Keep: CSS multi-column paging; a stable ID per paragraph or image for position; a guard so restoring a position cannot overwrite it.
- Slowness was not profiled. For us: lay out one chapter at a time, preload only the next, unpack and index once at import, no local server.
- Unlike Manatan's debounced save, also save immediately when the app goes to the background.
- If copying any code, keep its MIT notice.

## Position (the most important part)
`Position { bookID, chapterID, blockIndex, charOffset }`
- Offsets count Unicode grapheme clusters of normalized block text with ruby annotations (`rt`, `rp`) removed.
- Swift and the reader's JavaScript must use the same normalization. Test both against shared fixtures.
- Never store page numbers or line numbers.
- One store actor in the app owns writes. Writes are atomic. Keep the previous good file and restore it if decoding fails. Version the schema.

## Lock screen text
- Build three rows from the selected chapter's sanitized text blocks. Use the same whitespace normalization and grapheme coordinates as `position.js`. Ruby annotations and image markup do not contribute text. Use a conservative line width and hang closing Japanese punctuation with the preceding text when possible.
- Position version 2 keeps the current text anchor and Previous/Next history in one atomic record with the usual previous-file backup. Version 1 remains readable. An ordinary in-app move starts a new history at its saved anchor.
- A lock screen turn checks the session book and deadline and reads, calculates and commits inside one store call. A successful turn invalidates the reader's old owner. The reader refreshes when the app becomes active and when the app process handles a turn.

## Lock screen plumbing
- The Live Activity uses app-process `LiveActivityIntent` actions with the ActivityKit session ID. The saved book is checked again in the store after migration. The existing serial queue takes each delivered action through the store and ActivityKit update.
- The extension displays ActivityKit content. When an update fails, retain the previous lines and send a short status. Keep the combined static and dynamic payload under 4 KB. Preserve `NSSupportsLiveActivities`.
- The deadline is both the activity's stale date and the pause point for SwiftUI's control-row countdown. The countdown can reach zero while the app is suspended. The next app or intent run explicitly ends an expired activity. Starting again replaces the old activity with a new deadline at the same saved position.
- Stage 3 starts only with owner approval. First test App Group access after iLoader signing. The photo action runs in the app process through a Live Activity intent and keeps the user on the Lock Screen.
- The App Group check uses a disposable versioned marker in the group's cache. The app sends the expected challenge ID via ActivityKit and the extension must independently read a matching marker from disk. The probe tries the re-signed group first and the original entitlement second. iLoader derives the group from the re-signed app bundle ID and preserves the extension suffix. [iLoader signing source](https://github.com/nab138/isideload/blob/3ee31ce51ce703f3b128aae4a5021902ffd41d46/isideload/src/sideload/sideloader.rs)
- The image intent uses the same group resolution. It visits candidate files in order of spine distance, with earlier pages first on a tie. Within the saved spine file it ranks images by block distance and grapheme offset. It decodes the nearest usable asset, with no position write. The version-1 manifest can carry an optional spine image index. Older manifests scan individual chapter files on demand. Image I/O limits the thumbnail to 240 × 124 pixels. ActivityKit carries its UUID and an optional image presentation version. Older Live Activity payloads rebuild from the saved reading position and discard the previous thumbnail ID. The shared cache keeps eight disposable PNGs. Failures retain the current lines and say whether loading or display failed.

## CI
- Runner: macOS with a pinned Xcode. Generate the project with XcodeGen, build the device app without a paid certificate, ad-hoc sign both bundles, package and upload the re-signable IPA, and run the simulator tests.
- The Stage 3 check IPA carries the App Group entitlement in both code signatures. CI inspects the signed entitlements before packaging. The final group and authorization depend on the iLoader-signed install.
- No Apple ID or secrets in the repository.

## Sources
- The bundled Aozora catalog is a December 27, 2026 snapshot of the official extended UTF-8 index. It contains 2,488 modern-orthography Japanese fiction works with a Shift_JIS XHTML edition, excluding entries with multiple contributors, active copyright flags, unknown or post-1955 author death dates, or indexed titles that cannot be represented exactly in Shift_JIS. `Tools/update-aozora-catalog.py` regenerates the metadata from the ZIP. Source ZIP SHA-256 is `a615fa6ddb6ef3e0ad598337f5d08f1570c3d2aa51cc5d43a62998ca904905be`. [Official index](https://www.aozora.gr.jp/index_pages/person_all.html) ? [File usage rules](https://www.aozora.gr.jp/guide/kijyunn.html) ? [robots.txt](https://www.aozora.gr.jp/robots.txt)
- Download one HTTPS XHTML file at a time. Reject redirects, wrong media types and invalid title, body or credits. Allow 10 seconds per attempt and up to two retries on timeout or server failure. Stop on 403 or 429 and store the Retry-After deadline. Decode Shift_JIS, preserve ruby, render emphasis dots, and show gaiji as Unicode when identified or with their source description. Keep bibliographical credits as a chapter.
- A single prefetched candidate is kept in the same versioned, atomic book store as EPUBs. Unsaved Aozora works stay off the library shelf. Previously opened works remain available offline. Save adds the current work to the shelf. Shuffle uses a validated local pick. The coordinator serializes the intents, checks the ActivityKit session and deadline, and uses the last submitted book and text. A failed action updates the message while preserving the page.
- Pasted chapters come from the system text editor. Each chapter has a title and up to 128 KiB of plain text. A pasted book holds up to 16 chapters. Append retains IDs, bookmarks and the saved position. Both sources use the chapter sanitizer and the same stored reading positions as EPUBs.

## Tests
M0 tests cover persisted sample changes, ActivityKit content encoding, and the in-app button across relaunch. Confirm the Live Activity button and re-signing on an iPhone. Later milestones cover parsing (ruby, images, odd EPUBs), position round trips, line breaking, the failure table with mocked networking, and corrupt storage recovery.
