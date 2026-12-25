import Darwin
import Foundation
import IOKit
import IOKit.ps

// MARK: - 电池参数模型

public enum BatteryCondition: String, Sendable, Equatable {
    case normal
    case fair
    case service
    case unknown

    public var label: String {
        L("battery.condition.\(rawValue)")
    }
}

public struct BatteryPDProfile: Identifiable, Sendable, Equatable {
    public let index: Int
    public let voltageVolts: Double
    public let maxCurrentAmps: Double
    public let isActive: Bool

    public var id: Int { index }

    public var maxWatts: Double {
        voltageVolts * maxCurrentAmps
    }

    public init(index: Int, voltageVolts: Double, maxCurrentAmps: Double, isActive: Bool) {
        self.index = index
        self.voltageVolts = voltageVolts
        self.maxCurrentAmps = maxCurrentAmps
        self.isActive = isActive
    }
}

public struct BatteryAdapterInfo: Sendable, Equatable {
    public var name: String?
    public var manufacturer: String?
    public var description: String?
    public var ratedWatts: Int?
    public var voltageVolts: Double?
    public var currentAmps: Double?
    public var serial: String?
    public var firmwareVersion: String?
    public var hardwareVersion: String?
    public var isWireless: Bool
    public var usbPDProfiles: [BatteryPDProfile]

    public init(
        name: String? = nil,
        manufacturer: String? = nil,
        description: String? = nil,
        ratedWatts: Int? = nil,
        voltageVolts: Double? = nil,
        currentAmps: Double? = nil,
        serial: String? = nil,
        firmwareVersion: String? = nil,
        hardwareVersion: String? = nil,
        isWireless: Bool = false,
        usbPDProfiles: [BatteryPDProfile] = []
    ) {
        self.name = name
        self.manufacturer = manufacturer
        self.description = description
        self.ratedWatts = ratedWatts
        self.voltageVolts = voltageVolts
        self.currentAmps = currentAmps
        self.serial = serial
        self.firmwareVersion = firmwareVersion
        self.hardwareVersion = hardwareVersion
        self.isWireless = isWireless
        self.usbPDProfiles = usbPDProfiles
    }

    public var hasDetails: Bool {
        name != nil || ratedWatts != nil || voltageVolts != nil || !usbPDProfiles.isEmpty
    }
}

public struct BatteryLifetimeStats: Sendable, Equatable {
    public var totalOperatingHours: Int?
    public var averageTemperatureCelsius: Double?
    public var minTemperatureCelsius: Int?
    public var maxTemperatureCelsius: Int?
    public var minPackVoltageVolts: Double?
    public var maxPackVoltageVolts: Double?
    public var maxChargeCurrentAmps: Double?
    public var maxDischargeCurrentAmps: Double?

    public init(
        totalOperatingHours: Int? = nil,
        averageTemperatureCelsius: Double? = nil,
        minTemperatureCelsius: Int? = nil,
        maxTemperatureCelsius: Int? = nil,
        minPackVoltageVolts: Double? = nil,
        maxPackVoltageVolts: Double? = nil,
        maxChargeCurrentAmps: Double? = nil,
        maxDischargeCurrentAmps: Double? = nil
    ) {
        self.totalOperatingHours = totalOperatingHours
        self.averageTemperatureCelsius = averageTemperatureCelsius
        self.minTemperatureCelsius = minTemperatureCelsius
        self.maxTemperatureCelsius = maxTemperatureCelsius
        self.minPackVoltageVolts = minPackVoltageVolts
        self.maxPackVoltageVolts = maxPackVoltageVolts
        self.maxChargeCurrentAmps = maxChargeCurrentAmps
        self.maxDischargeCurrentAmps = maxDischargeCurrentAmps
    }

    public var hasAnyValue: Bool {
        totalOperatingHours != nil
            || averageTemperatureCelsius != nil
            || minTemperatureCelsius != nil
            || maxTemperatureCelsius != nil
            || minPackVoltageVolts != nil
            || maxPackVoltageVolts != nil
            || maxChargeCurrentAmps != nil
            || maxDischargeCurrentAmps != nil
    }
}

public enum BatteryControlBackend: String, Sendable, Equatable {
    /// Intel MacBooks：直接写硬件上限键 BCLM（20%–100%）
    case bclm
    /// 现代 Apple Silicon（Sequoia/Tahoe）：写 CHTE 暂停充电并保持电源直供
    case chte
    /// 早期 Apple Silicon（M1/M2/M3）：写 CH0B/CH0C 暂停充电并保持电源直供
    case ch0bc
    /// 新款固件移除 CHTE/CH0B 时的降级方案：通过 CHIE/CH0I 适配器通断配合航行区间控电
    case chieCycle
    /// 无电池（桌面端 Mac）或未检测到可写 SMC 键
    case unsupported

    public var label: String {
        L("battery.backend.\(rawValue)")
    }

    public var detail: String {
        L("battery.backend.\(rawValue).detail")
    }
}

public struct BatterySMCProbe: Sendable, Equatable {
    public var smcAccessible: Bool
    public var hasBCLM: Bool
    public var bclmValue: Int?
    public var hasCHTE: Bool
    public var chteInhibited: Bool
    public var hasCH0B: Bool
    public var hasCH0C: Bool
    public var ch0bcInhibited: Bool
    public var hasCHIE: Bool
    public var chieInhibited: Bool
    public var hasCH0I: Bool
    public var ch0iInhibited: Bool
    public var hasACLC: Bool
    public var aclcValue: UInt8?
    public var supportsNativeChargeLimit: Bool

    public init(
        smcAccessible: Bool = false,
        hasBCLM: Bool = false,
        bclmValue: Int? = nil,
        hasCHTE: Bool = false,
        chteInhibited: Bool = false,
        hasCH0B: Bool = false,
        hasCH0C: Bool = false,
        ch0bcInhibited: Bool = false,
        hasCHIE: Bool = false,
        chieInhibited: Bool = false,
        hasCH0I: Bool = false,
        ch0iInhibited: Bool = false,
        hasACLC: Bool = false,
        aclcValue: UInt8? = nil,
        supportsNativeChargeLimit: Bool = false
    ) {
        self.smcAccessible = smcAccessible
        self.hasBCLM = hasBCLM
        self.bclmValue = bclmValue
        self.hasCHTE = hasCHTE
        self.chteInhibited = chteInhibited
        self.hasCH0B = hasCH0B
        self.hasCH0C = hasCH0C
        self.ch0bcInhibited = ch0bcInhibited
        self.hasCHIE = hasCHIE
        self.chieInhibited = chieInhibited
        self.hasCH0I = hasCH0I
        self.ch0iInhibited = ch0iInhibited
        self.hasACLC = hasACLC
        self.aclcValue = aclcValue
        self.supportsNativeChargeLimit = supportsNativeChargeLimit
    }

    public var backend: BatteryControlBackend {
        if hasCHTE { return .chte }
        if hasCH0B { return .ch0bc }
        if hasBCLM { return .bclm }
        if hasCHIE || hasCH0I { return .chieCycle }
        return .unsupported
    }

    public var supportsChargePause: Bool {
        hasCHTE || hasCH0B
    }

    public var supportsForceDischarge: Bool {
        hasCHIE || hasCH0I
    }

    public var isChargeInhibited: Bool {
        chteInhibited || ch0bcInhibited
    }

    public var isAdapterInhibited: Bool {
        chieInhibited || ch0iInhibited
    }

    public var isBCLMLimited: Bool {
        hasBCLM && (bclmValue ?? 100) < 100
    }

    public var hasActiveHardwareLimit: Bool {
        isChargeInhibited || isAdapterInhibited || isBCLMLimited
    }

    public var canControlCharging: Bool {
        backend != .unsupported
    }
}

public struct BatterySMCTelemetry: Sendable, Equatable {
    public var systemPowerWatts: Double?
    public var adapterInputWatts: Double?
    public var sensorTemperaturesCelsius: [Double]
    public var probe: BatterySMCProbe

    public init(
        systemPowerWatts: Double? = nil,
        adapterInputWatts: Double? = nil,
        sensorTemperaturesCelsius: [Double] = [],
        probe: BatterySMCProbe = BatterySMCProbe()
    ) {
        self.systemPowerWatts = systemPowerWatts
        self.adapterInputWatts = adapterInputWatts
        self.sensorTemperaturesCelsius = sensorTemperaturesCelsius
        self.probe = probe
    }
}

public struct BatteryDetailedSnapshot: Sendable, Equatable {
    public var isPresent: Bool
    public var currentPercent: Int
    public var isCharging: Bool
    public var isFullyCharged: Bool
    public var externalConnected: Bool
    public var externalChargeCapable: Bool
    public var atCriticalLevel: Bool

    public var rawCurrentCapacityMah: Int?
    public var nominalMaxCapacityMah: Int?
    public var rawMaxCapacityMah: Int?
    public var designCapacityMah: Int?

    public var healthPercent: Int?
    public var rawHealthPercent: Int?
    public var cycleCount: Int?
    public var ratedCycleCount: Int
    public var condition: BatteryCondition

    public var timeToFullMinutes: Int?
    public var timeToEmptyMinutes: Int?

    public var voltageVolts: Double?
    public var amperageAmps: Double?
    public var batteryPowerWatts: Double?
    public var systemPowerWatts: Double?
    public var adapterInputWatts: Double?

    public var temperatureCelsius: Double?
    public var virtualTemperatureCelsius: Double?
    public var sensorTemperaturesCelsius: [Double]

    public var cellVoltagesVolts: [Double]
    public var dailyMinSoc: Int?
    public var dailyMaxSoc: Int?

    public var deviceName: String?
    public var serial: String?
    public var manufacturer: String?
    public var gasGaugeFirmware: String?
    public var manufactureDateText: String?

    public var adapter: BatteryAdapterInfo
    public var lifetime: BatteryLifetimeStats
    public var smcProbe: BatterySMCProbe
    public var capturedAt: Date

    public init(
        isPresent: Bool = false,
        currentPercent: Int = 0,
        isCharging: Bool = false,
        isFullyCharged: Bool = false,
        externalConnected: Bool = false,
        externalChargeCapable: Bool = false,
        atCriticalLevel: Bool = false,
        rawCurrentCapacityMah: Int? = nil,
        nominalMaxCapacityMah: Int? = nil,
        rawMaxCapacityMah: Int? = nil,
        designCapacityMah: Int? = nil,
        healthPercent: Int? = nil,
        rawHealthPercent: Int? = nil,
        cycleCount: Int? = nil,
        ratedCycleCount: Int = 1000,
        condition: BatteryCondition = .unknown,
        timeToFullMinutes: Int? = nil,
        timeToEmptyMinutes: Int? = nil,
        voltageVolts: Double? = nil,
        amperageAmps: Double? = nil,
        batteryPowerWatts: Double? = nil,
        systemPowerWatts: Double? = nil,
        adapterInputWatts: Double? = nil,
        temperatureCelsius: Double? = nil,
        virtualTemperatureCelsius: Double? = nil,
        sensorTemperaturesCelsius: [Double] = [],
        cellVoltagesVolts: [Double] = [],
        dailyMinSoc: Int? = nil,
        dailyMaxSoc: Int? = nil,
        deviceName: String? = nil,
        serial: String? = nil,
        manufacturer: String? = nil,
        gasGaugeFirmware: String? = nil,
        manufactureDateText: String? = nil,
        adapter: BatteryAdapterInfo = BatteryAdapterInfo(),
        lifetime: BatteryLifetimeStats = BatteryLifetimeStats(),
        smcProbe: BatterySMCProbe = BatterySMCProbe(),
        capturedAt: Date = Date()
    ) {
        self.isPresent = isPresent
        self.currentPercent = currentPercent
        self.isCharging = isCharging
        self.isFullyCharged = isFullyCharged
        self.externalConnected = externalConnected
        self.externalChargeCapable = externalChargeCapable
        self.atCriticalLevel = atCriticalLevel
        self.rawCurrentCapacityMah = rawCurrentCapacityMah
        self.nominalMaxCapacityMah = nominalMaxCapacityMah
        self.rawMaxCapacityMah = rawMaxCapacityMah
        self.designCapacityMah = designCapacityMah
        self.healthPercent = healthPercent
        self.rawHealthPercent = rawHealthPercent
        self.cycleCount = cycleCount
        self.ratedCycleCount = ratedCycleCount
        self.condition = condition
        self.timeToFullMinutes = timeToFullMinutes
        self.timeToEmptyMinutes = timeToEmptyMinutes
        self.voltageVolts = voltageVolts
        self.amperageAmps = amperageAmps
        self.batteryPowerWatts = batteryPowerWatts
        self.systemPowerWatts = systemPowerWatts
        self.adapterInputWatts = adapterInputWatts
        self.temperatureCelsius = temperatureCelsius
        self.virtualTemperatureCelsius = virtualTemperatureCelsius
        self.sensorTemperaturesCelsius = sensorTemperaturesCelsius
        self.cellVoltagesVolts = cellVoltagesVolts
        self.dailyMinSoc = dailyMinSoc
        self.dailyMaxSoc = dailyMaxSoc
        self.deviceName = deviceName
        self.serial = serial
        self.manufacturer = manufacturer
        self.gasGaugeFirmware = gasGaugeFirmware
        self.manufactureDateText = manufactureDateText
        self.adapter = adapter
        self.lifetime = lifetime
        self.smcProbe = smcProbe
        self.capturedAt = capturedAt
    }

    /// 电芯压差（毫伏），越小说明多串电芯越均衡。
    public var cellImbalanceMillivolts: Int? {
        guard cellVoltagesVolts.count >= 2,
              let minV = cellVoltagesVolts.min(),
              let maxV = cellVoltagesVolts.max()
        else { return nil }
        return Int(((maxV - minV) * 1000).rounded())
    }

    /// 供界面和策略使用的最佳温度读数（优先电池主传感器）。
    public var primaryTemperatureCelsius: Double? {
        if let temperatureCelsius, temperatureCelsius > 0, temperatureCelsius < 100 {
            return temperatureCelsius
        }
        if let first = sensorTemperaturesCelsius.first(where: { $0 > 0 && $0 < 100 }) {
            return first
        }
        return virtualTemperatureCelsius
    }

    /// 导出简洁的结构化诊断文本，方便复制排查。
    public func diagnosticsReport() -> String {
        var lines: [String] = []
        lines.append("=== MacAssistant Battery Diagnostics ===")
        lines.append("Battery Present: \(isPresent ? "Yes" : "No")")
        guard isPresent else { return lines.joined(separator: "\n") }
        lines.append("Charge: \(currentPercent)% (Charging: \(isCharging), External: \(externalConnected), Full: \(isFullyCharged))")
        if let healthPercent {
            let rawPart = rawHealthPercent.map { " (Raw: \($0)%)" } ?? ""
            lines.append("Health: \(healthPercent)%\(rawPart) | Condition: \(condition.rawValue)")
        }
        if let cycleCount {
            lines.append("Cycle Count: \(cycleCount) / \(ratedCycleCount)")
        }
        let capParts = [
            rawCurrentCapacityMah.map { "Current \($0) mAh" },
            nominalMaxCapacityMah.map { "Nominal Max \($0) mAh" },
            rawMaxCapacityMah.map { "Raw Max \($0) mAh" },
            designCapacityMah.map { "Design \($0) mAh" }
        ].compactMap { $0 }
        if !capParts.isEmpty {
            lines.append("Capacity: " + capParts.joined(separator: " / "))
        }
        if let voltageVolts, let amperageAmps {
            let watts = batteryPowerWatts.map { String(format: "%.2f W", $0) } ?? "—"
            lines.append(String(format: "Electrical: %.3f V, %.3f A, %@", voltageVolts, amperageAmps, watts))
        }
        if let sysW = systemPowerWatts {
            let inW = adapterInputWatts.map { String(format: "%.2f W", $0) } ?? "—"
            lines.append(String(format: "Power Flow: Adapter %@ -> System %.2f W", inW, sysW))
        }
        if let temp = primaryTemperatureCelsius {
            lines.append(String(format: "Temperature: %.1f °C", temp))
        }
        if !cellVoltagesVolts.isEmpty {
            let cells = cellVoltagesVolts.map { String(format: "%.3fV", $0) }.joined(separator: ", ")
            let delta = cellImbalanceMillivolts.map { " (Δ \($0) mV)" } ?? ""
            lines.append("Cells: \(cells)\(delta)")
        }
        if adapter.hasDetails {
            let name = adapter.name ?? adapter.description ?? "Adapter"
            let watts = adapter.ratedWatts.map { "\($0)W" } ?? "—"
            let volt = adapter.voltageVolts.map { String(format: "%.1fV", $0) } ?? "—"
            let amp = adapter.currentAmps.map { String(format: "%.2fA", $0) } ?? "—"
            lines.append("Adapter: \(name) (\(watts), \(volt) × \(amp))")
        }
        lines.append("SMC Backend: \(smcProbe.backend.rawValue) [BCLM=\(smcProbe.hasBCLM), CHTE=\(smcProbe.hasCHTE), CH0B=\(smcProbe.hasCH0B), CHIE=\(smcProbe.hasCHIE), CH0I=\(smcProbe.hasCH0I), ACLC=\(smcProbe.hasACLC)]")
        return lines.joined(separator: "\n")
    }
}

// MARK: - 只读 AppleSMC 访问器（不需提权）

public enum BatterySMCReader {
    private static let smcStructSize = 80
    private static let kSMCSelector: UInt32 = 2
    private static let kSMCReadKey: UInt8 = 5
    private static let kSMCGetKeyInfo: UInt8 = 9

    /// 读取 SMC 实时遥测与充电控制能力探测。无需 root 权限。
    public static func readTelemetry() -> BatterySMCTelemetry {
        let nativeLimitSupported = supportsNativeMacOSChargeLimit()
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != IO_OBJECT_NULL else {
            return BatterySMCTelemetry(probe: BatterySMCProbe(supportsNativeChargeLimit: nativeLimitSupported))
        }
        defer { IOObjectRelease(service) }

        var conn: io_connect_t = IO_OBJECT_NULL
        guard IOServiceOpen(service, mach_task_self_, 0, &conn) == KERN_SUCCESS else {
            return BatterySMCTelemetry(probe: BatterySMCProbe(supportsNativeChargeLimit: nativeLimitSupported))
        }
        defer { IOServiceClose(conn) }

        let systemPower = readNumeric(conn: conn, key: "PSTR")
        let adapterInput = readNumeric(conn: conn, key: "PDTR")
        let temps = ["TB0T", "TB1T", "TB2T"].compactMap { readNumeric(conn: conn, key: $0) }
            .filter { $0 > 0 && $0 < 100 }

        let bclm = readKey(conn: conn, key: "BCLM")
        let chte = readKey(conn: conn, key: "CHTE")
        let ch0b = readKey(conn: conn, key: "CH0B")
        let ch0c = readKey(conn: conn, key: "CH0C")
        let chie = readKey(conn: conn, key: "CHIE")
        let ch0i = readKey(conn: conn, key: "CH0I")
        let aclc = readKey(conn: conn, key: "ACLC")

        let bclmValue: Int? = bclm.flatMap { $0.bytes.first.map(Int.init) }
        let chteInhibited: Bool = chte.map { $0.bytes.contains(where: { $0 != 0 }) } ?? false
        let ch0bcInhibited: Bool = (ch0b?.bytes.first ?? 0) != 0 || (ch0c?.bytes.first ?? 0) != 0
        let chieInhibited: Bool = (chie?.bytes.first ?? 0) != 0
        let ch0iInhibited: Bool = (ch0i?.bytes.first ?? 0) != 0
        let aclcValue: UInt8? = aclc?.bytes.first

        let probe = BatterySMCProbe(
            smcAccessible: true,
            hasBCLM: bclm != nil,
            bclmValue: bclmValue,
            hasCHTE: chte != nil,
            chteInhibited: chteInhibited,
            hasCH0B: ch0b != nil,
            hasCH0C: ch0c != nil,
            ch0bcInhibited: ch0bcInhibited,
            hasCHIE: chie != nil,
            chieInhibited: chieInhibited,
            hasCH0I: ch0i != nil,
            ch0iInhibited: ch0iInhibited,
            hasACLC: aclc != nil,
            aclcValue: aclcValue,
            supportsNativeChargeLimit: nativeLimitSupported
        )

        return BatterySMCTelemetry(
            systemPowerWatts: systemPower.flatMap { ($0 >= 0 && $0 < 300) ? $0 : nil },
            adapterInputWatts: adapterInput.flatMap { ($0 >= 0 && $0 < 300) ? $0 : nil },
            sensorTemperaturesCelsius: temps,
            probe: probe
        )
    }

    public static func supportsNativeMacOSChargeLimit(
        osVersion: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion,
        isAppleSilicon: Bool = HostArchitecture.isAppleSilicon
    ) -> Bool {
        guard isAppleSilicon else { return false }
        if osVersion.majorVersion > 26 { return true }
        return osVersion.majorVersion == 26 && osVersion.minorVersion >= 4
    }

    struct RawSMCValue {
        let dataType: String
        let bytes: [UInt8]
    }

    private static func readKey(conn: io_connect_t, key: String) -> RawSMCValue? {
        guard let code = fourCC(key) else { return nil }
        var input = [UInt8](repeating: 0, count: smcStructSize)
        var output = [UInt8](repeating: 0, count: smcStructSize)
        writeUInt32(&input, offset: 0, value: code)
        input[42] = kSMCGetKeyInfo

        var outSize = smcStructSize
        let kr1 = IOConnectCallStructMethod(conn, kSMCSelector, &input, smcStructSize, &output, &outSize)
        guard kr1 == KERN_SUCCESS, output[40] == 0 else { return nil }

        let dataSize = Int(readUInt32(output, offset: 28))
        let dataTypeCode = readUInt32(output, offset: 32)
        guard dataSize > 0, dataSize <= 32 else { return nil }

        var readInput = [UInt8](repeating: 0, count: smcStructSize)
        var readOutput = [UInt8](repeating: 0, count: smcStructSize)
        writeUInt32(&readInput, offset: 0, value: code)
        writeUInt32(&readInput, offset: 28, value: UInt32(dataSize))
        readInput[42] = kSMCReadKey

        outSize = smcStructSize
        let kr2 = IOConnectCallStructMethod(conn, kSMCSelector, &readInput, smcStructSize, &readOutput, &outSize)
        guard kr2 == KERN_SUCCESS, readOutput[40] == 0 else { return nil }

        let bytes = Array(readOutput[48..<(48 + dataSize)])
        return RawSMCValue(dataType: fromFourCC(dataTypeCode), bytes: bytes)
    }

    private static func readNumeric(conn: io_connect_t, key: String) -> Double? {
        guard let raw = readKey(conn: conn, key: key) else { return nil }
        return decodeSMCNumeric(dataType: raw.dataType, bytes: raw.bytes)
    }

    static func decodeSMCNumeric(dataType: String, bytes: [UInt8]) -> Double? {
        switch dataType {
        case "flt ":
            guard bytes.count == 4 else { return nil }
            let bits = UInt32(bytes[0])
                | (UInt32(bytes[1]) << 8)
                | (UInt32(bytes[2]) << 16)
                | (UInt32(bytes[3]) << 24)
            let val = Double(Float(bitPattern: bits))
            return val.isFinite ? val : nil
        case "sp78":
            guard bytes.count >= 2 else { return nil }
            let raw = Int16(bitPattern: (UInt16(bytes[0]) << 8) | UInt16(bytes[1]))
            return Double(raw) / 256.0
        case "fpe2":
            guard bytes.count >= 2 else { return nil }
            let raw = (UInt16(bytes[0]) << 8) | UInt16(bytes[1])
            return Double(raw) / 4.0
        case "ui8 ":
            guard let first = bytes.first else { return nil }
            return Double(first)
        case "ui16":
            guard bytes.count >= 2 else { return nil }
            let raw = (UInt16(bytes[0]) << 8) | UInt16(bytes[1])
            return Double(raw)
        default:
            return nil
        }
    }

    static func fourCC(_ key: String) -> UInt32? {
        let utf8 = Array(key.utf8)
        guard utf8.count == 4 else { return nil }
        return (UInt32(utf8[0]) << 24)
            | (UInt32(utf8[1]) << 16)
            | (UInt32(utf8[2]) << 8)
            | UInt32(utf8[3])
    }

    private static func fromFourCC(_ value: UInt32) -> String {
        let bytes: [UInt8] = [
            UInt8((value >> 24) & 0xFF),
            UInt8((value >> 16) & 0xFF),
            UInt8((value >> 8) & 0xFF),
            UInt8(value & 0xFF)
        ]
        return String(bytes: bytes, encoding: .ascii) ?? ""
    }

    private static func writeUInt32(_ buffer: inout [UInt8], offset: Int, value: UInt32) {
        var le = value.littleEndian
        withUnsafeBytes(of: &le) { raw in
            for i in 0..<4 {
                buffer[offset + i] = raw[i]
            }
        }
    }

    private static func readUInt32(_ buffer: [UInt8], offset: Int) -> UInt32 {
        UInt32(buffer[offset])
            | (UInt32(buffer[offset + 1]) << 8)
            | (UInt32(buffer[offset + 2]) << 16)
            | (UInt32(buffer[offset + 3]) << 24)
    }
}

// MARK: - 电池信息读取服务

public enum BatteryService {
    /// 读取本机完整电池参数（IORegistry AppleSmartBattery + IOPS + 只读 AppleSMC）。
    public static func snapshot() -> BatteryDetailedSnapshot {
        let smartProps = SystemInfoService.smartBatteryProperties()
        let powerSources = copyPowerSourceDescriptions()
        let smcTelemetry = BatterySMCReader.readTelemetry()
        let iopsEstimate = IOPSGetTimeRemainingEstimate()
        let estimatedEmptyMinutes: Int?
        if iopsEstimate != kIOPSTimeRemainingUnknown,
           iopsEstimate != kIOPSTimeRemainingUnlimited,
           iopsEstimate > 0 {
            estimatedEmptyMinutes = saneMinutes(Int(iopsEstimate / 60))
        } else {
            estimatedEmptyMinutes = nil
        }

        return parseSnapshot(
            smartBattery: smartProps,
            powerSources: powerSources,
            smcTelemetry: smcTelemetry,
            estimatedEmptyMinutes: estimatedEmptyMinutes
        )
    }

    /// 纯解析入口，便于单元测试注入各种机型（Apple Silicon / Intel / 桌面 Mac）的真实字段。
    public static func parseSnapshot(
        smartBattery: [String: Any],
        powerSources: [[String: Any]] = [],
        smcTelemetry: BatterySMCTelemetry = BatterySMCTelemetry(),
        estimatedEmptyMinutes: Int? = nil,
        capturedAt: Date = Date()
    ) -> BatteryDetailedSnapshot {
        let psBattery = powerSources.first {
            ($0[kIOPSTypeKey as String] as? String) == (kIOPSInternalBatteryType as String)
        } ?? [:]

        let installed = boolValue(smartBattery["BatteryInstalled"])
        let hasBattery = installed == true
            || !psBattery.isEmpty
            || intValue(smartBattery["DesignCapacity"]) != nil
            || intValue(smartBattery["CycleCount"]) != nil

        guard hasBattery else {
            return BatteryDetailedSnapshot(
                isPresent: false,
                smcProbe: smcTelemetry.probe,
                capturedAt: capturedAt
            )
        }

        let batteryData = smartBattery["BatteryData"] as? [String: Any] ?? [:]

        // 电量百分比：优先 IOPS / AppleSmartBattery CurrentCapacity（macOS 现代固件直接给 0-100）
        let rawCurrent = intValue(smartBattery["AppleRawCurrentCapacity"])
        let nominalMax = intValue(smartBattery["NominalChargeCapacity"] ?? psBattery[kIOPSNominalCapacityKey as String])
        let rawMax = intValue(smartBattery["AppleRawMaxCapacity"])
        let design = intValue(smartBattery["DesignCapacity"] ?? batteryData["DesignCapacity"] ?? psBattery[kIOPSDesignCapacityKey as String])

        let currentPercent = resolvePercent(
            psBattery: psBattery,
            smartBattery: smartBattery,
            batteryData: batteryData,
            rawCurrent: rawCurrent,
            rawMax: rawMax ?? nominalMax
        )

        let isCharging = boolValue(smartBattery["IsCharging"])
            ?? boolValue(psBattery[kIOPSIsChargingKey as String])
            ?? false
        let isFullyCharged = boolValue(smartBattery["FullyCharged"])
            ?? boolValue(psBattery[kIOPSIsChargedKey as String])
            ?? false
        let externalConnected = boolValue(smartBattery["ExternalConnected"])
            ?? boolValue(smartBattery["AppleRawExternalConnected"])
            ?? ((psBattery[kIOPSPowerSourceStateKey as String] as? String) == (kIOPSACPowerValue as String))
        let externalChargeCapable = boolValue(smartBattery["ExternalChargeCapable"]) ?? externalConnected
        let atCriticalLevel = boolValue(smartBattery["AtCriticalLevel"]) ?? false

        // 健康度：保持与系统设置口径一致（Nominal / Design），同时展示即时原始容量占比
        let healthPercent = resolveHealthPercent(
            psBattery: psBattery,
            smartBattery: smartBattery,
            nominalMax: nominalMax,
            rawMax: rawMax,
            design: design
        )
        let rawHealthPercent = ratioPercent(current: rawMax, design: design)
        let cycleCount = intValue(smartBattery["CycleCount"] ?? batteryData["CycleCount"])
        let permanentFailure = intValue(smartBattery["PermanentFailureStatus"]) ?? 0
        let condition = resolveCondition(
            permanentFailure: permanentFailure,
            healthPercent: healthPercent,
            cycleCount: cycleCount
        )

        var timeToFull = saneMinutes(intValue(
            psBattery[kIOPSTimeToFullChargeKey as String]
                ?? smartBattery["AvgTimeToFull"]
                ?? smartBattery["TimeToFullCharge"]
        ))
        var timeToEmpty = saneMinutes(intValue(
            psBattery[kIOPSTimeToEmptyKey as String]
                ?? smartBattery["AvgTimeToEmpty"]
                ?? smartBattery["TimeToEmpty"]
        ))
        if isCharging {
            if timeToFull == nil {
                timeToFull = saneMinutes(intValue(smartBattery["TimeRemaining"]))
            }
            timeToEmpty = nil
        } else if !externalConnected {
            if timeToEmpty == nil {
                timeToEmpty = saneMinutes(intValue(smartBattery["TimeRemaining"])) ?? estimatedEmptyMinutes
            }
            timeToFull = nil
        } else {
            timeToFull = nil
            timeToEmpty = nil
        }

        // 电压 / 电流 / 功率
        let voltageMv = intValue(smartBattery["Voltage"] ?? smartBattery["AppleRawBatteryVoltage"] ?? batteryData["Voltage"])
        let voltageVolts = voltageMv.flatMap { $0 > 0 ? Double($0) / 1000.0 : nil }
        let amperageMa = signedInt64Value(smartBattery["InstantAmperage"] ?? smartBattery["Amperage"])
        let amperageAmps = amperageMa.map { Double($0) / 1000.0 }
        let batteryPowerWatts: Double?
        if let voltageVolts, let amperageAmps {
            batteryPowerWatts = voltageVolts * amperageAmps
        } else {
            batteryPowerWatts = nil
        }

        // 温度（AppleSmartBattery 的 Temperature 单位是 0.01 °C）
        let tempRaw = intValue(smartBattery["Temperature"])
        let temperatureCelsius = tempRaw.flatMap { val -> Double? in
            let c = Double(val) / 100.0
            return (c > 0 && c < 100) ? c : nil
        }
        let virtualTempRaw = intValue(smartBattery["VirtualTemperature"])
        let virtualTemperatureCelsius = virtualTempRaw.flatMap { val -> Double? in
            let c = Double(val) / 100.0
            return (c > 0 && c < 100) ? c : nil
        }

        // 单节电芯电压
        let cellVoltagesVolts: [Double] = (batteryData["CellVoltage"] as? [Any] ?? [])
            .compactMap { intValue($0) }
            .filter { $0 > 1000 && $0 < 6000 }
            .map { Double($0) / 1000.0 }

        let dailyMinSoc = intValue(batteryData["DailyMinSoc"]).flatMap { (0...100).contains($0) ? $0 : nil }
        let dailyMaxSoc = intValue(batteryData["DailyMaxSoc"]).flatMap { (0...100).contains($0) ? $0 : nil }

        // 硬件身份与制造信息
        let deviceName = stringValue(smartBattery["DeviceName"])
        let serial = stringValue(smartBattery["Serial"] ?? batteryData["Serial"])
        let manufacturer = decodeManufacturer(
            manufacturerData: smartBattery["ManufacturerData"] as? Data ?? batteryData["MfgData"] as? Data,
            fallbackName: stringValue(smartBattery["Manufacturer"])
        )
        let gasGaugeFirmware = intValue(smartBattery["GasGaugeFirmwareVersion"]).map { String(format: "0x%04X", $0) }
        let manufactureDateText = decodeManufactureDate(
            smartBattery["ManufactureDate"] ?? batteryData["ManufactureDate"]
        )

        // 电源适配器与 USB-PD 档位
        let adapter = parseAdapterInfo(smartBattery: smartBattery)

        // 生命周期历史统计
        let lifetime = parseLifetimeStats(batteryData["LifetimeData"] as? [String: Any])

        return BatteryDetailedSnapshot(
            isPresent: true,
            currentPercent: currentPercent,
            isCharging: isCharging,
            isFullyCharged: isFullyCharged,
            externalConnected: externalConnected,
            externalChargeCapable: externalChargeCapable,
            atCriticalLevel: atCriticalLevel,
            rawCurrentCapacityMah: rawCurrent,
            nominalMaxCapacityMah: nominalMax,
            rawMaxCapacityMah: rawMax,
            designCapacityMah: design,
            healthPercent: healthPercent,
            rawHealthPercent: rawHealthPercent,
            cycleCount: cycleCount,
            ratedCycleCount: 1000,
            condition: condition,
            timeToFullMinutes: timeToFull,
            timeToEmptyMinutes: timeToEmpty,
            voltageVolts: voltageVolts,
            amperageAmps: amperageAmps,
            batteryPowerWatts: batteryPowerWatts,
            systemPowerWatts: smcTelemetry.systemPowerWatts,
            adapterInputWatts: smcTelemetry.adapterInputWatts,
            temperatureCelsius: temperatureCelsius,
            virtualTemperatureCelsius: virtualTemperatureCelsius,
            sensorTemperaturesCelsius: smcTelemetry.sensorTemperaturesCelsius,
            cellVoltagesVolts: cellVoltagesVolts,
            dailyMinSoc: dailyMinSoc,
            dailyMaxSoc: dailyMaxSoc,
            deviceName: deviceName,
            serial: serial,
            manufacturer: manufacturer,
            gasGaugeFirmware: gasGaugeFirmware,
            manufactureDateText: manufactureDateText,
            adapter: adapter,
            lifetime: lifetime,
            smcProbe: smcTelemetry.probe,
            capturedAt: capturedAt
        )
    }

    // MARK: - 内部解析辅助

    private static func resolvePercent(
        psBattery: [String: Any],
        smartBattery: [String: Any],
        batteryData: [String: Any],
        rawCurrent: Int?,
        rawMax: Int?
    ) -> Int {
        if let cur = intValue(psBattery[kIOPSCurrentCapacityKey as String]),
           let maxCap = intValue(psBattery[kIOPSMaxCapacityKey as String]),
           maxCap > 0 {
            if maxCap <= 100 {
                return min(100, max(0, cur))
            }
            return min(100, max(0, Int((Double(cur) / Double(maxCap) * 100).rounded())))
        }
        if let soc = intValue(batteryData["StateOfCharge"]), (0...100).contains(soc) {
            return soc
        }
        if let cur = intValue(smartBattery["CurrentCapacity"]), (0...100).contains(cur) {
            return cur
        }
        if let rawCurrent, let rawMax, rawMax > 0 {
            return min(100, max(0, Int((Double(rawCurrent) / Double(rawMax) * 100).rounded())))
        }
        return 0
    }

    private static func resolveHealthPercent(
        psBattery: [String: Any],
        smartBattery: [String: Any],
        nominalMax: Int?,
        rawMax: Int?,
        design: Int?
    ) -> Int? {
        for key in ["Maximum Capacity Percent", "MaximumCapacityPercent", "MaxCapacityPercent"] {
            if let pct = intValue(psBattery[key] ?? smartBattery[key]), (0...100).contains(pct) {
                return pct
            }
        }
        if let pct = ratioPercent(current: nominalMax, design: design) {
            return pct
        }
        return ratioPercent(current: rawMax, design: design)
    }

    private static func ratioPercent(current: Int?, design: Int?) -> Int? {
        guard let current, let design, design > 100, current > 0 else { return nil }
        return min(100, max(0, Int((Double(current) / Double(design) * 100).rounded())))
    }

    private static func resolveCondition(
        permanentFailure: Int,
        healthPercent: Int?,
        cycleCount: Int?
    ) -> BatteryCondition {
        if permanentFailure != 0 {
            return .service
        }
        if let healthPercent {
            if healthPercent < 80 { return .service }
            if healthPercent < 88 { return .fair }
            return .normal
        }
        if let cycleCount, cycleCount >= 1000 {
            return .service
        }
        return .unknown
    }

    private static func parseAdapterInfo(smartBattery: [String: Any]) -> BatteryAdapterInfo {
        let rawList = smartBattery["AppleRawAdapterDetails"] as? [[String: Any]] ?? []
        let bestIndex = intValue(smartBattery["BestAdapterIndex"]) ?? 0
        let chosen: [String: Any]
        if rawList.indices.contains(bestIndex) {
            chosen = rawList[bestIndex]
        } else if let first = rawList.first {
            chosen = first
        } else if let fallback = smartBattery["AdapterDetails"] as? [String: Any] {
            chosen = fallback
        } else {
            return BatteryAdapterInfo()
        }

        let activeIndex = intValue(chosen["UsbHvcHvcIndex"])
        let pdMenu = chosen["UsbHvcMenu"] as? [[String: Any]] ?? []
        let profiles: [BatteryPDProfile] = pdMenu.enumerated().compactMap { offset, entry in
            let idx = intValue(entry["Index"]) ?? offset
            guard let mv = intValue(entry["MaxVoltage"]),
                  let ma = intValue(entry["MaxCurrent"]),
                  mv > 0, ma > 0
            else { return nil }
            return BatteryPDProfile(
                index: idx,
                voltageVolts: Double(mv) / 1000.0,
                maxCurrentAmps: Double(ma) / 1000.0,
                isActive: activeIndex == idx
            )
        }

        let voltageMv = intValue(chosen["AdapterVoltage"])
        let currentMa = intValue(chosen["Current"] ?? chosen["PMUConfiguration"])
        return BatteryAdapterInfo(
            name: stringValue(chosen["Name"])?.trimmingCharacters(in: .whitespacesAndNewlines),
            manufacturer: stringValue(chosen["Manufacturer"])?.trimmingCharacters(in: .whitespacesAndNewlines),
            description: stringValue(chosen["Description"])?.trimmingCharacters(in: .whitespacesAndNewlines),
            ratedWatts: intValue(chosen["Watts"]),
            voltageVolts: voltageMv.flatMap { $0 > 0 ? Double($0) / 1000.0 : nil },
            currentAmps: currentMa.flatMap { $0 > 0 ? Double($0) / 1000.0 : nil },
            serial: stringValue(chosen["SerialString"]),
            firmwareVersion: stringValue(chosen["FwVersion"]),
            hardwareVersion: stringValue(chosen["HwVersion"]),
            isWireless: boolValue(chosen["IsWireless"]) ?? false,
            usbPDProfiles: profiles
        )
    }

    private static func parseLifetimeStats(_ dict: [String: Any]?) -> BatteryLifetimeStats {
        guard let dict else { return BatteryLifetimeStats() }
        let avgTemp = intValue(dict["AverageTemperature"]).flatMap { val -> Double? in
            let c = val > 100 ? Double(val) / 10.0 : Double(val)
            return (c > 0 && c < 100) ? c : nil
        }
        let minTemp = intValue(dict["MinimumTemperature"]).flatMap { (-20...100).contains($0) ? $0 : nil }
        let maxTemp = intValue(dict["MaximumTemperature"]).flatMap { (-20...120).contains($0) ? $0 : nil }
        let minV = intValue(dict["MinimumPackVoltage"]).flatMap { $0 > 1000 ? Double($0) / 1000.0 : nil }
        let maxV = intValue(dict["MaximumPackVoltage"]).flatMap { $0 > 1000 ? Double($0) / 1000.0 : nil }
        let maxChargeA = signedInt64Value(dict["MaximumChargeCurrent"]).flatMap { $0 > 0 ? Double($0) / 1000.0 : nil }
        let maxDischargeA = signedInt64Value(dict["MaximumDischargeCurrent"]).flatMap { val -> Double? in
            val != 0 ? Double(abs(val)) / 1000.0 : nil
        }

        return BatteryLifetimeStats(
            totalOperatingHours: intValue(dict["TotalOperatingTime"]).flatMap { $0 > 0 ? $0 : nil },
            averageTemperatureCelsius: avgTemp,
            minTemperatureCelsius: minTemp,
            maxTemperatureCelsius: maxTemp,
            minPackVoltageVolts: minV,
            maxPackVoltageVolts: maxV,
            maxChargeCurrentAmps: maxChargeA,
            maxDischargeCurrentAmps: maxDischargeA
        )
    }

    static func decodeManufacturer(manufacturerData: Data?, fallbackName: String?) -> String? {
        if let data = manufacturerData,
           let ascii = String(bytes: data.map { (0x20...0x7E).contains($0) ? $0 : 0x20 }, encoding: .ascii) {
            let known: [(token: String, display: String)] = [
                ("ATL", "ATL (Amperex Technology)"),
                ("SMP", "Simplo Technology (SMP)"),
                ("DSY", "Desay Battery (DSY)"),
                ("SWD", "Sunwoda (SWD)"),
                ("LGC", "LG Chem (LGC)"),
                ("SDI", "Samsung SDI")
            ]
            for item in known where ascii.contains(item.token) {
                return item.display
            }
        }
        return fallbackName
    }

    static func decodeManufactureDate(_ raw: Any?) -> String? {
        guard let value = uint64Value(raw), value > 0 else { return nil }
        // Intel / Smart Battery Specification 16-bit bitfield: (year - 1980)*512 + month*32 + day
        if value <= 0xFFFF {
            let year = 1980 + Int((value >> 9) & 0x7F)
            let month = Int((value >> 5) & 0x0F)
            let day = Int(value & 0x1F)
            if (2005...2040).contains(year), (1...12).contains(month), (1...31).contains(day) {
                return String(format: "%04d-%02d-%02d", year, month, day)
            }
            return nil
        }
        // Apple Silicon 固件以 6 位 ASCII 码存放出厂批次号
        var bytes: [UInt8] = []
        var cursor = value
        while cursor > 0 {
            bytes.append(UInt8(cursor & 0xFF))
            cursor >>= 8
        }
        bytes.reverse()
        if bytes.allSatisfy({ (0x30...0x39).contains($0) || (0x41...0x5A).contains($0) }),
           let code = String(bytes: bytes, encoding: .ascii), !code.isEmpty {
            return code
        }
        return nil
    }

    private static func copyPowerSourceDescriptions() -> [[String: Any]] {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef]
        else { return [] }
        return sources.compactMap { source in
            IOPSGetPowerSourceDescription(blob, source)?.takeUnretainedValue() as? [String: Any]
        }
    }

    private static func intValue(_ value: Any?) -> Int? {
        if let n = value as? Int { return n }
        if let n = value as? NSNumber { return n.intValue }
        if let n = value as? UInt64 { return Int(clamping: n) }
        return nil
    }

    private static func uint64Value(_ value: Any?) -> UInt64? {
        if let n = value as? UInt64 { return n }
        if let n = value as? Int, n >= 0 { return UInt64(n) }
        if let n = value as? NSNumber { return n.uint64Value }
        return nil
    }

    private static func signedInt64Value(_ value: Any?) -> Int64? {
        if let n = value as? Int64 { return n }
        if let n = value as? Int { return Int64(n) }
        if let n = value as? UInt64 { return Int64(bitPattern: n) }
        if let n = value as? NSNumber { return n.int64Value }
        return nil
    }

    private static func boolValue(_ value: Any?) -> Bool? {
        if let b = value as? Bool { return b }
        if let n = value as? NSNumber { return n.boolValue }
        return nil
    }

    private static func stringValue(_ value: Any?) -> String? {
        guard let s = value as? String, !s.isEmpty else { return nil }
        return s
    }

    private static func saneMinutes(_ value: Int?) -> Int? {
        guard let value, value >= 0, value < 60 * 24 * 7 else { return nil }
        return value
    }
}
