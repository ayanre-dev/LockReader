# LockReader status

## Current handoff

- **Previous green build:** M4 follow-up commit `64b2ab1`. CI built and uploaded `LockReader.ipa` and passed 58 unit tests and one simulator UI test. Windows verified the archive, both bundle IDs and the catalog. Install over the existing app with the same Apple Account. [Green CI](https://github.com/ayanre-dev/LockReader/actions/runs/52238279534) ? [LockReader.ipa](https://github.com/ayanre-dev/LockReader/actions/runs/52238279534/artifacts/18025454935)
- **M4 follow-up:** Aozora reader Save shows **Saved** after saving. Lock Screen Shuffle submits the new page before best-effort prefetch, and reports why Shuffle is unavailable in EPUBs and pasted books. Aozora and pasted books receive generated vertical Mincho covers, including saved copies. Aozora caches up to eight work-numbered illustrations, with a 768 KiB limit per image. A missing illustration leaves the text readable and the Lock Screen can use the cover. The cold intent, 160 pt layout, and signing still need the phone checks below.
- **M4 implementation:** `1fe788f` adds four public-domain Aozora works, one prefetched pick, cached Save and Shuffle intents, and source credits. `0cdd995` adds manual plain-text paste and append. Offline, invalid-response, Retry-After, Shift_JIS, gaiji, paste-limit and cold-store tests passed. Physical cold intents, layout and iLoader signing are pending. The owner previously confirmed the M3 image toggle on their iPhone.
- **Expanded Aozora catalog:** The bundled official index snapshot expands the random pool to 2,488 public-domain works by 149 authors and retains the original editions and book IDs. The catalog and offline fallback tests passed.
- **EPUB timings:** The illustrated benchmark passed in M4 after making its simulator window key and adding named checkpoints. The existing assertions and timeout were retained. One sample took 2.975 s to import, 5.809 s from import start to first readable page, 0.605 s to jump to the last illustrated chapter, and 1.731 s to reopen its saved page. The separate storage test measured 3.011 s parsing and 1.080 s saving, and the UI test measured 12.040 s to the library. The two previous timing failures are recorded below. Progressive EPUB import remains a proposal. [M4 timing run](https://github.com/ayanre-dev/LockReader/actions/runs/52087460073)


### UI redesign Stage 2

- **Ready for phone testing.** Build `c4c3785` passed 56 unit tests and four simulator UI tests on the single run. Reviewed 30 screenshots in Black, White and Sepia and verified the IPA archive and both bundle IDs. Phone signing, gestures, Copy, saved-position behavior and Lock Screen sync are pending. [Green CI](https://github.com/ayanre-dev/LockReader/actions/runs/52384953147) · [Stage 2 IPA](https://github.com/ayanre-dev/LockReader/actions/runs/52384953147/artifacts/18088216252) · [Screenshots](https://github.com/ayanre-dev/LockReader/actions/runs/52384953147/artifacts/18089851180)
- The test-only WebKit warm-up took 3.345 s. The font-size test passed after a 2.252 s initial load. The illustrated EPUB took 3.037 s to import, 3.597 s for the first-page wait, 6.698 s from import start to the first readable page, and 2.984 s to reopen the saved page. The previous run took 29.494 s for the first-page wait and timed out in the font-size test. [Previous timing run](https://github.com/ayanre-dev/LockReader/actions/runs/52376104921/attempts/2)
- Candidate `3b76655` adds the full-screen reader, floating controls and the Aa panel. CI built the IPA and passed all four simulator UI tests. Reviewed all 30 screenshots in Black, White and Sepia. The archive and both bundle IDs were verified on Windows. Phone signing, gestures, Copy, saved-position behavior and Lock Screen sync still need a device check. [Stage 2 IPA](https://github.com/ayanre-dev/LockReader/actions/runs/52361803834/artifacts/18077268491) · [Screenshots](https://github.com/ayanre-dev/LockReader/actions/runs/52361803834/artifacts/18079702521)
- Earlier CI runs hit the two-failure cutoff when `ReaderWebTests.testIllustratedEPUBLoadTimings` timed out at `import-first-page` twice. The second run measured 2.757 s to import and 19.465 s for the separate launch-to-library check. First readable page and saved-page relaunch timings were unavailable. [First timeout](https://github.com/ayanre-dev/LockReader/actions/runs/52318601709) · [Second timeout](https://github.com/ayanre-dev/LockReader/actions/runs/52361803834)

### UI redesign Stage 1

- Build `5b46ed6` removed diagnostic UI and added Black, White and Sepia. CI passed 55 unit tests and four simulator UI tests. The IPA archive, bundle IDs and compiled accent catalog were verified. All 27 captures were reviewed for clipping and overlap. Native selection handles, cursor tint, iLoader signing and theme updates on a running Lock Screen activity still need the owner's iPhone check. [Green CI](https://github.com/ayanre-dev/LockReader/actions/runs/52310324143) ? [Stage 1 IPA](https://github.com/ayanre-dev/LockReader/actions/runs/52310324143/artifacts/18058385062) ? [Screenshots](https://github.com/ayanre-dev/LockReader/actions/runs/52310324143/artifacts/18059725864)
- Prior screenshot runs stopped after the test could not reach Copy and Layout via the reader toolbar. The authorized rerun opened the iOS overflow menu and passed in all themes. [First failure](https://github.com/ayanre-dev/LockReader/actions/runs/52243999312) ? [Second failure](https://github.com/ayanre-dev/LockReader/actions/runs/52246871241)
- Removed sample-only tests `testSampleStartsAtAAndAlternatesAcrossStoreInstances`, `testExistingInstallSampleIsUsedByTheLiveActivity` and `testOnlyActiveAndStaleRunAndEndedIsDismissed`. Removed probe-only tests `testIndependentReadRequiresTheExactChallengeInTheSharedGroup`, `testNoAccessibleGroupIsReportedAsUnavailable` and `testProbeChallengeFitsInTheActivityPayload`. Kept the real image group, image cache, queued updates, and book-selection tests.

### Next phone checks

1. Install the IPA over the existing app. Check EPUB, Aozora, and pasted positions and bookmarks. Check generated covers on saved Aozora and pasted books, including a long title.
2. Open an Aozora work. Tap **Save** twice and confirm it shows **Saved** and the shelf lists the work once. Shuffle in the reader, then reopen the saved work at the same position.
3. Start an Aozora Live Activity. Swipe away the app, authenticate, and tap Shuffle twice. Check that the new page appears first and that Save, Previous, Next, and the countdown still work. Repeat offline with and without a ready pick, and after the session expires. Check the fit within 160 pt in both display modes.
4. Start sessions for an EPUB and a pasted book. Tap dimmed Shuffle and check for the message with the same page still visible. In the pasted book, use the photo button to show the cover. Verify the EPUB's original illustration and text toggle still work.
5. Open an illustrated Aozora work such as ??????? online. After caching, check the illustration in the reader and through the Lock Screen photo button in Airplane Mode. Try a previously cached work, retest a pasted chapter append, and check EPUB swipes, Copy and font-size changes.

### Earlier phone checks

1. Show an illustration on the authenticated Lock Screen. Check image sharpness, side controls and countdown fit, then toggle back to the same lines.
2. Enable **Layout → Keep screen awake**. Check that a visible reading page stays awake and that the library follows the phone's normal Auto-Lock setting.
3. Import a large illustrated EPUB and check for prompt progress. Turn through two chapter boundaries, including one immediately after opening a chapter and one after a pause. Relaunch and verify the same book and saved place.

## M0 spike

The iOS 17 test app and Live Activity use one persisted sample. Both buttons change that sample. The app sends updates to ActivityKit. The bundled WidgetKit extension hosts the Live Activity presentation.

GitHub Actions ad-hoc signs the app and Live Activity extension for iLoader to re-sign, uploads the IPA, and runs unit and UI tests on an iPhone 16 simulator. Follow-up M0 commit `8bd2411` serializes ActivityKit sends, reads the latest saved sample at send time, and immediately dismisses ended activities while counting only active or stale activities as running. The new queue and lifecycle tests passed in CI. [M0 follow-up CI](https://github.com/ayanre-dev/LockReader/actions/runs/51672257094)

## M1 reader engine

M1 opens one locally imported EPUB at a time, with vertical Japanese pagination by default, a horizontal layout option, chapter jumps, and text-size controls. Saved positions use book and chapter IDs, a block index, and a grapheme offset. Book markup is reduced to a safe local subset before WebKit renders it. The current reader supports reflowable UTF-8 XHTML, ruby, and local PNG, JPEG, GIF, and WebP images. It uses the EPUB spine for page turns and prefers EPUB 3 navigation or EPUB 2 NCX entries for chapter jumps, including anchors within one file. Spine headings cover books without usable chapter links.

GitHub Actions passed the device build and IPA upload, import and position tests, M0 regressions, and the Foliate WebKit test on an iOS 18.5 simulator. The simulator verified vertical page advance, ruby, local image loading, anchor retention after font size and writing mode changes, and a chapter jump. Foliate remains the engine. The test-only Xcode 16.4 WebKit overlay fix stays outside the device IPA. [Passing M1 CI](https://github.com/ayanre-dev/LockReader/actions/runs/51677257838) · [M1 IPA](https://github.com/ayanre-dev/LockReader/actions/runs/51677257838/artifacts/17806041009)

M1 still needs an iPhone check for visual quality, page-turn speed on both original fixtures, position across a full relaunch, invalid and protected file messages, and the Live Activity on the same install.


### M1 follow-up

Horizontal swipes and left/right reading-area taps share the page buttons' turning operation. The footer shows the current reflowed page within the spine section. Saved locations still use text anchors. Reopen the EPUB from Files to get its indexed chapter links and SVG-wrapped raster illustrations.

The sanitizer rebuilds direct raster images inside SVG wrappers. Reader failures release the load state so Retry chapter or Resume can reopen the saved position. The original review fixture tests the image allowlist, the saved glyph's viewport geometry after a delay and after restoring a new reader from disk, and retry after a rejected chapter and a simulated web-process termination callback. The four deferred review items are listed under M2 in PLAN.md.

Follow-up CI passed, including SVG raster extraction, delayed glyph visibility after reflow and reopening from disk, retry after rejected chapter loads, and simulated web-process termination. The device IPA was downloaded and checked. M1 remains open for the owner's phone checks of touch gestures, chapter targets in their EPUB, visual position after a full relaunch, and large-book speed. [Follow-up CI](https://github.com/ayanre-dev/LockReader/actions/runs/51682631644) · [IPA artifact](https://github.com/ayanre-dev/LockReader/actions/runs/51682631644/artifacts/17807693538)
### M1 font sizing and Copy

Before the change, iOS 18.5 WebKit rendered all three sampled vertical paragraphs at 40 px when the reader requested 30 px, and at 38 px when it requested 28 px. Both computed size and glyph measurements showed the extra scaling. The chapter iframe now disables automatic text inflation so the requested size drives reflow around the existing saved anchor. [Baseline simulator run](https://github.com/ayanre-dev/LockReader/actions/runs/51774185914)

WebKit receives long presses directly for native selection handles. The reader toolbar Copy reads the current selection from the trusted reader page and writes plain text. Ruby annotations render from CSS-generated text, which keeps them out of native plain-text selections. UIKit recognizes horizontal swipes and side taps, with a long-press guard and a selection check before it turns a page. The chapter iframe still disallows scripts and uses the same sanitizer and policy.

The first two builds of font sizing and Copy failed because the Copy and swipe test did not see events from the sandboxed chapter. The font sweep passed in the manual run. The UIKit and toolbar Copy build passed CI. Simulator tests measured three paragraphs on all 46 size steps, checked that the saved glyph stayed visible, verified the furigana-free selection text, and checked that gesture-driven page turns respect selection. The IPA was downloaded and verified. [Passing CI](https://github.com/ayanre-dev/LockReader/actions/runs/51778891485) · [IPA artifact](https://github.com/ayanre-dev/LockReader/actions/runs/51778891485/artifacts/17845009637) [Earlier simulator log](https://github.com/ayanre-dev/LockReader/actions/runs/51776189282) Physical iPhone font rendering, native selection handles, and the system clipboard are still phone checks.

## M2 library

The library imports local EPUBs, displays covers, and asks for confirmation before deleting a book. Chapters opens the table of contents. Search and bookmarks jump to saved text coordinates. Layout saves font, size, line spacing, writing direction and theme across launches.

On upgrade, the reader writes and reads back the M1 book and position under the same EPUB SHA-256 ID before moving the legacy files to `M1-backup`. Each book has its own saved position and bookmarks. The store rejects late position writes from an older reader session for the same book. Chapter HTML and raster images are loaded from separate files as needed. Future imports retain their original EPUB. Please re-import the exact original file of your M1 book to restore publisher styling. That import uses the same book ID and keeps your position and bookmarks.

The reader translates allowlisted emphasis dots, combined or sideways numbers, and inline character images into its own styles. It supports inline styles and simple selectors in local chapter stylesheets. The sanitizer and chapter script restrictions remain in force. Imports are bounded and still parse all chapters once before saving. Very large books near the import limit and long searches remain phone performance checks.

GitHub Actions passed the device build, IPA upload, 19 unit tests and the existing simulator UI test on commit `13d92e9`. Tests covered interrupted M1 migration, independent positions across books and reader sessions, duplicate re-import with bookmarks, corrupt chapter isolation, a 64-chapter illustrated EPUB, and actual WebKit rendering and saved text visibility after reopening. The M1 font sweep, Copy and retry tests passed on this run. Windows checks validated the original fixture, shared grapheme cases and contents of the downloaded IPA. [M2 CI](https://github.com/ayanre-dev/LockReader/actions/runs/51831293888) · [M2 IPA](https://github.com/ayanre-dev/LockReader/actions/runs/51831293888/artifacts/17866676393)

An earlier simulator run reported WebKit's computed emphasis value as `dot` and the test expected its expanded spelling. That assertion was corrected. The same run also timed out in the existing chapter-retry test. Retry passed on the final run and stays on the phone checklist. The unfinished M1 phone checks above still apply. [Earlier CI log](https://github.com/ayanre-dev/LockReader/actions/runs/51829449065)

### Phone checklist

1. In Windows, import the M2 IPA into iLoader with the same Apple Account and install it over M1. Open your migrated book and check the same sentence is visible before re-importing the exact original EPUB. Confirm your place is still there afterward.
2. Import a second EPUB, check both covers and the table of contents, then leave each book on a different sentence. Force-close and reopen LockReader, then verify both positions. Search for Japanese text, open a result, save a bookmark, and reopen it after another launch.
3. Change font, size, spacing, direction and theme, then relaunch. Cycle the font size down to 14 and back up to 36 in both directions. Check immediately rendered text, the same visible sentence, ruby, emphasis dots, sideways numbers, inline characters and SVG-wrapped illustrations.
4. Verify page buttons, side taps and swipes. Long-press, adjust selection handles and paste copied text into Notes. Check that selection keeps the page still, Copy omits furigana, and swipes work again after clearing selection.
5. Open a large illustrated EPUB and check import and page-turn speed. Try an invalid and a protected EPUB, then reopen a valid one. Cancel deletion once, then confirm deletion of a test book and check the other book remains. Retry any chapter that fails to open.
6. Start the Live Activity and use both buttons to verify the app and Lock Screen stay in sync.

### M2 last-read and storage follow-up

The app remembers the last book opened and resumes it on launch. The Live Activity gets its book title and ID from the same saved selection and still displays the sample. When the selected book is deleted or unreadable, the activity clears its title and the library remains available. On older installs with multiple books and no saved selection, choose a book once to establish it.

The store removes unreferenced book generations after an import and on library scans. It reads the current and backup manifests independently before removing anything. It retains generations if a reference is unreadable or if a missing primary manifest leaves a previously verified generation without a clear owner.

GitHub Actions passed the device build, IPA upload, 24 unit tests and one simulator UI test on commit `0790394`. The new tests cover restoring the last-read selection, the Live Activity following it, deleting or damaging the selected book, cleaning up failed imports, and keeping current and backup generations. The existing Copy-and-swipe simulator test timed out in the first run and passed in the final run. The downloaded IPA passed archive and bundle ID checks. [Green CI](https://github.com/ayanre-dev/LockReader/actions/runs/51834316866) · [IPA](https://github.com/ayanre-dev/LockReader/actions/runs/51834316866/artifacts/17867569081)

Phone checks for this follow-up are pending. Open two books in turn, force-close and reopen LockReader, and compare the resumed book with the Live Activity title. Delete that book and confirm the library and sample remain available. The earlier M1 phone checks still apply.

## M3 text Live Activity

The unchanged M2 baseline passed 24 unit tests and one simulator UI test before M3 edits. [Baseline CI](https://github.com/ayanre-dev/LockReader/actions/runs/51837076094)

Stage 1 builds three lines from sanitized chapter text, excludes ruby annotations, and uses the app's grapheme coordinates. The per-book position record now writes version 2 with Previous and Next history and still reads version 1. Each lock screen move commits the position and its history together and invalidates the old in-app reader session.

Stage 2 adds Previous, Next and End in the Live Activity, with Start and a duration picker in the app. The app and the Lock Screen use the same last-read EPUB and position. The chosen font is applied with monochrome styling. Expired sessions display finished from the stale date and end the next time the app or intent runs. The M0 sample controls have been replaced in the app. The UI persistence test now exercises the actual session controls.

Stage 2 commit `ef8bee2` passed the device build, IPA upload, 30 unit tests and one simulator UI test. Windows verified the IPA archive, both bundle IDs, the reading activity and the bundled reader. The six shared grapheme fixtures passed locally and in CI. Coverage includes 100 rapid turns in each direction with an exact round trip after reopening the store, legacy migration through the turn path without a reader UI, stale reader writes, book switches and deletion, chapter and book boundaries, corrupt chapters, expiry and the combined ActivityKit payload size. The Core-only run passed all its new tests and timed out in the existing Copy-and-swipe test. Copy and swipe passed in the final run. [Stage 2 CI](https://github.com/ayanre-dev/LockReader/actions/runs/51839693544) · [iLoader IPA](https://github.com/ayanre-dev/LockReader/actions/runs/51839693544/artifacts/17868888205) · [Core-only run](https://github.com/ayanre-dev/LockReader/actions/runs/51839031700)

Physical iPhone checks remain open. Text wrapping uses a conservative width estimate, so check legibility on the actual Lock Screen with each font. The app queues each action delivered by iOS. The cold-path test uses a fresh store without reader UI. iOS delivery after swiping away the app, Live Activity signing and release timing still need the owner's check. Stage 3 is gated on the owner's result and approval.

### M3 Previous history cap

The position record and its backup retain at most 500 Previous anchors on a successful position write. Going farther back recalculates chapter pages from their text, preserving the original in-app starting offset and continuing across chapter boundaries. Existing position records are read in place and shortened on the next successful write.

Commit `0aae3db` passed the IPA build, 31 unit tests and one simulator UI test. The regression test advances and reverses 1,005 turns across chapters, reopens an oversized existing save, and compares every returned line and anchor. The initial run stopped on a Swift diagnostic in the test helper. The helper was split into separate file-read and decode statements for the passing run. The existing M3 iPhone checks remain open. [Green CI](https://github.com/ayanre-dev/LockReader/actions/runs/51923872282) · [IPA](https://github.com/ayanre-dev/LockReader/actions/runs/51923872282/artifacts/17902013369)

### M3 Stage 2 phone checklist

1. Install the M3 IPA over your existing install with the same Apple Account in iLoader. Open LockReader, confirm your book and place survived, then open **Lock Screen** and start a session. Check that any old sample activity disappears and one reading activity appears.
2. Check all three rows with Japanese, English, ruby and emoji. Change the app's font to Mincho, Gothic and Rounded and compare the Lock Screen result. Page across punctuation and check for repeated or missing text.
3. Swipe LockReader away, authenticate, and try Next and Previous from the Lock Screen without opening the app. Do rapid turns, reverse them, and compare the same starting sentence. Reopen the app and confirm it lands where you left off on the Lock Screen.
4. With a session running, switch to another book, or delete the session's book using a test copy. Check that the old buttons leave the other book's position alone.
5. End the session from the app and the Lock Screen. Start a one-minute session and watch the control-row countdown reach `0:00`. Tap Next after zero and confirm the activity ends at the same reading position. Repeat by reopening the app after expiry. Start a longer session and press Start again with one minute selected. Check that one activity remains, the countdown reflects one minute, and the book stays in place.

### M3 Stage 2 countdown follow-up

The control row uses SwiftUI's system timer with the session deadline as the pause time so the countdown can reach `0:00` while the app is suspended. The regular finished message can appear when the presentation is refreshed. The app or an activity action ends expired sessions without advancing. Pressing Start again ends the previous activity and requests a new one with the chosen duration at the same reading position. The Lock Screen layout budgets 159 points with a status message. Physical countdown rendering and replacement timing remain phone checks. [Apple timer documentation](https://developer.apple.com/documentation/widgetkit/displaying-dynamic-dates) · [Apple Live Activity layout documentation](https://developer.apple.com/documentation/activitykit/displaying-live-data-with-live-activities)

Commit `b402645` passed the IPA build, 33 unit tests and one simulator UI test. The new tests cover replacing a running session with a one-minute deadline at the same saved position and rejecting expired turns in both directions. The IPA archive, bundle IDs and the timer symbol in the extension binary were verified on Windows. [Green CI](https://github.com/ayanre-dev/LockReader/actions/runs/51925457809) · [IPA](https://github.com/ayanre-dev/LockReader/actions/runs/51925457809/artifacts/17903710667)

### M3 Stage 3 App Group check

The unchanged Stage 2 baseline on `8b54c57` passed 33 unit tests and one simulator UI test. [Baseline CI](https://github.com/ayanre-dev/LockReader/actions/runs/51927146361)

The first Stage 3 build adds **Check App Group** to Lock Screen settings. A successful app write is provisional. The Live Activity reports **App Group: shared** only after its extension reads the exact challenge from the group cache. The check resolves iLoader's re-signed identifier from the signed bundle IDs. Both bundles carry the requested entitlement in CI. The probe uses its own disposable cache file and leaves the library and position in their current storage.

Commit `15a5251` passed the device build, both signed entitlement checks, 37 unit tests and one simulator UI test. The probe tests cover renamed bundle IDs, an independent read of the exact challenge, unavailable containers, and ActivityKit payload size. Windows verified the IPA archive and both bundle IDs. The earlier run passed the probe tests and timed out in the existing Copy-and-swipe test. The same commit passed on retry with the test and timeout unchanged. Physical iLoader-signed access is the checkpoint for choosing the image toggle or the in-app image fallback. [Green CI](https://github.com/ayanre-dev/LockReader/actions/runs/51931068473) · [App Group check IPA](https://github.com/ayanre-dev/LockReader/actions/runs/51931068473/artifacts/17905358046) · [Earlier run](https://github.com/ayanre-dev/LockReader/actions/runs/51929030216)

1. Install the **M3 App Group** IPA over the existing install with the same Apple Account in iLoader. Keep the Live Activity extension if prompted.
2. Open an EPUB, tap **Lock Screen**, and start a session for at least five minutes. Tap **Check App Group** and note the message in the app.
3. Lock the phone and read the **App Group** result next to the book title. Send back both messages. If the activity itself is missing, say so.

The owner reported **App Group: shared**, confirming that the extension independently read the app's check file after iLoader signing.

### M3 Stage 3 illustration toggle

The Live Activity's photo button switches between the nearest illustration and the reading lines. It is disabled in chapters without images. Previous and Next return to text at the new page. The toggle and thumbnail cache do not write the reading position. The cache retains eight recent thumbnails. Missing or damaged illustrations leave the text available. Expired actions still end the current session.

Commit `b60c98e` passed device signing checks, 40 unit tests and one simulator UI test. The three new tests cover nearest-image selection, bounded thumbnail size, shared-cache reads, toggling at the same position, corrupt illustrations, text-only chapters and expiry. Windows verified the IPA archive and confirmed the image intent in both bundles. The unchanged baseline rerun timed out in two WebKit tests. The first image run passed the new tests, then hit the job limit after the simulator's WebKit GPU process became unresponsive during the font-size sweep. The full suite passed on retry with the same commit, tests and timeout. Actual image rendering, control-row fit, and iLoader signing on this build remain phone checks. [Green CI](https://github.com/ayanre-dev/LockReader/actions/runs/51988369232) · [Images IPA](https://github.com/ayanre-dev/LockReader/actions/runs/51988369232/artifacts/17928065688) · [First image run](https://github.com/ayanre-dev/LockReader/actions/runs/51984572301) · [Baseline rerun](https://github.com/ayanre-dev/LockReader/actions/runs/51983814740)

1. Install the M3 Images IPA in iLoader over the existing build and keep the extension. Open a chapter with an illustration and start a Lock Screen session.
2. Tap the photo icon. Check that it displays the closest illustration. Tap the text icon and check that the same lines return. Try Previous or Next while viewing an image and check that it turns the page and shows text again.
3. Try a text-only book. The photo icon should appear dimmed and tapping it should show “No image in this book” on the Lock Screen. Swipe away the app and test the photo button again in an illustrated book. Compare the saved position after reopening.

### M3 Stage 3 split-spine image follow-up

The old photo button was disabled by the current spine file's image flag. The new lookup searches outward from the saved position, including illustration-only pages, and prefers the earlier page on a tie. It skips a damaged asset when it can find a usable one. The photo action stays interactive even when dimmed so iOS can deliver the intent and show the no-image message. Existing activities rebuild image state from the saved position, with the same session deadline.

The original split-spine EPUB fixture reproduced the missing image on the old code. It covers earlier-image ties and searching backwards from the last text page. Additional tests cover old activity payloads and manifests, corrupt-image fallback, a cache display failure and unchanged text and position. The first fix run passed the spine lookup and exposed a mismatch in the upgrade test's expected rows. The test now checks the displayed sentence plus both blank rows. [Regression CI](https://github.com/ayanre-dev/LockReader/actions/runs/52000914716) · [First fix run](https://github.com/ayanre-dev/LockReader/actions/runs/52001295933)

Commit `f75bce3` passed the device build, signing, 42 unit tests and one simulator UI test. The IPA archive was verified on Windows. The previous run hit `ReaderStateTimeout` in the existing Copy-and-swipe test. The rerun used the same commit, tests and timeouts. The owner confirmed the Lock Screen image toggle works on their iPhone after installing the latest IPA in iLoader. The other phone checks are tracked below. [Green CI](https://github.com/ayanre-dev/LockReader/actions/runs/52005761341) · [IPA](https://github.com/ayanre-dev/LockReader/actions/runs/52005761341/artifacts/17933738424) · [Previous run](https://github.com/ayanre-dev/LockReader/actions/runs/52003526155)

1. Install `LockReader-M3-SplitImages.ipa` over the current build in iLoader with the same Apple Account. If an existing activity survives signing, launch LockReader once and check that its deadline and reading position carry over.
2. Import `Tests/Fixtures/M3-SplitChapter.epub`. Start a session at “川沿いを歩いた。” On the authenticated Lock Screen, the photo tap should show the earlier illustration. Toggle back and check the same sentence, then reopen the app and check the saved place.
3. Repeat after swiping LockReader away. In a text-only book, tap the dimmed icon and check for “No image in this book”. Confirm the app stays closed through the photo taps and the control row fits.

## Reader fixes and Syosetu check

The Live Activity uses a 128 pt image area, side controls, and a thumbnail up to 660 × 384 px. **Keep screen awake** defaults off and applies while the reader is visible and active. EPUB launch reuses the validated opening chapter. Shelf refreshes skip repeated cleanup, covers are downsampled off the main actor, and import shows progress immediately. The reader preloads one following chapter after the current page is visible. Page turns use the normal load immediately if the preload is unavailable.

The 64-chapter, 2.24 MB original fixture ran on iOS simulator CI. Baseline → first performance build, in seconds: launch to library 12.71 → 9.68, import 2.86 → 2.19, open book 1.88 → 1.26, jump to the illustrated chapter 0.51 → 0.35, restore it to a readable page 2.94 → 1.81. These are single samples. The later pre-M4 simulator launch took 30.24 s. These simulator samples do not establish a device launch improvement. [Baseline](https://github.com/ayanre-dev/LockReader/actions/runs/52010566870) · [Passing performance build](https://github.com/ayanre-dev/LockReader/actions/runs/52012700043)

On the last pre-M4 run, the first chapter finished sanitizing in 0.073 s. Whole-book parsing took 5.025 s and verified storage another 1.117 s. Progressive import could defer about 5 s of parsing on that sample. The visible-page benchmark timed out before reporting first-readable time. Progressive import would require staging partial data, handling damaged later chapters, and preserving the prior library and saved position until verification succeeds.

Commit `856f480` built an IPA and passed 45 of 46 unit tests and the simulator UI test, including the preload generation and position regression. The illustrated EPUB timing test hit `ReaderStateTimeout` on two builds, so CI is red and retries stopped. Phone checks remain open. [First benchmark timeout](https://github.com/ayanre-dev/LockReader/actions/runs/52013009700) · [Latest CI](https://github.com/ayanre-dev/LockReader/actions/runs/52013586144) · [IPA](https://github.com/ayanre-dev/LockReader/actions/runs/52013586144/artifacts/17937436843)

The owner cancelled Syosetu and Kakuyomu. M4 uses Aozora's public-domain catalog and manual paste. [Aozora file usage rules](https://www.aozora.gr.jp/guide/kijyunn.html)

## M0 verification

Windows checks passed for the YAML configuration, Bash workflow syntax and original handoff documents.

The Live Activity-only CI run passed the device build, IPA upload, two unit tests, and simulator UI test. The downloaded IPA includes the Live Activity extension and shared intent. [Green CI run](https://github.com/ayanre-dev/LockReader/actions/runs/51668893111) · [IPA artifact](https://github.com/ayanre-dev/LockReader/actions/runs/51668893111/artifacts/17802481362)

Use iLoader on Windows to import the IPA over the existing install with the same Apple Account. Open LockReader and start the Live Activity. Change the sample in the app, then authenticate and change it from the Live Activity. Check that both screens show the same sample after each change. Import the same IPA again with the app still installed and confirm the sample persists. If iOS clears the Live Activity during re-signing, start it again and retest the button. [iLoader documentation](https://github.com/nab138/iloader#how-to-use)

Revised M0 is complete. The owner confirmed on the Live Activity-only IPA that either button updates both displays and the sample survives in-place re-signing with iLoader. The phone retained an old widget tile after the upgrade. Its removal in the iOS layout editor has not been confirmed. The rectangular widget button updated the app and Live Activity, but the widget display stayed stale. The App Group probe remained inconclusive. The revised M0 scope focuses on the Live Activity and removes the widget and its App Group capability.

Apple documents that `staleDate` marks content stale. It does not end a Live Activity. An activity can remain visible on the Lock Screen for up to four hours after its eight-hour active limit. M0 does not schedule activity endings.

## Build tool pins and licenses

- Xcode 16.4 on macOS 15, Apple proprietary.
- XcodeGen 2.44.1, MIT.
- GitHub Actions checkout 4.2.2 and upload-artifact 4.6.2, MIT, pinned by commit.
- Foliate paginator at `78914aef4466eb960965702401634c2cb348e9b1`, MIT. The adapter removes its module export for inline loading and disables iframe scripts. [Pinned source](https://github.com/johnfactotum/foliate-js/tree/78914aef4466eb960965702401634c2cb348e9b1)
- ZIPFoundation 0.9.21, MIT, pinned exactly in the Core package. [Release](https://github.com/weichsel/ZIPFoundation/releases/tag/0.9.21)
