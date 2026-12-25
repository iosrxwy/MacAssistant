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

        // 2. 高温保护（仅在接通外部电源或适配器被软件切断，且启用限制或 Top Up 时生效，带 3°C 回差）
        if settings.heatProtectionEnabled,
           (settings.limitEnabled || topUpActive),
           (snapshot.externalConnected || probe.isAdapterInhibited),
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
                    // CHIE 只能通过切断适配器强制放电；高温下绝不切适配器强放电，避免加剧发热。
                    command = .allowCharging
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
                command: probe.hasActiveHardwareLimit ? .restoreNormal : .none,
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

    /// 校验当前 SMC 实际硬件状态是否已经满足目标指令，防止固件/休眠重置后仅靠本地缓存漏写。
    public static func hardwareMatches(
        command: BatteryHardwareCommand,
        probe: BatterySMCProbe
    ) -> Bool {
        switch command {
        case .none:
            return true
        case .allowCharging:
            guard probe.smcAccessible else { return false }
            let chargeAllowed = !probe.supportsChargePause || !probe.isChargeInhibited
            let adapterAllowed = !probe.supportsForceDischarge || !probe.isAdapterInhibited
            return chargeAllowed && adapterAllowed
        case .pauseCharging:
            guard probe.smcAccessible else { return false }
            let adapterAllowed = !probe.supportsForceDischarge || !probe.isAdapterInhibited
            return probe.isChargeInhibited && adapterAllowed
        case .cutAdapter:
            guard probe.smcAccessible else { return false }
            return probe.isAdapterInhibited
        case let .setBCLM(target):
            guard probe.smcAccessible else { return false }
            return probe.hasBCLM && probe.bclmValue == target
        case .restoreNormal:
            guard probe.smcAccessible else { return false }
            return !probe.hasActiveHardwareLimit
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
    @Published public private(set) var hasLoadedSnapshot = false
    @Published public private(set) var settings: BatteryChargeSettings
    @Published public private(set) var phase: BatteryChargePhase = .inactive
    @Published public private(set) var topUpActive = false
    @Published public private(set) var dischargeActive = false
    @Published public private(set) var isAuthorizing = false
    @Published public private(set) var isHelperAuthorized = false
    @Published public private(set) var isDaemonInstalled = false
    @Published public var needsStartupAuthPrompt = false
    @Published public private(set) var lastNotice: String?
    @Published public private(set) var lastError: String?
    @Published public private(set) var history: [BatteryTelemetrySample] = []

    private enum PrivilegedActionKind {
        case enableLimit(previousEnabled: Bool)
        case disableLimit(previousEnabled: Bool, previousTopUp: Bool, previousDischarge: Bool)
        case changeLimit(previousLimit: Int)
        case topUp(previousTopUp: Bool, previousDischarge: Bool)
        case discharge(previousDischarge: Bool, previousTopUp: Bool)
        case magsafeLED(previousMode: BatteryMagSafeLEDMode)
        case authorize
        case reset
        case policyEvaluation

        var isBackgroundPolicy: Bool {
            if case .policyEvaluation = self { return true }
            return false
        }
    }

    private struct PrivilegedBatch {
        let commands: [String]
        let allowPrompt: Bool
        let prompt: String?
        let action: PrivilegedActionKind
        let completion: (@MainActor (PrivilegedEnergySession.BatteryHelperOutcome) -> Void)?
    }

    private static let historyLimit = 45
    private var monitorTask: Task<Void, Never>?
    private var refreshTask: Task<Void, Never>?
    private var pendingRefresh = false
    private var privilegedQueue: [PrivilegedBatch] = []
    private var privilegedWorkerTask: Task<Void, Never>?
    private var viewVisibleCount = 0
    private var lastAppliedCommand: BatteryHardwareCommand?
    private var lastAppliedLED: String?
    private var lastExternalConnected: Bool?
    private var consecutiveFailureCount = 0
    private var retryNotBefore: Date?
    private var sleepObserver: NSObjectProtocol?
    private var wakeObserver: NSObjectProtocol?
    private var installed = false
    private var hasEvaluatedStartupAuthPrompt = false

    private init() {
        settings = BatteryChargeSettings.load()
        snapshot = BatteryDetailedSnapshot()
        isHelperAuthorized = PrivilegedEnergySession.shared.isAuthorized
        isDaemonInstalled = PrivilegedEnergySession.shared.isDaemonInstalled
        refresh()
    }

    public func install() {
        guard !installed else { return }
        installed = true

        let workspaceCenter = NSWorkspace.shared.notificationCenter
        // 休眠前必须同步执行适配器恢复，因此使用 queue: nil 直接在通知投递线程同步回调。
        sleepObserver = workspaceCenter.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            if Thread.isMainThread {
                MainActor.assumeIsolated {
                    self?.handleWillSleep()
                }
            } else {
                DispatchQueue.main.sync {
                    MainActor.assumeIsolated {
                        self?.handleWillSleep()
                    }
                }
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

        Task { [weak self] in
            await Task.detached(priority: .utility) {
                _ = PrivilegedEnergySession.shared.connectToDaemonIfAvailable()
            }.value
            guard let self else { return }
            self.isDaemonInstalled = PrivilegedEnergySession.shared.isDaemonInstalled
            self.isHelperAuthorized = PrivilegedEnergySession.shared.isAuthorized
            if self.isHelperAuthorized {
                self.needsStartupAuthPrompt = false
            }
            if self.settings.limitEnabled {
                self.refresh()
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
        refreshTask?.cancel()
        refreshTask = nil
        privilegedWorkerTask?.cancel()
        privilegedWorkerTask = nil
        privilegedQueue.removeAll()
        if let sleepObserver { NSWorkspace.shared.notificationCenter.removeObserver(sleepObserver) }
        if let wakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver) }
        sleepObserver = nil
        wakeObserver = nil

        if PrivilegedEnergySession.shared.isAuthorized {
            let backend = snapshot.smcProbe.backend
            let isSoftwareEnforcedBackend = (backend == .chte || backend == .ch0bc || backend == .chieCycle)
            if isSoftwareEnforcedBackend || settings.restoreOnQuit || dischargeActive {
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
        if refreshTask != nil {
            pendingRefresh = true
            return
        }
        refreshTask = Task { [weak self] in
            await self?.runRefreshLoop()
        }
    }

    private func refreshAsync() async {
        if let existing = refreshTask {
            pendingRefresh = true
            await existing.value
            return
        }
        let task = Task<Void, Never> { [weak self] in
            await self?.runRefreshLoop()
        }
        refreshTask = task
        await task.value
    }

    private func runRefreshLoop() async {
        defer { refreshTask = nil }
        while !Task.isCancelled {
            pendingRefresh = false
            let latest = await Task.detached(priority: .utility) {
                if !PrivilegedEnergySession.shared.isAuthorized {
                    _ = PrivilegedEnergySession.shared.connectToDaemonIfAvailable()
                }
                return BatteryService.snapshot()
            }.value
            guard !Task.isCancelled else { break }
            applyRefreshedSnapshot(latest)
            if !pendingRefresh { break }
        }
    }

    private func applyRefreshedSnapshot(_ latest: BatteryDetailedSnapshot) {
        if let previousExternal = lastExternalConnected, previousExternal != latest.externalConnected {
            lastAppliedCommand = nil
            lastAppliedLED = nil
            consecutiveFailureCount = 0
            retryNotBefore = nil
        }
        lastExternalConnected = latest.externalConnected

        snapshot = latest
        hasLoadedSnapshot = true
        isDaemonInstalled = PrivilegedEnergySession.shared.isDaemonInstalled
        isHelperAuthorized = PrivilegedEnergySession.shared.isAuthorized
        if !hasEvaluatedStartupAuthPrompt {
            hasEvaluatedStartupAuthPrompt = true
            if settings.limitEnabled
                && latest.isPresent
                && latest.smcProbe.canControlCharging
                && !isHelperAuthorized {
                needsStartupAuthPrompt = true
            }
        }
        if isHelperAuthorized || !settings.limitEnabled {
            needsStartupAuthPrompt = false
        }
        recordSample(from: latest)
        if needsBackgroundMonitoring, isHelperAuthorized {
            evaluateAndApply(allowPrompt: false)
        } else if !settings.limitEnabled && !dischargeActive && !topUpActive {
            if isHelperAuthorized, latest.smcProbe.hasActiveHardwareLimit {
                evaluateAndApply(allowPrompt: false)
            } else {
                phase = .inactive
            }
        }
    }

    // MARK: 用户操作

    public func dismissStartupAuthPrompt() {
        needsStartupAuthPrompt = false
    }

    public func uninstallBackgroundService() {
        guard !isAuthorizing else { return }
        lastError = nil
        lastNotice = nil
        isAuthorizing = true
        let prompt = L("battery.auth.once")
        Task { [weak self] in
            let outcome = await Task.detached(priority: .userInitiated) {
                let result = PrivilegedEnergySession.shared.uninstallDaemon(prompt: prompt)
                if case .cancelled = result {
                    _ = PrivilegedEnergySession.shared.connectToDaemonIfAvailable()
                }
                return result
            }.value
            guard let self else { return }
            self.isAuthorizing = false
            self.isDaemonInstalled = PrivilegedEnergySession.shared.isDaemonInstalled
            self.isHelperAuthorized = PrivilegedEnergySession.shared.isAuthorized
            switch outcome {
            case .ok:
                self.settings.limitEnabled = false
                self.settings.save()
                self.topUpActive = false
                self.dischargeActive = false
                self.phase = .inactive
                self.lastAppliedCommand = nil
                self.lastAppliedLED = nil
                self.needsStartupAuthPrompt = false
                self.lastNotice = L("battery.daemon.uninstalled")
                if self.viewVisibleCount == 0 && !self.needsBackgroundMonitoring {
                    self.monitorTask?.cancel()
                    self.monitorTask = nil
                }
                self.refresh()
            case .cancelled:
                self.lastNotice = L("battery.notice.authCancelled")
            case .failed:
                self.lastError = L("battery.daemon.uninstallFailed")
            }
        }
    }

    public func setLimitEnabled(_ enabled: Bool) {
        lastError = nil
        lastNotice = nil
        if enabled {
            guard snapshot.isPresent, snapshot.smcProbe.canControlCharging else {
                lastError = L("battery.error.unsupported")
                return
            }
            let previousEnabled = settings.limitEnabled
            settings.limitEnabled = true
            settings.save()
            lastAppliedCommand = nil
            let prompt = PrivilegedEnergySession.shared.isDaemonInstalled
                ? L("battery.auth.once")
                : L("battery.daemon.installPrompt")
            evaluateAndApply(
                allowPrompt: true,
                action: .enableLimit(previousEnabled: previousEnabled),
                prompt: prompt
            )
            ensureMonitorRunning()
        } else {
            let previousEnabled = settings.limitEnabled
            let previousTopUp = topUpActive
            let previousDischarge = dischargeActive
            settings.limitEnabled = false
            settings.save()
            needsStartupAuthPrompt = false
            topUpActive = false
            dischargeActive = false
            lastAppliedCommand = nil
            let hardwareLimited = snapshot.smcProbe.hasActiveHardwareLimit
            if PrivilegedEnergySession.shared.isAuthorized || hardwareLimited {
                consecutiveFailureCount = 0
                retryNotBefore = nil
                enqueuePrivilegedCommands(
                    ["smc reset"],
                    allowPrompt: hardwareLimited,
                    action: .disableLimit(
                        previousEnabled: previousEnabled,
                        previousTopUp: previousTopUp,
                        previousDischarge: previousDischarge
                    )
                ) { [weak self] outcome in
                    guard let self else { return }
                    if case .ok = outcome {
                        self.phase = .inactive
                        self.lastAppliedCommand = nil
                        self.lastAppliedLED = nil
                        self.lastNotice = L("battery.notice.restored")
                        if self.viewVisibleCount == 0 && !self.needsBackgroundMonitoring {
                            self.monitorTask?.cancel()
                            self.monitorTask = nil
                        }
                    }
                }
            } else {
                phase = .inactive
                if viewVisibleCount == 0 {
                    monitorTask?.cancel()
                    monitorTask = nil
                }
            }
        }
    }

    public func setChargeLimit(_ percent: Int) {
        let clamped = min(BatteryChargeSettings.maxChargeLimit, max(BatteryChargeSettings.minChargeLimit, percent))
        guard clamped != settings.chargeLimitPercent else { return }
        let previousLimit = settings.chargeLimitPercent
        settings.chargeLimitPercent = clamped
        settings.save()
        lastAppliedCommand = nil
        if settings.limitEnabled {
            evaluateAndApply(
                allowPrompt: true,
                action: .changeLimit(previousLimit: previousLimit)
            )
        }
    }

    public func setSailingMode(enabled: Bool? = nil, delta: Int? = nil) {
        if let enabled { settings.sailingModeEnabled = enabled }
        if let delta {
            settings.sailingDeltaPercent = min(BatteryChargeSettings.maxSailingDelta, max(BatteryChargeSettings.minSailingDelta, delta))
        }
        settings.save()
        lastAppliedCommand = nil
        consecutiveFailureCount = 0
        retryNotBefore = nil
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
        consecutiveFailureCount = 0
        retryNotBefore = nil
        if settings.limitEnabled || topUpActive {
            evaluateAndApply(allowPrompt: false)
        }
    }

    public func setRestoreOnQuit(_ restore: Bool) {
        settings.restoreOnQuit = restore
        settings.save()
    }

    public func setMagSafeLEDMode(_ mode: BatteryMagSafeLEDMode) {
        let previousMode = settings.magsafeLEDMode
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
        consecutiveFailureCount = 0
        retryNotBefore = nil
        enqueuePrivilegedCommands(
            [cmd],
            allowPrompt: true,
            action: .magsafeLED(previousMode: previousMode)
        ) { [weak self] outcome in
            if case .ok = outcome {
                self?.lastAppliedLED = cmd
            }
        }
    }

    public func toggleTopUp() {
        lastError = nil
        lastNotice = nil
        if topUpActive {
            let previousTopUp = topUpActive
            let previousDischarge = dischargeActive
            topUpActive = false
            lastAppliedCommand = nil
            evaluateAndApply(
                allowPrompt: false,
                action: .topUp(previousTopUp: previousTopUp, previousDischarge: previousDischarge)
            )
            return
        }
        let previousTopUp = topUpActive
        let previousDischarge = dischargeActive
        dischargeActive = false
        topUpActive = true
        lastAppliedCommand = nil
        evaluateAndApply(
            allowPrompt: true,
            action: .topUp(previousTopUp: previousTopUp, previousDischarge: previousDischarge)
        )
        ensureMonitorRunning()
    }

    public func toggleDischarge() {
        lastError = nil
        lastNotice = nil
        if dischargeActive {
            let previousDischarge = dischargeActive
            let previousTopUp = topUpActive
            dischargeActive = false
            lastAppliedCommand = nil
            if settings.limitEnabled {
                evaluateAndApply(
                    allowPrompt: snapshot.smcProbe.isAdapterInhibited,
                    action: .discharge(previousDischarge: previousDischarge, previousTopUp: previousTopUp)
                )
            } else if PrivilegedEnergySession.shared.isAuthorized || snapshot.smcProbe.isAdapterInhibited {
                consecutiveFailureCount = 0
                retryNotBefore = nil
                enqueuePrivilegedCommands(
                    ["smc adapter enable"],
                    allowPrompt: snapshot.smcProbe.isAdapterInhibited,
                    action: .discharge(previousDischarge: previousDischarge, previousTopUp: previousTopUp)
                ) { [weak self] outcome in
                    if case .ok = outcome {
                        self?.phase = .inactive
                        self?.lastAppliedCommand = nil
                    }
                }
            } else {
                phase = .inactive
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
        let previousDischarge = dischargeActive
        let previousTopUp = topUpActive
        topUpActive = false
        dischargeActive = true
        lastAppliedCommand = nil
        evaluateAndApply(
            allowPrompt: true,
            action: .discharge(previousDischarge: previousDischarge, previousTopUp: previousTopUp)
        )
        ensureMonitorRunning()
    }

    public func authorizeHelper() {
        lastError = nil
        lastNotice = nil
        consecutiveFailureCount = 0
        retryNotBefore = nil
        let prompt = PrivilegedEnergySession.shared.isDaemonInstalled
            ? L("battery.auth.once")
            : L("battery.daemon.installPrompt")
        enqueuePrivilegedCommands(["smc probe"], allowPrompt: true, prompt: prompt, action: .authorize) { [weak self] outcome in
            guard let self else { return }
            if case .ok = outcome {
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
        consecutiveFailureCount = 0
        retryNotBefore = nil
        enqueuePrivilegedCommands(["smc reset"], allowPrompt: true, action: .reset) { [weak self] outcome in
            guard let self else { return }
            if case .ok = outcome {
                self.settings.limitEnabled = false
                self.settings.magsafeLEDMode = .auto
                self.settings.save()
                self.topUpActive = false
                self.dischargeActive = false
                self.phase = .inactive
                self.lastAppliedCommand = nil
                self.lastAppliedLED = nil
                self.lastNotice = L("battery.notice.restored")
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

    nonisolated static func failureBackoffSeconds(forFailureCount count: Int) -> TimeInterval {
        guard count > 0 else { return 0 }
        let exponent = Double(min(count - 1, 6))
        return min(300, 5 * pow(2, exponent))
    }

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
                await self?.refreshAsync()
            }
        }
    }

    private func handleWillSleep() {
        // 休眠前务必同步恢复被切断的适配器供电，避免合盖后意外把电池耗干。
        if PrivilegedEnergySession.shared.isAuthorized,
           (dischargeActive || lastAppliedCommand == .cutAdapter || snapshot.smcProbe.isAdapterInhibited) {
            _ = PrivilegedEnergySession.shared.applyBatterySMCIfAuthorized("smc adapter enable")
            lastAppliedCommand = nil
        }
    }

    private func handleDidWake() {
        lastAppliedCommand = nil
        lastAppliedLED = nil
        consecutiveFailureCount = 0
        retryNotBefore = nil
        refresh()
    }

    private func evaluateAndApply(
        allowPrompt: Bool,
        action: PrivilegedActionKind = .policyEvaluation,
        prompt: String? = nil
    ) {
        let decision = BatteryChargePolicy.evaluate(
            snapshot: snapshot,
            settings: settings,
            previousPhase: phase,
            topUpActive: topUpActive,
            dischargeActive: dischargeActive
        )

        var commands: [String] = []
        let needsCommand: Bool
        if decision.command == .none {
            needsCommand = false
        } else if snapshot.smcProbe.smcAccessible {
            needsCommand = !BatteryChargePolicy.hardwareMatches(command: decision.command, probe: snapshot.smcProbe)
        } else {
            needsCommand = decision.command != lastAppliedCommand
        }
        if needsCommand {
            commands.append(contentsOf: smcCommands(for: decision.command))
        }

        let needsLED = decision.ledCommand != nil && decision.ledCommand != lastAppliedLED
        if needsLED, let led = decision.ledCommand {
            commands.append(led)
        }

        // 用户主动开启限制但当前硬件恰好已满足指令（例如 50% 开启 80% 上限）时，仍先完成一次授权探针。
        let needsBootstrapAuth = allowPrompt
            && !PrivilegedEnergySession.shared.isAuthorized
            && commands.isEmpty
            && decision.command != .none
        if needsBootstrapAuth {
            commands.append("smc probe")
        }

        guard !commands.isEmpty else {
            phase = decision.phase
            if decision.clearTopUp { topUpActive = false }
            if decision.clearDischarge { dischargeActive = false }
            if decision.command != .none { lastAppliedCommand = decision.command }
            return
        }

        if !allowPrompt {
            if let retryNotBefore, Date() < retryNotBefore {
                return
            }
        } else {
            consecutiveFailureCount = 0
            retryNotBefore = nil
        }

        let targetCommand = decision.command
        let targetLED = needsLED ? decision.ledCommand : nil
        enqueuePrivilegedCommands(commands, allowPrompt: allowPrompt, prompt: prompt, action: action) { [weak self] outcome in
            guard let self else { return }
            guard case .ok = outcome else { return }
            self.phase = decision.phase
            if decision.clearTopUp { self.topUpActive = false }
            if decision.clearDischarge { self.dischargeActive = false }
            if targetCommand != .none {
                self.lastAppliedCommand = targetCommand
                if !needsBootstrapAuth,
                   self.snapshot.smcProbe.smcAccessible,
                   !BatteryChargePolicy.hardwareMatches(command: targetCommand, probe: self.snapshot.smcProbe) {
                    self.recordFailureBackoff()
                }
            }
            if let targetLED { self.lastAppliedLED = targetLED }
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

    private func enqueuePrivilegedCommands(
        _ commands: [String],
        allowPrompt: Bool,
        prompt: String? = nil,
        action: PrivilegedActionKind,
        completion: (@MainActor (PrivilegedEnergySession.BatteryHelperOutcome) -> Void)? = nil
    ) {
        guard !commands.isEmpty else { return }
        if !allowPrompt && !PrivilegedEnergySession.shared.isAuthorized {
            return
        }
        // 避免后台 2 秒巡检在已有写入队列时无限堆积重复批次。
        if action.isBackgroundPolicy && !allowPrompt {
            if privilegedWorkerTask != nil || privilegedQueue.contains(where: { $0.action.isBackgroundPolicy }) {
                return
            }
        }
        privilegedQueue.append(
            PrivilegedBatch(
                commands: commands,
                allowPrompt: allowPrompt,
                prompt: prompt,
                action: action,
                completion: completion
            )
        )
        startPrivilegedWorkerIfNeeded()
    }

    private func startPrivilegedWorkerIfNeeded() {
        guard privilegedWorkerTask == nil else { return }
        privilegedWorkerTask = Task { [weak self] in
            await self?.drainPrivilegedQueue()
        }
    }

    private func drainPrivilegedQueue() async {
        defer {
            isAuthorizing = false
            privilegedWorkerTask = nil
        }
        while !Task.isCancelled, !privilegedQueue.isEmpty {
            let batch = privilegedQueue.removeFirst()
            if !batch.allowPrompt && !PrivilegedEnergySession.shared.isAuthorized {
                continue
            }
            isAuthorizing = true
            lastError = nil

            let commands = batch.commands
            let allowPrompt = batch.allowPrompt
            let prompt = batch.prompt
            let (result, updatedSnapshot): (PrivilegedEnergySession.BatteryHelperOutcome, BatteryDetailedSnapshot?) =
                await Task.detached(priority: .userInitiated) {
                    var lastOutcome: PrivilegedEnergySession.BatteryHelperOutcome = .ok("")
                    for command in commands {
                        let outcome = allowPrompt
                            ? PrivilegedEnergySession.shared.applyBatterySMC(command, prompt: prompt)
                            : PrivilegedEnergySession.shared.applyBatterySMCIfAuthorized(command)
                        lastOutcome = outcome
                        if case .ok = outcome {
                            continue
                        } else {
                            break
                        }
                    }
                    if case .ok = lastOutcome {
                        return (lastOutcome, BatteryService.snapshot())
                    }
                    return (lastOutcome, nil)
                }.value

            guard !Task.isCancelled else { break }
            isDaemonInstalled = PrivilegedEnergySession.shared.isDaemonInstalled
            isHelperAuthorized = PrivilegedEnergySession.shared.isAuthorized
            if isHelperAuthorized || !settings.limitEnabled {
                needsStartupAuthPrompt = false
            }

            switch result {
            case .ok:
                consecutiveFailureCount = 0
                retryNotBefore = nil
                if let updatedSnapshot {
                    lastExternalConnected = updatedSnapshot.externalConnected
                    snapshot = updatedSnapshot
                    hasLoadedSnapshot = true
                    recordSample(from: updatedSnapshot)
                }
                batch.completion?(result)
            case .cancelled:
                rollbackCancelledAction(batch.action)
                lastNotice = L("battery.notice.authCancelled")
                batch.completion?(result)
            case .failed:
                recordFailureBackoff()
                lastError = L("battery.error.smcFailed")
                batch.completion?(result)
            }
        }
    }

    private func recordFailureBackoff() {
        consecutiveFailureCount += 1
        let delay = Self.failureBackoffSeconds(forFailureCount: consecutiveFailureCount)
        retryNotBefore = Date().addingTimeInterval(delay)
    }

    private func rollbackCancelledAction(_ action: PrivilegedActionKind) {
        switch action {
        case let .enableLimit(previousEnabled):
            settings.limitEnabled = previousEnabled
            settings.save()
            if !previousEnabled {
                phase = .inactive
            }
        case let .disableLimit(previousEnabled, previousTopUp, previousDischarge):
            settings.limitEnabled = previousEnabled
            settings.save()
            topUpActive = previousTopUp
            dischargeActive = previousDischarge
        case let .changeLimit(previousLimit):
            settings.chargeLimitPercent = previousLimit
            settings.save()
        case let .topUp(previousTopUp, previousDischarge):
            topUpActive = previousTopUp
            dischargeActive = previousDischarge
        case let .discharge(previousDischarge, previousTopUp):
            dischargeActive = previousDischarge
            topUpActive = previousTopUp
        case let .magsafeLED(previousMode):
            settings.magsafeLEDMode = previousMode
            settings.save()
        case .authorize, .reset, .policyEvaluation:
            break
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
