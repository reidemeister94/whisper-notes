---
type: decision
description: Why Swift tools run through Tools/dev-env, why the tests use Swift Testing, and why the repository folders were reorganized.
status: active
archived: false
work_status: completed
---

# Builds without Xcode, Swift Testing, and the folder layout

## Why this work mattered

On 2026-12-18 the project did not build on the owner's Mac. The Mac has the Apple Command Line Tools and no Xcode, and the tools update of 2026-12-15 made three things fail:

- `swift build` stopped with `external macro implementation type 'SwiftUIMacros.StateMacro' could not be found`. In the `MacOSX27.3.sdk` that the update made the default, SwiftUI's `@State` is a macro, and its plugin ships only with Xcode.
- `swift test` could not find `XCTest`, which the Command Line Tools do not ship.
- SwiftLint crashed because it looks for `sourcekitdInProc` only inside Xcode.

## Decisions

**One wrapper, `Tools/dev-env`, in front of every Swift tool.** The Makefile, the app bundle script and the SwiftLint hook call it. It tries to compile a small `@State` view with the default SDK. When that fails, it uses the newest installed SDK that compiles it; on the owner's Mac that is `MacOSX26.5.sdk`. With Xcode the first try succeeds and nothing changes. The check is by capability, because both SDKs declare other SwiftUI macros and a version test would break at the next update.

**`TOOLCHAIN_DIR` for SwiftLint.** SwiftLint's loader accepts it, and macOS does not strip it when a command passes through a system binary, as it strips `DYLD_FRAMEWORK_PATH`.

**Swift Testing replaces XCTest.** The Command Line Tools ship it, and it runs with no change to `Package.swift`. The 122 tests moved with the same assertions. Each test gets its own instance and its own temp folder, so tests run in parallel with no shared state. The tests need Swift 6.1 because they use the error returned by `#expect(throws:)`.

**CI runs the make targets on `macos-26`.** The older runner image had no toolchain with Swift Testing.

**A benchmark behind `make bench`.** It runs opt-in suites on 5,000 generated notes in a release build, so normal test runs stay fast.

**Folders by purpose.** `Tools/` holds `dev-env`, `build-app` and the Python backend tooling. `Packaging/` holds `Info.plist` and the icon that `build-app` puts in the bundle; the old name `Resources/` was easy to confuse with the SwiftPM resources under `Sources/`. `ARCHITECTURE.md` and `CONTRIBUTING.md` moved to `docs/`, and the code of conduct to `.github/`. Plans and chronicles lost their number prefix and are named `YYYY-MM-DD__<slug>.md`.

## Known limits

The wrapper was never run on a Mac with Xcode; CI is the first place that checks it. Each link on the Command Line Tools prints a harmless warning about a missing search path that SwiftPM adds by itself.
