// MacSys Status: a tiny desktop widget showing CPU cores in use, RAM,
// Wi-Fi throughput and free disk space. Refreshes once per second.
//
// Right-click the widget for options (background opacity, float above windows, open at login, quit).
// Drag it anywhere; its position is remembered.

import AppKit
import CoreWLAN
import Darwin
import ServiceManagement

// MARK: - CPU

/// Reports how many cores' worth of CPU time was used since the previous call,
/// e.g. 2.4 means "the equivalent of 2.4 cores fully busy".
final class CPUSampler {
    let coreCount = ProcessInfo.processInfo.processorCount
    private var previous: [UInt32] = []

    init() { _ = sample() }

    func sample() -> Double? {
        var cpuCount: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        guard host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO,
                                  &cpuCount, &info, &infoCount) == KERN_SUCCESS,
              let info else { return nil }
        defer {
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info),
                          vm_size_t(Int(infoCount) * MemoryLayout<integer_t>.stride))
        }

        let current = (0..<Int(infoCount)).map { UInt32(bitPattern: info[$0]) }
        defer { previous = current }
        guard previous.count == current.count else { return nil }

        let states = Int(CPU_STATE_MAX)
        var busyCores = 0.0
        for cpu in 0..<Int(cpuCount) {
            func delta(_ state: Int32) -> Double {
                let i = cpu * states + Int(state)
                return Double(current[i] &- previous[i])
            }
            let busy = delta(CPU_STATE_USER) + delta(CPU_STATE_SYSTEM) + delta(CPU_STATE_NICE)
            let total = busy + delta(CPU_STATE_IDLE)
            if total > 0 { busyCores += busy / total }
        }
        return busyCores
    }
}

// MARK: - Memory

/// "Memory Used" as Activity Monitor defines it: app memory + wired + compressed.
func memoryUsage() -> (used: UInt64, total: UInt64)? {
    var stats = vm_statistics64()
    var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
    let result = withUnsafeMutablePointer(to: &stats) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
        }
    }
    guard result == KERN_SUCCESS else { return nil }

    let pageSize = UInt64(vm_kernel_page_size)
    let internalPages = UInt64(stats.internal_page_count)
    let purgeablePages = UInt64(stats.purgeable_count)
    let appPages = internalPages > purgeablePages ? internalPages - purgeablePages : 0
    let usedPages = appPages + UInt64(stats.wire_count) + UInt64(stats.compressor_page_count)
    return (usedPages * pageSize, ProcessInfo.processInfo.physicalMemory)
}

// MARK: - Network

/// Bytes per second received/sent on the Wi-Fi interface.
final class NetworkSampler {
    let interface = CWWiFiClient.shared().interface()?.interfaceName ?? "en0"
    private var last: (rx: UInt32, tx: UInt32, time: TimeInterval)?

    init() { _ = sample() }

    /// Returns nil when Wi-Fi is off or not connected.
    func sample() -> (down: Double, up: Double)? {
        guard let counters = readCounters() else { last = nil; return nil }
        let now = ProcessInfo.processInfo.systemUptime
        defer { last = (counters.rx, counters.tx, now) }
        guard let last, now > last.time else { return (0, 0) }
        let seconds = now - last.time
        // The kernel's per-interface counters are 32-bit; wrapping subtraction handles rollover.
        return (Double(counters.rx &- last.rx) / seconds, Double(counters.tx &- last.tx) / seconds)
    }

    private func readCounters() -> (rx: UInt32, tx: UInt32)? {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let head else { return nil }
        defer { freeifaddrs(head) }

        var node: UnsafeMutablePointer<ifaddrs>? = head
        while let entry = node?.pointee {
            defer { node = entry.ifa_next }
            guard let addr = entry.ifa_addr, addr.pointee.sa_family == UInt8(AF_LINK),
                  String(cString: entry.ifa_name) == interface,
                  let data = entry.ifa_data?.assumingMemoryBound(to: if_data.self).pointee
            else { continue }
            let running = (Int32(entry.ifa_flags) & (IFF_UP | IFF_RUNNING)) == (IFF_UP | IFF_RUNNING)
            return running ? (data.ifi_ibytes, data.ifi_obytes) : nil
        }
        return nil
    }
}

// MARK: - Disk

/// Free and total space of the startup disk, matching what Finder reports.
func diskUsage() -> (available: Int64, total: Int64)? {
    let keys: Set<URLResourceKey> = [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey]
    guard let values = try? URL(fileURLWithPath: "/").resourceValues(forKeys: keys),
          let available = values.volumeAvailableCapacityForImportantUsage,
          let total = values.volumeTotalCapacity else { return nil }
    return (available, Int64(total))
}

// MARK: - Formatting

func formatRate(_ bytesPerSecond: Double) -> String {
    switch bytesPerSecond {
    case ..<1_000: return String(format: "%.0f B/s", bytesPerSecond)
    case ..<1_000_000: return String(format: "%.0f KB/s", bytesPerSecond / 1_000)
    case ..<10_000_000: return String(format: "%.1f MB/s", bytesPerSecond / 1_000_000)
    default: return String(format: "%.0f MB/s", bytesPerSecond / 1_000_000)
    }
}

// MARK: - View

final class StatsView: NSView {
    static let padding: CGFloat = 9
    static let lineHeight: CGFloat = 16
    static let labelFont = NSFont.systemFont(ofSize: 10, weight: .semibold)
    static let valueFont = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
    static let labelColumn: CGFloat = 40

    var rows: [(label: String, value: String)] = [] { didSet { needsDisplay = true } }
    /// Soft outline behind the text so it stays readable over the wallpaper when the background is see-through.
    var outlinesText = false { didSet { needsDisplay = true } }

    /// Size that fits four rows with the widest value we expect.
    static var preferredSize: NSSize {
        let widest = ("↓ 888 KB/s   ↑ 888 KB/s" as NSString).size(withAttributes: [.font: valueFont]).width
        return NSSize(width: ceil(padding * 2 + labelColumn + widest),
                      height: ceil(padding * 2 + lineHeight * 4 - 2))
    }

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { true }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let p = Self.padding
        let baselineShift = Self.valueFont.ascender - Self.labelFont.ascender
        var labelAttrs: [NSAttributedString.Key: Any] = [.font: Self.labelFont, .foregroundColor: NSColor.secondaryLabelColor]
        var valueAttrs: [NSAttributedString.Key: Any] = [.font: Self.valueFont, .foregroundColor: NSColor.labelColor]
        if outlinesText {
            let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let shadow = NSShadow()
            shadow.shadowColor = (isDark ? NSColor.black : NSColor.white).withAlphaComponent(0.9)
            shadow.shadowBlurRadius = 2.5
            shadow.shadowOffset = .zero
            labelAttrs[.shadow] = shadow
            valueAttrs[.shadow] = shadow
        }
        for (i, row) in rows.enumerated() {
            let y = p + CGFloat(i) * Self.lineHeight
            (row.label as NSString).draw(at: NSPoint(x: p, y: y + baselineShift), withAttributes: labelAttrs)
            (row.value as NSString).draw(at: NSPoint(x: p + Self.labelColumn, y: y), withAttributes: valueAttrs)
        }
    }
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let defaults = UserDefaults.standard
    private let cpu = CPUSampler()
    private let network = NetworkSampler()
    private let statsView = StatsView()
    private let background = NSVisualEffectView()
    private var window: NSWindow!
    private var floatItem: NSMenuItem!
    private var loginItem: NSMenuItem!
    private var opacityItems: [NSMenuItem] = []
    private static let opacityPresets = [100, 80, 60, 40, 20, 0]
    private var timer: Timer?
    private var ticks = 0
    private var diskText = "…"
    private let snapshotPath: String? = {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--snapshot"), i + 1 < args.count else { return nil }
        return args[i + 1]
    }()

    private var floatsAboveWindows: Bool {
        get { defaults.bool(forKey: "floatsAboveWindows") }
        set { defaults.set(newValue, forKey: "floatsAboveWindows"); applyLevel() }
    }

    /// 0 = fully see-through, 1 = solid frosted background.
    private var backgroundOpacity: Double {
        get { defaults.object(forKey: "backgroundOpacity") as? Double ?? 1 }
        set { defaults.set(newValue, forKey: "backgroundOpacity"); applyOpacity() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let size = StatsView.preferredSize
        window = NSWindow(contentRect: NSRect(origin: savedOrigin(for: size), size: size),
                          styleMask: [.borderless], backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        // Explicitly false so the whole box stays draggable even when the background is fully transparent.
        window.ignoresMouseEvents = false
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]

        let radius: CGFloat = 10
        let container = NSView(frame: NSRect(origin: .zero, size: size))
        container.wantsLayer = true
        container.layer?.cornerRadius = radius
        container.layer?.masksToBounds = true
        // Invisible fill: keeps every pixel of the box clickable at 0% opacity.
        container.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.02).cgColor

        background.frame = container.bounds
        background.autoresizingMask = [.width, .height]
        background.material = .hudWindow
        background.blendingMode = .behindWindow
        background.state = .active
        let mask = NSImage(size: NSSize(width: radius * 2 + 1, height: radius * 2 + 1), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        mask.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        mask.resizingMode = .stretch
        background.maskImage = mask

        statsView.frame = container.bounds
        statsView.autoresizingMask = [.width, .height]
        statsView.menu = makeMenu()

        container.addSubview(background)
        container.addSubview(statsView)
        window.contentView = container

        applyLevel()
        applyOpacity()
        window.orderFrontRegardless()

        NotificationCenter.default.addObserver(self, selector: #selector(windowDidMove),
                                               name: NSWindow.didMoveNotification, object: window)

        refresh()
        let timer = Timer(timeInterval: 1, target: self, selector: #selector(refresh), userInfo: nil, repeats: true)
        timer.tolerance = 0.1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer

        if snapshotPath == nil { relinkLoginItemIfMoved() }
    }

    @objc private func refresh() {
        ticks += 1
        if ticks % 15 == 1, let disk = diskUsage() {
            let gb = 1_000_000_000.0 // decimal GB, like Finder
            diskText = String(format: "%.0f of %.0f GB free", Double(disk.available) / gb, Double(disk.total) / gb)
        }

        var cpuText = "…"
        if let busy = cpu.sample() {
            let pct = busy / Double(cpu.coreCount) * 100
            cpuText = String(format: "%.1f of %d cores  %3.0f%%", busy, cpu.coreCount, pct)
        }

        var ramText = "…"
        if let mem = memoryUsage() {
            let gib = 1_073_741_824.0 // binary GB, like Activity Monitor
            ramText = String(format: "%.1f of %.0f GB", Double(mem.used) / gib, Double(mem.total) / gib)
        }

        let netText = network.sample().map { "↓ \(formatRate($0.down))   ↑ \(formatRate($0.up))" } ?? "not connected"

        statsView.rows = [("CPU", cpuText), ("RAM", ramText), ("WI-FI", netText), ("DISK", diskText)]

        if let snapshotPath, ticks >= 3 { writeSnapshot(to: snapshotPath) }
    }

    /// Debug aid: `MacSysStatus --snapshot out.png` prints the rows, saves an image and quits.
    private func writeSnapshot(to path: String) {
        for row in statsView.rows { print(row.label.padding(toLength: 6, withPad: " ", startingAt: 0), row.value) }
        if let content = window.contentView, let rep = content.bitmapImageRepForCachingDisplay(in: content.bounds) {
            content.cacheDisplay(in: content.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
        }
        NSApp.terminate(nil)
    }

    // MARK: Position and level

    private func savedOrigin(for size: NSSize) -> NSPoint {
        if let saved = defaults.string(forKey: "origin") {
            let origin = NSPointFromString(saved)
            if NSScreen.screens.contains(where: { $0.frame.contains(NSRect(origin: origin, size: size)) }) {
                return origin
            }
        }
        let visible = (NSScreen.main ?? NSScreen.screens[0]).visibleFrame
        return NSPoint(x: visible.maxX - size.width - 16, y: visible.maxY - size.height - 16)
    }

    @objc private func windowDidMove(_ notification: Notification) {
        defaults.set(NSStringFromPoint(window.frame.origin), forKey: "origin")
    }

    private func applyLevel() {
        // Desktop level keeps it behind app windows like a real widget; floating keeps it on top.
        window?.level = floatsAboveWindows
            ? .floating
            : NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
    }

    private func applyOpacity() {
        let opacity = backgroundOpacity
        background.alphaValue = opacity
        statsView.outlinesText = opacity < 0.5
        window?.hasShadow = opacity >= 0.5
        window?.invalidateShadow()
    }

    // MARK: Menu

    private func makeMenu() -> NSMenu {
        let menu = NSMenu()
        menu.delegate = self
        menu.addItem(makeOpacityItem())
        menu.addItem(.separator())
        floatItem = menu.addItem(withTitle: "Float Above Windows", action: #selector(toggleFloat), keyEquivalent: "")
        floatItem.target = self
        loginItem = menu.addItem(withTitle: "Open at Login", action: #selector(toggleLogin), keyEquivalent: "")
        loginItem.target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit MacSys Status", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        menu.addItem(.separator())
        let credit = menu.addItem(withTitle: "Made by Ljubomir Sinadinovski (sinadino.com)",
                                  action: #selector(openAuthorWebsite), keyEquivalent: "")
        credit.target = self
        credit.toolTip = "Open sinadino.com"
        return menu
    }

    @objc private func openAuthorWebsite() {
        NSWorkspace.shared.open(URL(string: "https://sinadino.com")!)
    }

    /// "Background Opacity" submenu with preset levels. Plain menu items are used on purpose:
    /// a slider inside the menu of a background (no Dock icon) app does not get mouse drags
    /// reliably on recent macOS, and the stray clicks could land on other items such as Quit.
    private func makeOpacityItem() -> NSMenuItem {
        let submenu = NSMenu()
        for percent in Self.opacityPresets {
            let title = percent == 0 ? "0% (text only)" : "\(percent)%"
            let item = submenu.addItem(withTitle: title, action: #selector(chooseOpacity(_:)), keyEquivalent: "")
            item.target = self
            item.tag = percent
            opacityItems.append(item)
        }
        let item = NSMenuItem(title: "Background Opacity", action: nil, keyEquivalent: "")
        item.submenu = submenu
        return item
    }

    @objc private func chooseOpacity(_ sender: NSMenuItem) {
        backgroundOpacity = Double(sender.tag) / 100
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        floatItem.state = floatsAboveWindows ? .on : .off
        loginItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
        let current = Int((backgroundOpacity * 100).rounded())
        let nearest = Self.opacityPresets.min { abs($0 - current) < abs($1 - current) }
        for item in opacityItems { item.state = item.tag == nearest ? .on : .off }
    }

    @objc private func toggleFloat() { floatsAboveWindows.toggle() }

    @objc private func toggleLogin() {
        let service = SMAppService.mainApp
        do {
            if service.status == .enabled {
                try service.unregister()
                defaults.removeObject(forKey: "loginItemPath")
            } else {
                try service.register()
                defaults.set(Bundle.main.bundlePath, forKey: "loginItemPath")
                if service.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
            }
        } catch {
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert(error: error)
            alert.messageText = "Could not change the login item"
            alert.runModal()
        }
    }

    /// If "Open at Login" was turned on for a copy of the app that no longer exists (it was renamed
    /// or moved), registers this copy instead so the login item keeps working. When the registered
    /// copy still exists (e.g. a second copy in a development folder), it is left alone.
    private func relinkLoginItemIfMoved() {
        let service = SMAppService.mainApp
        let path = Bundle.main.bundlePath
        let registered = defaults.string(forKey: "loginItemPath")
        guard service.status == .enabled, registered != path else { return }
        if let registered, FileManager.default.fileExists(atPath: registered) { return }
        try? service.unregister()
        if (try? service.register()) != nil { defaults.set(path, forKey: "loginItemPath") }
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
