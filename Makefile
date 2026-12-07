.PHONY: build test check-private clean cert app dev-app run-dev install-app run-app

APP_NAME := Auto Git
APP_ID := com.henryqw.auto-git
EXEC := AutoGit
# The app's own identity (`make cert`, signing.md) keeps macOS permissions across builds. Without it, sign ad hoc ("-").
IDENTITY ?= $(shell security find-identity -v -p codesigning | grep -qF '"$(APP_NAME) Self-Signed"' && echo "$(APP_NAME) Self-Signed" || echo -)
BIN := .build/release
APP := .build/$(APP_NAME).app
DEV_APP := .build/$(APP_NAME) Dev.app
DEV_ID := $(APP_ID).dev
TESTING_PLUGINS := /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing

build:
	swift build -c release

# Command Line Tools: swift test does not find the Swift Testing macros without this plugin path.
# --disable-sandbox: in a sandboxed runner, SwiftPM cannot apply its own manifest sandbox ("sandbox_apply: Operation not permitted").
test: check-private
	swift test --disable-sandbox -Xswiftc -plugin-path -Xswiftc $(TESTING_PLUGINS)

# The repo is public: no private term from the user's config (or ~/.config/auto-git/private-words) in files or commits.
# Python only, run through the interpreter: a sandboxed runner can refuse to start a repo file or a shell ("Operation not permitted").
# No shell metacharacters in these lines, so make starts them without sh.
check-private:
	python3 -I Scripts/check-private-test.py
	python3 -I Scripts/check-private.py

clean:
	swift package clean

cert:
	Scripts/make-cert.sh

app: build
	rm -rf "$(APP)"
	mkdir -p "$(APP)/Contents/MacOS" "$(APP)/Contents/Resources"
	cp Packaging/Info.plist "$(APP)/Contents/Info.plist"
	cp Packaging/henry.png "$(APP)/Contents/Resources/"
	cp $(BIN)/$(EXEC) "$(APP)/Contents/MacOS/$(EXEC)"
	@[ "$(IDENTITY)" != "-" ] || echo "warning: ad hoc signature: each build loses the macOS permissions. Ask the user to run 'make cert'." >&2
	codesign --force --options runtime --timestamp=none -s "$(IDENTITY)" -i $(APP_ID) "$(APP)"

# A dev build with its own identity and name, for checks while the installed app runs.
dev-app: app
	rm -rf "$(DEV_APP)"
	ditto "$(APP)" "$(DEV_APP)"
	rm -rf "$(APP)"
	plutil -replace CFBundleIdentifier -string $(DEV_ID) "$(DEV_APP)/Contents/Info.plist"
	plutil -replace CFBundleName -string "$(APP_NAME) Dev" "$(DEV_APP)/Contents/Info.plist"
	plutil -replace CFBundleDisplayName -string "$(APP_NAME) Dev" "$(DEV_APP)/Contents/Info.plist"
	codesign --force --options runtime --timestamp=none -s "$(IDENTITY)" -i $(DEV_ID) "$(DEV_APP)"

# One dev build at a time on this Mac: waits for the others, runs until the app quits, then unregisters it.
run-dev: dev-app
	Scripts/run-dev.sh "$(CURDIR)/$(DEV_APP)"

INSTALL_DIR := $(HOME)/Applications

install-app: app
	mkdir -p "$(INSTALL_DIR)"
	rm -rf "$(INSTALL_DIR)/$(APP_NAME).app"
	ditto "$(APP)" "$(INSTALL_DIR)/$(APP_NAME).app"

run-app: install-app
	open "$(INSTALL_DIR)/$(APP_NAME).app"
