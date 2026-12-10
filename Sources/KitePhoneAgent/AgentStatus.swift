// The phone's status for the Phone window and the menu bar (KiteOS agent.py m_GetPhoneStatus, status_worker,
// ping_once, status_done; Windows Agent/Status.cs). Read only while something asks: nothing reads the phone otherwise.
import Foundation
import KitePhoneCore

extension Agent {
    public func phoneStatus(phoneId: String) -> PhoneStatus? { try? getPhoneStatus(phoneId) }

    /// KiteOS m_GetPhoneStatus: the phone's battery, Wi-Fi and mobile network and the link, as last read; a read
    /// older than STATUS_FRESH s starts a new one in the background (Changed follows). nil while the phone is
    /// connected and has not been read yet.
    func getPhoneStatus(_ phoneId: String) throws -> PhoneStatus? {
        touch()
        try needPhone(phoneId)
        let serial = serialOf(phoneId)
        let l = live[phoneId]
        let known = status[phoneId]
        if let serial, !reading.contains(phoneId), rt.now - (known?.time ?? -Double.infinity) >= Agent.statusFresh {
            reading.insert(phoneId)
            let wifi = l?.wifi ?? false
            rt.background { [self] in statusWorker(phoneId, serial, wifi) }
        }
        let current = status[phoneId]
        if serial != nil && current?.phone == nil { return nil }
        let p = current?.phone
        var st = PhoneStatus()
        st.battery = p?.battery
        st.charging = p?.charging ?? false
        st.wifi = p?.wifi ?? ""
        st.wifiBars = p?.wifiBars
        st.mobile = p?.mobile ?? ""
        st.mobileBars = p?.mobileBars
        st.wifiLink = p?.wifiLink
        st.media = p?.media
        st.ringer = p?.ringer ?? ""
        st.volume = volumeKnown[phoneId]?.level
        st.volumeMax = volumeKnown[phoneId]?.max
        var link = LinkInfo()
        link.connected = serial != nil
        link.how = l?.wifi == true ? "wifi" : "cable"
        link.ms = serial != nil ? current?.ms : nil
        link.fps = streamFps(phoneId)
        st.link = link
        st.name = nameOf(phoneId)
        return st
    }

    /// KiteOS status_worker: the phone's status, and the link's response time: over Wi-Fi one ping to the phone, on
    /// a cable the read's own time.
    nonisolated func statusWorker(_ phoneId: String, _ serial: String, _ wifi: Bool) {
        let start = rt.now
        let r = adb.shell(serial, 15, StatusText.command)
        var ms = Int((rt.now - start) * 1000)
        if wifi, let rtt = pingOnce(phoneId) { ms = rtt }
        let phone = r.ok ? StatusText.parse(r.out) : nil
        let took = ms
        rt.post { [self] in statusDone(phoneId, phone, took) }
    }

    /// KiteOS ping_once: one ping to the phone's Wi-Fi address, its round trip in ms, or nil.
    nonisolated func pingOnce(_ phoneId: String) -> Int? {
        let host = Agent.host(reg.get(phoneId)?.address ?? "")
        return host.isEmpty ? nil : rt.pingOnce(host)
    }

    func statusDone(_ phoneId: String, _ phone: PhoneRead?, _ ms: Int) {
        reading.remove(phoneId)
        // the events stream says each change as it happens: a read that started before it may not bring the old one back
        var read = phone
        if read != nil, let ringer = ringerKnown[phoneId] { read?.ringer = ringer }
        if let read { status[phoneId] = StatusEntry(phone: read, ms: ms, time: rt.now) }
        changed()
    }
}
