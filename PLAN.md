# PLAN.md

## Decided features
**Library and reader (like Apple Books)**
- Cover grid with progress, for imported DRM-free EPUBs and saved Aozora works and pasted books.
- Full-screen paged reader, inline images, table of contents, search, bookmarks.
- Black and white themes. Fonts: Mincho, Gothic, Maru Gothic. Text size and line spacing.
- Vertical (tategaki, right-to-left pages) and horizontal layouts.
- Highlights and dictionary lookup: later, not in v1.

**Lock screen**
- The Live Activity is the lock screen reader. The rectangular widget was explored in M0 and is outside the feature scope going forward.
- The text Live Activity shows three lines, Previous, Next and End. Start it from the app with a chosen session length.
- Image support is a separate stage that starts only after the owner approves the text build.
- Session length chosen by the user (iOS caps a Live Activity at 8 hours).
- One reading position shared by the Live Activity and reader.
- Black and white.

**What gets read**
- A session opens the last-read book. With no selected book, the app tries a random Aozora work.
- Next at the end of a chapter continues the same book. The last page stays visible at the end.
- Web sources and random picks belong to M4 and later.

**Reading sources**
- Import a DRM-free EPUB, open a public-domain Aozora pick, or paste a titled plain-text chapter and append to it.
- Aozora reads one work at a time, with one prefetched work and offline access to cached works. Save adds a pick to the library.
- Lock screen reading is enough. Do not block Instagram.

## Platform limits (do not try to work around)
- Live Activity buttons need an authenticated, unlocked phone (Face ID counts).
- iOS controls when a Live Activity can end while the app is suspended.
- Free Apple ID installs expire after 7 days.

## Milestones
**M0 Spike (gate).** CI produces a re-signable IPA with a test app and one Live Activity.
Accept: installs on the phone; changes from either button appear in the app and Live Activity; the sample survives re-signing.

**M1 Reader engine (gate).** Open one Japanese EPUB, paged, vertical and horizontal.
Accept: ruby, images and chapter jumps are correct; position survives relaunch and font change; page turns feel instant on the phone. Test a small and a large book.

The reader applies every text-size step from 14 to 36 immediately in either direction and keeps the reading anchor visible. Long-press selection supports native handles and Copy without furigana. Selection stays on the page, and horizontal swipes still turn pages when text is unselected.

**M2 Library.** Import, covers, delete, TOC, search, bookmarks, settings.
Accept: bad, DRM-protected, huge and duplicate files give a clear message and never crash.

- Store chapter content and image resources separately to avoid decoding the entire book on open.
- Keep an independent saved position for each book.
- Persist font, text size, line spacing, writing direction and theme across app relaunches.
- Verify M1 book and position migration before retiring the old files. Keep the original EPUB for new imports and keep positions and bookmarks when re-importing the same file.
- Preserve a safe subset of publisher styling, including emphasis dots, sideways-set numbers, and special-character images.

**M3 Lock screen.** Stage 1 builds the Core line engine. Stage 2 ships the text Live Activity and session controls, then stops for phone feedback. Accept after verifying 100 rapid presses, exact reversal across relaunch, cold buttons, shared position, and the session deadline.

Stage 3 begins with the App Group check in an iLoader-signed install. After shared access is confirmed, the photo control shows the nearest usable image in the EPUB spine, including image-only pages. An earlier page wins a tie. The photo control stays on the Lock Screen, reports load and display failures, and dims for a book without an image. Tapping the dimmed icon shows “No image in this book”. Toggling back restores the same lines.

**M4 Aozora and Paste Chapter.** Public-domain picks from the bundled Aozora catalog and manual plain-text paste. Both use the shared reader, storage and position. Save and Shuffle work from an authenticated Lock Screen with cached content. Accept with offline and malformed-response tests, Shift_JIS and gaiji checks, paste and append limits, and phone confirmation of cold Lock Screen controls.

**M6 Polish.** Accessibility labels, storage screen, export/import of library data.

## Open questions and assumptions
- Which computer installs the IPA? Assumed Windows.
- Default layout assumed vertical in the reader; lock screen is always horizontal.
