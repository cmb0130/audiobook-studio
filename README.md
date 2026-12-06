# Audiobook Studio

Personal iPhone player for full-cast audiobooks generated elsewhere. The chapter text stays on screen and the passage being spoken is highlighted in time with the audio. Playback is built for driving: large controls, lock screen and Control Center, and background audio.

There is no App Store build. The GitHub Actions workflow produces an unsigned `.ipa`. [AltStore](https://altstore.io) re-signs it with your Apple ID.

## Install on an iPhone

You need a free Apple ID, AltServer on a computer, and AltStore on the phone. A free Apple ID sideload expires after **7 days**; AltStore refreshes it when the phone and computer are on the same Wi-Fi. iOS also requires **Developer Mode** (Settings → Privacy & Security → Developer Mode) the first time you sideload.

1. Open this repo on GitHub → **Actions** → the latest successful **iOS** run on `main` (or run the workflow yourself with **Run workflow**).
2. Download the artifact named **AudiobookStudio-ipa**. GitHub wraps artifacts in a zip, so unzip that download. Inside is `AudiobookStudio.ipa`. Give AltStore the `.ipa`, not the outer zip.
3. Install [AltServer](https://altstore.io) on the computer, connect the iPhone, and install AltStore onto the phone with your Apple ID.
4. In AltStore on the phone, use **My Apps → +** and pick `AudiobookStudio.ipa` (or use AltServer’s sideload command). Trust the developer certificate if iOS asks (Settings → General → VPN & Device Management).
5. Before the 7 days are up, open AltServer and refresh Audiobook Studio. The app’s documents stay on the phone across refreshes.

The bundle id is `com.alessandrochan.audiobookstudio`. The IPA is unsigned on purpose (`CODE_SIGNING_ALLOWED=NO`). AltStore signs it. Don’t install the IPA with a tool that expects an App Store signature.

## Add a book

A book is a folder, or a `.zip` of that folder, with this layout:

```text
package.json
audio/chapter-01.mp3
audio/chapter-01.json
audio/chapter-02.mp3
audio/chapter-02.json
```

`package.json`:

```json
{
  "format": "audiobook-studio-package",
  "version": 1,
  "title": "Pride and Prejudice",
  "author": "Jane Austen",
  "chapters": [
    {
      "index": 1,
      "title": "Chapter I",
      "audio": "audio/chapter-01.mp3",
      "timing": "audio/chapter-01.json"
    }
  ]
}
```

Each timing file has `duration_seconds` and `segments`. A segment has `start` and `end` in seconds, `type` (`narration` or `dialogue`), `speaker`, `voice`, `spoken_text`, and `paragraph`. Segments that share a `paragraph` number are one paragraph (narration plus the quotes inside it). Extra fields are ignored.

Word-level highlight is optional. If a segment includes `words`, the player highlights the current word; otherwise it highlights the whole segment:

```json
"words": [{ "text": "Hello", "start": 0.0, "end": 0.4 }]
```

Import from the library with **+** (a `.zip` or a folder), or copy a package into the app’s folder in the Files app (On My iPhone → Audiobook Studio). Files dropped there are copied into the library and then removed from that folder. Playback does not need a network.

A zip has to be a normal (non-ZIP64) archive using store or deflate, which is what `zip` and Python’s `zipfile` produce. Very large books can be imported as a folder instead of a zip.

## Make an audiobook on the phone

API keys live in Settings and are stored in the iOS Keychain. They are not written to UserDefaults, the library folder, or the log. OpenAI is the default for naming speakers and for speech. ElevenLabs is optional and is used only as the voice provider. Test key checks the account without starting a book. Delete key removes it.

Choose Make audiobook, then an EPUB, PDF, or text file. The app splits it into chapters on the phone. EPUB uses the spine and table of contents. PDF and text files look for chapter headings. Pick the chapters, then review the cost estimate. The prices are in `Core/Sources/AudiobookStudioCore/Pricing.swift`, with the page they came from and the date they were checked. No speech or chat request is sent until you tap Make audiobook.

The chat model defaults to `gpt-4.1-mini`. Speech defaults to `tts-1`, which is priced per character. You can change either id in Settings. After speakers are named, the cast screen lets you change a voice before rendering. Each chapter becomes one m4a plus a timing file in the same package format the player already opens.

A job saves its place after every batch and every spoken segment. If the app is closed, Resume unfinished audiobook on the library continues it. Cancel leaves that saved place intact.

## Listening

Open a book to resume at the saved chapter and time. Nothing starts playing until you hit play.

- Play / pause, back 15 seconds, forward 30 seconds, previous / next chapter. Previous restarts the current chapter when you are more than 3 seconds in.
- Speed from 0.75× to 2.5×, remembered per book. Pitch stays put.
- Optional sleep timer: 15, 30, 45, or 60 minutes, or the end of the chapter.
- Tap a sentence to seek there. The current passage scrolls into view. If you scroll yourself, auto-scroll pauses for about 10 seconds and a **Jump back to current** button appears.
- A− / A+ change the type size. The app follows the system light and dark appearance.
- The speaker of the current passage is shown above the text.
- At the end of a chapter the next one starts.
- Lock screen, Control Center, headphones, and CarPlay’s Now Playing use the system playback controls (play, pause, skip ±, speed, chapter previous/next). A phone call or Siri interruption pauses and resumes when the system says to. Unplugging headphones or disconnecting the car pauses playback.

Position is written every few seconds, when you pause or seek, and when the app backgrounds.

## Development

The iOS app is SwiftUI, iOS 17, with no third-party libraries. Parsing, the zip importer, segment lookup, and resume storage live in `Core/` (Foundation only, plus zlib for deflate). `project.yml` is the Xcode project; CI installs [XcodeGen](https://github.com/yonaskolb/XcodeGen) and generates it. You do not need Xcode on your machine.

```bash
# logic tests, on a machine with Swift:
cd Core && swift test
```

GitHub Actions (`.github/workflows/ios.yml`) runs the unit tests on an iOS simulator, then builds an unsigned Release `.ipa` and uploads it as `AudiobookStudio-ipa`. The workflow runs on pushes to `main`, on pull requests, and when started by hand. It cancels an older run when a newer one is queued.

`Core/Tests/AudiobookStudioCoreTests/Fixtures/pp-ch1.zip` is Pride and Prejudice chapter 1: public-domain text and original TTS audio, used as the parser fixture.
