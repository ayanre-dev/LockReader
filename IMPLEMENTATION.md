# IMPLEMENTATION.md

## Layout
- `App/` SwiftUI screens, reader web view.
- `Widget/` widget and Live Activity views only.
- `Shared/` intents, activity attributes, snapshot model, App Group lookup.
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
- Build lines from the position: about 12 characters on the widget, measured width on the Live Activity. Apply Japanese line-break rules (no punctuation at line start).
- "Previous" returns to the exact earlier start. Keep a history stack.
- Images become their own step; "image" shows the nearest one in the chapter, disabled if none.

## Lock screen plumbing
- Buttons use `LiveActivityIntent`, which runs in the app process. It may be launched cold in the background, so it must not depend on any UI being alive.
- Put the visible text in the Live Activity `ContentState` (keep well under 4 KB). Then the Live Activity still works if the App Group fails.
- The widget and images need the App Group. Sideload tools rename it. Resolve at runtime in both targets, in this order: configured ID, `ALTAppGroups` in Info.plist, groups in `embedded.mobileprovision`. Use the first whose container URL exists.
- If none works, show "Widget unavailable for this install" in the app and keep everything else working. Some tools may grant no group on a free account.
- Images in a Live Activity must be downscaled first.
- Set `NSSupportsLiveActivities`. Use `staleDate` for session end; end the activity on the next run after it.

## CI
- Runner: macOS with a pinned Xcode. Steps: XcodeGen, unit tests, simulator tests, device build without a paid certificate, ad-hoc sign app and extension **with entitlements**, zip as IPA, upload.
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
Parsing (ruby, images, odd EPUBs), position round trips, line breaking, every table row above with a mocked network, corrupt storage recovery, App Group resolution.
