APP_NAME := Harbor
APP_DIR  := $(APP_NAME).app
BIN      := .build/release/$(APP_NAME)
SRC      := Sources/$(APP_NAME)
INFO     := $(SRC)/Info.plist
VERSION  := $(shell /usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" $(INFO))
BUILD    := $(shell /usr/libexec/PlistBuddy -c "Print :CFBundleVersion" $(INFO))
ZIP      := $(APP_NAME)-$(VERSION).zip
SENTRY_ORG ?= dev-mi
SENTRY_PROJECT ?= harbor
EXEC_RESOURCES :=
# macOS remembers Keychain access by team for Apple Development signatures, so a rebuild keeps it.
# Override in local.mk (not committed) or with: make app SIGN_IDENTITY="Developer ID Application: ..."
# Set TEAM_ID in local.mk to choose a team when you belong to several.
-include local.mk
TEAM_ID ?=
SIGN_IDENTITY ?= $(or $(SIGN_ID),$(shell ./scripts/sign-identity.sh $(TEAM_ID)))
ifeq ($(strip $(SIGN_IDENTITY)),)
SIGN_IDENTITY := -
endif

.PHONY: build app run open zip dist tag clean sentry-dsym

build:
	swift build -c release

app: build
	rm -rf $(APP_DIR)
	mkdir -p $(APP_DIR)/Contents/MacOS
	mkdir -p $(APP_DIR)/Contents/Resources
	cp $(BIN) $(APP_DIR)/Contents/MacOS/$(APP_NAME)
	cp $(INFO) $(APP_DIR)/Contents/Info.plist
	printf 'APPL????' > $(APP_DIR)/Contents/PkgInfo
	if [ -f $(SRC)/Resources/AppIcon.icns ]; then \
		cp $(SRC)/Resources/AppIcon.icns $(APP_DIR)/Contents/Resources/AppIcon.icns; \
	fi
	chmod +x $(APP_DIR)/Contents/MacOS/$(APP_NAME)
	for b in .build/release/*.bundle; do \
		if [ -d "$$b" ]; then cp -R "$$b" $(APP_DIR)/Contents/Resources/; fi; \
	done
	codesign --force --options runtime --entitlements $(APP_NAME).entitlements --sign "$(SIGN_IDENTITY)" $(APP_DIR)
	codesign --verify --strict $(APP_DIR)
	$(MAKE) sentry-dsym
	@echo "Built $(APP_DIR)"

sentry-dsym:
	@if [ -z "$(SENTRY_PROJECT)" ] || [ -z "$$SENTRY_AUTH_TOKEN" ]; then \
		echo "Skip Sentry dSYM upload"; \
	elif ! command -v sentry-cli >/dev/null 2>&1; then \
		echo "Skip Sentry dSYM upload (brew install getsentry/tools/sentry-cli)"; \
	elif [ ! -d .build/release/$(APP_NAME).dSYM ]; then \
		echo "Skip Sentry dSYM upload (no .build/release/$(APP_NAME).dSYM)"; \
	else \
		sentry-cli debug-files upload --org $(SENTRY_ORG) --project $(SENTRY_PROJECT) .build/release/$(APP_NAME).dSYM; \
	fi

run: app
	open $(APP_DIR)

open: run

zip: app
	rm -f $(ZIP) $(APP_NAME).zip $(ZIP).sha256
	ditto -c -k --keepParent $(APP_DIR) $(ZIP)
	cp $(ZIP) $(APP_NAME).zip
	shasum -a 256 $(ZIP) | tee $(ZIP).sha256
	@echo "Packed $(ZIP) (version $(VERSION), build $(BUILD))"

dist: zip

tag:
	@test -n "$(VERSION)" || { echo "Could not read version from $(INFO)"; exit 1; }
	@git diff --quiet && git diff --cached --quiet || { echo "Working tree is dirty; commit first"; exit 1; }
	@if git rev-parse "v$(VERSION)" >/dev/null 2>&1; then echo "Tag v$(VERSION) already exists"; exit 1; fi
	@grep -q '^## \[$(VERSION)\]' CHANGELOG.md || { echo "CHANGELOG.md has no ## [$(VERSION)] section"; exit 1; }
	git tag -a "v$(VERSION)" -m "$(APP_NAME) $(VERSION)"
	@echo "Tagged v$(VERSION). After the GitHub repo exists: git push origin v$(VERSION)"

clean:
	rm -rf .build $(APP_DIR)
	rm -f $(APP_NAME)-*.zip $(APP_NAME).zip $(APP_NAME)-*.zip.sha256
