.PHONY: build test check-private check-style check-scripts clean cert app dev-app run-dev install-app install-verify run-app

APP_NAME := Auto Git
APP_ID := com.henryqw.auto-git
EXEC := AutoGit
# The app's own identity (`make cert`, signing.md) keeps macOS permissions across builds. Without it, sign ad hoc ("-").
# No -v: in CI the imported certificate is not trusted, so -v does not list it.
IDENTITY ?= $(shell security find-identity -p codesigning | grep -qF '"$(APP_NAME) Self-Signed"' && echo "$(APP_NAME) Self-Signed" || echo -)
# VERSION is the one place the version lives; Sparkle compares CFBundleVersion. beta.yml sets APP_VERSION and
# APP_SHORT_VERSION.
VERSION := $(or $(APP_VERSION),$(shell cat VERSION))
SHORT_VERSION := $(or $(APP_SHORT_VERSION),$(VERSION))
BIN := .build/release
APP := .build/$(APP_NAME).app
DEV_APP := .build/$(APP_NAME) Dev.app
DEV_ID := $(APP_ID).dev
TESTING_PLUGINS := /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing

build:
	swift build -c release

# Command Line Tools: swift test does not find the Swift Testing macros without this plugin path.
test: check-private check-style check-scripts
	swift test -Xswiftc -plugin-path -Xswiftc $(TESTING_PLUGINS)

# The repo is public: no private term from the user's config (or ~/.config/auto-git/private-words) in files or commits.
# Python only, run through the interpreter: a sandboxed runner can refuse to start a repo file or a shell ("Operation not permitted").
# No shell metacharacters in these lines, so make starts them without sh.
check-private:
	python3 -I Scripts/check-private-test.py
	python3 -I Scripts/check-private.py

# The looks that DESIGN.md rules out (shadow, custom font or colour, heavy weight, tracking, a radius off the scale).
check-style:
	bash Scripts/check-style-test.sh
	bash Scripts/check-style.sh Sources

check-scripts:
	bash Scripts/install-verify-test.sh

clean:
	swift package clean

cert:
	Scripts/make-cert.sh

# No hardened runtime (--options runtime): library validation would stop a self-signed app from loading Sparkle.
# --deep signs Sparkle with the same identity; the identifier comes from Info.plist.
app: build
	rm -rf "$(APP)"
	mkdir -p "$(APP)/Contents/MacOS" "$(APP)/Contents/Resources" "$(APP)/Contents/Frameworks"
	cp Packaging/Info.plist "$(APP)/Contents/Info.plist"
	plutil -replace CFBundleShortVersionString -string "$(SHORT_VERSION)" "$(APP)/Contents/Info.plist"
	plutil -replace CFBundleVersion -string "$(VERSION)" "$(APP)/Contents/Info.plist"
	cp Packaging/henry.png Packaging/AppIcon.icns "$(APP)/Contents/Resources/"
	cp $(BIN)/$(EXEC) "$(APP)/Contents/MacOS/$(EXEC)"
	ditto $(BIN)/Sparkle.framework "$(APP)/Contents/Frameworks/Sparkle.framework"
	@[ "$(IDENTITY)" != "-" ] || echo "warning: ad hoc signature: each build loses the macOS permissions. Ask the user to run 'make cert'." >&2
	codesign --force --deep --timestamp=none -s "$(IDENTITY)" "$(APP)"

# A dev build with its own identity and name, for checks while the installed app runs.
dev-app: app
	rm -rf "$(DEV_APP)"
	ditto "$(APP)" "$(DEV_APP)"
	rm -rf "$(APP)"
	plutil -replace CFBundleIdentifier -string $(DEV_ID) "$(DEV_APP)/Contents/Info.plist"
	plutil -replace CFBundleName -string "$(APP_NAME) Dev" "$(DEV_APP)/Contents/Info.plist"
	plutil -replace CFBundleDisplayName -string "$(APP_NAME) Dev" "$(DEV_APP)/Contents/Info.plist"
	codesign --force --timestamp=none -s "$(IDENTITY)" -i $(DEV_ID) "$(DEV_APP)"

# One dev build at a time on this Mac: waits for the others, runs until the app quits, then unregisters it.
run-dev: dev-app
	Scripts/run-dev.sh "$(CURDIR)/$(DEV_APP)"

INSTALL_DIR := $(HOME)/Applications

install-app: app
	mkdir -p "$(INSTALL_DIR)"
	rm -rf "$(INSTALL_DIR)/$(APP_NAME).app"
	ditto "$(APP)" "$(INSTALL_DIR)/$(APP_NAME).app"

# Installs, opens the new build in place of the running one, and prints its state in one line. It fails when the signer
# is not the app's identity or the scheduler is off. The scheduler of the installed app is the user's and stays on.
install-verify: install-app
	bash Scripts/install-verify.sh "$(INSTALL_DIR)/$(APP_NAME).app" $(APP_ID) --relaunch --signer "$(APP_NAME) Self-Signed" --default schedulerOn=1

run-app: install-app
	open "$(INSTALL_DIR)/$(APP_NAME).app"
