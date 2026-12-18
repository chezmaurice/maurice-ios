# Chez Maurice — the app for iPhone, iPad and Mac

The SwiftUI app of [Chez Maurice](https://www.chezmaurice.eu): a household's
own assistant, running on a server the household owns. This repository holds
the app, its extensions (share, notifications, Safari) and the browser
extension *Save to Carnet* (`web-clipper/`), which the Mac app carries into
Safari.

The server is in [maurice-server](https://github.com/chezmaurice/maurice-server);
the Android and desktop app in
[maurice-android](https://github.com/chezmaurice/maurice-android); the iOS
companion in [carnet](https://github.com/chezmaurice/carnet).

## Build

The Xcode project is generated from `project.yml`:

```sh
brew install xcodegen
xcodegen generate
open Maurice.xcodeproj
```

Run the `Maurice_iOS` or `Maurice_macOS` scheme. On first launch the app asks
for a server address: your own server's, or `http://localhost:3001` for a
server on the same Mac. After adding or removing a source file, run
`xcodegen generate` again.

`build-testflight.sh` archives and uploads a build; it needs the publisher's
signing assets and is of use only to someone distributing their own build.

## License

GNU Affero General Public License v3.0 — see [`LICENSE`](LICENSE), the
licence's own text, and [`NOTICE.md`](NOTICE.md), the copyright notice, which
also carries an additional permission (AGPL v3 §7) allowing distribution
through Apple's App Store and TestFlight. Third-party assets are noted in
[`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md).

Security reports: see [`SECURITY.md`](SECURITY.md).

### Dictation

At the first tap on a microphone the member chooses how they dictate: live (the
household's server streams the words while they speak, then hears the whole
recording once more at the stop), corrected (the device writes the preview, the
server hears the whole recording at the stop), or on the device only. Each
choice names where the voice goes; nothing is chosen for them, and Settings →
Dictation changes it.

A server advertising `realtime` on `GET /api/dictation` receives mono PCM16 at
16 kHz over the authenticated `/api/dictation/live` WebSocket and relays
cumulative `text`, then `done`; the client sends binary audio and finally
`end`. Buffering is bounded, so a stalled connection cannot grow memory.
