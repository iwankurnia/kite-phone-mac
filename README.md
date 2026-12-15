# KiteOS Phone for macOS

Your Android phone's apps as windows on your Mac: each app opens in its own window with a Back button, with the
phone's sound, notifications, clipboard, photos, files and app management. It is the macOS edition of
[KiteOS](https://github.com/iwankurnia/kite-os)'s KiteOS Phone and of
[KiteOS Phone for Windows](https://github.com/iwankurnia/kite-phone-windows), ported feature for feature, and uses
the same companion app on the phone ([kite-phone-companion](https://github.com/iwankurnia/kite-phone-companion)).
Underneath it is [scrcpy](https://github.com/Genymobile/scrcpy)'s server over adb, with a client of its own that
decodes the picture in hardware (VideoToolbox). Nothing goes through the internet.

Every phone app is a Mac app of its own while the phone is connected, with its own Dock icon and name and found by
Spotlight (and in the menu-bar panel), and none of them while the phone is away. They are kept in
`~/Library/Application Support/KitePhone/Apps on <phone>`, never in the Apps view with your Mac apps.

Keys can be mapped to touches, per app: the keyboard button on a phone window's title bar has **Edit Keys…** (taps,
double taps, swipes, holds, a W/A/S/D-style joystick and recorded macros, placed on the picture) and the on/off
switch (also ⌃⌘K). TikTok, Instagram and YouTube start with ↓ / ↑ for the next and previous video, Space for play and
pause, and ← / → for a double tap at the left or right (YouTube's 10 s seek).

Download `KitePhone-<version>-macos.zip` from the releases, unzip it and move **KiteOS Phone** to Applications.
It is not notarised: the first time, right-click it and choose **Open**. The user guide is
[docs/USING.md](docs/USING.md).

## Build

macOS 14 or later with the Command Line Tools (`xcode-select --install`); Xcode is not needed.

```bash
./build.sh            # tests, fetches the pinned tools (checked by SHA-256), universal build, out/KitePhone.app + zip
```

- `Sources/KitePhoneCore/`: the seams between the parts (`Contracts.swift`, `Models.swift`, `Paths.swift`).
- `Sources/KitePhoneAgent/`: the agent (adb, pairing, phones, sessions, sound, notifications, clipboard,
  library, the socket and the CLI; KiteOS's kite-phoned and phonectl).
- `Sources/KitePhoneStream/`: our own scrcpy client and the phone app windows (KiteOS's kite-decor and splash).
- `Sources/KitePhoneMac/`: the menu-bar icon and its panel, notifications, clipboard, power, login item.
- `Sources/KitePhoneUI/`: the Phone window.
- `Sources/KitePhone/`: the app itself, which puts the parts together.
- `Sources/KitePhoneWindow/`: one phone app's window as an app of its own (`Contents/Helpers/KitePhoneWindow`,
  cloned into each `Apps on <phone>/<App>.app`), driven by the app over its socket.
- `Tests/`: `swift test`, ports of KiteOS's and the Windows edition's tests with the same real-phone fixtures.
- `Demos/`: each part on its own with fakes, no phone needed (`swift run UIDemo`, `MacDemo`, `StreamDemo`).
- `tools/tools.conf`: the pinned scrcpy and companion releases; `tools/fetch-tools.sh` lays them out.
- `docs/BUILD-BRIEF.md` and `docs/linux-inventory.md`: how the port is put together and what KiteOS Phone does.
- Environment for testing: `KITE_PHONE_HOME` (data folder), `KITE_PHONE_TOOLS` (tools folder, for example
  `tools/dist/arm64` with `swift run KitePhone`), `KITE_PHONE_DEBUG=1` (log to the terminal too).

## Releases

Write `docs/release-notes/v<version>.md`, raise `CFBundleShortVersionString` (and `CFBundleVersion`) in
`Resources/Info.plist`, tag `v<version>` and push the tag. The release is built on a Mac with `./build.sh` and
published by hand from the tag, with the notes file as its text (GitHub Actions runs only when started by hand).
`./build.sh` also draws the launch splash off screen, light and dark, to `out/splash-preview-light.png` and
`-dark.png` (a failure there only warns).

MIT licence; the app carries scrcpy (Apache 2.0) and Google's adb.
