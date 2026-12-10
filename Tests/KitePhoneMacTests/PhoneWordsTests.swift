// The menu-bar pill and tooltip: KiteOS tests/shell/test_phone_status.py (test_taskbar_phone_icon_and_tooltip,
// test_taskbar_phone_response_time, test_frame_rate_with_the_link, test_status_bar_icons) and the Windows
// edition's tests/KitePhone.Tests/PhoneTests.cs (WifiBarsAndLinkWords).
import Testing
import KitePhoneCore
@testable import KitePhoneMac

private let hot = PillState(name: "Iwan's HOT 60 Pro+", connected: true, wifi: true, battery: 82, charging: true)

@Test func tooltipLine() {
    #expect(PhoneWords.tooltipLine(hot) == "Iwan's HOT 60 Pro+: connected by Wi-Fi, battery 82 %, charging")
    var off = hot; off.connected = false
    #expect(PhoneWords.tooltipLine(off) == "Iwan's HOT 60 Pro+: not connected")
    var cable = hot; cable.wifi = false; cable.battery = nil
    #expect(PhoneWords.tooltipLine(cable) == "Iwan's HOT 60 Pro+: connected by cable")
    #expect(PhoneWords.tooltipLine(nil) == "")
    var unnamed = hot; unnamed.name = ""; unnamed.connected = false
    #expect(PhoneWords.tooltipLine(unnamed) == "Phone: not connected")
}

@Test func responseTime() {
    let phone = PillState(name: "HOT", connected: true, wifi: true, battery: 82, charging: false, speed: 72, ms: 41)
    #expect(PhoneWords.responseText(phone) == "41 ms")
    var cable = phone; cable.wifi = false
    #expect(PhoneWords.responseText(cable) == "USB")
    var unknown = phone; unknown.ms = nil
    #expect(PhoneWords.responseText(unknown) == "")
    var zero = phone; zero.ms = 0
    #expect(PhoneWords.responseText(zero) == "0 ms")
    var off = phone; off.connected = false
    #expect(PhoneWords.responseText(off) == "")
    #expect(PhoneWords.responseText(nil) == "")
    #expect(PhoneWords.tooltipLine(phone) == "HOT: connected by Wi-Fi 72 Mbit/s · 41 ms, battery 82 %")
    var cableSpeed = phone; cableSpeed.wifi = false
    #expect(PhoneWords.tooltipLine(cableSpeed) == "HOT: connected by cable · 41 ms, battery 82 %")   // no speed on a cable
    var noSpeed = phone; noSpeed.speed = 0
    #expect(PhoneWords.tooltipLine(noSpeed) == "HOT: connected by Wi-Fi · 41 ms, battery 82 %")
}

@Test func frameRateWithTheLink() {
    var link = LinkInfo(); link.connected = true; link.how = "wifi"; link.ms = 5; link.fps = 30
    #expect(PhoneWords.linkWords(link) == "Connected by Wi-Fi · 5 ms · 30 fps")
    link.fps = nil
    #expect(PhoneWords.linkWords(link) == "Connected by Wi-Fi · 5 ms")
    let phone = PillState(name: "S", connected: true, wifi: true, ms: 5, fps: 30)
    #expect(PhoneWords.responseText(phone) == "5 ms · 30 fps")
    var noFps = phone; noFps.fps = nil
    #expect(PhoneWords.responseText(noFps) == "5 ms")
    var cable = phone; cable.wifi = false
    #expect(PhoneWords.responseText(cable) == "USB · 30 fps")
    #expect(PhoneWords.tooltipLine(phone) == "S: connected by Wi-Fi · 5 ms · 30 fps")
}

@Test func linkWords() {
    var link = LinkInfo(); link.connected = true; link.how = "wifi"; link.ms = 204
    #expect(PhoneWords.linkWords(link) == "Connected by Wi-Fi · 204 ms")
    var cable = LinkInfo(); cable.connected = true; cable.how = "cable"
    #expect(PhoneWords.linkWords(cable) == "Connected by cable")
    #expect(PhoneWords.linkWords(LinkInfo()) == "Not connected")
    #expect(PhoneWords.linkWords(nil) == "Not connected")
}

@Test func pillFromTheAgentsState() {
    var ph = PhoneInfo(); ph.id = "p1"; ph.name = "Pixel 8"; ph.state = "device"; ph.wifi = true
    var st = PhoneStatus(); st.battery = 81; st.wifiLink = 0; st.link.connected = true; st.link.how = "wifi"
    st.link.ms = 23; st.link.fps = 30
    let pill = PillState.from(phone: ph, link: true, status: st)
    #expect(PhoneWords.responseText(pill) == "23 ms · 30 fps")
    #expect(PhoneWords.menuTooltip(phone: ph, link: true, status: st) == "Pixel 8: connected by Wi-Fi · 23 ms · 30 fps, battery 81 %")
    // the link switched off: no figure, and the tooltip says so (Windows Tray.Update)
    #expect(PhoneWords.responseText(PillState.from(phone: ph, link: false, status: st)) == "")
    #expect(PhoneWords.menuTooltip(phone: ph, link: false, status: st) == "Pixel 8: phone link off")
    #expect(PhoneWords.menuTooltip(phone: nil, link: true, status: nil) == "KiteOS Phone")
    // away: the old status is not shown
    ph.state = "away"
    #expect(PhoneWords.menuTooltip(phone: ph, link: true, status: st) == "Pixel 8: not connected")
    #expect(PillState.from(phone: ph, link: true, status: st)?.battery == nil)
}

@Test func tileAndPhonesWords() {
    var ph = PhoneInfo(); ph.name = "Pixel 8"; ph.state = "device"
    #expect(PhoneWords.linkSubtitle(phone: ph, link: true) == "Pixel 8")
    #expect(PhoneWords.linkSubtitle(phone: ph, link: false) == "Phone")
    ph.state = "away"
    #expect(PhoneWords.linkSubtitle(phone: ph, link: true) == "Not connected")
    #expect(PhoneWords.phoneRowSubtitle(ph, inUse: true, link: true) == "In use · Not connected")
    #expect(PhoneWords.phoneRowSubtitle(ph, inUse: true, link: false) == "In use · Phone link off")
    #expect(PhoneWords.phoneRowSubtitle(ph, inUse: false, link: true) == "Paired")
    ph.state = "device"
    #expect(PhoneWords.phoneRowSubtitle(ph, inUse: true, link: true) == "In use · Connected")
}

@Test func statusBarSymbols() {
    // KiteOS INFINIX: Wi-Fi 4 bars, no mobile network, 76 % charging
    var st = PhoneStatus(); st.wifi = "Residence4"; st.wifiBars = 4; st.battery = 76; st.charging = true
    #expect(PhoneWords.wifiSymbol(st).name == "wifi" && PhoneWords.wifiSymbol(st).value == 1)
    #expect(PhoneWords.mobileValue(st) == 0)
    #expect(PhoneWords.batterySymbol(st) == "battery.100percent.bolt")
    // KiteOS ON_MOBILE: no Wi-Fi, Telkomsel 3 bars, 41 %
    var mobile = PhoneStatus(); mobile.mobile = "Telkomsel"; mobile.mobileBars = 3; mobile.battery = 41
    #expect(PhoneWords.wifiSymbol(mobile).name == "wifi.slash")
    #expect(PhoneWords.mobileValue(mobile) == 0.75)
    #expect(PhoneWords.batterySymbol(mobile) == "battery.50percent")
    #expect(PhoneWords.batterySymbol(PhoneStatus()) == "battery.0percent")
    var full = PhoneStatus(); full.battery = 100
    #expect(PhoneWords.batterySymbol(full) == "battery.100percent")
    var low = PhoneStatus(); low.battery = 8
    #expect(PhoneWords.batterySymbol(low) == "battery.0percent")
    var odd = PhoneStatus(); odd.wifi = "x"; odd.wifiBars = 9
    #expect(PhoneWords.wifiSymbol(odd).value == 1)
}

@Test func volumeSymbols() {
    #expect(PhoneWords.volumeSymbol(level: 0, max: 15) == "speaker.slash.fill")
    #expect(PhoneWords.volumeSymbol(level: 4, max: 15) == "speaker.wave.1.fill")
    #expect(PhoneWords.volumeSymbol(level: 7, max: 15) == "speaker.wave.2.fill")
    #expect(PhoneWords.volumeSymbol(level: 15, max: 15) == "speaker.wave.3.fill")
    #expect(PhoneWords.volumeTooltip(level: 0, max: 15) == "Phone media volume: off")
    #expect(PhoneWords.volumeTooltip(level: 9, max: 15) == "Phone media volume: 9 of 15")
}

@Test func packageNames() {
    #expect(PhoneWords.isPackage("com.iwankurnia.music"))
    #expect(!PhoneWords.isPackage("../etc/passwd"))
    #expect(!PhoneWords.isPackage("music"))
    #expect(!PhoneWords.isPackage("rm -rf"))
    var m = MediaInfo(); m.artist = "S. Carey"; m.album = "Hundred Acres"
    #expect(PhoneWords.artistLine(m) == "S. Carey · Hundred Acres")
    m.artist = ""
    #expect(PhoneWords.artistLine(m) == "Hundred Acres")
}
