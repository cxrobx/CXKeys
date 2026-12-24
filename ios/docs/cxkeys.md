# CXKeys

CXKeys is an independent iPhone keyboard fork of [Hex](https://github.com/anomalyco/hex). It includes an optional [Mac library editor](../CXKeysMac/README.md). The Rust desktop app in the rest of the repository is upstream Hex.

## Get started

1. Open CXKeys and run setup. In Settings → General → Keyboard → Keyboards → Add New Keyboard, pick CXKeys. Allow Full Access for dictation, networking, clipboard access and sharing with the app.
2. Switch with the globe key. Use the Hex key for dictation. Choose the full keyboard in the app. A grid opens the tools on narrow keyboards and in landscape, including the unfolded Duo’s wide screen. The Duo’s tall inner screen shows individual tools and a More button if needed. When the Duo keyboard is split, tools sit above the opposite half from suggestions. Turn off **Keep tools beside suggestions** for the previous behavior.
3. Open **Keyboard tools** in CXKeys. In **Toolbar and layout**, drag the tools to reorder them, hide individual buttons, adjust haptics and preview the **Keyboard theme**. **Liquid Glass** uses rounded, translucent keys. **Frosted Glass** adds a denser finish. Both follow the field’s appearance. Before iOS 26 or with Reduce Transparency or Increase Contrast enabled, both use solid keys. Choose **Automatic** for the original keyboard. On the Duo, tap the first keyboard icon in the toolbar (behind the grid in landscape) to split or join the keys. It appears when both halves fit, including on the cover in landscape. Each screen remembers its own choice. To adjust these preferences, choose **Folded** for the cover screen or **Unfolded** for the inner screen. **Split** enables a split in landscape. **Automatic** keeps landscape joined and splits only on the upright inner screen. **Joined** turns splitting off in both orientations. Thumb reach pulls the halves toward the middle.
4. In **Keyboard tools → Library**, add a trigger such as `zdate` with the body `Today is {date}`. Type the trigger and a space. Other variables include `{time}`, `{datetime}`, `{date:yyyy-MM-dd}` and `{clipboard}`. The Snippets, Quicklinks and Saved clips tabs share a keyboard panel. Tap ABC to return to typing. Use the magnifying glass to search within a folder and + to make a snippet from a selection or a private draft. Search and editing stay out of your message. Tap a quicklink to insert it or use its menu to copy or open it where iOS allows. Quicklinks use local initials by default. With Full Access, **Load icon from website** fetches only the icon from the site's HTTPS host and caches it on this device. Tap Save clipboard to keep a clip. Swipe right to pin or unpin, left to delete. Pins stay on this device. Saved clips are separate from the upstream experimental clipboard recorder.
5. Select text before using **AI** or **Translate**. Choose a command or target language, review Changes or Result for rewrites, then tap Apply. After translating, tap the swap button to translate the result back. Tap it again to restore the first translation. **AI → Proofread** checks short English passages offline. It offers individual fixes for repeated words, agreement, common grammar slips, capitalization and punctuation. Tap a fix to skip it. A mid-sentence selection can trigger an unwanted initial capital. If the host changes the field or selection, reopen the tool. Configure your voice and custom commands in **Writing**.
6. Open **GIFs** for trending picks. Tap the magnifying glass to type a search without changing your message, or tap a topic. Text you select before opening GIFs appears as a shortcut. Tap a tile to copy, then paste it in the other app. Hold for links or **Add to Favorites**. **ABC** returns to typing. See [GIF search](#gif-search) to connect a provider.
7. To share the library with your Mac, turn on **Mac and iCloud** on iPhone and **Settings** in the Mac app, using the same iCloud account. Reopen the iPhone app after editing clips on the keyboard. Saved clips need a separate opt-in on both devices.

## GIF search

In **Keyboard tools → GIF search**, choose a provider. Connect a dedicated iOS key from the [GIPHY dashboard](https://developers.giphy.com/dashboard/) or [KLIPY partner panel](https://partner.klipy.com/). CXKeys verifies the key with one trending request and saves it in the device Keychain. Full Access is required. No provider keys ship in the app. Developer device launches can supply an initial key in the process environment using `CXKEYS_SETUP_GIPHY` or `CXKEYS_SETUP_KLIPY`. This only fills an empty Keychain entry.

- **GIPHY** is the default when connected. It supports GIFs and stickers and accepts up to 50 characters per query. The Memes shortcut searches for that word. The [Powered by GIPHY mark](https://media.giphy.com/giphy-attribution-marks.zip) is used under [GIPHY’s API terms](https://support.giphy.com/hc/en-us/articles/360028134111-GIPHY-API-Terms-of-Service).
- **KLIPY** adds static memes. Use a key without ads. See [KLIPY’s integration guide](https://docs.klipy.com/).
- **Wikimedia Commons** works without credentials and opens with a featured dance search. Hold a result to insert its source and license link. If neither commercial provider is configured, CXKeys uses Commons. A failed search never retries through a different provider.

The flame opens the starting feed, the heart opens favorites, and the clock opens recent copies. Each collection is separate by provider and media type. Short layouts put these controls in the Browse menu. Scroll horizontally for more results. Preview playback follows the iOS animated image setting until you press pause or play. Large previews loop up to 36 frames. Copying downloads the full animation at the best available rendition within 3 MB. A receiving app decides whether it can paste animated images.

The query pad keeps edits out of the host field. Local suggestions are on by default. **Online suggestions** lets the provider receive partial queries as you type. Searches, media downloads and collection lookups go directly to the selected provider. Copying a KLIPY item reports the item slug, any associated search and a random installation identifier to KLIPY. CXKeys keeps up to 50 favorite IDs and 20 recent IDs per collection on this device. It does not save search text, media URLs or copies of the media in its library. Switch **Remember recent picks** off to clear recent history and stop saving it.

## Predictions and vocabulary

Open **Keyboard tools → Predictions**. Balanced keeps the original correction behavior. Conservative automatically fixes fewer typos. Assertive tries more near misses on unknown words. Suggest only keeps fixes available to tap. Explicit shortcuts and snippets can still expand.

- Hold a prediction and confirm **Never suggest**. Restore individual entries or the whole list in **Hidden suggestions**. You can still type a hidden word yourself.
- Hold your own spelling and confirm **Add to vocabulary**, or add terms in **Shared vocabulary**. Repeated manual corrections can appear for review. Only spellings you add enter the shared list. The keyboard uses these terms for typing and swiping. Turn on **Use in dictation** to apply them to transcripts too.
- **Personal phrases** is off by default. With **Learn how I type** enabled, it learns sequences of up to four words in ordinary text fields. For example, after typing “see you tomorrow morning” in two messages, typing “see you ” can offer “tomorrow morning”. Tap a suggestion to insert it. Secure fields, addresses, web searches and pasted text do not teach the phrase model. It stores up to 4,096 salted hashes of one-off sequences and up to 2,000 repeated patterns with words, split by language. Clearing phrase history keeps your saved vocabulary, snippets and hidden entries. Deleting learned data in Typing insights also clears phrase history. Hidden suggestions and learned phrases are excluded from CXKeys iCloud sync.

### How we check typing changes

Run `AutocorrectBenchmarkTests` on the same simulator runtime before and after a change. The seeded test checks the word committed on Space, the top three choices, clean inputs (including URLs and email fields), and typing the same word again after undo. It times the simulated Space tap. The build 3 baseline and build 4 development run with Balanced selected and phrase learning off both scored 1,036/1,050 on the first choice and 1,040/1,050 in the top three. Both kept all 1,050 clean inputs and passed 80/80 retype cases. These simulator numbers do not measure personal phrase recall or physical-device latency.

`CXPhraseTests` replays typed messages with isolated storage. `CXLayoutPreferencesTests` checks which controls receive taps at 390, 466, 528, 655, 669, 678 and 951 points. The 528 and 655 point cases exercise the split toggle with the space iOS gives the keyboard in landscape. The UI suite uses fixture text to test the tools, proofreader and settings. To include the optional neural tests, export `TEST_RUNNER_HEX_TYPING_LM_DIR` pointing at a folder with the compiled HexTypingLM model and tokenizer before running the HEXMobile test scheme.

## Parakeet Ultra

Open CXKeys after upgrading from the personal build. The App Group build imports missing preferences and library entries once and selects **Parakeet Ultra** if there is no prior shared model choice. In **Settings → Dictation**, enable **Speech model in keyboard** and choose **Parakeet Ultra** for 25 languages or **Parakeet V2** for English. The app and keyboard share one download. If the model is missing, open CXKeys on Wi-Fi to let it download.

Allow Full Access, open the keyboard in a text field and leave it visible during the first compilation. Return to Dictation settings to check for **Ready in the keyboard**. Apple Speech covers preparation, unsupported languages and low memory. Turn off the separate Labs two-language mode to use Ultra for multilingual dictation. An authenticated writing endpoint may need its token saved again because the App Group build uses a different Keychain group.

## Data and providers

Audio processing stays on device. The keyboard uses Apple Intelligence when available and Apple Translation for installed language pairs. In Automatic mode a configured HTTPS endpoint can receive selected text and instructions when the device model is unavailable. Choose **On this iPhone** to keep writing local. To use a Mac or cloud model, enter the HTTPS base URL (including the API path, usually `/v1`) and model of an OpenAI-compatible chat completions server. Use a private, authenticated endpoint. Tokens are bound to the configured URL in the device Keychain. Test endpoint uses a fixed sample sentence. CXKeys does not install or expose a model server.

iCloud key-value sync is off by default. It covers snippets, links, custom commands and vocabulary. It excludes model credentials, transcripts, audio, typing logs and the current pasteboard. Syncing saved clips can transfer sensitive text. Turning off sync stops updates and does not erase copies already saved elsewhere.

## Build profiles

Generate with XcodeGen in `ios`. Select your development team for device builds. The host and extensions use the original internal target names so shared tests and imports stay compatible.

- Standard builds use `group.com.cx.cxkeys`. Assign it to `com.cx.cxkeys` and `com.cx.cxkeys.keyboard` in the Apple Developer portal. This profile supports the shared Parakeet and typing model directories and the warm dictation session.
- Pass `CX_PROFILE=CX_PERSONAL` to xcodebuild for a personal install without a shared filesystem. The host publishes preferences as it leaves the foreground. With Full Access the keyboard reloads them when shown. Saved clips and access reports use separate device-only Keychain items. Inline dictation on iOS 26+ uses Apple Speech unless you include Parakeet V2 as described below. Shared downloaded models, cross-process typing history and warm-session handoff are unavailable. The Mac companion shares the host's iCloud store in either profile.

Run the CXKeys tests with the HEXMobile scheme, including CXKeysUITests and the CX-prefixed HEXMobileTests classes. The Mac sync checks run with `CXKeysMac/scripts/test.sh`. Real-device checks include microphone permissions, dictation, host-app text handling, GIF pasting, Keychain sharing and two-device iCloud delivery.


## Offline English dictation on the personal profile

The optional personal build embeds one read-only copy of [FluidInference’s Core ML conversion](https://huggingface.co/FluidInference/parakeet-tdt-0.6b-v2-coreml) of NVIDIA Parakeet V2 in the keyboard. This adds about 464 MB to the installation. The weights stay outside Git. The app can read its embedded keyboard bundle, so it does not need another English download. The standard App Group profile continues to use downloadable models.

From the iOS directory, choose a model cache outside the checkout and run the following commands. The fetcher pins a revision and checks each file. Xcode verifies the staged files offline before signing.

```sh
model="$HOME/Library/Caches/CXKeys/ParakeetV2"
python3 scripts/cx-parakeet.py "$model"
xcodegen generate
xcodebuild -project HEXMobile.xcodeproj -scheme HEXMobile -destination 'generic/platform=iOS' \
  CX_PROFILE=CX_PERSONAL CX_PARAKEET_DIR="$model" DEVELOPMENT_TEAM="$TEAM_ID" build
```

Allow Full Access, choose English and turn on **Settings → Dictation → Speech model in keyboard**. Open the keyboard in a text field and leave it visible for the first compilation. Return to CXKeys to check for **Ready in the keyboard**. The keyboard sends its load status and memory measurements to the app through a device-only Keychain item. Apple Speech handles dictation during compilation, when the keyboard lacks memory, when the Neural Engine cannot run the model, and for unsupported languages. Disabling the switch stops use of the bundled model. The signed copy remains until the build is replaced or uninstalled.
