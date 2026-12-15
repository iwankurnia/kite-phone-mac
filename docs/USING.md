# Your phone's apps on the Mac: KiteOS Phone

KiteOS Phone shows your Android phone's apps as windows on your Mac. Each phone app is a Mac app of its own while
the phone is connected: its own window, Dock icon, name in ⌘-Tab, and an entry in Spotlight. You use them with the trackpad, mouse and keyboard, and the phone's sound plays on
the Mac. Underneath it is scrcpy over adb (Android's developer connection). Nothing goes through the internet. It is
the macOS edition of KiteOS's KiteOS Phone and of KiteOS Phone for Windows, and works the same way.

Unzip `KitePhone-<version>-macos.zip` and move **KitePhone** to Applications. It brings scrcpy, adb and the phone's
companion app inside it. The app is not notarised: the first time, right-click it and choose **Open**, then
**Open** again. It keeps its data in `~/Library/Application Support/KitePhone` and its log in
`~/Library/Logs/KitePhone.log`, lives in the menu bar (the phone icon at the top right), and opens there at login
if you want it to. **Remove from this Mac** (in the menu-bar panel's **⋯** menu) takes all of that away again; then
move the app to the Bin.

You need macOS 14 (Sonoma) or later, on Apple silicon or Intel, and Android 11 or later. Phone apps in separate
windows need Android 13 or later.

## Connecting a phone for the first time

**On the phone:**

1. Settings › About phone › tap **Build number** seven times. This turns on Developer options.
2. Settings › System › Developer options:
   - **Wireless debugging** on (Mac and phone on the same Wi-Fi), or
   - **USB debugging** on, if you use a cable.

**On the Mac**, open **KitePhone**:

- **Wi-Fi, QR code:** choose **Add a phone**. On the phone, go to Wireless debugging › **Pair device with QR code**
  and scan the code on the screen.
- **Wi-Fi, pairing code:** if the phone can't scan, choose Wireless debugging › **Pair device with pairing code** on
  the phone. Open **Use a code or an address instead**, type the address and the six digits it shows, and click
  **Pair with code**.
- **Cable:** plug the phone in and tap **Allow** on the phone when it asks about USB debugging. That's all.

The first time, macOS asks whether KiteOS Phone may find devices on your local network: click **Allow**, or the
phone cannot be found over Wi-Fi (System Settings › Privacy & Security › Local Network, if you said no).

Pairing gives this Mac full control of the phone. Only pair computers you trust.

From Terminal (the app answers on the command line too):

```bash
alias kitephone=/Applications/KitePhone.app/Contents/MacOS/KitePhone
kitephone pair                    # shows the QR code to scan
kitephone pair-code ADDR CODE     # "Pair device with pairing code"
kitephone connect ADDR            # an already-paired phone at ip:port
kitephone launch com.android.settings
kitephone quit                    # quit it (windows close, adb stops), for example before updating
kitephone help                    # every command
```

## After that

- On Wi-Fi the phone reconnects by itself whenever both are on the same network and Wireless debugging is on.
  Android switches Wireless debugging off after a restart or a Wi-Fi change on some phones. If that happens, switch
  it on again.
- **On the phone** (the companion app's setup, opened after pairing): the KiteOS accessibility service, no battery
  restrictions, auto-start and the **KiteOS** Quick Settings tile. Then the phone **locks and goes dark** as soon as
  the Mac connects, and from then on sleeps as usual, but its apps keep working here (see
  [When the phone is locked](#when-the-phone-is-locked)).
- **The phone's apps** are in the menu-bar panel, in the Phone window and in Spotlight (⌘Space, type the app's
  name), **only while the phone is connected**: they leave Spotlight the moment the phone goes away and come back
  when it reconnects. They are not in the Apps view, so they never mix with your Mac apps.
- **Open an app** from any of those. While the phone starts it (a second or two) only the app's icon shows, on a
  round backdrop with a ring turning round it, where the window will be; then the app's window opens there, centred
  on the icon. If no picture comes within 20 seconds the window says **Could not open <app>.** with a Close button.
  It comes to the front as an app of its own, with the phone app's icon in the
  Dock; right-click that icon › Options › **Keep in Dock** to keep it there. While its window is open, a red badge
  on that Dock icon counts the app's phone notifications on the Mac. Opening it again brings its window
  forward. Closing the window (or ⌘Q) closes the app on the phone too (it leaves the phone's recent apps), unless
  the phone's own screen is showing it.
- **If KiteOS Phone is not running,** opening a phone app from Spotlight or a Dock icon you kept starts it first. To open it
  yourself, open **KitePhone** from Applications or Spotlight; it shows its menu-bar icon and the Phone window.

## An app's window

- **The title bar** has the Mac's close, minimise and zoom buttons, then Android's **Back**. On the right: the
  **picture quality** gauge, the **keyboard** button (mapped keys, below), **Fit** and **Full screen**.
- **Fit** sets how the app fits its window: **following the window** (the default: it lays out again when you
  resize it, in any shape, full screen included) or **the phone's own size** (for apps that come out too big when
  they follow it). The app reopens the new way, and KiteOS Phone remembers the choice for that app.
- **Double-click the title bar** to fill the screen (or minimise, if that is what System Settings › Desktop & Dock
  says), as with any Mac window. **⌃⌘F** is full screen.
- **The picture** is drawn by the phone at 80 % of the Mac's own resolution (or at the **Picture quality** chosen
  in Phone settings) and scaled up here, which keeps the
  phone's video encoder comfortable. Text is the same size as on a phone held at arm's length: one Android dp is
  one Mac point.
- **Picture quality:** the gauge button (left of the keyboard button) opens a menu of steps, 100 % to 50 %. The
  phone then draws that share of the Mac's pixels and the window scales it up: the layout stays the same, the
  picture gets softer and the phone and Wi-Fi carry less. The app reopens at the step you chose (about a second).
  It is for that window only: every app opens at **Picture quality** in Phone settings again next time
  (Automatic: 80 %, or 100 % on a screen that is not Retina). `kitephone quality APP-ID` opens the same menu.
- **Back** at an app's first screen no longer leaves the window empty: Android closes the app there, or puts it
  behind, so a moment after the Back the phone is asked once whether the app still shows, and if not it is opened
  again (where it was, or at its first screen). Close the window to close the app.
- **The trackpad** scrolls one way at a time: a swipe that starts sideways stays sideways. After you lift your
  fingers the page glides a little and stops.

**Keys.** Every key goes to the app as typed, except:

| Key | What it does |
|---|---|
| ↑ / ↓ | one mouse-wheel step (scrolling, the next or previous video); held, it repeats |
| ⌥↑ / ⌥↓ | the arrow keys themselves (a cursor in a text field) |
| ⌘[ | Android Back (the title bar has a Back button too) |
| ⌘C ⌘V ⌘X ⌘A | the phone's own copy, paste, cut and select all (⌘V pastes the Mac's text) |
| ⌘W | closes the window |
| ⌃⌘F | full screen |
| ⌃⌘K | mapped keys on or off for this app |

Other ⌘ shortcuts are the Mac's.

## Mapped keys

Keys can do touches on the phone, per app: a tap, a double tap, a swipe, a hold, a joystick or a recorded macro.

- **TikTok, Instagram and YouTube** start with keys already set: **↓** next video, **↑** previous, **Space** play
  and pause, **← / →** a double tap at the left or right (YouTube's 10-second seek).
- **On or off:** the keyboard button on the title bar is filled while mapped keys are on. Its menu has **Mapped
  Keys** (or press **⌃⌘K**); a short note on the picture says "Keys on" or "Keys off". Switch them off to type in
  a search field, as mapped keys no longer reach text fields. The choice is remembered per app.
- **Setting them up:** keyboard button › **Edit Keys…**. Your keys show on the picture. Choose a kind in the strip
  at the top, press the key you want, then:
  - **Tap:** click the spot. Double-click straight after to make it a double tap.
  - **Swipe:** drag across the picture, from where the finger starts to where it ends.
  - **Hold:** click the spot; the finger stays down while the key is held (long presses, a fire button).
  - **Joystick:** drag from the stick's centre outwards to its edge, then press its four keys in order: up, left,
    down, right (for example W, A, S, D). Two keys held together move diagonally.
  - **Macro:** click **Record**, do your taps and swipes on the picture (nothing reaches the phone while you
    record), then **Stop**. The key plays them back with the same timing.
- Drag a key to move it. Right-click it to change its key, make a tap a double tap, set a swipe's speed or delete
  it. A key used twice moves to the new place ("Replaced"). **Reset to Preset** (TikTok, Instagram, YouTube) and
  **Clear All** are in the strip. **Done** or Esc saves.
- Keys are kept per app in `~/Library/Application Support/KitePhone/keys/`; places are kept as parts of the
  picture, so they stay right after a resize or in full screen.

## The rest of KiteOS Phone

- **The phone's own screen:** click the phone in the Phone window (it shows your wallpaper) or open **Phone
  screen** in the menu-bar panel: its whole screen in a window. A locked phone shows its lock screen there, and you
  can unlock it in the window while the phone itself stays dark; closing the window locks it again.
- **The menu bar:** the phone icon shows how the phone is connected and how quickly it answers ("19 ms"; "USB" on a
  cable). Click it for the phone's status, what is playing, the **Phone link** switch, the open windows, your
  phones, **Apps on <phone>** with a search field, and **Open Phone**. Right-click it for a short menu.
- **What the phone plays** shows under the phone in the Phone window and in the menu-bar panel, with previous,
  play/pause, next and the phone's media volume. The phone's sound plays on the Mac for the whole connection
  (**Play the phone's sound here**).
- **Protected videos** (DRM) are black on a computer and Android refuses input to them; the app then moves to the
  phone's own screen so you can unlock the phone and carry on there, and comes back here when the next video can be
  shown.
- **The phone's status** is beside its name in the Phone window and at the top of the menu-bar panel (only while
  it is connected): Wi-Fi, mobile network and battery as in Android's status bar, and how quickly the phone
  answers. It is read from the phone only while one of the two is open.
- **Notifications:** the phone's notifications come up as Mac notifications while it is connected, with the
  sender's picture or the app's icon. A click opens the app here; buttons that need no typing (such as *Mark as
  read*) work from here; closing one here closes it on the phone too, and one gone on the phone goes here too.
  Ongoing ones (music, downloads, calls) and silent ones are left on the phone. Those already on the phone when
  it connects (the newest 24; companion 1.0.44 or newer) go quietly into Notification Centre, without a banner or
  a sound; when it reconnects they replace the ones already there rather than coming twice. macOS asks once
  whether KiteOS Phone may show notifications.
- **Badges:** in the Phone window's Apps tab a red badge on an app counts its notifications on the Mac now ("9+"
  above nine); it goes down as they are closed here or on the phone.
- **Clipboard:** text copied on the phone can be pasted here, and text copied here can be pasted on the phone.
  A password manager's copies stay on this Mac. Text only.
- **Ring, Vibrate, Mute** under the phone in the Phone window sets the phone's ringer (Mute is Android's own mute,
  not Do Not Disturb). While it is connected a ringing phone vibrates instead (**Vibrate while connected**) and
  rings again when it goes; a mode you choose in between is left as it is.
- **Photos** (the tab at the top of the Phone window): the phone's photos and videos, newest first. Double-click
  opens one here; drag one, or a selection, into Finder to copy it there; **Save to Pictures** puts the selection
  in Pictures › Phone. Drop files on the page (or **Send to phone…**) to put them in the phone's Download folder.
  Copying several files at once shows a bar at the bottom of the page counting them ("Copying from the phone: 3
  of 12", "Sending to the phone: 3 of 12"); copies running together add up in the one bar.
- **Files** (the next tab): the phone's storage and its microSD card or USB drive, folder by folder (**Hidden
  files** shows the rest). The line under the title names the storage shown (**Phone**, **SD card** or **USB
  drive**) and the folder in it, "›  DCIM   ›  Camera"; click the storage's name to choose **Phone storage** or a
  card or drive the phone has. The phone is asked which cards it has when the tab opens and when you press the
  refresh button; if the card shown is taken out, the page goes back to the phone's storage. Up stops at the top
  of each storage. Double-click a folder to open it and a file to open it here; drag one into Finder to copy it
  there; drop files or folders on the page (or **Send here…**) to put them in the folder shown. Each one's menu
  saves it to Downloads, renames or deletes it; deleting is for good, the phone has no bin for it. A storage's
  top and its Android folder are never deleted. Copies of several files count on the bar at the bottom, as in
  Photos.
- **Manage** (the next tab): every app on the phone with its version and size, **User** (the apps you installed),
  **System** (the phone's own) or **All**, by name or size. Open, Stop, Save APK and Uninstall are on each app's
  menu (right-click or the ⋯ button); drag an app into Finder to save its APK there. Drop an APK on the page, or
  choose **Install…**, to install it on the phone.
- **Several phones, one at a time:** pair as many phones as you like (**Add a phone…** under the phone's name, or
  in Phone settings › Phones); one is connected at a time. Choose it with **Switch phone**, in Phone settings ›
  Phones, or in the menu-bar panel. Switching closes the first phone's windows and lets go of it, then connects
  the chosen one. A phone plugged in that already allows this Mac is remembered, not taken into use.
- **The Phone link switch** in the menu-bar panel: off closes the phone's windows, drops the connection (cable too)
  and stops looking for the phone, so nothing runs for it; on looks for it at once.
- **Reconnect:** a phone that is away is looked for by itself (soon, then every 15 s; every minute in Low Power
  Mode), by its Wi-Fi announcement and at its last address. **Restart the Connection** in the menu-bar panel's ⋯
  menu, or `kitephone reconnect`, tries at once and says so when the phone cannot be reached.
- **Restart the phone link** at the bottom of the phone column, above Phone settings, does the same when sound,
  apps or notifications get stuck: the phone's open apps here close, and it connects again by itself.

## Phone settings

Open the Phone window and click **Phone settings**.

- **Connection:** the phone's name and how it is connected. **Disconnect** drops a Wi-Fi connection and closes its
  windows. **Connect by address** connects to a phone that is already paired, at the ip:port shown in Wireless
  debugging. **Use the cable when it is plugged in**, and **Carry on over Wi-Fi** to move from the cable to Wi-Fi
  so you can unplug it.
- **Turn off the phone's screen:** the phone's own screen goes dark while its apps are open here. The apps keep
  running and the windows keep working. This saves the phone's battery. From Terminal:
  `kitephone set screen-off on`. With the companion 1.0.42 or newer the phone is dark anyway (see
  [When the phone is locked](#when-the-phone-is-locked)), and this matters only before its setup is finished.
- **Play the phone's sound here:** the phone's sound plays on the Mac for the whole connection. Turn it off to keep
  the sound on the phone. From Terminal: `kitephone set sound off`.
- **Picture quality:** what app windows open at: **Automatic** (80 %, or 100 % on a screen that is not Retina) or
  100 % to 50 %. Lower is lighter on the phone's battery and the Wi-Fi. A window's own gauge button still changes
  that window only. From Terminal: `kitephone set quality 70` (or `auto`).
- **Shared with this computer:** **Phone notifications**, **Share the clipboard** and **Vibrate while connected**
  (all on at first). Phone notifications needs the companion's notification access on the phone, which KiteOS
  Phone gives it over adb (and takes back when you switch this off).
- **On this computer:** **Open KiteOS Phone at login** (it waits in the menu bar so the phone's apps are in the
  menu-bar panel and Spotlight as soon as it connects). The same switch is **Open at Login** in the menu-bar panel's ⋯
  menu.
- **Read the app list again** and **Forget this phone** (which also takes its apps away).

## When the phone is locked

While the Mac is connected, the phone looks and behaves as usual: it goes dark after its own screen timeout, the
power button switches it off and on, and it is locked with your PIN, pattern or fingerprint. But it never really
sleeps: KiteOS Phone switches its screen off and keeps it awake underneath, because a sleeping phone switches
every display off and its apps' windows here would go black. This needs the companion 1.0.42 or newer (KiteOS
Phone installs it on the phone by itself) and its accessibility service on.

- **Double tap** the dark screen to show the lock screen, as the power button does (companion 1.0.43 or newer).
  A single tap, a long press or a swipe does nothing.
- **When the Mac connects** the phone locks and goes dark at once.
- **The power button** on the dark phone shows the lock screen, as always; pressed again, or left alone until the
  screen timeout, it goes dark and locked again. Each time it goes dark the windows here pause for about half a
  second.
- **The phone's own screen** in a window here shows the lock screen and works while the phone stays dark.
- **A protected video** moved to the phone lights its screen; it goes dark again when the video comes back here.
- **When the Mac lets go of the phone or goes away** (**Phone link** off, KiteOS Phone quit, the cable pulled) the
  phone goes to sleep for real, locked.

**After the phone restarts, unlock it once.** Until the first unlock Android runs no ordinary app, so a window
would stay empty. KiteOS Phone tells you when that is the case.

## Battery

- **Mac:** while a phone is paired, KiteOS Phone and adb wait for it in the menu bar (no polling: adb reports
  changes). With **Phone link** off nothing waits: adb is stopped after a few idle minutes. While the phone is
  connected a few idle processes wait for its notifications and the two clipboards; the Mac's clipboard is looked
  at twice a second only while the phone is connected. Each open window costs about as much as a video playing
  (decoded in hardware). In Low Power Mode the windows run at a lower frame rate and quality.
- **Phone:** each open window encodes video. While the Mac is connected the phone stays awake with its screen
  off (see [When the phone is locked](#when-the-phone-is-locked)); the notification listener, the clipboard bridge
  and the screen's bridge only wait.

## Known limits

- One phone connected at a time (several can be paired).
- Android Studio's own adb takes a USB phone away from KiteOS Phone while it runs (KiteOS Phone's adb uses its own
  port, 5039, so Wi-Fi phones are not disturbed).
- Notifications that arrived while KiteOS Phone was not running cannot be acted on from the Mac's Notification
  Centre after it starts again; they are cleared when it starts.
- macOS's Apps view (the old Launchpad) cannot have a section of its own, so phone apps are in the menu-bar panel
  and Spotlight instead.
