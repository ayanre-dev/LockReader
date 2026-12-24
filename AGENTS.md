# AGENTS.md

Personal iOS reading app (working name: LockReader). Its purpose: make reading Japanese on the lock screen the easy habit instead of opening Instagram.

Read `PLAN.md` (what and in which order) and `IMPLEMENTATION.md` (how) before any change.

## Environment
- The owner has **no Mac**. Everything builds on a GitHub Actions macOS runner and is sideloaded with a free Apple ID.
- Swift, SwiftUI, WidgetKit, ActivityKit, App Intents. Minimum iOS 17.
- Generate the Xcode project with XcodeGen from `project.yml`. Never require the Xcode GUI.

## Rules
1. Work one milestone at a time. A milestone is done only when CI is green and its acceptance checks pass.
2. Never claim something works on a device unless the owner confirmed it. List what still needs a phone test.
3. No force unwraps, `try!` or `fatalError` in app or widget code. All errors are typed and shown in plain language.
4. Network or website failure must never crash the app, lose a reading position or delete cached text.
5. Verify APIs, library versions and website markup before using them. Do not guess selectors: save a real page as a test fixture first.
6. Pin every dependency to an exact version or commit and record its license.
7. Add tests with each change. Tests never hit live websites.
8. No DRM removal. No accounts, analytics, ads or app blocking.
9. No new features beyond `PLAN.md` without asking the owner.
10. If a requirement is impossible on iOS, stop and say so. Do not fake it.
11. For state shown on multiple surfaces, use one authoritative value. Before pushing a build, trace each action through the write, the refresh or notification, and every reader. For the app and Live Activity, initiate changes from both surfaces and verify both displays and persistence. If a widget shares the value, check that its rendered text refreshes as well as checking its button. Test the available paths, and mark Lock Screen and signing behavior as pending until verified on the phone.

## Definition of done (every task)
Builds without warnings in our code, tests pass, unsigned IPA is uploaded as a CI artifact, and `STATUS.md` says what was done, what is untested and what is next.
