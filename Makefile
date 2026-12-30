NAME := Feather
SCHEME := Feather
PLATFORMS := iphoneos maccatalyst

TMP := $(TMPDIR)/$(NAME)

.PHONY: all clean deps $(PLATFORMS)

all: $(PLATFORMS)

clean:
	rm -rf $(TMP)
	rm -rf packages
	rm -rf Payload

deps:
	rm -rf deps || true
	mkdir -p deps

	rm -rf local-cert local-cert-b
	bash scripts/make-local-cert.sh local-cert A
	bash scripts/make-local-cert.sh local-cert-b B
	cp local-cert/server.crt local-cert/server.pem local-cert/commonName.txt deps/
	cp local-cert-b/server.crt deps/serverB.crt
	cp local-cert-b/server.pem deps/serverB.pem
	chmod 644 deps/*


$(PLATFORMS): deps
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
		-derivedDataPath $(TMP)/$@ \
		-skipPackagePluginValidation \
		CODE_SIGNING_ALLOWED=NO \
		ALWAYS_EMBED_SWIFT_STANDARD_LIBRARIES=NO

	mkdir -p _build/Payload
	cp -R _build/Applications/*.app _build/Payload/Feather.app
	chmod -R 0755 _build/Payload/Feather.app
	codesign --force --sign - --timestamp=none _build/Payload/Feather.app
	cp deps/* _build/Payload/Feather.app/ || true

	mkdir -p packages
	cp local-cert/QuillRoot.crt packages/QuillRootA.crt
	cp local-cert-b/QuillRoot.crt packages/QuillRootB.crt

	@if [ "$@" = "iphoneos" ]; then \
		ditto -c -k --sequesterRsrc --keepParent _build/Payload "packages/Quill.ipa"; \
	else \
		ditto -c -k --sequesterRsrc --keepParent _build/Payload/Feather.app "packages/Quill_Catalyst.zip"; \
	fi
