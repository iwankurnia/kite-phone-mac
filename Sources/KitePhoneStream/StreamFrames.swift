// The app frames: KitePhoneStream's entry point for the agent (Contracts.swift AppFrames). Each open() makes
// a phone window (StreamFrame) that streams at once with our own scrcpy client.
import AppKit
import KitePhoneCore

@MainActor
public final class StreamFrames: AppFrames {
    /// Open frames, kept until their windows close (the agent holds them too).
    private var frames: [ObjectIdentifier: StreamFrame] = [:]
    private var observers: [ObjectIdentifier: NSObjectProtocol] = [:]

    public init() {}

    public func open(_ request: StreamRequest) -> AppFrame {
        let frame = StreamFrame(request: request, screen: Self.targetScreen())
        let key = ObjectIdentifier(frame)
        frames[key] = frame
        observers[key] = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification,
                                                                object: frame.window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if let token = self.observers.removeValue(forKey: key) { NotificationCenter.default.removeObserver(token) }
                // let the window finish closing before the frame goes
                DispatchQueue.main.async { MainActor.assumeIsolated { self.frames[key] = nil } }
            }
        }
        frame.show()
        return frame
    }

    /// KiteOS sessions.screen(): the visible frame (points) and scale of the screen the next window opens on:
    /// the one with the key window, else the main screen.
    public func screen() -> ScreenInfo {
        let s = Self.targetScreen()
        let frame = s?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        return ScreenInfo(width: Int(frame.width), height: Int(frame.height), scale: Double(s?.backingScaleFactor ?? 2))
    }

    static func targetScreen() -> NSScreen? {
        NSApp?.keyWindow?.screen ?? NSScreen.main ?? NSScreen.screens.first
    }
}
