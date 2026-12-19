.PHONY: clean setup-dev-env install-tools build build-release test bench library profile screenshots lint lint-fix format \
       app-bundle diagrams fetch-tags changelog bump bump-version-minor bump-version-major bump-version-patch push-tag help

VERSION := $(shell cat VERSION 2>/dev/null || echo "0.0.0")
# Sets SDKROOT/TOOLCHAIN_DIR when only the Command Line Tools are installed; a no-op with Xcode.
DEV_ENV := Tools/dev-env

# ─── Housekeeping ────────────────────────────────────────────────────

clean:
	rm -rf .build
	rm -rf WhisperNotes.app
	rm -rf *.profdata *.profraw
	find . -name .DS_Store -delete

help:
	@echo "WhisperNotes Development Targets"
	@echo "─────────────────────────────────"
	@echo "  setup-dev-env  Install tools + pre-commit hooks"
	@echo "  clean          Remove build artifacts"
	@echo "  build          Debug build"
	@echo "  build-release  Release build"
	@echo "  test           Run all tests"
	@echo "  bench          Run the opt-in benchmarks (release build; BENCH=<suite> for one)"
	@echo "  library        Open the app on a generated library (NOTES=20000), never on your data"
	@echo "  profile        Profile the app on that library (Instruments with Xcode, signposts and sample without)"
	@echo "  screenshots    Render the README images into docs/images"
	@echo "  diagrams       Render the changed diagrams in docs/diagrams to SVG"
	@echo "  lint           Run SwiftLint"
	@echo "  lint-fix       Run SwiftLint with auto-fix"
	@echo "  format         Run SwiftFormat (auto-fix)"
	@echo "  app-bundle     Build signed .app bundle"
	@echo "  bump           Bump version (auto-detect)"
	@echo "  changelog      Generate changelog"

# ─── Dev Environment ─────────────────────────────────────────────────

install-tools:
	@command -v brew >/dev/null 2>&1 || { echo "Error: Homebrew not installed. Install from https://brew.sh"; exit 1; }
	@command -v swiftlint >/dev/null 2>&1 || { echo "Installing SwiftLint..."; brew install swiftlint; }
	@command -v swiftformat >/dev/null 2>&1 || { echo "Installing SwiftFormat..."; brew install swiftformat; }
	@command -v pre-commit >/dev/null 2>&1 || { echo "Installing pre-commit..."; brew install pre-commit; }
	@command -v cz >/dev/null 2>&1 || { echo "Installing commitizen..."; brew install commitizen; }
	@echo "All tools installed."

setup-dev-env: install-tools
	pre-commit install
	pre-commit install --hook-type commit-msg
	@echo "Dev environment ready. Pre-commit hooks installed."

# ─── Build ───────────────────────────────────────────────────────────

build:
	$(DEV_ENV) swift build

build-release:
	$(DEV_ENV) swift build -c release

# ─── Test ────────────────────────────────────────────────────────────

test:
	$(DEV_ENV) swift test

# Release build for realistic timings; -enable-testing keeps @testable import working. One suite at a time, so no
# suite times its work while another loads the machine. BENCH=SearchBenchmarks runs one suite.
BENCH ?= Benchmarks

bench:
	WHISPER_NOTES_BENCH=1 $(DEV_ENV) swift test -c release -Xswiftc -enable-testing --no-parallel --filter $(BENCH)

# A generated library in a temp folder, for trying the app at scale and profiling it; your data is never opened.
NOTES ?= 20000
LIBRARY ?= $(or $(TMPDIR),/tmp/)whisper-notes-library-$(NOTES)

library: app-bundle
	WhisperNotes.app/Contents/MacOS/WhisperNotes --library "$(LIBRARY)" --notes $(NOTES)

profile: app-bundle
	Tools/profile "$(LIBRARY)" $(NOTES)

# Renders the real views on demo data into docs/images; `make test` skips the suite.
screenshots:
	WHISPER_NOTES_SCREENSHOTS="$(CURDIR)/docs/images" $(DEV_ENV) swift test --filter ReadmeScreenshots

# Renders the PlantUML sources in docs/diagrams to a light and a dark SVG each; needs plantuml (brew install plantuml).
diagrams:
	Tools/diagrams

# ─── Lint & Format ───────────────────────────────────────────────────

lint:
	$(DEV_ENV) swiftlint lint --strict Sources/ Tests/

lint-fix:
	$(DEV_ENV) swiftlint lint --fix Sources/ Tests/

format:
	swiftformat Sources/ Tests/

# ─── App Bundle ──────────────────────────────────────────────────────

app-bundle:
	Tools/build-app

# ─── Versioning (commitizen) ─────────────────────────────────────────

fetch-tags:
	git fetch --tags

changelog:
	cz changelog --unreleased-version v$(VERSION)

bump: fetch-tags
	cz bump

bump-version-minor: fetch-tags
	cz bump --increment MINOR

bump-version-major: fetch-tags
	cz bump --increment MAJOR

bump-version-patch: fetch-tags
	cz bump --increment PATCH

push-tag: fetch-tags
	git push --follow-tags origin main
