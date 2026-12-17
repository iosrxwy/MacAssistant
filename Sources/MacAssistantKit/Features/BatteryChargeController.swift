import AppKit
import Foundation

// MARK: - 充电控制设置与状态模型

public enum BatteryMagSafeLEDMode: String, CaseIterable, Identifiable, Sendable, Equatable {
    case auto
    case matchState
    case green
    case amber
    case off

    public var id: String { rawValue }

    public var label: String {
        L("battery.led.\(rawValue)")
    }
}

public struct BatteryChargeSettings: Sendable, Equatable {
    public var limitEnabled: Bool
    public var chargeLimitPercent: Int
    public var sailingModeEnabled: Bool
    public var sailingDeltaPercent: Int
    public var heatProtectionEnabled: Bool
    public var maxTemperatureCelsius: Int
    public var magsafeLEDMode: BatteryMagSafeLEDMode
    public var restoreOnQuit: Bool

    public static let minChargeLimit = 20
    public static let maxChargeLimit = 100
    public static let minSailingDelta = 2
    public static let maxSailingDelta = 20
    public static let minHeatTemp = 30
    public static let maxHeatTemp = 45

    public init(
        limitEnabled: Bool = false,
        chargeLimitPercent: Int = 80,
        sailingModeEnabled: Bool = true,
        sailingDeltaPercent: Int = 5,
        heatProtectionEnabled: Bool = true,
        maxTemperatureCelsius: Int = 35,
        magsafeLEDMode: BatteryMagSafeLEDMode = .auto,
        restoreOnQuit: Bool = true
    ) {
        self.limitEnabled = limitEnabled
        self.chargeLimitPercent = min(Self.maxChargeLimit, max(Self.minChargeLimit, chargeLimitPercent))
        self.sailingModeEnabled = sailingModeEnabled
        self.sailingDeltaPercent = min(Self.maxSailingDelta, max(Self.minSailingDelta, sailingDeltaPercent))
        self.heatProtectionEnabled = heatProtectionEnabled
        self.maxTemperatureCelsius = min(Self.maxHeatTemp, max(Self.minHeatTemp, maxTemperatureCelsius))
        self.magsafeLEDMode = magsafeLEDMode
        self.restoreOnQuit = restoreOnQuit
    }

    public func effectiveSailingDelta(for backend: BatteryControlBackend) -> Int {
        if backend == .chieCycle {
            return max(5, sailingModeEnabled ? sailingDeltaPercent : 5)
        }
        return sailingModeEnabled ? max(Self.minSailingDelta, sailingDeltaPercent) : 1
    }

    public func lowerResumeThreshold(for backend: BatteryControlBackend) -> Int {
        max(Self.minChargeLimit, chargeLimitPercent - effectiveSailingDelta(for: backend))
    }

    // MARK: UserDefaults 持久化

    private enum Keys {
        static let limitEnabled = "MacAssistant.Battery.limitEnabled"
        static let chargeLimitPercent = "MacAssistant.Battery.chargeLimitPercent"
        static let sailingModeEnabled = "MacAssistant.Battery.sailingModeEnabled"
        static let sailingDeltaPercent = "MacAssistant.Battery.sailingDeltaPercent"
        static let heatProtectionEnabled = "MacAssistant.Battery.heatProtectionEnabled"
        static let maxTemperatureCelsius = "MacAssistant.Battery.maxTemperatureCelsius"
        static let magsafeLEDMode = "MacAssistant.Battery.magsafeLEDMode"
        static let restoreOnQuit = "MacAssistant.Battery.restoreOnQuit"
    }

    public static func load(from defaults: UserDefaults = .standard) -> BatteryChargeSettings {
        let limitEnabled = defaults.bool(forKey: Keys.limitEnabled)
        let limit = defaults.object(forKey: Keys.chargeLimitPercent) != nil
            ? defaults.integer(forKey: Keys.chargeLimitPercent)
            : 80
        let sailingEnabled = defaults.object(forKey: Keys.sailingModeEnabled) != nil
            ? defaults.bool(forKey: Keys.sailingModeEnabled)
            : true
        let sailingDelta = defaults.object(forKey: Keys.sailingDeltaPercent) != nil
            ? defaults.integer(forKey: Keys.sailingDeltaPercent)
            : 5
        let heatEnabled = defaults.object(forKey: Keys.heatProtectionEnabled) != nil
            ? defaults.bool(forKey: Keys.heatProtectionEnabled)
            : true
        let maxTemp = defaults.object(forKey: Keys.maxTemperatureCelsius) != nil
            ? defaults.integer(forKey: Keys.maxTemperatureCelsius)
            : 35
        let led = defaults.string(forKey: Keys.magsafeLEDMode)
            .flatMap(BatteryMagSafeLEDMode.init(rawValue:)) ?? .auto
        let restore = defaults.object(forKey: Keys.restoreOnQuit) != nil
            ? defaults.bool(forKey: Keys.restoreOnQuit)
            : true

        return BatteryChargeSettings(
            limitEnabled: limitEnabled,
            chargeLimitPercent: limit,
            sailingModeEnabled: sailingEnabled,
            sailingDeltaPercent: sailingDelta,
            heatProtectionEnabled: heatEnabled,
            maxTemperatureCelsius: maxTemp,
            magsafeLEDMode: led,
            restoreOnQuit: restore
        )
    }

    public func save(to defaults: UserDefaults = .standard) {
        defaults.set(limitEnabled, forKey: Keys.limitEnabled)
        defaults.set(chargeLimitPercent, forKey: Keys.chargeLimitPercent)
        defaults.set(sailingModeEnabled, forKey: Keys.sailingModeEnabled)
        defaults.set(sailingDeltaPercent, forKey: Keys.sailingDeltaPercent)
        defaults.set(heatProtectionEnabled, forKey: Keys.heatProtectionEnabled)
        defaults.set(maxTemperatureCelsius, forKey: Keys.maxTemperatureCelsius)
        defaults.set(magsafeLEDMode.rawValue, forKey: Keys.magsafeLEDMode)
        defaults.set(restoreOnQuit, forKey: Keys.restoreOnQuit)
    }
}

public enum BatteryChargePhase: String, Sendable, Equatable {
    case inactive
    case charging
    case holdingAtLimit
    case sailing
    case adapterCycleHolding
    case forceDischarging
    case heatProtected
    case topUpCharging

    public var label: String {
        L("battery.phase.\(rawValue)")
    }
}

public enum BatteryHardwareCommand: Sendable, Equatable {
    case none
    case allowCharging
    case pauseCharging
    case cutAdapter
    case setBCLM(Int)
    case restoreNormal
}

public struct BatteryPolicyDecision: Sendable, Equatable {
    public var phase: BatteryChargePhase
    public var command: BatteryHardwareCommand
    public var clearTopUp: Bool
    public var clearDischarge: Bool
    public var ledCommand: String?

    public init(
        phase: BatteryChargePhase,
        command: BatteryHardwareCommand,
        clearTopUp: Bool = false,
        clearDischarge: Bool = false,
        ledCommand: String? = nil
    ) {
        self.phase = phase
        self.command = command
        self.clearTopUp = clearTopUp
        self.clearDischarge = clearDischarge
        self.ledCommand = ledCommand
    }
}

public struct BatteryTelemetrySample: Sendable, Equatable {
    public let capturedAt: Date
    public let percent: Int
    public let batteryPowerWatts: Double?
    public let systemPowerWatts: Double?
    public let temperatureCelsius: Double?

    public init(
        capturedAt: Date = Date(),
        percent: Int,
        batteryPowerWatts: Double?,
        systemPowerWatts: Double?,
        temperatureCelsius: Double?
    ) {
        self.capturedAt = capturedAt
        self.percent = percent
        self.batteryPowerWatts = batteryPowerWatts
        self.systemPowerWatts = systemPowerWatts
        self.temperatureCelsius = temperatureCelsius
    }
}

// MARK: - 纯策略状态机（AlDente 航行模式 / 高温保护 / 充至 100% / 放电模式）

public enum BatteryChargePolicy {
    public static let hardDischargeFloorPercent = 15
    public static let heatCooldownHysteresisCelsius = 3.0

    public static func evaluate(
        snapshot: BatteryDetailedSnapshot,
        settings: BatteryChargeSettings,
        previousPhase: BatteryChargePhase,
        topUpActive: Bool,
        dischargeActive: Bool
    ) -> BatteryPolicyDecision {
        let probe = snapshot.smcProbe
        guard snapshot.isPresent, probe.canControlCharging else {
            return BatteryPolicyDecision(
                phase: .inactive,
                command: .none,
                clearTopUp: topUpActive,
                clearDischarge: dischargeActive
            )
        }

        let backend = probe.backend
        let soc = snapshot.currentPercent

        // 1. 主动放电模式（需硬件支持 CHIE / CH0I，安全底线不低于 15% 且不低于目标上限）
        if dischargeActive {
            let floor = max(hardDischargeFloorPercent, settings.limitEnabled ? settings.chargeLimitPercent : hardDischargeFloorPercent)
            if !probe.supportsForceDischarge || soc <= floor {
                let fallbackCommand: BatteryHardwareCommand
                if settings.limitEnabled {
                    switch backend {
                    case .bclm: fallbackCommand = .setBCLM(settings.chargeLimitPercent)
                    case .chte, .ch0bc: fallbackCommand = .pauseCharging
                    case .chieCycle: fallbackCommand = .allowCharging
                    case .unsupported: fallbackCommand = .none
                    }
                } else {
                    fallbackCommand = .allowCharging
                }
                let nextPhase: BatteryChargePhase = settings.limitEnabled && (backend == .chte || backend == .ch0bc || backend == .bclm)
                    ? .holdingAtLimit
                    : .inactive
                return BatteryPolicyDecision(
                    phase: nextPhase,
                    command: fallbackCommand,
                    clearDischarge: true,
                    ledCommand: ledCommand(for: settings.magsafeLEDMode, phase: nextPhase, probe: probe)
                )
            }
            return BatteryPolicyDecision(
                phase: .forceDischarging,
                command: .cutAdapter,
                ledCommand: ledCommand(for: settings.magsafeLEDMode, phase: .forceDischarging, probe: probe)
            )
        }

        // 2. 高温保护（仅在启用限制或 Top Up 时生效，防过热充电，带 3°C 回差）
        if settings.heatProtectionEnabled, (settings.limitEnabled || topUpActive),
           let temp = snapshot.primaryTemperatureCelsius {
            let enterLimit = Double(settings.maxTemperatureCelsius)
            let exitLimit = enterLimit - heatCooldownHysteresisCelsius
            let shouldProtect = (previousPhase == .heatProtected) ? (temp > exitLimit) : (temp >= enterLimit)
            if shouldProtect {
                let command: BatteryHardwareCommand
                switch backend {
                case .chte, .ch0bc:
                    command = .pauseCharging
                case .bclm:
                    command = .setBCLM(max(BatteryChargeSettings.minChargeLimit, min(soc, settings.chargeLimitPercent)))
                case .chieCycle:
                    command = soc > 20 ? .cutAdapter : .allowCharging
                case .unsupported:
                    command = .none
                }
                return BatteryPolicyDecision(
                    phase: .heatProtected,
                    command: command,
                    ledCommand: ledCommand(for: settings.magsafeLEDMode, phase: .heatProtected, probe: probe)
                )
            }
        }

        // 3. 一次性「充至 100%」（AlDente Top Up）：充满或拔电后自动取消
        if topUpActive {
            let unplugged = !snapshot.externalConnected && !probe.isAdapterInhibited
            if soc >= 100 || snapshot.isFullyCharged || unplugged {
                let command: BatteryHardwareCommand
                let phase: BatteryChargePhase
                if settings.limitEnabled, !unplugged {
                    switch backend {
                    case .bclm:
                        command = .setBCLM(settings.chargeLimitPercent)
                        phase = .holdingAtLimit
                    case .chte, .ch0bc:
                        command = .pauseCharging
                        phase = .holdingAtLimit
                    case .chieCycle:
                        command = .cutAdapter
                        phase = .adapterCycleHolding
                    case .unsupported:
                        command = .none
                        phase = .inactive
                    }
                } else {
                    command = .allowCharging
                    phase = settings.limitEnabled ? .charging : .inactive
                }
                return BatteryPolicyDecision(
                    phase: phase,
                    command: command,
                    clearTopUp: true,
                    ledCommand: ledCommand(for: settings.magsafeLEDMode, phase: phase, probe: probe)
                )
            }
            let command: BatteryHardwareCommand = (backend == .bclm) ? .setBCLM(100) : .allowCharging
            return BatteryPolicyDecision(
                phase: .topUpCharging,
                command: command,
                ledCommand: ledCommand(for: settings.magsafeLEDMode, phase: .topUpCharging, probe: probe)
            )
        }

        // 4. 未开启充电限制
        guard settings.limitEnabled else {
            return BatteryPolicyDecision(
                phase: .inactive,
                command: (probe.isChargeInhibited || probe.isAdapterInhibited) ? .restoreNormal : .none,
                ledCommand: ledCommand(for: settings.magsafeLEDMode, phase: .inactive, probe: probe)
            )
        }

        // 5. 已开启充电限制：按硬件后端决策
        let upper = settings.chargeLimitPercent
        let lower = settings.lowerResumeThreshold(for: backend)

        switch backend {
        case .bclm:
            let phase: BatteryChargePhase = soc >= upper ? .holdingAtLimit : .charging
            return BatteryPolicyDecision(
                phase: phase,
                command: .setBCLM(upper),
                ledCommand: ledCommand(for: settings.magsafeLEDMode, phase: phase, probe: probe)
            )

        case .chte, .ch0bc:
            if soc >= upper {
                return BatteryPolicyDecision(
                    phase: .holdingAtLimit,
                    command: .pauseCharging,
                    ledCommand: ledCommand(for: settings.magsafeLEDMode, phase: .holdingAtLimit, probe: probe)
                )
            }
            let wasHolding = previousPhase == .holdingAtLimit || previousPhase == .sailing || probe.isChargeInhibited
            if wasHolding && soc > lower {
                return BatteryPolicyDecision(
                    phase: .sailing,
                    command: .pauseCharging,
                    ledCommand: ledCommand(for: settings.magsafeLEDMode, phase: .sailing, probe: probe)
                )
            }
            return BatteryPolicyDecision(
                phase: .charging,
                command: .allowCharging,
                ledCommand: ledCommand(for: settings.magsafeLEDMode, phase: .charging, probe: probe)
            )

        case .chieCycle:
            // 安全底线：绝不让适配器在低电量下保持切断
            if soc <= BatteryChargeSettings.minChargeLimit {
                return BatteryPolicyDecision(
                    phase: .charging,
                    command: .allowCharging,
                    ledCommand: ledCommand(for: settings.magsafeLEDMode, phase: .charging, probe: probe)
                )
            }
            if soc >= upper {
                return BatteryPolicyDecision(
                    phase: .adapterCycleHolding,
                    command: .cutAdapter,
                    ledCommand: ledCommand(for: settings.magsafeLEDMode, phase: .adapterCycleHolding, probe: probe)
                )
            }
            let wasCycling = previousPhase == .adapterCycleHolding || probe.isAdapterInhibited
            if wasCycling && soc > lower {
                return BatteryPolicyDecision(
                    phase: .adapterCycleHolding,
                    command: .cutAdapter,
                    ledCommand: ledCommand(for: settings.magsafeLEDMode, phase: .adapterCycleHolding, probe: probe)
                )
            }
            return BatteryPolicyDecision(
                phase: .charging,
                command: .allowCharging,
                ledCommand: ledCommand(for: settings.magsafeLEDMode, phase: .charging, probe: probe)
            )

        case .unsupported:
            return BatteryPolicyDecision(phase: .inactive, command: .none)
        }
    }

    static func ledCommand(
        for mode: BatteryMagSafeLEDMode,
        phase: BatteryChargePhase,
        probe: BatterySMCProbe
    ) -> String? {
        guard probe.hasACLC else { return nil }
        switch mode {
        case .auto:
            return nil
        case .green:
            return "smc led green"
        case .amber:
            return "smc led amber"
        case .off:
            return "smc led off"
        case .matchState:
            switch phase {
            case .holdingAtLimit, .sailing, .adapterCycleHolding, .heatProtected:
                return "smc led green"
            case .charging, .topUpCharging:
                return "smc led amber"
            case .forceDischarging:
                return "smc led off"
            case .inactive:
                return "smc led auto"
            }
        }
    }
}

// MARK: - 实时电池控制器（主线程 ObservableObject + 后台定时巡检）

@MainActor
public final class BatteryChargeController: ObservableObject {
    public static let shared = BatteryChargeController()

    @Published public private(set) var snapshot: BatteryDetailedSnapshot
    @Published public private(set) var settings: BatteryChargeSettings
    @Published public private(set) var phase: BatteryChargePhase = .inactive
    @Published public private(set) var topUpActive = false
    @Published public private(set) var dischargeActive = false
    @Published public private(set) var isAuthorizing = false
    @Published public private(set) var isHelperAuthorized = false
    @Published public private(set) var lastNotice: String?
    @Published public private(set) var lastError: String?
    @Published public private(set) var history: [BatteryTelemetrySample] = []

    private static let historyLimit = 45
    private var monitorTask: Task<Void, Never>?
    private var viewVisibleCount = 0
    private var lastAppliedCommand: BatteryHardwareCommand?
    private var lastAppliedLED: String?
    private var sleepObserver: NSObjectProtocol?
    private var wakeObserver: NSObjectProtocol?
    private var installed = false

    private init() {
        settings = BatteryChargeSettings.load()
        snapshot = BatteryService.snapshot()
        isHelperAuthorized = PrivilegedEnergySession.shared.isAuthorized
        recordSample(from: snapshot)
    }

    public func install() {
        guard !installed else { return }
        installed = true

        let workspaceCenter = NSWorkspace.shared.notificationCenter
        sleepObserver = workspaceCenter.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleWillSleep()
            }
        }
        wakeObserver = workspaceCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleDidWake()
            }
        }

        if settings.limitEnabled {
            ensureMonitorRunning()
        }
    }

    /// 退出 App 前调用（务必在 `PrivilegedEnergySession.shared.stop()` 之前）。
    public func prepareForTermination() {
        monitorTask?.cancel()
        monitorTask = nil
        if let sleepObserver { NSWorkspace.shared.notificationCenter.removeObserver(sleepObserver) }
        if let wakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver) }
        sleepObserver = nil
        wakeObserver = nil

        if PrivilegedEnergySession.shared.isAuthorized {
            if settings.restoreOnQuit || dischargeActive || snapshot.smcProbe.backend == .chieCycle {
                _ = PrivilegedEnergySession.shared.applyBatterySMCIfAuthorized("smc reset")
            } else if snapshot.smcProbe.isAdapterInhibited {
                _ = PrivilegedEnergySession.shared.applyBatterySMCIfAuthorized("smc adapter enable")
            }
        }
    }

    public func registerViewVisible() {
        viewVisibleCount += 1
        refresh()
        ensureMonitorRunning()
    }

    public func unregisterViewVisible() {
        viewVisibleCount = max(0, viewVisibleCount - 1)
        if viewVisibleCount == 0 && !needsBackgroundMonitoring {
            monitorTask?.cancel()
            monitorTask = nil
        }
    }

    public func refresh() {
        let latest = BatteryService.snapshot()
        snapshot = latest
        isHelperAuthorized = PrivilegedEnergySession.shared.isAuthorized
        recordSample(from: latest)
        if needsBackgroundMonitoring, isHelperAuthorized {
            evaluateAndApply(allowPrompt: false)
        } else if !settings.limitEnabled && !dischargeActive && !topUpActive {
            phase = .inactive
        }
    }

    // MARK: 用户操作

    public func setLimitEnabled(_ enabled: Bool) {
        lastError = nil
        lastNotice = nil
        if enabled {
            guard snapshot.isPresent, snapshot.smcProbe.canControlCharging else {
                lastError = L("battery.error.unsupported")
                return
            }
            settings.limitEnabled = true
            settings.save()
            lastAppliedCommand = nil
            evaluateAndApply(allowPrompt: true)
            ensureMonitorRunning()
        } else {
            settings.limitEnabled = false
            settings.save()
            topUpActive = false
            dischargeActive = false
            phase = .inactive
            lastAppliedCommand = nil
            if PrivilegedEnergySession.shared.isAuthorized || snapshot.smcProbe.isChargeInhibited || snapshot.smcProbe.isAdapterInhibited {
                runPrivilegedCommands(["smc reset"], allowPrompt: snapshot.smcProbe.isChargeInhibited || snapshot.smcProbe.isAdapterInhibited) { [weak self] ok in
                    if ok {
                        self?.lastNotice = L("battery.notice.restored")
                    }
                }
            }
            if viewVisibleCount == 0 {
                monitorTask?.cancel()
                monitorTask = nil
            }
        }
    }

    public func setChargeLimit(_ percent: Int) {
        let clamped = min(BatteryChargeSettings.maxChargeLimit, max(BatteryChargeSettings.minChargeLimit, percent))
        guard clamped != settings.chargeLimitPercent else { return }
        settings.chargeLimitPercent = clamped
        settings.save()
        lastAppliedCommand = nil
        if settings.limitEnabled {
            evaluateAndApply(allowPrompt: true)
        }
    }

    public func setSailingMode(enabled: Bool? = nil, delta: Int? = nil) {
        if let enabled { settings.sailingModeEnabled = enabled }
        if let delta {
            settings.sailingDeltaPercent = min(BatteryChargeSettings.maxSailingDelta, max(BatteryChargeSettings.minSailingDelta, delta))
        }
        settings.save()
        lastAppliedCommand = nil
        if settings.limitEnabled {
            evaluateAndApply(allowPrompt: false)
        }
    }

    public func setHeatProtection(enabled: Bool? = nil, maxTemp: Int? = nil) {
        if let enabled { settings.heatProtectionEnabled = enabled }
        if let maxTemp {
            settings.maxTemperatureCelsius = min(BatteryChargeSettings.maxHeatTemp, max(BatteryChargeSettings.minHeatTemp, maxTemp))
        }
        settings.save()
        lastAppliedCommand = nil
        if settings.limitEnabled || topUpActive {
            evaluateAndApply(allowPrompt: false)
        }
    }

    public func setRestoreOnQuit(_ restore: Bool) {
        settings.restoreOnQuit = restore
        settings.save()
    }

    public func setMagSafeLEDMode(_ mode: BatteryMagSafeLEDMode) {
        settings.magsafeLEDMode = mode
        settings.save()
        lastAppliedLED = nil
        guard snapshot.smcProbe.hasACLC else { return }
        let cmd: String
        switch mode {
        case .auto: cmd = "smc led auto"
        case .green: cmd = "smc led green"
        case .amber: cmd = "smc led amber"
        case .off: cmd = "smc led off"
        case .matchState:
            cmd = BatteryChargePolicy.ledCommand(for: .matchState, phase: phase, probe: snapshot.smcProbe) ?? "smc led auto"
        }
        runPrivilegedCommands([cmd], allowPrompt: true) { [weak self] ok in
            if ok { self?.lastAppliedLED = cmd }
        }
    }

    public func toggleTopUp() {
        lastError = nil
        lastNotice = nil
        if topUpActive {
            topUpActive = false
            lastAppliedCommand = nil
            evaluateAndApply(allowPrompt: false)
            return
        }
        dischargeActive = false
        topUpActive = true
        lastAppliedCommand = nil
        evaluateAndApply(allowPrompt: true)
        ensureMonitorRunning()
    }

    public func toggleDischarge() {
        lastError = nil
        lastNotice = nil
        if dischargeActive {
            dischargeActive = false
            lastAppliedCommand = nil
            if settings.limitEnabled {
                evaluateAndApply(allowPrompt: false)
            } else {
                runPrivilegedCommands(["smc adapter enable"], allowPrompt: false) { [weak self] _ in
                    self?.phase = .inactive
                }
            }
            return
        }
        guard snapshot.smcProbe.supportsForceDischarge else {
            lastError = L("battery.error.dischargeUnsupported")
            return
        }
        let floor = max(BatteryChargePolicy.hardDischargeFloorPercent, settings.limitEnabled ? settings.chargeLimitPercent : BatteryChargePolicy.hardDischargeFloorPercent)
        guard snapshot.currentPercent > floor else {
            lastNotice = L("battery.notice.alreadyAtTarget", floor)
            return
        }
        topUpActive = false
        dischargeActive = true
        lastAppliedCommand = nil
        evaluateAndApply(allowPrompt: true)
        ensureMonitorRunning()
    }

    public func authorizeHelper() {
        lastError = nil
        lastNotice = nil
        runPrivilegedCommands(["smc probe"], allowPrompt: true) { [weak self] ok in
            guard let self else { return }
            if ok {
                self.lastNotice = L("battery.notice.authorized")
                if self.settings.limitEnabled {
                    self.lastAppliedCommand = nil
                    self.evaluateAndApply(allowPrompt: false)
                }
            }
        }
    }

    public func resetSMCToDefaults() {
        lastError = nil
        lastNotice = nil
        settings.limitEnabled = false
        settings.magsafeLEDMode = .auto
        settings.save()
        topUpActive = false
        dischargeActive = false
        phase = .inactive
        lastAppliedCommand = nil
        lastAppliedLED = nil
        runPrivilegedCommands(["smc reset"], allowPrompt: true) { [weak self] ok in
            if ok {
                self?.lastNotice = L("battery.notice.restored")
            }
        }
    }

    public func openSystemBatterySettings() {
        let candidates = [
            "x-apple.systempreferences:com.apple.Battery-Settings.extension",
            "x-apple.systempreferences:com.apple.preference.battery"
        ]
        for raw in candidates {
            if let url = URL(string: raw), NSWorkspace.shared.open(url) {
                return
            }
        }
    }

    // MARK: 内部调度与执行

    private var needsBackgroundMonitoring: Bool {
        settings.limitEnabled || topUpActive || dischargeActive
    }

    private func ensureMonitorRunning() {
        guard monitorTask == nil else { return }
        monitorTask = Task { [weak self] in
            while !Task.isCancelled {
                let intervalNs: UInt64 = (self?.viewVisibleCount ?? 0) > 0
                    ? 2_000_000_000
                    : 15_000_000_000
                try? await Task.sleep(nanoseconds: intervalNs)
                guard !Task.isCancelled else { break }
                self?.refresh()
            }
        }
    }

    private func handleWillSleep() {
        // 休眠前务必恢复被切断的适配器供电，避免合盖后意外把电池耗干。
        if PrivilegedEnergySession.shared.isAuthorized,
           (dischargeActive || snapshot.smcProbe.isAdapterInhibited) {
            _ = PrivilegedEnergySession.shared.applyBatterySMCIfAuthorized("smc adapter enable")
            lastAppliedCommand = nil
        }
    }

    private func handleDidWake() {
        refresh()
    }

    private func evaluateAndApply(allowPrompt: Bool) {
        let decision = BatteryChargePolicy.evaluate(
            snapshot: snapshot,
            settings: settings,
            previousPhase: phase,
            topUpActive: topUpActive,
            dischargeActive: dischargeActive
        )
        phase = decision.phase
        if decision.clearTopUp { topUpActive = false }
        if decision.clearDischarge { dischargeActive = false }

        var commands: [String] = []
        if decision.command != .none, decision.command != lastAppliedCommand {
            commands.append(contentsOf: smcCommands(for: decision.command))
        }
        if let led = decision.ledCommand, led != lastAppliedLED {
            commands.append(led)
        }
        guard !commands.isEmpty else { return }

        let targetCommand = decision.command
        let targetLED = decision.ledCommand
        runPrivilegedCommands(commands, allowPrompt: allowPrompt) { [weak self] ok in
            guard let self else { return }
            if ok {
                if targetCommand != .none { self.lastAppliedCommand = targetCommand }
                if let targetLED { self.lastAppliedLED = targetLED }
            }
        }
    }

    private func smcCommands(for command: BatteryHardwareCommand) -> [String] {
        switch command {
        case .none:
            return []
        case .allowCharging:
            var list: [String] = []
            if snapshot.smcProbe.supportsForceDischarge {
                list.append("smc adapter enable")
            }
            if snapshot.smcProbe.supportsChargePause {
                list.append("smc charge resume")
            }
            return list
        case .pauseCharging:
            var list: [String] = []
            if snapshot.smcProbe.supportsForceDischarge && snapshot.smcProbe.isAdapterInhibited {
                list.append("smc adapter enable")
            }
            list.append("smc charge pause")
            return list
        case .cutAdapter:
            return ["smc adapter disable"]
        case let .setBCLM(limit):
            return ["smc bclm \(limit)"]
        case .restoreNormal:
            return ["smc reset"]
        }
    }

    private func runPrivilegedCommands(
        _ commands: [String],
        allowPrompt: Bool,
        completion: (@MainActor (Bool) -> Void)? = nil
    ) {
        guard !commands.isEmpty else { return }
        if !allowPrompt && !PrivilegedEnergySession.shared.isAuthorized {
            return
        }
        isAuthorizing = true
        lastError = nil
        Task {
            let result: PrivilegedEnergySession.BatteryHelperOutcome = await Task.detached(priority: .userInitiated) {
                var lastOutcome: PrivilegedEnergySession.BatteryHelperOutcome = .ok("")
                for command in commands {
                    let outcome = allowPrompt
                        ? PrivilegedEnergySession.shared.applyBatterySMC(command)
                        : PrivilegedEnergySession.shared.applyBatterySMCIfAuthorized(command)
                    lastOutcome = outcome
                    if case .ok = outcome {
                        continue
                    } else {
                        break
                    }
                }
                return lastOutcome
            }.value

            isAuthorizing = false
            isHelperAuthorized = PrivilegedEnergySession.shared.isAuthorized

            switch result {
            case .ok:
                let updated = BatteryService.snapshot()
                snapshot = updated
                recordSample(from: updated)
                completion?(true)
            case .cancelled:
                // 用户点取消授权时回退刚开启的临时开关，不显示吓人的报错。
                if !isHelperAuthorized {
                    if settings.limitEnabled && lastAppliedCommand == nil {
                        settings.limitEnabled = false
                        settings.save()
                        phase = .inactive
                    }
                    topUpActive = false
                    dischargeActive = false
                }
                lastNotice = L("battery.notice.authCancelled")
                completion?(false)
            case .failed:
                lastError = L("battery.error.smcFailed")
                completion?(false)
            }
        }
    }

    private func recordSample(from snap: BatteryDetailedSnapshot) {
        guard snap.isPresent else { return }
        history.append(
            BatteryTelemetrySample(
                capturedAt: snap.capturedAt,
                percent: snap.currentPercent,
                batteryPowerWatts: snap.batteryPowerWatts,
                systemPowerWatts: snap.systemPowerWatts,
                temperatureCelsius: snap.primaryTemperatureCelsius
            )
        )
        if history.count > Self.historyLimit {
            history.removeFirst(history.count - Self.historyLimit)
        }
    }
}
