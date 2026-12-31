NAME := Feather
SCHEME := Feather
PLATFORMS := iphoneos maccatalyst

TMP := $(TMPDIR)/$(NAME)
# macCI only keeps Xcode's default location between builds, so it passes an empty value
DERIVED_DATA = -derivedDataPath $(TMP)/$@

.PHONY: all clean $(PLATFORMS)

all: $(PLATFORMS)

clean:
	rm -rf $(TMP)
	rm -rf packages
	rm -rf Payload

$(PLATFORMS):
	rm -rf _build

	@if [ "$@" = "iphoneos" ]; then \
		DEST="generic/platform=iOS"; \
	else \
		DEST="generic/platform=macOS,variant=Mac Catalyst"; \
	fi; \
	xcodebuild \
		-project Feather.xcodeproj \
		-scheme $(SCHEME) \
		-configuration Release \
		-destination "$$DEST" \
		$(DERIVED_DATA) \
		-skipPackagePluginValidation \
		CODE_SIGNING_ALLOWED=NO \
		ALWAYS_EMBED_SWIFT_STANDARD_LIBRARIES=NO

	mkdir -p _build/Payload
	cp -R _build/Applications/*.app _build/Payload/Feather.app
	chmod -R 0755 _build/Payload/Feather.app
	# the entitlements tell whoever signs this for real that it has a VPN
	@if [ -d _build/Payload/Feather.app/PlugIns ]; then \
		for part in _build/Payload/Feather.app/PlugIns/*.appex; do \
			codesign --force --sign - --timestamp=none --entitlements KwillTunnel/VPN.entitlements "$$part" || exit 1; \
		done; \
		codesign --force --sign - --timestamp=none --entitlements KwillTunnel/VPN.entitlements _build/Payload/Feather.app; \
	else \
		codesign --force --sign - --timestamp=none _build/Payload/Feather.app; \
	fi

	mkdir -p packages

	@if [ "$@" = "iphoneos" ]; then \
		ditto -c -k --sequesterRsrc --keepParent _build/Payload "packages/Kwill.ipa"; \
	else \
		ditto -c -k --sequesterRsrc --keepParent _build/Payload/Feather.app "packages/Kwill_Catalyst.zip"; \
	fi
