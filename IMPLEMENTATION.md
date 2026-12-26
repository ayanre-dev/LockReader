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
`protocol NovelSource { resolve(url); info(id); chapterList(id); chapter(ref); random() }`
- One file per site. A broken adapter disables only that site.
- Syosetu: use the official API (api.syosetu.com) for search, rankings and metadata. It does not supply chapter text, which comes from ncode.syosetu.com pages.
- Kakuyomu: web pages. Its terms (kakuyomu.jp/legal/tos) limit reuse to private use and allow blocking of heavy access.
- Before writing each adapter, read the site's current terms and robots.txt. If automated reading is disallowed, stop and ask the owner; offer an in-app browser instead. Syosetu's main terms have not been checked yet.
- One request at a time, at least 2 seconds apart, honest User-Agent. Fetch only the current and next 2 chapters. No bulk downloads. Skip age-restricted sites.
- Never bypass logins, paywalls or bot checks.
- Curated seed list (verify each via API): Mushoku Tensei n9669bk, Re:Zero n2267be, That Time I Got Reincarnated as a Slime n6316bn.
- Prefetch random picks so one is always ready. Avoid recent repeats.

## Failure handling
| Case | Behaviour |
|---|---|
| Offline | Read cache; random uses the prefetched novel or saved books; retry later |
| Timeout (10 s) or 5xx | Up to 2 retries with backoff, then message with Retry |
| 429 or 403 | Stop requesting that site, honor Retry-After, cool down; no retry loop |
| 404 or removed novel | Keep cached chapters, mark unavailable, pick another if random |
| Page layout changed | Validate title and body; reject empty or implausible text, never cache it over good text, show "site changed" |
| Captive portal or wrong host | Reject and keep cache |
| Storage full | Keep position, stop caching, tell the user |
| Corrupt cache | Discard that item only and refetch |
| Failure during a lock screen press | Keep current lines, show a short status, never blank |
| Nothing cached on first run offline | Offer EPUB import |

## Tests
M0 tests cover persisted sample changes, ActivityKit content encoding, and the in-app button across relaunch. Confirm the Live Activity button and re-signing on an iPhone. Later milestones cover parsing (ruby, images, odd EPUBs), position round trips, line breaking, the failure table with mocked networking, and corrupt storage recovery.
