# PLAN.md

## Decided features
**Library and reader (like Apple Books)**
- Cover grid with progress, for imported DRM-free EPUBs and saved web novels.
- Full-screen paged reader, inline images, table of contents, search, bookmarks.
- Black and white themes. Fonts: Mincho, Gothic, Maru Gothic. Text size and line spacing.
- Vertical (tategaki, right-to-left pages) and horizontal layouts.
- Highlights and dictionary lookup: later, not in v1.

**Lock screen**
- Rectangular widget: 3 lines, tap for next 3, small buttons for previous and image.
- Live Activity: 3 lines, previous, next, image toggle, bookmark, shuffle.
- Session length chosen by the user (iOS caps a Live Activity at 8 hours).
- One reading position shared by widget, Live Activity and reader.
- Black and white.

**What gets read**
- A session resumes the chosen EPUB or saved novel.
- With nothing chosen, it opens chapter 1 of a random novel.
- Bookmark saves that novel to the library at the current line.
- Next at the end of a chapter continues the same novel. Shuffle picks another.
- Random pool: a mix of hand-picked anime-adapted web novels and popular Syosetu rankings.

**Web sources**
- Syosetu first, then Kakuyomu, then Aozora Bunko (mostly older literature). Paste a link to add a novel.
- Other sites only later, one adapter each.
- Lock screen reading is enough. Do not block Instagram.

## Platform limits (do not try to work around)
- Long press on a lock screen widget belongs to iOS. Images use a button.
- Widget and Live Activity buttons need an unlocked phone (Face ID counts).
- The app cannot remove the lock screen widget, and cannot promise to end a Live Activity at an exact time while not running.
- Free Apple ID installs expire after 7 days.

## Milestones
**M0 Spike (gate).** CI produces an unsigned IPA with a test app, widget and Live Activity.
Accept: installs on the phone; a button changes text while on the lock screen; report whether the App Group works after sideloading; survives a refresh.

**M1 Reader engine (gate).** Open one Japanese EPUB, paged, vertical and horizontal.
Accept: ruby, images and chapter jumps are correct; position survives relaunch and font change; page turns feel instant on the phone. Test a small and a large book.

**M2 Library.** Import, covers, delete, TOC, search, bookmarks, settings.
Accept: bad, DRM-protected, huge and duplicate files give a clear message and never crash.

**M3 Lock screen.** Widget, Live Activity, session timer, images.
Accept: 200 presses in a row keep the position correct; reader and lock screen agree; correct after reboot.

**M4 Web novels.** Syosetu, offline cache, random picks, save.
Accept: every failure in the table in IMPLEMENTATION.md has a passing test.

**M5 Kakuyomu, then Aozora.** Same acceptance as M4.

**M6 Polish.** Accessibility labels, storage screen, export/import of library data.

## Open questions and assumptions
- Which computer installs the IPA? Assumed Windows.
- Default layout assumed vertical in the reader; lock screen is always horizontal.
