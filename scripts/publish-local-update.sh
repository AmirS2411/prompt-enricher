#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."

PUBLIC_KEY="5llB90236TQl4ZX7ngJgbClchvXVvNYEInQL0dHoCzU="
SPARKLE_ACCOUNT="${PROMPT_ENRICHER_SPARKLE_ACCOUNT:-prompt-enricher}"
FEED_DIR="$PWD/Sparkle Feed"
FEED_URL="http://127.0.0.1:8765/appcast.xml"
DOWNLOAD_PREFIX="http://127.0.0.1:8765/"

VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" AppBundle/Info.plist)
BUILD=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" AppBundle/Info.plist)
ARCHIVE="$FEED_DIR/Prompt Enricher $VERSION.zip"
NOTES="$FEED_DIR/Prompt Enricher $VERSION.md"

mkdir -p "$FEED_DIR"

PROMPT_ENRICHER_UPDATE_FEED_URL="$FEED_URL" \
PROMPT_ENRICHER_SPARKLE_PUBLIC_KEY="$PUBLIC_KEY" \
scripts/build-app.sh

if [ -f "$ARCHIVE" ]; then
    mv "$ARCHIVE" "$ARCHIVE.backup-$(date +%Y%m%d-%H%M%S)"
fi

if [ ! -f "$NOTES" ]; then
    {
        echo "# Prompt Enricher $VERSION"
        echo
        echo "- In-app updates are now connected."
        echo "- Option + G is now the grammar-fix shortcut."
        echo "- The animated helper still says: tidying things up, Amir."
        echo
        echo "Build $BUILD"
    } > "$NOTES"
fi

ditto -c -k --keepParent "build/Prompt Enricher.app" "$ARCHIVE"

if [ -f "$FEED_DIR/appcast.xml" ]; then
    mv "$FEED_DIR/appcast.xml" "$FEED_DIR/appcast.xml.backup-$(date +%Y%m%d-%H%M%S)"
fi

.build/artifacts/sparkle/Sparkle/bin/generate_appcast \
    --account "$SPARKLE_ACCOUNT" \
    --download-url-prefix "$DOWNLOAD_PREFIX" \
    --maximum-deltas 0 \
    --embed-release-notes \
    "$FEED_DIR"

echo "$FEED_DIR/appcast.xml"
