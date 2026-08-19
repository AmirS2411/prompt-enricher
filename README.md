# Prompt Enricher

A tiny macOS menu-bar app that turns copied human-language notes into cleaner LLM-ready prompts.

## How it works

1. Copy text from any app.
2. Press `Option + G` to fix grammar immediately.
3. The app sends the copied text to OpenAI.
4. The corrected text replaces the clipboard and is pasted back into the app you copied from.

For less common workflows, open the menu-bar icon and choose `More Actions...` for `AI Builder`, `Visual`, `Email`, `Cold Email`, and `Short DM`.

## Setup

1. Run `scripts/build-app.sh`.
2. Open `build/Prompt Enricher.app`.
3. Open settings from the menu-bar icon and paste your OpenAI API key.
4. Grant Accessibility permission when macOS asks, so the app can paste into the active app.

The API key is stored in macOS Keychain. The model defaults to `gpt-4.1-mini`.

## In-app updates

Prompt Enricher uses Sparkle for in-app updates. The menu-bar icon includes `Check for Updates...`.

Before distributing an update build, configure Sparkle metadata when building:

```sh
PROMPT_ENRICHER_UPDATE_FEED_URL="https://your-domain.example/appcast.xml" \
PROMPT_ENRICHER_SPARKLE_PUBLIC_KEY="your-sparkle-public-ed-key" \
scripts/build-app.sh
```

Sparkle tools are downloaded by Swift Package Manager under `.build/artifacts/sparkle/Sparkle/bin/`. Use `generate_keys` once to create the signing key pair, then use `generate_appcast` for each release folder you publish.
