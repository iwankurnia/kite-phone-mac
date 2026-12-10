# Your phone's apps on the Mac: KiteOS Phone

KiteOS Phone shows your Android phone's apps as windows on your Mac. Each phone app is a Mac app of its own while
the phone is connected: its own window, Dock icon, name in ⌘-Tab, and an entry in Spotlight and in the **Apps on
<phone>** folder in your Dock. You use them with the trackpad, mouse and keyboard, and the phone's sound plays on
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
- **The phone's apps** are in the **Apps on <phone>** folder on the right of your Dock (KiteOS Phone puts it there
  once; take it out and it stays out), in Spotlight (⌘Space, type the app's name), in the menu-bar panel and in
  the Phone window, **only while the phone is connected**. The folder empties the moment the phone goes away and
  fills again when it comes back. They are not in the Apps view, so they never mix with your Mac apps.
- **Open an app** from any of those. It comes to the front as an app of its own, with the phone app's icon in the
  Dock; right-click that icon › Options › **Keep in Dock** to keep it there. Opening it again brings its window
  forward. Closing the window (or ⌘Q) closes the app on the phone too (it leaves the phone's recent apps), unless
  the phone's own screen is showing it.
- **If KiteOS Phone is not running,** opening a phone app from the Dock or Spotlight starts it first. To open it
  yourself, open **KitePhone** from Applications or Spotlight; it shows its menu-bar icon and the Phone window.

## An app's window

- **The title bar** has the Mac's close, minimise and zoom buttons, then Android's **Back**. On the right: the
  **keyboard** button (mapped keys, below), **Fit** and **Full screen**.
- **Fit** sets how the app fits its window: **following the window** (the default: it lays out again when you
  resize it, in any shape, full screen included) or **the phone's own size** (for apps that come out too big when
  they follow it). The app reopens the new way, and KiteOS Phone remembers the choice for that app.
- **Double-click the title bar** to fill the screen (or minimise, if that is what System Settings › Desktop & Dock
  says), as with any Mac window. **⌃⌘F** is full screen.
- **The picture** is drawn by the phone at 70 % of the Mac's own resolution and scaled up here, which keeps the
  phone's video encoder comfortable. Text is the same size as on a phone held at arm's length: one Android dp is
  one Mac point.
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
  screen** from the Dock folder: its whole screen in a window, the KiteOS lock out of the way until you close it.
- **The menu bar:** the phone icon shows how the phone is connected and how quickly it answers ("19 ms"; "USB" on a
  cable). Click it for the phone's status, what is playing, the **Phone link** switch, the open windows, your
  phones, **Apps on <phone>** with a search field, and **Open Phone**. Right-click it for a short menu.
- **What the phone plays** shows under the phone in the Phone window and in the menu-bar panel, with previous,
  play/pause, next and the phone's media volume. The phone's sound plays on the Mac for the whole connection
  (**Play the phone's sound here**).
- **Protected videos** (DRM) are black on a computer and Android refuses input to them; the app then moves to the
  phone's own screen so you can carry on there, and comes back here when the next video can be shown.
- **The phone's status** is beside its name in the Phone window and at the top of the menu-bar panel (only while
  it is connected): Wi-Fi, mobile network and battery as in Android's status bar, and how quickly the phone
  answers. It is read from the phone only while one of the two is open.
- **Notifications:** the phone's notifications come up as Mac notifications while it is connected, with the
  sender's picture or the app's icon. A click opens the app here; buttons that need no typing (such as *Mark as
  read*) work from here; closing one here closes it on the phone too, and one gone on the phone goes here too.
  Ongoing ones (music, downloads, calls) and silent ones are left on the phone. macOS asks once whether KiteOS
  Phone may show notifications.
- **Clipboard:** text copied on the phone can be pasted here, and text copied here can be pasted on the phone.
  A password manager's copies stay on this Mac. Text only.
- **Ring, Vibrate, Mute** under the phone in the Phone window sets the phone's ringer (Mute is Android's own mute,
  not Do Not Disturb). While it is connected a ringing phone vibrates instead (**Vibrate while connected**) and
  rings again when it goes; a mode you choose in between is left as it is.
- **Photos** (the tab at the top of the Phone window): the phone's photos and videos, newest first. Double-click
  opens one here; drag one, or a selection, into Finder to copy it there; **Save to Pictures** puts the selection
  in Pictures › Phone. Drop files on the page (or **Send to phone…**) to put them in the phone's Download folder.
- **Files** (the next tab): the phone's storage, folder by folder (**Hidden files** shows the rest). Double-click a
  folder to open it and a file to open it here; drag one into Finder to copy it there; drop files or folders on
  the page (or **Send here…**) to put them in the folder shown. Each one's menu saves it to Downloads, renames or
  deletes it; deleting is for good, the phone has no bin for it.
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

## Phone settings

Open the Phone window and click **Phone settings**.

- **Connection:** the phone's name and how it is connected. **Disconnect** drops a Wi-Fi connection and closes its
  windows. **Connect by address** connects to a phone that is already paired, at the ip:port shown in Wireless
  debugging. **Use the cable when it is plugged in**, and **Carry on over Wi-Fi** to move from the cable to Wi-Fi
  so you can unplug it.
- **Turn off the phone's screen:** the phone's own screen goes dark while its apps are open here. The apps keep
  running and the windows keep working. This saves the phone's battery. From Terminal:
  `kitephone set screen-off on`.
- **Play the phone's sound here:** the phone's sound plays on the Mac for the whole connection. Turn it off to keep
  the sound on the phone. From Terminal: `kitephone set sound off`.
- **Shared with this computer:** **Phone notifications**, **Share the clipboard** and **Vibrate while connected**
  (all on at first). Phone notifications needs the companion's notification access on the phone, which KiteOS
  Phone gives it over adb (and takes back when you switch this off).
- **On this computer:** **Open KiteOS Phone at login** (it waits in the menu bar so the phone's apps are in the
  Dock folder and Spotlight as soon as it connects). The same switch is **Open at Login** in the menu-bar panel's ⋯
  menu.
- **Read the app list again** and **Forget this phone** (which also takes its apps and Dock folder away).

## When the phone is locked

You can leave the phone locked while you use its apps here. While windows are open, the KiteOS companion app on
the phone shows a black screen over the lock screen that says the apps are open on your computer. It keeps the
phone from falling asleep: a sleeping phone switches every display off, and the windows here would go black.

- It unlocks nothing. Press **Back** on the phone and the lock screen is there as before.
- After you press Back, KiteOS Phone leaves the phone alone. If it then falls asleep, the windows go black until
  you wake it or open another app from the Mac.
- It goes away when you close the last window. If the Mac goes away (lid closed, cable pulled), it goes away by
  itself within 5 minutes.
- With **Turn off the phone's screen** on, the phone's screen stays dark the whole time.

**After the phone restarts, unlock it once.** Until the first unlock Android runs no ordinary app, so a window
would stay empty. KiteOS Phone tells you when that is the case.

## Battery

- **Mac:** while a phone is paired, KiteOS Phone and adb wait for it in the menu bar (no polling: adb reports
  changes). With **Phone link** off nothing waits: adb is stopped after a few idle minutes. While the phone is
  connected a few idle processes wait for its notifications and the two clipboards; the Mac's clipboard is looked
  at twice a second only while the phone is connected. Each open window costs about as much as a video playing
  (decoded in hardware). In Low Power Mode the windows run at a lower frame rate and quality.
- **Phone:** each open window encodes video, and the screen stays awake while windows are open. The notification
  listener and the clipboard bridge only wait. Turn on **Turn off the phone's screen** to save the phone's battery.

## Known limits

- One phone connected at a time (several can be paired).
- Android Studio's own adb takes a USB phone away from KiteOS Phone while it runs (KiteOS Phone's adb uses its own
  port, 5039, so Wi-Fi phones are not disturbed).
- The phone's power button puts it to sleep, and the windows go black until you wake it.
- Notifications that arrived while KiteOS Phone was not running cannot be acted on from the Mac's Notification
  Centre after it starts again; they are cleared when it starts.
- macOS's Apps view (the old Launchpad) cannot have a section of its own, so phone apps are in the Dock folder and
  Spotlight instead.
