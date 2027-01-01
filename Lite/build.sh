#!/bin/bash
# Builds Kwill Lite: LiveContainer, with its built-in SideStore and Kwill next to it.
# Run `make iphoneos` first, which leaves Kwill in _build/Payload.
set -euo pipefail

LC_COMMIT=9e6197ddd64550d3a03fcfaead6dba5ca06fbe3a
DYLIBIFY_SHA=6d23f6a2fc4d8442f87caa1161aebe6ecaafd0e8c41ce205da007efb04fc82c7

ROOT=$(cd "$(dirname "$0")/.." && pwd)
LITE="$ROOT/Lite"
KWILL="$ROOT/_build/Payload/Feather.app"
VERSION=$(tr -d '[:space:]' < "$LITE/VERSION")
WORK=$(mktemp -d)
PLIST=/usr/libexec/PlistBuddy
test -d "$KWILL"

echo "== LiveContainer"
git init -q "$WORK/lc"
cd "$WORK/lc"
git fetch -q --depth 1 https://github.com/LiveContainer/LiveContainer "$LC_COMMIT"
git checkout -q FETCH_HEAD
git submodule update -q --init --recursive
git apply "$LITE/livecontainer.patch"
xcodebuild archive -quiet -archivePath "$WORK/archive" -project LiveContainer.xcodeproj -scheme LiveContainer \
	-sdk iphoneos -arch arm64 -configuration Release

mv "$WORK/archive.xcarchive/Products/Applications" "$WORK/Payload"
APP="$WORK/Payload/LiveContainer.app"
INFO="$APP/Info.plist"

echo "== Parts"
curl -fsSL -o "$WORK/dylibify" https://github.com/LiveContainer/dylibify/releases/download/1.0/dylibify
echo "$DYLIBIFY_SHA  $WORK/dylibify" | shasum -a 256 -c -
chmod +x "$WORK/dylibify"
curl -fsSL -o "$WORK/SideStore.ipa" https://github.com/LiveContainer/SideStore/releases/download/nightly/SideStore.ipa
shasum -a 256 "$WORK/SideStore.ipa"
unzip -q "$WORK/SideStore.ipa" -d "$WORK/sidestore"

# Apps inside another app have to be libraries
embed() { # app, name of the framework, its LCAppInfo.plist
	local target="$APP/Frameworks/$2.framework"
	rm -rf "$target"
	cp -R "$1" "$target"
	local executable
	executable=$($PLIST -c 'Print :CFBundleExecutable' "$target/Info.plist")
	"$WORK/dylibify" "$target/$executable" "$target/$executable.dylib"
	mv "$target/$executable.dylib" "$target/$executable"
	rm -rf "$target/_CodeSignature" "$target/embedded.mobileprovision"
	codesign --force --sign - --timestamp=none "$target/$executable"
	rm -rf "$target/_CodeSignature"
	cp "$3" "$target/LCAppInfo.plist"
}

echo "== SideStore"
embed "$WORK/sidestore/Payload/SideStore.app" SideStoreApp .github/sidelc/LCAppInfo.plist
SIDE="$APP/Frameworks/SideStoreApp.framework"
$PLIST -c 'Add :ALTAppGroups array' -c 'Add :ALTAppGroups: string group.com.SideStore.SideStore' "$INFO"
index=1
for entry in sidestoreurlscheme:sidestore sidestorebackupurlscheme:sidestore-com.kdt.livecontainer; do
	$PLIST -c "Add :CFBundleURLTypes:$index dict" \
		-c "Add :CFBundleURLTypes:$index:CFBundleURLName string com.kdt.livecontainer.${entry%%:*}" \
		-c "Add :CFBundleURLTypes:$index:CFBundleURLSchemes array" \
		-c "Add :CFBundleURLTypes:$index:CFBundleURLSchemes:0 string ${entry#*:}" "$INFO"
	index=$((index + 1))
done
for key in INIntentsSupported NSUserActivityTypes; do
	$PLIST -c "Add :$key array" -c "Add :$key:0 string RefreshAllIntent" -c "Add :$key:1 string ViewAppIntent" "$INFO"
done
cp "$SIDE/Intents.intentdefinition" "$SIDE/ViewApp.intentdefinition" "$APP/"
cp -R "$SIDE/Metadata.appintents" "$APP/Metadata.appintents"
sed -i '' -e 's/9SideStore20RefreshAllAppsIntentV/16SideStoreSupport20RefreshAllAppsIntentV/g' \
	-e 's/9SideStore26RefreshAllAppsWidgetIntentV/16SideStoreSupport26RefreshAllAppsWidgetIntentV/g' \
	"$APP/Metadata.appintents/extract.actionsdata"
WIDGET="$APP/PlugIns/LiveWidgetExtension.appex"
mv "$SIDE/PlugIns/AltWidgetExtension.appex" "$WIDGET"
$PLIST -c 'Set :CFBundleIdentifier com.kdt.livecontainer.LiveWidget' -c 'Set :CFBundleExecutable LiveWidgetExtension' "$WIDGET/Info.plist"
mv "$WIDGET/AltWidgetExtension" "$WIDGET/LiveWidgetExtension"
rm -rf "$WIDGET/_CodeSignature"
codesign --force --sign - --timestamp=none --entitlements .github/sidelc/LiveWidgetExtension_adhoc.xml "$WIDGET/LiveWidgetExtension"
rm -rf "$WIDGET/_CodeSignature"

echo "== Kwill"
embed "$KWILL" KwillApp "$LITE/LCAppInfo.plist"
$PLIST -c 'Set :CFBundleDisplayName Kwill Lite' "$APP/Frameworks/KwillApp.framework/Info.plist"
# free accounts can't sign the VPN
rm -rf "$APP/Frameworks/KwillApp.framework/PlugIns"
mkdir -p "$APP/Licenses"
cp "$LITE/LICENSE" "$APP/Licenses/LiveContainer-AGPL-3.0.txt"
cp "$ROOT/LICENSE" "$APP/Licenses/Kwill-GPL-3.0.txt"

echo "== Name and icon"
$PLIST -c 'Set :CFBundleDisplayName Kwill Lite' -c "Set :CFBundleShortVersionString $VERSION" "$INFO"
cp "$KWILL/AppIcon60x60@2x.png" "$APP/KwillLite60x60@2x.png"
for key in CFBundleIconName CFBundleIcons "CFBundleIcons~ipad"; do
	$PLIST -c "Delete :$key" "$INFO" || true
done
$PLIST -c 'Add :CFBundleIcons dict' -c 'Add :CFBundleIcons:CFBundlePrimaryIcon dict' \
	-c 'Add :CFBundleIcons:CFBundlePrimaryIcon:CFBundleIconFiles array' \
	-c 'Add :CFBundleIcons:CFBundlePrimaryIcon:CFBundleIconFiles:0 string KwillLite60x60' \
	-c 'Add :CFBundleIcons:CFBundleAlternateIcons dict' "$INFO"
# iOS looks for these in the installed app, not in the Kwill inside it
for image in "$ROOT"/Feather/Resources/Icons/Main/*@2x.png; do
	icon=$(basename "$image" @2x.png)
	cp "$image" "${image/@2x/@3x}" "$APP/"
	$PLIST -c "Add :CFBundleIcons:CFBundleAlternateIcons:$icon dict" \
		-c "Add :CFBundleIcons:CFBundleAlternateIcons:$icon:CFBundleIconFiles array" \
		-c "Add :CFBundleIcons:CFBundleAlternateIcons:$icon:CFBundleIconFiles:0 string $icon" "$INFO"
done
$PLIST -c 'Print :CFBundleIcons' "$INFO"

mkdir -p "$ROOT/upload"
cd "$WORK"
zip -qry "$ROOT/upload/Kwill-Lite-$VERSION.ipa" Payload -x '*.DS_Store'
ls -lh "$ROOT/upload"
