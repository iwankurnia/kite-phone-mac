# KiteOS Phone for macOS: build brief (shared by every builder)

KiteOS Phone shows an Android phone's apps as desktop windows through scrcpy and adb, plus pairing, the
phone's sound, notifications, clipboard, photos, files, app management, a status icon and a CLI. KiteOS has it
as the `kite-phone` package (Python/GTK); the Windows edition (`kite-phone-windows`, WPF/.NET, version 1.0.10)
ported **all of it**. This repo ports all of it to macOS as one app, `KitePhone.app`.

## Sources to port from (read-only, never edit)

- **The Windows edition is the primary source**: `/Users/iwankurnia/Project/Personal/kite-phone-windows`
  (`src/KitePhone/Agent/*.cs`, `UI/*.cs`, `Win/*.cs`, `Core/*.cs`, tests in `tests/KitePhone.Tests/`, user
  guide `docs/USING.md`, release notes `docs/release-notes/v1.0.*.md`). It is newer than KiteOS in places
  (media volume slider, companion 1.0.40, Wi-Fi low latency, typing in phone windows) and already solves the
  "not Linux" problems. Port its behaviour, constants, parsers, messages and tests.
- **KiteOS**, for behaviour the Windows code leaves unclear: `/Users/iwankurnia/Project/Personal/kite-os`, branch
  `v2.x` (read with `git -C ... show origin/v2.x:<path>`; do not check out or switch branches):
  `packages/kite-phone/usr/lib/kite/phone/kitephone/*.py`, `.../kite-phone`, `.../kite-phone-splash`,
  `packages/kite-phone/usr/bin/phonectl`, `docs/phone/USING.md`, tests `tests/shell/test_phone_*.py`.
- `docs/linux-inventory.md` here: what KiteOS Phone does, feature by feature, with file and function names.
- **scrcpy 5.0.1 source** (the protocol for our own client): `tools/dl/scrcpy-src/` (`server/src/main/java/...`,
  `app/src/` the C client, `doc/develop.md`).
- The pinned tools, laid out: `tools/dist/arm64/` (`adb`, `scrcpy`, `scrcpy-server`, `kite-phone-companion.apk`).

## Decisions already made (do not reopen)

- **Swift 6 toolchain, Swift 5 language mode, SwiftPM, Command Line Tools only (no Xcode).** SwiftUI and AppKit,
  macOS 14+. **No package dependencies**: only Apple's frameworks (Foundation, AppKit, SwiftUI, VideoToolbox,
  AVFoundation, CoreMedia, CoreImage, UserNotifications, ServiceManagement, IOKit, Network). Write small things
  yourself. JSON with Codable.
- **One resident app** `KitePhone.app` (bundle id `org.kiteos.Phone`), an `LSUIElement`-less normal app with a
  Dock icon while the Phone window or a phone window is open and a menu-bar icon always (the composition root
  handles activation policy). The first instance owns the agent, the menu-bar icon, the windows; the same
  binary run with arguments (`KitePhone.app/Contents/MacOS/KitePhone status`) is the CLI, which talks to the
  resident instance over a Unix socket (`Paths.socketPath`) and exits.
- **Phone app windows are our own** (KitePhoneStream): a scrcpy client of our own speaking scrcpy-server 5.0.1's
  protocol, VideoToolbox decode, our window and title bar. No scrcpy SDL windows, no Accessibility permission,
  no global key hooks. **Phone sound** stays a headless `scrcpy --no-video --no-window --no-control` run by the
  agent, as KiteOS and Windows do.
- **Every phone app is a Mac app of its own** (the owner's choice, 2026-12-11, replacing "inside the app only"):
  one small window app per phone app plus "Phone screen" (KiteOS's "Apps on <phone>" Start section, Windows'
  Start shortcuts). Each runs `KitePhone.app/Contents/Helpers/KitePhoneWindow` (hard-linked, never signed itself)
  and shows its window there, so it has its own Dock icon, name and ⌘-Tab entry; the agent stays in the resident
  app and drives the window over the socket (`Sources/KitePhoneCore/FrameWire.swift`,
  `KitePhoneAgent/Launchers.swift`, `LauncherShell.swift`, `RemoteFrames.swift`). They live under `Paths.home`
  (`KITE_PHONE_LAUNCHERS` overrides it), **not** in ~/Applications (macOS 27's Apps view mixes that with the Mac's
  apps): `Apps on <phone>/` holds them only while the phone is connected (registered with LaunchServices, so
  Spotlight finds them), `Phone apps.noindex/<phone id>/` while it is away (unregistered, out of Spotlight). A
  connection only moves them (rename); they are rewritten only when a label, an icon or the version changed. The
  phone's section is put on the Dock's right side once, as a folder with KiteOS Phone's icon (persistent-others,
  then the Dock restarts), never again once the person takes it out (`.dock-folder` in the store records it).
  Forgetting the phone and "Remove from this Mac" take everything away, the Dock folder too. The first version's
  `~/Applications/Apps on <phone>` folders (marked `.kite-phone`) are removed at start.
- **adb**: the bundled adb with its own server on port **5039** (`ANDROID_ADB_SERVER_PORT`), as KiteOS and
  Windows. Data in `~/Library/Application Support/KitePhone` (`Paths.home`), cache in `~/Library/Caches/KitePhone`,
  log `~/Library/Logs/KitePhone.log`. The app may write only those, the login item (SMAppService), and
  notifications; "Remove from this Mac" undoes all of it.
- **Keys**: `Sources/KitePhoneCore/PhoneKeymap.swift` (↑/↓ wheel step, ⌥↑/⌥↓ the arrows, ⌘[ Back, every other key to the app).
- **Mapped keys** (the owner's choice, 2026-12-11; "like a macro"): a key can play touches instead: Tap (or a double
  tap), Swipe, Hold (down while held; a Joystick is four keys dragging one finger from a centre, diagonals too) or a
  Macro (recorded taps and swipes with their timing). Per app by package (`<Paths.home>/keys/<package>.json`,
  `screen.json` for the phone's own screen; versioned, written atomically), with video presets for TikTok,
  Instagram and YouTube (↓ next, ↑ previous, Space play/pause, ← / → a double tap at 25 % / 75 % of the width),
  copied into the app's file on first use. While on, a mapped key without ⌘/⌃/⌥ is consumed before PhoneKeymap;
  everything else behaves as before. ⌃⌘K and the title bar's keyboard button (its menu: Mapped Keys ⌃⌘K, Edit Keys…)
  switch them, remembered per app; the button is filled while on. Points are fractions of the picture; each binding
  touches with its own pointer id (0x1000 + its place), and every finger is let go when the window loses the keys,
  mapping goes off or the stream restarts. Code: `KitePhoneCore/Keymap.swift` (model, presets, store),
  `KitePhoneStream/KeyMapper.swift` (KeyPlanner, TouchPlayer), `KeyEditorView.swift` (the editor over the picture).
- **Clipboard**: NSPasteboard change count every 0.5 s, only while a phone is connected and the setting is on
  (macOS has no clipboard-changed event). Password-manager copies (`org.nspasteboard.ConcealedType`,
  `TransientType`, `AutoGeneratedType`) are not sent.
- **Power**: Low Power Mode = `saving`; on mains = `ac`; on battery = `balanced` (KiteOS /run/kite/power values).
- British English in UI text, comments and docs (colour, behaviour, licence, organise); identifiers in American
  English. Keep KiteOS's and Windows' wording for user-visible messages; change only platform phrases
  ("the notification area" → "the menu bar", "Start" → "the Phone window", "Ctrl" → "⌘"/"⌥" where the Mac key is).

## The seams

`Sources/KitePhoneCore/` (`Contracts.swift`, `Models.swift`, `Paths.swift`, `PhoneKeymap.swift`, `Log.swift`).
**You may not change these files.** If a seam is truly missing, add what you need in your own target and say so
in your report; the integrator reconciles. Threading rule is at the top of Contracts.swift: every protocol is
@MainActor; blocking work off the main thread.

| Target folder | Builds | Public types the composition root will use |
|---|---|---|
| `Sources/KitePhoneAgent/` + `Tests/KitePhoneAgentTests/` | the agent, library, socket server, CLI | `public final class Agent: PhoneAgent` with `public init(frames: AppFrames, notifier: Notifier, clipboard: ClipboardHost, power: PowerInfo, loginItem: LoginItem)` and `public func start()` / `public func shutdown()`; `public final class SocketServer` (`init(agent: Agent)`, `start()`, `stop()`, plus a hook `onShowPhoneWindow: (() -> Void)?` for `KitePhone show`); `public enum Cli { public static func isCommand(_ args: [String]) -> Bool; public static func run(_ args: [String]) -> Int32 }` (client side: connects to the socket; when no instance runs, starts the app with `open -b org.kiteos.Phone` for commands that need it and waits up to 10 s) |
| `Sources/KitePhoneStream/` + `Tests/KitePhoneStreamTests/` + `Demos/StreamDemo/` | own scrcpy client + app frames | `public final class StreamFrames: AppFrames` (`public init()`) |
| `Sources/KitePhoneMac/` + `Tests/KitePhoneMacTests/` + `Demos/MacDemo/` | Mac integration + menu-bar flyout | `MacNotifier: Notifier`, `MacClipboard: ClipboardHost`, `MacPower: PowerInfo`, `MacLoginItem: LoginItem`, `StatusMenu: MenuBar` (`init(agent: PhoneAgent)`) — all `public final class` with `public init` |
| `Sources/KitePhoneUI/` + `Demos/UIDemo/` | the Phone window | `public final class PhoneWindowController` (`public init(agent: PhoneAgent)`, `public func show()`, `public func showPairing()`) |

The integrator (not you) writes `Sources/KitePhone/main.swift` (composition root, activation policy, single
instance, CLI dispatch), `Package.swift`, `build.sh` (the .app bundle, Info.plist, icon, tools, signing), CI,
README and the user guide. Do not edit those, or another builder's folder.

## Building and testing your part

All four parts are written at the same time in this one checkout. Use **your own scratch path** so builds do
not lock each other: `swift build --scratch-path .build-<part> --target KitePhone<Part>` and
`swift test --scratch-path .build-<part> --filter KitePhone<Part>Tests`, `swift run --scratch-path .build-<part>
<Part>Demo`. (`<part>` = agent, stream, mac, ui.) `swift test` compiles every target, so **keep your target
compiling at all times** (write in compilable steps; never leave a file half-written for long). If another
part's error breaks your test build, wait a minute and retry; never edit their files to fix it.
Zero warnings in your folder is the bar. Tests use swift-testing (`import Testing`, `@Test`, `#expect`).
UI has no test target: check it with the demo and in-process renders.

## Shared machine resources (important)

- **No phone or emulator is connected yet.** The owner connects his real phone for the live checks after
  integration. Do not start adb's server on 5039 or any other port, do not run `adb` against devices, do not
  start emulators. Tests use fakes and the fixtures ported from Windows/KiteOS (real-phone output).
- **Do not install or download anything** (no brew, no packages, no images, no curl/git clone). Everything you
  need is on disk. Do not touch git (no commits, branches, stashes).
- Close every process you start (demos, test runs, `swift run`) before you finish; list in your report anything
  left running. Never kill processes you did not start.
- No screenshots of the screen (the owner's own windows are on it, and screen capture needs a permission
  prompt). To check how a view looks, render it in-process (`ImageRenderer` for SwiftUI, `cacheDisplay` for an
  NSView) to a PNG under `/tmp/kitephone-<part>/`, look at it, and delete it when done.
- Do not post notifications, change the clipboard, register login items or write outside `KITE_PHONE_HOME` in
  tests (set `KITE_PHONE_HOME` to a temp folder in every test that touches files).

## Style

- Battery first (KiteOS rule): events not polling; poll only where KiteOS/Windows do, with their intervals;
  nothing runs while not needed. Port the timing constants exactly.
- Port behaviour, constants, parsers and messages faithfully; keep a comment naming the source
  (`// KiteOS sessions.stream_profile`, `// Windows Agent/Streaming.cs`).
- Validate everything that comes from the phone (package names, ids, paths: `registry.PKG_RE`, `ID_RE`,
  `phone_path_ok`, `library.safe_name`) and quote every value put into an adb shell command (port
  `shlex.quote`). Run processes with `Process` and an argument array, never a shell string you built yourself.
- Swift 5 language mode: mark UI-facing types `@MainActor`; use `Task.detached` / a serial `DispatchQueue` for
  blocking work. No `try!`/force-unwraps on data from the phone.

## Your report

Files written, what works and how you verified it (with what you actually ran and the test counts), what is not
done or not verified, anything you added outside the seams or wish the seams had, and anything left running.
