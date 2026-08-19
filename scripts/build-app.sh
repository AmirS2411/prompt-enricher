#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."

swift build -c release
swift scripts/generate-icon.swift
iconutil -c icns AppBundle/PromptEnricher.iconset -o AppBundle/PromptEnricher.icns

APP_NAME="Prompt Enricher.app"
APP_DIR="$PWD/build/$APP_NAME"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"
FRAMEWORKS_DIR="$CONTENTS_DIR/Frameworks"

rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR" "$FRAMEWORKS_DIR"
cp .build/release/PromptEnricher "$MACOS_DIR/PromptEnricher"
cp AppBundle/Info.plist "$CONTENTS_DIR/Info.plist"
cp AppBundle/PromptEnricher.icns "$RESOURCES_DIR/PromptEnricher.icns"
ditto ".build/release/Sparkle.framework" "$FRAMEWORKS_DIR/Sparkle.framework"
chmod +x "$MACOS_DIR/PromptEnricher"
install_name_tool -add_rpath "@executable_path/../Frameworks" "$MACOS_DIR/PromptEnricher" 2>/dev/null || true

if [[ -n "${PROMPT_ENRICHER_SHORT_VERSION:-}" ]]; then
    /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $PROMPT_ENRICHER_SHORT_VERSION" "$CONTENTS_DIR/Info.plist"
fi

if [[ -n "${PROMPT_ENRICHER_BUILD_VERSION:-}" ]]; then
    /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $PROMPT_ENRICHER_BUILD_VERSION" "$CONTENTS_DIR/Info.plist"
fi

if [[ -n "${PROMPT_ENRICHER_UPDATE_FEED_URL:-}" ]]; then
    /usr/libexec/PlistBuddy -c "Set :SUFeedURL $PROMPT_ENRICHER_UPDATE_FEED_URL" "$CONTENTS_DIR/Info.plist" 2>/dev/null \
        || /usr/libexec/PlistBuddy -c "Add :SUFeedURL string $PROMPT_ENRICHER_UPDATE_FEED_URL" "$CONTENTS_DIR/Info.plist"
fi

if [[ -n "${PROMPT_ENRICHER_SPARKLE_PUBLIC_KEY:-}" ]]; then
    /usr/libexec/PlistBuddy -c "Set :SUPublicEDKey $PROMPT_ENRICHER_SPARKLE_PUBLIC_KEY" "$CONTENTS_DIR/Info.plist" 2>/dev/null \
        || /usr/libexec/PlistBuddy -c "Add :SUPublicEDKey string $PROMPT_ENRICHER_SPARKLE_PUBLIC_KEY" "$CONTENTS_DIR/Info.plist"
fi

SIGNING_IDENTITY="${PROMPT_ENRICHER_SIGNING_IDENTITY:-Prompt Enricher Code Signing}"
if security find-identity -v -p codesigning | grep -q "$SIGNING_IDENTITY"; then
    codesign --force --deep --sign "$SIGNING_IDENTITY" "$APP_DIR"
else
    codesign --force --deep --sign - "$APP_DIR"
fi

echo "$APP_DIR"
