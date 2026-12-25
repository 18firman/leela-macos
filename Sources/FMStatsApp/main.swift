import AppKit
import SwiftUI
import Darwin

enum BarDisplayMode: String, CaseIterable, Codable {
    case internet = "Internet"
    case cpu = "CPU"
    case ram = "RAM"
    case disk = "Disk"
    case power = "Power"
    case icon = "Icon"
}

enum AppTheme: String, CaseIterable, Identifiable {
    case system = "System"
    case light = "Light"
    case dark = "Dark"

    var id: String { rawValue }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

enum DashboardTab: String, CaseIterable, Identifiable {
    case dashboard = "Dashboard"
    case battery = "Battery"
    case network = "Network"
    case sensors = "Sensors"
    case about = "About"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .dashboard: return "square.grid.2x2.fill"
        case .battery: return "battery.100"
        case .network: return "network"
        case .sensors: return "internaldrive.fill"
        case .about: return "info.circle.fill"
        }
    }
}

struct InterfaceTraffic: Codable, Identifiable {
    var id: String { name }
    let name: String
    var downloadBytes: UInt64
    var uploadBytes: UInt64
}

struct MonthlyTraffic: Codable, Identifiable {
    var id: String { month }
    let month: String
    var downloadBytes: UInt64
    var uploadBytes: UInt64
    var byInterface: [String: InterfaceTraffic] = [:]
}

struct UsageLedger: Codable {
    var months: [String: MonthlyTraffic] = [:]
    var displayMode: BarDisplayMode = .internet
}

struct SSDHealth: Sendable {
    var available: Bool = false
    var tbwText: String = "N/A"
    var rawUnits: String = "-"
    var wearPercent: String = "N/A"
    var sparePercent: String = "N/A"
}

struct BatteryInfo: Sendable {
    var available: Bool = false
    var percent: Int = 0
    var currentMah: Int = 0
    var fccMah: Int = 0
    var designMah: Int = 0
    var cycleCount: Int = 0
    var voltageV: Double = 0
    var amperageMa: Int = 0
    var adapterWatts: Int = 0
    var batteryPowerWatts: Double = 0
    var systemDrawWatts: Double? = nil
    var isCharging: Bool = false
    var externalConnected: Bool = false
}

struct DeviceContext: Sendable {
    let model: String
    let chip: String
    let memoryGB: String
    let osVersion: String
}

struct SystemStats: Sendable {
    var cpuPercent: Double = 0
    var ramUsedGB: Double = 0
    var ramTotalGB: Double = 16
    var diskFreeGB: Double = 0
    var activeInterface: String = "en0"
    var internetKind: String = "Wi-Fi"
    var rxBytesPerSec: Double = 0
    var txBytesPerSec: Double = 0
    var monthDownloadBytes: UInt64 = 0
    var monthUploadBytes: UInt64 = 0
    var history: [MonthlyTraffic] = []
    var battery: BatteryInfo = BatteryInfo()
    var ssdHealth: SSDHealth = SSDHealth()
    var activeCores: Int = ProcessInfo.processInfo.activeProcessorCount
    var totalCores: Int = ProcessInfo.processInfo.processorCount
    var uptimeHours: Double = ProcessInfo.processInfo.systemUptime / 3600.0
    var device: DeviceContext = DeviceContext(model: "Mac", chip: "Apple Silicon", memoryGB: "16 GB", osVersion: "macOS")
}

func formatSpeed(_ bytesPerSec: Double) -> String {
    let b = max(0, bytesPerSec)
    if b >= 1_048_576 { return String(format: "%.2f MB/s", b / 1_048_576.0) }
    if b >= 1024 { return String(format: "%.0f KB/s", b / 1024.0) }
    return String(format: "%.0f B/s", b)
}

func formatBytes(_ bytes: UInt64) -> String {
    let f = ByteCountFormatter()
    f.countStyle = .binary
    return f.string(fromByteCount: Int64(bytes))
}

/// Formats whole numbers with US grouping separators, e.g. 69498875 -> "69,498,875".
func formatGrouped<T: BinaryInteger>(_ value: T) -> String {
    let isNegative = value < 0
    let digits = String(describing: value.magnitude)
    var grouped = ""
    let count = digits.count
    for (index, character) in digits.enumerated() {
        if index > 0 && (count - index) % 3 == 0 {
            grouped.append(",")
        }
        grouped.append(character)
    }
    return isNegative ? "-\(grouped)" : grouped
}

/// Formats numeric strings with US grouping separators; non-numeric values pass through unchanged.
func formatGroupedString(_ raw: String) -> String {
    let trimmed = raw.trimmingCharacters(in: .whitespaces)
    guard let value = Int64(trimmed) else { return raw }
    return formatGrouped(value)
}

/// Formats a decimal value with US grouping separators and a fixed number of fraction digits.
func formatGroupedDecimal(_ value: Double, fractionDigits: Int = 1) -> String {
    let isNegative = value < 0
    let raw = String(format: "%.\(fractionDigits)f", abs(value))
    let parts = raw.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
    let integerPart = Int64(String(parts[0])) ?? 0
    var result = formatGrouped(integerPart)
    if parts.count > 1 {
        result += ".\(parts[1])"
    }
    return isNegative ? "-\(result)" : result
}

@MainActor
final class StatsMonitor: ObservableObject {
    @Published var stats = SystemStats()
    @Published var activeTab: DashboardTab = .dashboard
    @Published var displayMode: BarDisplayMode = .internet {
        didSet {
            ledger.displayMode = displayMode
            saveLedger()
            updateMenuBarTitle()
        }
    }

    private var prevCPU: (user: UInt64, system: UInt64, idle: UInt64)?
    private var prevNet: (rx: UInt64, tx: UInt64)?
    private var ledger: UsageLedger
    private let ledgerURL: URL
    private let dataDirURL: URL
    private var timer: Timer?
    private var tickCount = 0
    private var isSamplingSlow = false
    private var lastSlowSample: Date = .distantPast
    private var cachedSSD = SSDHealth()
    private var cachedBattery = BatteryInfo()
    private var cachedDevice = StatsMonitor.detectDeviceContext()
    private var lastLabel = ""
    private var onUpdate: ((String) -> Void)?

    init(onUpdate: ((String) -> Void)? = nil) {
        self.onUpdate = onUpdate
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let leelaDir = appSupport.appendingPathComponent("Leela", isDirectory: true)
        try? FileManager.default.createDirectory(at: leelaDir, withIntermediateDirectories: true)
        self.dataDirURL = leelaDir
        self.ledgerURL = leelaDir.appendingPathComponent("wifi_usage.json")
        self.ledger = Self.loadLedger(from: ledgerURL)
        self.displayMode = ledger.displayMode

        stats.ramTotalGB = Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824.0
        stats.device = cachedDevice
        refresh()

        timer = Timer.scheduledTimer(withTimeInterval: Self.pollInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    nonisolated static let pollInterval: TimeInterval = 3.0

    var dataFolderPath: String { dataDirURL.path }

    private static func loadLedger(from url: URL) -> UsageLedger {
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(UsageLedger.self, from: data) else {
            return UsageLedger()
        }
        return decoded
    }

    private func saveLedger() {
        if let data = try? JSONEncoder().encode(ledger) {
            try? data.write(to: ledgerURL, options: .atomic)
        }
    }

    private func currentMonthKey() -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM"
        return f.string(from: Date())
    }

    func menuBarLabel() -> String {
        switch displayMode {
        case .internet:
            return "↓\(formatSpeed(stats.rxBytesPerSec)) ↑\(formatSpeed(stats.txBytesPerSec))"
        case .cpu:
            return String(format: "CPU %.0f%%", stats.cpuPercent)
        case .ram:
            return String(format: "RAM %.1fG", stats.ramUsedGB)
        case .disk:
            return String(format: "%.0fG free", stats.diskFreeGB)
        case .power:
            if let draw = stats.battery.systemDrawWatts {
                return String(format: "%.1fW", draw)
            }
            return stats.battery.available ? String(format: "%.1fW", stats.battery.batteryPowerWatts) : "N/A"
        case .icon:
            return "LE"
        }
    }

    private func updateMenuBarTitle() {
        let label = menuBarLabel()
        if label != lastLabel {
            lastLabel = label
            onUpdate?(label)
        }
    }

    func refresh() {
        let ifaceInfo = Self.detectPrimaryInterface()
        let cpu = readCPU()
        let ram = readRAMUsedGB()
        let disk = readDiskFreeGB()
        let net = readNetBytes(interface: ifaceInfo.iface)

        var cpuPct = stats.cpuPercent
        if let prev = prevCPU {
            let dUser = Double(cpu.user &- prev.user)
            let dSys = Double(cpu.system &- prev.system)
            let dIdle = Double(cpu.idle &- prev.idle)
            let total = dUser + dSys + dIdle
            if total > 0 { cpuPct = ((dUser + dSys) / total) * 100.0 }
        }
        prevCPU = cpu

        var rxRate = 0.0
        var txRate = 0.0
        if let prev = prevNet {
            let dRx = net.rx >= prev.rx ? (net.rx - prev.rx) : 0
            let dTx = net.tx >= prev.tx ? (net.tx - prev.tx) : 0
            rxRate = Double(dRx) / Self.pollInterval
            txRate = Double(dTx) / Self.pollInterval

            let key = currentMonthKey()
            var monthEntry = ledger.months[key] ?? MonthlyTraffic(month: key, downloadBytes: 0, uploadBytes: 0, byInterface: [:])
            monthEntry.downloadBytes += dRx
            monthEntry.uploadBytes += dTx

            let kindKey = ifaceInfo.kind
            var ifaceEntry = monthEntry.byInterface[kindKey] ?? InterfaceTraffic(name: kindKey, downloadBytes: 0, uploadBytes: 0)
            ifaceEntry.downloadBytes += dRx
            ifaceEntry.uploadBytes += dTx
            monthEntry.byInterface[kindKey] = ifaceEntry
            ledger.months[key] = monthEntry
        }
        prevNet = net

        tickCount += 1
        if tickCount % 15 == 0 { saveLedger() }
        triggerSlowSampleIfNeeded()

        let key = currentMonthKey()
        let current = ledger.months[key] ?? MonthlyTraffic(month: key, downloadBytes: 0, uploadBytes: 0, byInterface: [:])
        let history = ledger.months.values.sorted { $0.month > $1.month }

        stats = SystemStats(
            cpuPercent: cpuPct,
            ramUsedGB: ram,
            ramTotalGB: stats.ramTotalGB,
            diskFreeGB: disk,
            activeInterface: ifaceInfo.iface,
            internetKind: ifaceInfo.kind,
            rxBytesPerSec: rxRate,
            txBytesPerSec: txRate,
            monthDownloadBytes: current.downloadBytes,
            monthUploadBytes: current.uploadBytes,
            history: history,
            battery: cachedBattery,
            ssdHealth: cachedSSD,
            activeCores: ProcessInfo.processInfo.activeProcessorCount,
            totalCores: ProcessInfo.processInfo.processorCount,
            uptimeHours: ProcessInfo.processInfo.systemUptime / 3600.0,
            device: cachedDevice
        )
        updateMenuBarTitle()
    }

    private func triggerSlowSampleIfNeeded() {
        let now = Date()
        let needSSD = now.timeIntervalSince(lastSlowSample) > 120 || !cachedSSD.available
        guard !isSamplingSlow, (now.timeIntervalSince(lastSlowSample) > 2 || needSSD) else { return }
        isSamplingSlow = true
        lastSlowSample = now
        let prevSSD = cachedSSD
        let prevBatt = cachedBattery

        DispatchQueue.global(qos: .utility).async { [weak self] in
            let batt = Self.sampleBatteryPlist(fallback: prevBatt)
            let ssd = needSSD ? Self.sampleNVMeSMART() : prevSSD

            DispatchQueue.main.async {
                guard let self else { return }
                self.isSamplingSlow = false
                self.cachedBattery = batt
                self.cachedSSD = ssd
            }
        }
    }

    func flushAndQuit() {
        saveLedger()
        NSApplication.shared.terminate(nil)
    }

    private nonisolated static func detectPrimaryInterface() -> (iface: String, kind: String) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/sbin/route")
        proc.arguments = ["-n", "get", "default"]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = Pipe()
        var iface = "en0"
        if (try? proc.run()) != nil {
            proc.waitUntilExit()
            let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            for line in out.split(separator: "\n") {
                let t = line.trimmingCharacters(in: .whitespaces)
                if t.hasPrefix("interface:") {
                    iface = t.replacingOccurrences(of: "interface:", with: "").trimmingCharacters(in: .whitespaces)
                }
            }
        }
        let kind: String
        if iface == "en0" { kind = "Wi-Fi" }
        else if iface.hasPrefix("en") { kind = "LAN / Ethernet" }
        else { kind = iface }
        return (iface, kind)
    }

    private nonisolated static func detectDeviceContext() -> DeviceContext {
        func sysctlString(_ name: String) -> String? {
            var size: size_t = 0
            guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
            var buf = [CChar](repeating: 0, count: size)
            guard sysctlbyname(name, &buf, &size, nil, 0) == 0 else { return nil }
            let trimmed = buf.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
            return String(decoding: trimmed, as: UTF8.self)
        }
        let model = sysctlString("hw.model") ?? "Mac"
        let chip = sysctlString("machdep.cpu.brand_string") ?? "Apple Silicon"
        let gb = Int(round(Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824.0))
        let os = ProcessInfo.processInfo.operatingSystemVersionString
        return DeviceContext(model: model, chip: chip, memoryGB: "\(formatGrouped(gb)) GB", osVersion: os)
    }

    private nonisolated static func sampleBatteryPlist(fallback: BatteryInfo) -> BatteryInfo {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/sbin/ioreg")
        proc.arguments = ["-r", "-c", "AppleSmartBattery", "-a"]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = Pipe()
        guard (try? proc.run()) != nil else { return fallback }
        proc.waitUntilExit()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        guard !data.isEmpty,
              let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [[String: Any]],
              let dict = plist.first else {
            return fallback
        }

        func intVal(_ key: String) -> Int? {
            if let n = dict[key] as? NSNumber { return n.intValue }
            return nil
        }

        var b = fallback
        b.available = true
        b.currentMah = intVal("AppleRawCurrentCapacity") ?? intVal("CurrentCapacity") ?? b.currentMah
        b.fccMah = intVal("AppleRawMaxCapacity") ?? intVal("MaxCapacity") ?? b.fccMah
        b.designMah = intVal("DesignCapacity") ?? b.designMah
        b.cycleCount = intVal("CycleCount") ?? b.cycleCount
        if let mv = intVal("Voltage"), mv > 0 { b.voltageV = Double(mv) / 1000.0 }
        let signedMa = intVal("Amperage") ?? intVal("InstantAmperage") ?? 0
        b.amperageMa = signedMa
        b.externalConnected = (dict["ExternalConnected"] as? Bool) ?? false
        b.isCharging = (dict["IsCharging"] as? Bool) ?? false

        if let adapter = dict["AdapterDetails"] as? [String: Any],
           let w = (adapter["Watts"] as? NSNumber)?.intValue {
            b.adapterWatts = w
        }

        let battWatts = b.voltageV > 0 ? (abs(b.voltageV * Double(signedMa)) / 1000.0) : 0
        b.batteryPowerWatts = battWatts

        if b.externalConnected {
            if b.isCharging && signedMa > 0 {
                // Estimasi daya sistem saat charging: jika ada SystemPowerIn / PowerTelemetry gunakan itu, else estimasi konservatif
                if let telemetry = dict["PowerTelemetryData"] as? [String: Any],
                   let sysInMw = (telemetry["SystemPowerIn"] as? NSNumber)?.doubleValue, sysInMw > 0 {
                    b.systemDrawWatts = sysInMw / 1000.0
                } else {
                    b.systemDrawWatts = nil
                }
            } else {
                b.systemDrawWatts = battWatts > 0 ? battWatts : nil
            }
        } else {
            b.systemDrawWatts = battWatts
        }

        if b.fccMah > 0 {
            b.percent = min(100, Int((Double(b.currentMah) / Double(b.fccMah)) * 100.0))
        }
        return b
    }

    private nonisolated static func sampleNVMeSMART() -> SSDHealth {
        let candidates = ["/opt/homebrew/bin/smartctl", "/usr/local/bin/smartctl"]
        guard let path = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            return SSDHealth()
        }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: path)
        proc.arguments = ["-a", "/dev/disk0"]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = Pipe()
        guard (try? proc.run()) != nil else { return SSDHealth() }
        proc.waitUntilExit()
        let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""

        var tbw = "N/A", units = "-", wear = "N/A", spare = "N/A"
        for line in out.split(separator: "\n") {
            let s = String(line)
            if s.contains("Data Units Written:") {
                let beforeParen = (s.components(separatedBy: ":").last ?? "").components(separatedBy: "[").first ?? ""
                let digits = beforeParen.components(separatedBy: CharacterSet.decimalDigits.inverted).joined()
                if let u = Double(digits), u > 0 {
                    units = digits
                    tbw = String(format: "%.2f TB", (u * 512_000.0) / 1_000_000_000_000.0)
                }
            } else if s.contains("Percentage Used:") {
                wear = s.components(separatedBy: ":").last?.trimmingCharacters(in: .whitespaces) ?? "N/A"
            } else if s.contains("Available Spare:") && !s.contains("Threshold") {
                spare = s.components(separatedBy: ":").last?.trimmingCharacters(in: .whitespaces) ?? "N/A"
            }
        }
        return SSDHealth(available: true, tbwText: tbw, rawUnits: units, wearPercent: wear, sparePercent: spare)
    }

    private func readCPU() -> (user: UInt64, system: UInt64, idle: UInt64) {
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.size / MemoryLayout<integer_t>.size)
        var info = host_cpu_load_info_data_t()
        let host = mach_host_self()
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return (0, 0, 0) }
        return (UInt64(info.cpu_ticks.0), UInt64(info.cpu_ticks.1), UInt64(info.cpu_ticks.2))
    }

    private func readRAMUsedGB() -> Double {
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<natural_t>.size)
        var vmStats = vm_statistics64_data_t()
        let host = mach_host_self()
        let result = withUnsafeMutablePointer(to: &vmStats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return 0 }
        var pageSize: vm_size_t = 0
        host_page_size(host, &pageSize)
        let active = UInt64(vmStats.active_count) * UInt64(pageSize)
        let wired = UInt64(vmStats.wire_count) * UInt64(pageSize)
        let compressed = UInt64(vmStats.compressor_page_count) * UInt64(pageSize)
        return Double(active + wired + compressed) / 1_073_741_824.0
    }

    private func readDiskFreeGB() -> Double {
        let values = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return Double(values?.volumeAvailableCapacityForImportantUsage ?? 0) / 1_073_741_824.0
    }

    private func readNetBytes(interface target: String) -> (rx: UInt64, tx: UInt64) {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return (0, 0) }
        defer { freeifaddrs(ifaddr) }
        var rx: UInt64 = 0, tx: UInt64 = 0
        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let current = ptr {
            if String(cString: current.pointee.ifa_name) == target,
               let addr = current.pointee.ifa_addr,
               addr.pointee.sa_family == UInt8(AF_LINK),
               let data = current.pointee.ifa_data?.assumingMemoryBound(to: if_data.self) {
                rx += UInt64(data.pointee.ifi_ibytes)
                tx += UInt64(data.pointee.ifi_obytes)
            }
            ptr = current.pointee.ifa_next
        }
        return (rx, tx)
    }
}

// MARK: - Shared UI Components

extension View {
    func glassCard(cornerRadius: CGFloat = 14, fill: Material = .thinMaterial) -> some View {
        self
            .padding(14)
            .background(fill, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(0.50),
                                Color.primary.opacity(0.08),
                                Color.black.opacity(0.14)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1
                    )
            )
            .shadow(color: Color.black.opacity(0.13), radius: 9, x: 0, y: 4)
    }
}

struct PageHeader: View {
    let title: String
    let subtitle: String
    let symbol: String

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color.accentColor, Color.accentColor.opacity(0.62)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                Image(systemName: symbol)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .frame(width: 38, height: 38)
            .shadow(color: Color.accentColor.opacity(0.35), radius: 7, x: 0, y: 3)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 22, weight: .bold, design: .rounded))
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
    }
}

struct MetricBox: View {
    let title: String
    let value: String
    var subtitle: String? = nil
    let symbol: String
    var tint: Color = .accentColor

    init(_ title: String, value: String, subtitle: String? = nil, symbol: String, tint: Color = .accentColor) {
        self.title = title
        self.value = value
        self.subtitle = subtitle
        self.symbol = symbol
        self.tint = tint
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(tint.opacity(0.18))
                    Image(systemName: symbol)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(tint)
                }
                .frame(width: 24, height: 24)

                Text(title.uppercased())
                    .font(.system(size: 10, weight: .semibold))
                    .tracking(0.6)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(value)
                    .font(.system(size: 19, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.68)
                if let subtitle {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(0.46),
                            Color.primary.opacity(0.07),
                            Color.black.opacity(0.12)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )
        )
        .shadow(color: Color.black.opacity(0.10), radius: 6, x: 0, y: 3)
    }
}

struct InfoRow: View {
    let label: String
    let value: String
    var valueColor: Color = .primary

    init(_ label: String, _ value: String, valueColor: Color = .primary) {
        self.label = label
        self.value = value
        self.valueColor = valueColor
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label)
                .font(.callout)
                .foregroundStyle(.secondary)
            Spacer(minLength: 12)
            Text(value)
                .font(.system(.callout, design: .rounded).weight(.medium))
                .monospacedDigit()
                .foregroundStyle(valueColor)
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
    }
}

struct PopoverView: View {
    @ObservedObject var monitor: StatsMonitor
    @AppStorage("leela.colorScheme") private var themeRaw: String = AppTheme.system.rawValue
    var onOpenDashboard: () -> Void

    private var theme: AppTheme {
        AppTheme(rawValue: themeRaw) ?? .system
    }

    var body: some View {
        let s = monitor.stats
        let b = s.battery
        let powerValue: String = {
            if let draw = b.systemDrawWatts { return String(format: "%.1f W", draw) }
            if b.adapterWatts > 0 { return "\(b.adapterWatts) W" }
            return "—"
        }()
        let connectionSymbol = s.internetKind.localizedCaseInsensitiveContains("wi") ? "wifi" : "network"

        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color.accentColor, Color.accentColor.opacity(0.6)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    Text("L")
                        .font(.system(size: 15, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                }
                .frame(width: 30, height: 30)
                .shadow(color: Color.accentColor.opacity(0.35), radius: 5, x: 0, y: 2)

                VStack(alignment: .leading, spacing: 1) {
                    Text("Leela").font(.headline)
                    Text("System Monitor").font(.caption2).foregroundStyle(.secondary)
                }
                Spacer()
                Label(s.internetKind, systemImage: connectionSymbol)
                    .font(.caption.weight(.medium))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(.thinMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.primary.opacity(0.10), lineWidth: 1))
            }

            HStack(spacing: 8) {
                popoverTile("CPU", String(format: "%.1f%%", s.cpuPercent), "cpu", .blue)
                popoverTile("RAM", "\(formatGroupedDecimal(s.ramUsedGB)) / \(formatGrouped(Int(round(s.ramTotalGB)))) GB", "memorychip", .purple)
                popoverTile("Battery", b.available ? "\(b.percent)%" : "N/A", "battery.100", .green)
            }
            HStack(spacing: 8) {
                popoverTile("Disk Free", "\(formatGroupedDecimal(s.diskFreeGB)) GB", "internaldrive", .teal)
                popoverTile("SSD TBW", s.ssdHealth.tbwText, "externaldrive.fill", .indigo)
                popoverTile("Power", powerValue, "bolt.fill", .orange)
            }

            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Label("Internet", systemImage: "globe")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Text("\(s.internetKind) · \(s.activeInterface)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                HStack(spacing: 8) {
                    speedChip("arrow.down", formatSpeed(s.rxBytesPerSec), .blue)
                    speedChip("arrow.up", formatSpeed(s.txBytesPerSec), .orange)
                }
                HStack {
                    Text("This Month")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("↓ \(formatBytes(s.monthDownloadBytes))   ↑ \(formatBytes(s.monthUploadBytes))")
                        .font(.system(.caption, design: .rounded).weight(.medium))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
            .glassCard(cornerRadius: 12)

            HStack {
                Text("Theme")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Picker("Theme", selection: $themeRaw) {
                    ForEach(AppTheme.allCases) { t in Text(t.rawValue).tag(t.rawValue) }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .controlSize(.small)
                .frame(width: 170)
            }

            HStack {
                Text("Menu Bar")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Picker("Menu Bar", selection: $monitor.displayMode) {
                    ForEach(BarDisplayMode.allCases, id: \.self) { m in Text(m.rawValue).tag(m) }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .frame(width: 130)
            }

            HStack(spacing: 8) {
                Button(action: onOpenDashboard) {
                    Label("Open Dashboard", systemImage: "macwindow")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)

                Button {
                    monitor.flushAndQuit()
                } label: {
                    Label("Quit", systemImage: "power")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
            }
        }
        .padding(16)
        .frame(width: 352)
        .background(.regularMaterial)
        .preferredColorScheme(theme.colorScheme)
    }

    private func popoverTile(_ title: String, _ value: String, _ symbol: String, _ tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 4) {
                Image(systemName: symbol)
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(tint)
                Text(title.uppercased())
                    .font(.system(size: 9, weight: .semibold))
                    .tracking(0.4)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Text(value)
                .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.65)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.09), lineWidth: 1)
        )
    }

    private func speedChip(_ symbol: String, _ value: String, _ tint: Color) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(tint)
            Text(value)
                .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity)
        .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

struct DashboardView: View {
    @ObservedObject var monitor: StatsMonitor
    @AppStorage("leela.colorScheme") private var themeRaw: String = AppTheme.system.rawValue

    private var theme: AppTheme {
        AppTheme(rawValue: themeRaw) ?? .system
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Rectangle()
                .fill(Color.primary.opacity(0.08))
                .frame(width: 1)
            content
        }
        .frame(minWidth: 900, minHeight: 600)
        .background {
            ZStack {
                Rectangle().fill(.regularMaterial)
                LinearGradient(
                    colors: [
                        Color.accentColor.opacity(0.10),
                        Color.clear,
                        Color.cyan.opacity(0.06)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            }
            .ignoresSafeArea()
        }
        .preferredColorScheme(theme.colorScheme)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color.accentColor, Color.accentColor.opacity(0.55)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    Text("L")
                        .font(.system(size: 18, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                }
                .frame(width: 36, height: 36)
                .shadow(color: Color.accentColor.opacity(0.4), radius: 8, x: 0, y: 4)

                VStack(alignment: .leading, spacing: 1) {
                    Text("Leela")
                        .font(.system(size: 15, weight: .bold, design: .rounded))
                    Text("System Monitor")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 18)
            .padding(.bottom, 16)

            VStack(spacing: 4) {
                ForEach(DashboardTab.allCases) { tab in
                    sidebarButton(tab)
                }
            }
            .padding(.horizontal, 10)

            Spacer(minLength: 12)

            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("APPEARANCE")
                        .font(.system(size: 9.5, weight: .semibold))
                        .tracking(0.7)
                        .foregroundStyle(.tertiary)
                    Picker("Appearance", selection: $themeRaw) {
                        ForEach(AppTheme.allCases) { t in Text(t.rawValue).tag(t.rawValue) }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .controlSize(.small)
                }
                Divider().opacity(0.5)
                VStack(alignment: .leading, spacing: 6) {
                    Text("MENU BAR")
                        .font(.system(size: 9.5, weight: .semibold))
                        .tracking(0.7)
                        .foregroundStyle(.tertiary)
                    Picker("Menu Bar", selection: $monitor.displayMode) {
                        ForEach(BarDisplayMode.allCases, id: \.self) { m in Text(m.rawValue).tag(m) }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(10)
            .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
            )
            .padding(.horizontal, 10)
            .padding(.bottom, 12)
        }
        .frame(width: 220)
        .background(.thinMaterial)
    }

    private func sidebarButton(_ tab: DashboardTab) -> some View {
        let active = monitor.activeTab == tab
        return Button {
            withAnimation(.easeInOut(duration: 0.18)) {
                monitor.activeTab = tab
            }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: tab.symbol)
                    .font(.system(size: 13, weight: .semibold))
                    .frame(width: 20)
                    .foregroundStyle(active ? Color.accentColor : Color.secondary)
                Text(tab.rawValue)
                    .font(.system(size: 13, weight: active ? .semibold : .medium))
                    .foregroundStyle(active ? Color.primary : Color.secondary)
                Spacer()
                if active {
                    Circle()
                        .fill(Color.accentColor)
                        .frame(width: 5, height: 5)
                }
            }
            .padding(.vertical, 8)
            .padding(.horizontal, 10)
            .background {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(active ? Color.accentColor.opacity(0.16) : Color.clear)
            }
            .overlay {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(active ? Color.accentColor.opacity(0.35) : Color.clear, lineWidth: 1)
            }
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var content: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                switch monitor.activeTab {
                case .dashboard: dashboardTab
                case .battery: batteryTab
                case .network: networkTab
                case .sensors: sensorsTab
                case .about: aboutTab
                }
            }
            .padding(22)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var dashboardTab: some View {
        let s = monitor.stats
        let b = s.battery
        let ramPct = Int((s.ramUsedGB / max(s.ramTotalGB, 1)) * 100)
        let powerValue: String
        let powerSubtitle: String
        if let draw = b.systemDrawWatts {
            powerValue = String(format: "%.1f W", draw)
            powerSubtitle = b.adapterWatts > 0 ? "Adapter \(b.adapterWatts) W" : (b.isCharging ? "Charging" : "On battery")
        } else if b.adapterWatts > 0 {
            powerValue = "\(b.adapterWatts) W"
            powerSubtitle = b.isCharging ? "Charging" : "Adapter connected"
        } else {
            powerValue = "—"
            powerSubtitle = b.externalConnected ? "Plugged in" : "On battery"
        }

        return VStack(alignment: .leading, spacing: 16) {
            PageHeader(title: "Dashboard", subtitle: "Live overview of this Mac", symbol: "square.grid.2x2.fill")

            HStack(alignment: .top, spacing: 12) {
                MetricBox("CPU", value: String(format: "%.1f%%", s.cpuPercent), subtitle: "\(s.activeCores) of \(s.totalCores) cores active", symbol: "cpu", tint: .blue)
                MetricBox("RAM", value: "\(formatGroupedDecimal(s.ramUsedGB)) / \(formatGrouped(Int(round(s.ramTotalGB)))) GB", subtitle: "\(ramPct)% in use", symbol: "memorychip", tint: .purple)
                MetricBox("Disk Free", value: "\(formatGroupedDecimal(s.diskFreeGB)) GB", subtitle: "Available on /", symbol: "internaldrive", tint: .teal)
                MetricBox("SSD TBW", value: s.ssdHealth.tbwText, subtitle: s.ssdHealth.available ? "NVMe SMART total written" : "smartctl not detected", symbol: "externaldrive.fill", tint: .indigo)
            }

            HStack(alignment: .top, spacing: 12) {
                MetricBox("Battery", value: b.available ? "\(b.percent)%" : "N/A", subtitle: b.available ? "Cycle count \(formatGrouped(b.cycleCount))" : "No battery detected", symbol: "battery.75", tint: .green)
                MetricBox("Power / Adapter", value: powerValue, subtitle: powerSubtitle, symbol: "bolt.fill", tint: .orange)
                MetricBox("Internet", value: "↓ \(formatSpeed(s.rxBytesPerSec))", subtitle: "\(s.internetKind) · ↑ \(formatSpeed(s.txBytesPerSec))", symbol: "globe", tint: .cyan)
            }

            historyCard
        }
    }

    private var historyCard: some View {
        let history = monitor.stats.history
        let maxDown = max(history.map(\.downloadBytes).max() ?? 1, 1)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Label("Internet Usage by Month", systemImage: "chart.bar.fill")
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                Text("↓ Download   ↑ Upload")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            if history.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "tray")
                        .foregroundStyle(.secondary)
                    Text("No traffic recorded yet. Monthly totals appear after the first poll.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 8)
            } else {
                VStack(spacing: 10) {
                    ForEach(history) { row in
                        if row.id != history.first?.id {
                            Divider().opacity(0.5)
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(row.month)
                                    .font(.system(.callout, design: .monospaced).weight(.semibold))
                                Spacer()
                                Label(formatBytes(row.downloadBytes), systemImage: "arrow.down")
                                    .foregroundStyle(.blue)
                                Label(formatBytes(row.uploadBytes), systemImage: "arrow.up")
                                    .foregroundStyle(.orange)
                                    .padding(.leading, 4)
                            }
                            .font(.caption.weight(.medium))
                            .monospacedDigit()

                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Capsule()
                                        .fill(Color.primary.opacity(0.08))
                                    Capsule()
                                        .fill(
                                            LinearGradient(
                                                colors: [Color.accentColor.opacity(0.9), Color.cyan.opacity(0.75)],
                                                startPoint: .leading,
                                                endPoint: .trailing
                                            )
                                        )
                                        .frame(width: max(4, geo.size.width * CGFloat(Double(row.downloadBytes) / Double(maxDown))))
                                }
                            }
                            .frame(height: 6)
                        }
                    }
                }
            }
        }
        .glassCard()
    }

    private var batteryTab: some View {
        let b = monitor.stats.battery
        let statusText = !b.available ? "No battery" : (b.isCharging ? "Charging" : (b.externalConnected ? "Plugged In" : "On Battery"))
        let systemDrawText = b.systemDrawWatts.map { String(format: "%.1f W", $0) } ?? "—"

        return VStack(alignment: .leading, spacing: 16) {
            PageHeader(title: "Battery & Power", subtitle: "Battery health and adapter telemetry", symbol: "battery.100")

            HStack(alignment: .top, spacing: 12) {
                MetricBox("Charge", value: b.available ? "\(b.percent)%" : "N/A", subtitle: statusText, symbol: "battery.75", tint: .green)
                MetricBox("Cycle Count", value: b.available ? formatGrouped(b.cycleCount) : "N/A", subtitle: "Completed charge cycles", symbol: "arrow.triangle.2.circlepath", tint: .blue)
                MetricBox("FCC / Design", value: b.available ? "\(formatGrouped(b.fccMah)) / \(formatGrouped(b.designMah))" : "N/A", subtitle: "mAh full charge / design", symbol: "battery.100", tint: .purple)
                MetricBox("Current Capacity", value: b.available ? "\(formatGrouped(b.currentMah)) mAh" : "N/A", subtitle: "Remaining charge", symbol: "bolt.fill", tint: .teal)
            }

            HStack(alignment: .top, spacing: 12) {
                MetricBox("Voltage", value: b.voltageV > 0 ? String(format: "%.2f V", b.voltageV) : "—", subtitle: "Pack voltage", symbol: "bolt.horizontal.fill", tint: .yellow)
                MetricBox("Amperage", value: b.amperageMa != 0 ? (b.amperageMa > 0 ? "+" : "-") + formatGrouped(abs(b.amperageMa)) + " mA" : "—", subtitle: b.amperageMa > 0 ? "Flowing into battery" : (b.amperageMa < 0 ? "Flowing out of battery" : "Idle"), symbol: "arrow.left.arrow.right", tint: .orange)
                MetricBox("Adapter", value: b.adapterWatts > 0 ? "\(b.adapterWatts) W" : "—", subtitle: b.adapterWatts > 0 ? "Connected adapter" : "No adapter detected", symbol: "bolt.circle.fill", tint: .pink)
                MetricBox("Battery Power", value: String(format: "%.1f W", b.batteryPowerWatts), subtitle: "From voltage × amperage", symbol: "battery.50", tint: .mint)
            }

            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("Power Details", systemImage: "bolt.fill")
                        .font(.system(size: 13, weight: .semibold))
                    Spacer()
                    Text(statusText)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(statusText == "Charging" ? Color.green : Color.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.primary.opacity(0.06), in: Capsule())
                }
                Divider().opacity(0.5)
                InfoRow("Charging State", statusText)
                InfoRow("System Draw", systemDrawText, valueColor: b.systemDrawWatts == nil ? .secondary : .primary)
                InfoRow("Battery Power", String(format: "%.1f W", b.batteryPowerWatts))
                if b.systemDrawWatts == nil {
                    Text("System draw is not reported by this adapter.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .glassCard()
        }
    }

    private var networkTab: some View {
        let s = monitor.stats
        let connectionSymbol = s.internetKind.localizedCaseInsensitiveContains("wi") ? "wifi" : "network"

        return VStack(alignment: .leading, spacing: 16) {
            PageHeader(title: "Internet", subtitle: "Live speed and monthly traffic ledger", symbol: "network")

            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.accentColor.opacity(0.16))
                        Image(systemName: connectionSymbol)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                    }
                    .frame(width: 38, height: 38)

                    VStack(alignment: .leading, spacing: 2) {
                        Text("Internet")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(s.internetKind)
                            .font(.system(size: 17, weight: .semibold, design: .rounded))
                    }
                    Spacer()
                    Text(s.activeInterface)
                        .font(.system(.caption, design: .monospaced).weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.primary.opacity(0.06), in: Capsule())
                        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 1))
                }

                Divider().opacity(0.5)

                HStack(spacing: 12) {
                    speedTile("Download", formatSpeed(s.rxBytesPerSec), "arrow.down.circle.fill", .blue)
                    speedTile("Upload", formatSpeed(s.txBytesPerSec), "arrow.up.circle.fill", .orange)
                }

                HStack(alignment: .top, spacing: 12) {
                    MetricBox("This Month ↓", value: formatBytes(s.monthDownloadBytes), subtitle: "Downloaded", symbol: "arrow.down", tint: .blue)
                    MetricBox("This Month ↑", value: formatBytes(s.monthUploadBytes), subtitle: "Uploaded", symbol: "arrow.up", tint: .orange)
                }
            }
            .glassCard()

            VStack(alignment: .leading, spacing: 10) {
                Label("Monthly Ledger", systemImage: "calendar")
                    .font(.system(size: 14, weight: .semibold))

                if s.history.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("No monthly history yet.")
                            .font(.callout.weight(.medium))
                        Text("Traffic totals are recorded locally for the active connection.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .glassCard(cornerRadius: 12)
                } else {
                    ForEach(s.history) { row in
                        ledgerCard(row)
                    }
                }
            }
        }
    }

    private func ledgerCard(_ row: MonthlyTraffic) -> some View {
        let interfaces = row.byInterface.values.sorted {
            ($0.downloadBytes + $0.uploadBytes) > ($1.downloadBytes + $1.uploadBytes)
        }
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(row.month)
                    .font(.system(.headline, design: .monospaced))
                Spacer()
                HStack(spacing: 12) {
                    Label(formatBytes(row.downloadBytes), systemImage: "arrow.down")
                        .foregroundStyle(.blue)
                    Label(formatBytes(row.uploadBytes), systemImage: "arrow.up")
                        .foregroundStyle(.orange)
                }
                .font(.system(.caption, design: .rounded).weight(.semibold))
                .monospacedDigit()
            }
            if !interfaces.isEmpty {
                Divider().opacity(0.5)
                ForEach(interfaces) { item in
                    HStack(spacing: 8) {
                        Circle()
                            .fill(Color.accentColor.opacity(0.65))
                            .frame(width: 5, height: 5)
                        Text(item.name)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text("↓ \(formatBytes(item.downloadBytes))")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                        Text("↑ \(formatBytes(item.uploadBytes))")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .padding(.leading, 4)
                    }
                }
            }
        }
        .glassCard(cornerRadius: 12)
    }

    private func speedTile(_ title: String, _ value: String, _ symbol: String, _ tint: Color) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(value)
                    .font(.system(size: 18, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(tint.opacity(0.22), lineWidth: 1)
        )
    }

    private var sensorsTab: some View {
        let s = monitor.stats
        let ssd = s.ssdHealth
        return VStack(alignment: .leading, spacing: 16) {
            PageHeader(title: "Sensors & Storage", subtitle: "Processor activity, uptime, and NVMe health", symbol: "internaldrive.fill")

            HStack(alignment: .top, spacing: 12) {
                MetricBox("Active Cores", value: "\(s.activeCores) / \(s.totalCores)", subtitle: "Active of total logical cores", symbol: "cpu", tint: .blue)
                MetricBox("Uptime", value: formatUptime(s.uptimeHours), subtitle: "Since last boot", symbol: "clock.fill", tint: .teal)
            }

            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label("NVMe SMART", systemImage: "internaldrive.fill")
                        .font(.system(size: 13, weight: .semibold))
                    Spacer()
                    Text(ssd.available ? "Reported" : "Not detected")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(ssd.available ? Color.green : Color.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.primary.opacity(0.06), in: Capsule())
                }
                Divider().opacity(0.5)
                HStack(alignment: .top, spacing: 10) {
                    MetricBox("TBW", value: ssd.tbwText, subtitle: "Total written", symbol: "arrow.up.to.line", tint: .indigo)
                    MetricBox("Units", value: formatGroupedString(ssd.rawUnits), subtitle: "Data units written", symbol: "number", tint: .purple)
                    MetricBox("Wear", value: ssd.wearPercent, subtitle: "Percentage used", symbol: "percent", tint: .orange)
                    MetricBox("Spare", value: ssd.sparePercent, subtitle: "Available spare", symbol: "checkmark.shield.fill", tint: .green)
                }
                if !ssd.available {
                    Text("Install smartmontools (smartctl) to read NVMe SMART attributes.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .glassCard()
        }
    }

    private func formatUptime(_ hours: Double) -> String {
        if hours >= 24 {
            let days = Int(hours) / 24
            let rem = Int(hours) % 24
            return "\(days)d \(rem)h"
        }
        return String(format: "%.1f h", hours)
    }

    private var aboutTab: some View {
        let d = monitor.stats.device
        return VStack(alignment: .leading, spacing: 16) {
            PageHeader(title: "About Leela", subtitle: "Open-source macOS system monitor", symbol: "info.circle.fill")

            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color.accentColor, Color.accentColor.opacity(0.55)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    Text("L")
                        .font(.system(size: 24, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                }
                .frame(width: 52, height: 52)
                .shadow(color: Color.accentColor.opacity(0.4), radius: 8, x: 0, y: 4)

                VStack(alignment: .leading, spacing: 3) {
                    Text("Leela")
                        .font(.system(size: 18, weight: .bold, design: .rounded))
                    Text("Open-Source macOS System Monitor")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Text("Creator: Firman Maulana Ihsan")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("Free, open-source, no license or subscription.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .glassCard()

            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color.pink, Color.purple, Color.orange],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    Image(systemName: "camera.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .frame(width: 32, height: 32)
                .shadow(color: Color.purple.opacity(0.3), radius: 5, x: 0, y: 2)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Instagram")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("@firmanmawlana")
                        .font(.system(.callout, design: .rounded).weight(.semibold))
                        .textSelection(.enabled)
                }
                Spacer(minLength: 8)
                Link(destination: URL(string: "https://www.instagram.com/firmanmawlana/")!) {
                    Label("Open", systemImage: "arrow.up.right")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString("@firmanmawlana", forType: .string)
                } label: {
                    Label("Copy", systemImage: "doc.on.doc")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            .glassCard(cornerRadius: 12)

            VStack(alignment: .leading, spacing: 10) {
                Label("Device Context", systemImage: "laptopcomputer")
                    .font(.system(size: 13, weight: .semibold))
                Divider().opacity(0.5)
                InfoRow("Model", d.model)
                InfoRow("Chip", d.chip)
                InfoRow("Memory", d.memoryGB)
                InfoRow("macOS", d.osVersion)
            }
            .glassCard()

            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("Local Data Folder", systemImage: "folder.fill")
                        .font(.system(size: 13, weight: .semibold))
                    Spacer()
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(monitor.dataFolderPath, forType: .string)
                    } label: {
                        Label("Copy Path", systemImage: "doc.on.doc")
                            .font(.caption)
                    }
                    .buttonStyle(.borderless)
                }
                Divider().opacity(0.5)
                Text(monitor.dataFolderPath)
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                    )
                Text("Traffic ledger is saved locally as wifi_usage.json.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .glassCard()
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private lazy var popover = NSPopover()
    private var monitor: StatsMonitor?
    private var dashboardWindow: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.font = NSFont.monospacedSystemFont(ofSize: 10.5, weight: .medium)
        item.button?.title = "↓0 B/s ↑0 B/s"
        item.button?.action = #selector(togglePopover)
        item.button?.target = self
        self.statusItem = item

        let m = StatsMonitor { [weak self] label in
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedSystemFont(ofSize: 10.5, weight: .medium)
            ]
            self?.statusItem?.button?.attributedTitle = NSAttributedString(string: label, attributes: attrs)
        }
        self.monitor = m
        popover.contentViewController = NSHostingController(
            rootView: PopoverView(monitor: m, onOpenDashboard: { [weak self] in self?.openDashboard() })
        )
    }

    @objc private func togglePopover() {
        guard let button = statusItem?.button else { return }
        if popover.isShown { popover.performClose(nil) }
        else { popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY) }
    }

    private func openDashboard() {
        popover.performClose(nil)
        if dashboardWindow == nil, let m = monitor {
            let win = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 920, height: 620),
                styleMask: [.titled, .closable, .miniaturizable, .resizable],
                backing: .buffered,
                defer: false
            )
            win.title = "Leela"
            win.center()
            win.contentView = NSHostingView(rootView: DashboardView(monitor: m))
            win.isReleasedWhenClosed = false
            dashboardWindow = win
        }
        dashboardWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.run()
}
