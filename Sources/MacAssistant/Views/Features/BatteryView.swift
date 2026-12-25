import AppKit
import MacAssistantKit
import SwiftUI

struct BatteryView: View {
    @ObservedObject private var controller = BatteryChargeController.shared
    @State private var copiedDiagnostics = false
    @State private var sliderValue: Double = 80
    @State private var isDraggingSlider = false
    @State private var showUninstallDaemonConfirm = false

    private var snap: BatteryDetailedSnapshot { controller.snapshot }
    private var settings: BatteryChargeSettings { controller.settings }
    private var probe: BatterySMCProbe { snap.smcProbe }

    private let presets = [60, 70, 80, 85, 90]

    var body: some View {
        FeatureScaffold(
            title: SidebarItem.battery.title,
            subtitle: L("battery.subtitle")
        ) {
            if !controller.hasLoadedSnapshot {
                ProgressView()
                    .frame(maxWidth: .infinity, minHeight: 160)
            } else if !snap.isPresent {
                noBatteryCard
            } else {
                feedbackBanners
                chargeControlHeroCard
                protectionAndAutomationCard
                powerFlowCard
                healthAndCapacityCard
                detailsGrid
            }
        } trailing: {
            HStack(spacing: 8) {
                Button {
                    copyToClipboard(snap.diagnosticsReport())
                    copiedDiagnostics = true
                    Task {
                        try? await Task.sleep(nanoseconds: 1_800_000_000)
                        copiedDiagnostics = false
                    }
                } label: {
                    Label(
                        copiedDiagnostics ? L("battery.copied") : L("battery.copyDiagnostics"),
                        systemImage: copiedDiagnostics ? "checkmark" : "doc.on.doc"
                    )
                }
                .disabled(!snap.isPresent)
                .softActionButtonStyle(.secondary)

                Button {
                    controller.refresh()
                } label: {
                    Label(L("dashboard.refresh"), systemImage: "arrow.clockwise")
                }
                .softActionButtonStyle(.secondary)
            }
        }
        .onAppear {
            sliderValue = Double(settings.chargeLimitPercent)
            controller.registerViewVisible()
        }
        .onDisappear {
            controller.unregisterViewVisible()
        }
        .onChange(of: settings.chargeLimitPercent) { newVal in
            if !isDraggingSlider {
                sliderValue = Double(newVal)
            }
        }
        .alert(
            L("battery.daemon.uninstall.title"),
            isPresented: $showUninstallDaemonConfirm
        ) {
            Button(L("battery.daemon.uninstall"), role: .destructive) {
                controller.uninstallBackgroundService()
            }
            Button(L("common.cancel"), role: .cancel) {}
        } message: {
            Text(L("battery.daemon.uninstall.message"))
        }
    }

    // MARK: - 无电池提示（Mac mini / Mac Studio / iMac）

    private var noBatteryCard: some View {
        Card {
            HStack(spacing: 14) {
                Image(systemName: "bolt.slash.fill")
                    .font(.system(size: 32))
                    .foregroundStyle(.secondary)
                    .frame(width: 44, height: 44)
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("battery.absent.title"))
                        .font(.headline)
                    Text(L("battery.absent.detail"))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
            }
        }
    }

    // MARK: - 状态提示条

    @ViewBuilder
    private var feedbackBanners: some View {
        if settings.limitEnabled && probe.canControlCharging && !controller.isHelperAuthorized && !controller.isAuthorizing {
            NoticeBanner(
                text: L("battery.auth.banner.activeLimit", settings.chargeLimitPercent),
                icon: "exclamationmark.shield.fill",
                tint: .orange
            ) {
                Button(L("battery.auth.button")) {
                    controller.authorizeHelper()
                }
                .softActionButtonStyle(.prominent)
                .controlSize(.small)
            }
        }
        if let error = controller.lastError, !error.isEmpty {
            NoticeBanner(text: error, icon: "exclamationmark.triangle.fill", tint: .orange)
        }
        if let notice = controller.lastNotice, !notice.isEmpty {
            NoticeBanner(text: notice, icon: "info.circle.fill", tint: .appAccent)
        }
    }

    // MARK: - 1. 充电限制与主仪表盘卡片（参考 AlDente）

    private var chargeControlHeroCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .center, spacing: 20) {
                    BatteryRingGauge(
                        percent: snap.currentPercent,
                        limitPercent: settings.limitEnabled ? Int(sliderValue.rounded()) : nil,
                        isCharging: snap.isCharging,
                        isDischarging: controller.dischargeActive || probe.isAdapterInhibited,
                        isHeatProtected: controller.phase == .heatProtected,
                        tint: primaryGaugeTint
                    )
                    .frame(width: 116, height: 116)

                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            Text(primaryStateTitle)
                                .font(.title2.bold())
                            phaseBadge
                        }

                        HStack(spacing: 14) {
                            if let temp = snap.primaryTemperatureCelsius {
                                Label(String(format: "%.1f °C", temp), systemImage: "thermometer.medium")
                                    .foregroundStyle(temp >= Double(settings.maxTemperatureCelsius) ? .orange : .secondary)
                            }
                            if let health = snap.healthPercent {
                                Label(L("battery.metric.healthShort", health), systemImage: "heart")
                                    .foregroundStyle(health < 80 ? .orange : .secondary)
                            }
                            if let cycles = snap.cycleCount {
                                Label(L("battery.metric.cyclesShort", cycles), systemImage: "arrow.triangle.2.circlepath")
                                    .foregroundStyle(.secondary)
                            }
                            if let remaining = remainingTimeText {
                                Label(remaining, systemImage: "clock")
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .font(.callout.monospacedDigit())

                        // 硬件控制后端与授权状态
                        HStack(spacing: 8) {
                            Image(systemName: probe.canControlCharging ? "cpu" : "exclamationmark.circle")
                                .font(.caption)
                                .foregroundStyle(probe.canControlCharging ? Color.secondary : Color.orange)
                            Text(probe.backend.label)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                            if probe.canControlCharging {
                                Text("·")
                                    .foregroundStyle(.tertiary)
                                if controller.isDaemonInstalled {
                                    Text(L("battery.daemon.active"))
                                        .font(.caption)
                                        .foregroundStyle(.green)
                                } else {
                                    Text(controller.isHelperAuthorized ? L("battery.auth.ready") : L("battery.auth.needed"))
                                        .font(.caption)
                                        .foregroundStyle(controller.isHelperAuthorized ? .green : .secondary)
                                }
                            }
                        }
                    }

                    Spacer(minLength: 8)

                    VStack(alignment: .trailing, spacing: 8) {
                        Toggle(isOn: Binding(
                            get: { settings.limitEnabled },
                            set: { controller.setLimitEnabled($0) }
                        )) {
                            Text(L("battery.limit.toggle"))
                                .font(.headline)
                        }
                        .toggleStyle(.switch)
                        .disabled(!probe.canControlCharging || controller.isAuthorizing)

                        if controller.isAuthorizing {
                            ProgressView()
                                .controlSize(.small)
                        } else if probe.canControlCharging {
                            HStack(spacing: 6) {
                                if !controller.isHelperAuthorized {
                                    Button(L("battery.auth.button")) {
                                        controller.authorizeHelper()
                                    }
                                    .softActionButtonStyle(.secondary)
                                    .controlSize(.small)
                                }
                                if controller.isDaemonInstalled {
                                    Button(L("battery.daemon.uninstall")) {
                                        showUninstallDaemonConfirm = true
                                    }
                                    .softActionButtonStyle(.secondary)
                                    .controlSize(.small)
                                }
                            }
                        }
                    }
                }

                Divider()

                // 充电上限滑块 + 快捷预设
                VStack(alignment: .leading, spacing: 10) {
                    let currentLimitInt = Int(sliderValue.rounded())
                    let lowerResume = max(
                        BatteryChargeSettings.minChargeLimit,
                        currentLimitInt - settings.effectiveSailingDelta(for: probe.backend)
                    )

                    HStack(alignment: .firstTextBaseline) {
                        Text(L("battery.limit.sliderTitle"))
                            .font(.subheadline.weight(.medium))
                        Spacer()
                        Text("\(currentLimitInt)%")
                            .font(.system(size: 20, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(settings.limitEnabled ? Color.appAccent : Color.secondary)
                    }

                    ChargeLimitSlider(
                        value: $sliderValue,
                        range: Double(BatteryChargeSettings.minChargeLimit)...Double(BatteryChargeSettings.maxChargeLimit),
                        sailingLowerValue: settings.limitEnabled ? Double(lowerResume) : nil,
                        tint: settings.limitEnabled ? Color.appAccent : Color.secondary,
                        isEnabled: probe.canControlCharging,
                        accessibilityLabel: L("battery.limit.sliderTitle"),
                        onEditingChanged: { editing in
                            isDraggingSlider = editing
                            if !editing {
                                controller.setChargeLimit(Int(sliderValue.rounded()))
                            }
                        }
                    )

                    HStack(spacing: 8) {
                        ForEach(presets, id: \.self) { value in
                            let selected = currentLimitInt == value
                            ChargePresetPill(
                                title: "\(value)%",
                                selected: selected,
                                active: settings.limitEnabled,
                                disabled: !probe.canControlCharging
                            ) {
                                sliderValue = Double(value)
                                controller.setChargeLimit(value)
                            }
                        }
                        Spacer()
                        if settings.limitEnabled {
                            Text(L("battery.limit.rangeNote", lowerResume, currentLimitInt))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                // AlDente 经典快捷操作栏
                HStack(spacing: 10) {
                    Button {
                        controller.toggleTopUp()
                    } label: {
                        Label(
                            controller.topUpActive ? L("battery.action.topUp.stop") : L("battery.action.topUp"),
                            systemImage: controller.topUpActive ? "bolt.circle.fill" : "bolt.circle"
                        )
                    }
                    .softActionButtonStyle(.prominent)
                    .disabled(!probe.canControlCharging || controller.isAuthorizing)

                    if probe.supportsForceDischarge {
                        Button {
                            controller.toggleDischarge()
                        } label: {
                            Label(
                                controller.dischargeActive ? L("battery.action.discharge.stop") : L("battery.action.discharge"),
                                systemImage: controller.dischargeActive ? "arrow.down.circle.fill" : "arrow.down.circle"
                            )
                        }
                        .softActionButtonStyle(controller.dischargeActive ? .destructive : .secondary)
                        .disabled(controller.isAuthorizing)
                    }

                    Button {
                        controller.resetSMCToDefaults()
                    } label: {
                        Label(L("battery.action.resetSMC"), systemImage: "arrow.counterclockwise")
                    }
                    .softActionButtonStyle(.secondary)
                    .disabled(!probe.canControlCharging || controller.isAuthorizing)

                    Spacer()

                    Button {
                        controller.openSystemBatterySettings()
                    } label: {
                        Label(L("battery.action.systemSettings"), systemImage: "gearshape")
                    }
                    .softActionButtonStyle(.secondary)
                }

                // 针对当前机型的硬件模式说明（特别是 M5 / macOS 26.4+ 原生上限与 CHIE 降级提示）
                backendNoticeBox
            }
        }
    }

    @ViewBuilder
    private var backendNoticeBox: some View {
        let tint: Color = (probe.backend == .chieCycle || probe.backend == .unsupported) ? .orange : .secondary
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: probe.backend == .chieCycle ? "info.circle.fill" : "shield.lefthalf.filled")
                .foregroundStyle(tint)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 3) {
                Text(probe.backend.detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if probe.supportsNativeChargeLimit {
                    Text(L("battery.nativeLimit.hint"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .insetSurfaceBackground(
            RoundedRectangle(cornerRadius: 8, style: .continuous),
            legacyFill: Color.primary.opacity(0.04),
            glassFill: AnyShapeStyle(Color.primary.opacity(0.06)),
            stroke: Color.primary.opacity(0.08)
        )
    }

    // MARK: - 2. AlDente 保护策略与自动化设置

    private var protectionAndAutomationCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 14) {
                Text(L("battery.protection.title"))
                    .font(.headline)

                // 航行模式（Sailing Mode）
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("battery.sailing.title"))
                            .font(.subheadline.weight(.medium))
                        Text(L("battery.sailing.detail"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if settings.sailingModeEnabled {
                        Stepper(
                            value: Binding(
                                get: { settings.sailingDeltaPercent },
                                set: { controller.setSailingMode(delta: $0) }
                            ),
                            in: BatteryChargeSettings.minSailingDelta...BatteryChargeSettings.maxSailingDelta
                        ) {
                            Text("-\(settings.sailingDeltaPercent)%")
                                .font(.callout.monospacedDigit())
                        }
                        .fixedSize()
                    }
                    Toggle("", isOn: Binding(
                        get: { settings.sailingModeEnabled },
                        set: { controller.setSailingMode(enabled: $0) }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                }

                Divider()

                // 高温保护（Heat Protection）
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("battery.heat.title"))
                            .font(.subheadline.weight(.medium))
                        Text(L("battery.heat.detail"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if settings.heatProtectionEnabled {
                        Stepper(
                            value: Binding(
                                get: { settings.maxTemperatureCelsius },
                                set: { controller.setHeatProtection(maxTemp: $0) }
                            ),
                            in: BatteryChargeSettings.minHeatTemp...BatteryChargeSettings.maxHeatTemp
                        ) {
                            Text("\(settings.maxTemperatureCelsius) °C")
                                .font(.callout.monospacedDigit())
                        }
                        .fixedSize()
                    }
                    Toggle("", isOn: Binding(
                        get: { settings.heatProtectionEnabled },
                        set: { controller.setHeatProtection(enabled: $0) }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                }

                if probe.hasACLC {
                    Divider()
                    // MagSafe LED 指示灯控制
                    HStack(alignment: .center, spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L("battery.led.title"))
                                .font(.subheadline.weight(.medium))
                            Text(L("battery.led.detail"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Picker("", selection: Binding(
                            get: { settings.magsafeLEDMode },
                            set: { controller.setMagSafeLEDMode($0) }
                        )) {
                            ForEach(BatteryMagSafeLEDMode.allCases) { mode in
                                Text(mode.label).tag(mode)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 150)
                    }
                }

                if probe.backend == .bclm {
                    Divider()

                    // 退出时恢复默认充电（仅 Intel 硬件 BCLM 支持退出后继续保持上限）
                    HStack(alignment: .center, spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L("battery.restoreOnQuit.title"))
                                .font(.subheadline.weight(.medium))
                            Text(L("battery.restoreOnQuit.detail"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Toggle("", isOn: Binding(
                            get: { settings.restoreOnQuit },
                            set: { controller.setRestoreOnQuit($0) }
                        ))
                        .labelsHidden()
                        .toggleStyle(.switch)
                    }
                }
            }
        }
    }

    // MARK: - 3. 实时功率流（Adapter -> System + Battery）

    private var powerFlowCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text(L("battery.powerFlow.title"))
                        .font(.headline)
                    Spacer()
                    if let v = snap.voltageVolts, let a = snap.amperageAmps {
                        Text(String(format: "%.2f V · %+.2f A", v, a))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                }

                HStack(spacing: 12) {
                    powerFlowNode(
                        icon: "powerplug.fill",
                        title: L("battery.powerFlow.adapter"),
                        value: formatWatts(snap.adapterInputWatts ?? (snap.externalConnected ? 0 : nil)),
                        subtitle: snap.adapter.ratedWatts.map { L("battery.powerFlow.rated", $0) }
                            ?? (snap.externalConnected ? L("battery.powerFlow.connected") : L("battery.powerFlow.unplugged")),
                        tint: snap.externalConnected ? .green : .secondary
                    )

                    Image(systemName: "arrow.right")
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.secondary)

                    powerFlowNode(
                        icon: "laptopcomputer",
                        title: L("battery.powerFlow.system"),
                        value: formatWatts(snap.systemPowerWatts),
                        subtitle: L("battery.powerFlow.systemDraw"),
                        tint: .blue
                    )

                    Image(systemName: batteryFlowArrow)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(batteryFlowTint)

                    powerFlowNode(
                        icon: "battery.100",
                        title: L("battery.powerFlow.battery"),
                        value: formatSignedWatts(snap.batteryPowerWatts),
                        subtitle: batteryPowerSubtitle,
                        tint: batteryFlowTint
                    )
                }

                if controller.history.count > 2 {
                    let sysSeries = controller.history.compactMap(\.systemPowerWatts)
                    if sysSeries.count > 2, let maxW = sysSeries.max(), maxW > 0 {
                        HStack(spacing: 8) {
                            Text(L("battery.powerFlow.trend"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            PowerSparkline(values: sysSeries, tint: .blue)
                            Text(String(format: "%.1f W", sysSeries.last ?? 0))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }

    private func powerFlowNode(icon: String, title: String, value: String, subtitle: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .foregroundStyle(tint)
                Text(title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
            }
            Text(value)
                .font(.title3.bold().monospacedDigit())
                .textSelection(.enabled)
            Text(subtitle)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .insetSurfaceBackground(
            RoundedRectangle(cornerRadius: 10, style: .continuous),
            legacyFill: Color.primary.opacity(0.04),
            glassFill: AnyShapeStyle(Color.primary.opacity(0.06)),
            stroke: tint.opacity(0.22)
        )
    }

    // MARK: - 4. 健康度与容量卡片

    private var healthAndCapacityCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text(L("battery.health.title"))
                        .font(.headline)
                    Spacer()
                    conditionBadge
                }

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 12) {
                    metricTile(
                        label: L("battery.health.maxCapacity"),
                        value: snap.healthPercent.map { "\($0)%" } ?? "—",
                        footnote: snap.rawHealthPercent.map { L("battery.health.rawRatio", $0) }
                    )
                    metricTile(
                        label: L("battery.health.cycles"),
                        value: snap.cycleCount.map { "\($0)" } ?? "—",
                        footnote: L("battery.health.ratedCycles", snap.ratedCycleCount)
                    )
                    metricTile(
                        label: L("battery.health.currentCap"),
                        value: snap.rawCurrentCapacityMah.map { "\($0) mAh" } ?? "—",
                        footnote: snap.nominalMaxCapacityMah.map { L("battery.health.nominalCap", $0) }
                    )
                    metricTile(
                        label: L("battery.health.designCap"),
                        value: snap.designCapacityMah.map { "\($0) mAh" } ?? "—",
                        footnote: snap.rawMaxCapacityMah.map { L("battery.health.rawMaxCap", $0) }
                    )
                }

                if let design = snap.designCapacityMah, design > 0,
                   let maxCap = snap.nominalMaxCapacityMah ?? snap.rawMaxCapacityMah {
                    let currentCap = snap.rawCurrentCapacityMah ?? Int(Double(maxCap) * Double(snap.currentPercent) / 100.0)
                    VStack(alignment: .leading, spacing: 6) {
                        BatteryCapacityBar(
                            current: currentCap,
                            fullMax: maxCap,
                            design: design
                        )
                        HStack {
                            Text(L("battery.health.barLegend", currentCap, maxCap, design))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            if let minSoc = snap.dailyMinSoc, let maxSoc = snap.dailyMaxSoc {
                                Text(L("battery.health.dailySoc", minSoc, maxSoc))
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - 5. 详细参数卡片网格

    private var detailsGrid: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 340), spacing: 14)], spacing: 14) {
            electricalAndCellsCard
            adapterAndPDCard
            thermalAndLifetimeCard
            hardwareIdentityCard
        }
    }

    private var electricalAndCellsCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                Label(L("battery.section.electrical"), systemImage: "waveform.path.ecg")
                    .font(.headline)

                paramRow(L("battery.param.voltage"), snap.voltageVolts.map { String(format: "%.3f V", $0) } ?? "—")
                paramRow(L("battery.param.amperage"), snap.amperageAmps.map { String(format: "%+.3f A (%+d mA)", $0, Int(($0 * 1000).rounded())) } ?? "—")
                paramRow(L("battery.param.power"), formatSignedWatts(snap.batteryPowerWatts))

                if !snap.cellVoltagesVolts.isEmpty {
                    Divider()
                    HStack {
                        Text(L("battery.param.cells"))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        if let delta = snap.cellImbalanceMillivolts {
                            Text(L("battery.param.cellDelta", delta))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(delta <= 30 ? .green : .orange)
                        }
                    }
                    HStack(spacing: 8) {
                        ForEach(Array(snap.cellVoltagesVolts.enumerated()), id: \.offset) { idx, volts in
                            VStack(spacing: 2) {
                                Text("Cell \(idx + 1)")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                Text(String(format: "%.3f V", volts))
                                    .font(.callout.weight(.semibold).monospacedDigit())
                            }
                            .padding(.vertical, 6)
                            .frame(maxWidth: .infinity)
                            .insetSurfaceBackground(
                                RoundedRectangle(cornerRadius: 8, style: .continuous),
                                legacyFill: Color.primary.opacity(0.04),
                                glassFill: AnyShapeStyle(Color.primary.opacity(0.06)),
                                stroke: Color.primary.opacity(0.08)
                            )
                        }
                    }
                }
            }
        }
    }

    private var adapterAndPDCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                Label(L("battery.section.adapter"), systemImage: "powerplug")
                    .font(.headline)

                if snap.adapter.hasDetails {
                    if let name = snap.adapter.name {
                        paramRow(L("battery.param.adapterName"), name)
                    }
                    if let mfg = snap.adapter.manufacturer {
                        paramRow(L("battery.param.manufacturer"), mfg)
                    }
                    if let watts = snap.adapter.ratedWatts {
                        let desc = snap.adapter.description.map { " (\($0))" } ?? ""
                        paramRow(L("battery.param.adapterRated"), "\(watts) W\(desc)")
                    }
                    if let v = snap.adapter.voltageVolts, let a = snap.adapter.currentAmps {
                        paramRow(L("battery.param.adapterNegotiated"), String(format: "%.1f V × %.2f A", v, a))
                    }
                    if let fw = snap.adapter.firmwareVersion {
                        paramRow(L("battery.param.firmware"), fw)
                    }
                    if !snap.adapter.usbPDProfiles.isEmpty {
                        Divider()
                        Text(L("battery.param.pdProfiles"))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 6)], spacing: 6) {
                            ForEach(snap.adapter.usbPDProfiles) { profile in
                                HStack(spacing: 4) {
                                    if profile.isActive {
                                        Circle().fill(Color.green).frame(width: 6, height: 6)
                                    }
                                    Text(String(format: "%.0fV / %.2fA", profile.voltageVolts, profile.maxCurrentAmps))
                                        .font(.caption.monospacedDigit())
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .frame(maxWidth: .infinity)
                                .insetSurfaceBackground(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous),
                                    legacyFill: profile.isActive ? Color.green.opacity(0.12) : Color.primary.opacity(0.04),
                                    glassFill: AnyShapeStyle(profile.isActive ? Color.green.opacity(0.18) : Color.primary.opacity(0.06)),
                                    stroke: profile.isActive ? Color.green.opacity(0.35) : Color.primary.opacity(0.08)
                                )
                            }
                        }
                    }
                } else {
                    Text(L("battery.adapter.unplugged"))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 8)
                }
            }
        }
    }

    private var thermalAndLifetimeCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                Label(L("battery.section.thermal"), systemImage: "thermometer.sun")
                    .font(.headline)

                paramRow(
                    L("battery.param.packTemp"),
                    snap.temperatureCelsius.map { String(format: "%.1f °C", $0) } ?? "—"
                )
                if let vt = snap.virtualTemperatureCelsius {
                    paramRow(L("battery.param.virtualTemp"), String(format: "%.1f °C", vt))
                }
                if !snap.sensorTemperaturesCelsius.isEmpty {
                    let list = snap.sensorTemperaturesCelsius
                        .map { String(format: "%.1f°C", $0) }
                        .joined(separator: " · ")
                    paramRow(L("battery.param.smcSensors"), list)
                }

                if snap.lifetime.hasAnyValue {
                    Divider()
                    if let hours = snap.lifetime.totalOperatingHours {
                        paramRow(L("battery.param.operatingTime"), L("battery.param.hoursValue", hours))
                    }
                    if let avg = snap.lifetime.averageTemperatureCelsius {
                        let range: String = {
                            if let minT = snap.lifetime.minTemperatureCelsius, let maxT = snap.lifetime.maxTemperatureCelsius {
                                return String(format: "%.1f °C (%d ~ %d °C)", avg, minT, maxT)
                            }
                            return String(format: "%.1f °C", avg)
                        }()
                        paramRow(L("battery.param.lifetimeTemp"), range)
                    }
                    if let minV = snap.lifetime.minPackVoltageVolts, let maxV = snap.lifetime.maxPackVoltageVolts {
                        paramRow(L("battery.param.lifetimeVoltage"), String(format: "%.2f ~ %.2f V", minV, maxV))
                    }
                    if let maxC = snap.lifetime.maxChargeCurrentAmps, let maxD = snap.lifetime.maxDischargeCurrentAmps {
                        paramRow(L("battery.param.peakCurrent"), String(format: "+%.2f A / -%.2f A", maxC, maxD))
                    }
                }
            }
        }
    }

    private var hardwareIdentityCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                Label(L("battery.section.hardware"), systemImage: "cpu.fill")
                    .font(.headline)

                paramRow(L("battery.param.manufacturer"), snap.manufacturer ?? "—")
                paramRow(L("battery.param.deviceName"), snap.deviceName ?? "—")
                paramRow(L("battery.param.serial"), snap.serial ?? "—")
                if let fw = snap.gasGaugeFirmware {
                    paramRow(L("battery.param.gasGaugeFw"), fw)
                }
                if let mfgDate = snap.manufactureDateText {
                    paramRow(L("battery.param.mfgDate"), mfgDate)
                }
                paramRow(L("battery.param.smcKeys"), smcKeySummary)
            }
        }
    }

    // MARK: - 小组件与格式辅助

    private func metricTile(label: String, value: String, footnote: String?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.title3.bold().monospacedDigit())
                .textSelection(.enabled)
            if let footnote, !footnote.isEmpty {
                Text(footnote)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .insetSurfaceBackground(
            RoundedRectangle(cornerRadius: 10, style: .continuous),
            legacyFill: Color.primary.opacity(0.04),
            glassFill: AnyShapeStyle(Color.primary.opacity(0.06)),
            stroke: Color.primary.opacity(0.08)
        )
    }

    private func paramRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(label)
                .font(.callout)
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text(value)
                .font(.callout.monospacedDigit())
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
    }

    private var phaseBadge: some View {
        let tint = phaseTint
        return HStack(spacing: 5) {
            Circle().fill(tint).frame(width: 7, height: 7)
            Text(controller.phase.label)
                .font(.caption.weight(.medium))
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 3)
        .insetSurfaceBackground(
            Capsule(),
            legacyFill: tint.opacity(0.12),
            glassFill: AnyShapeStyle(tint.opacity(0.20)),
            stroke: tint.opacity(0.35)
        )
        .foregroundStyle(tint)
    }

    private var conditionBadge: some View {
        let tint: Color = {
            switch snap.condition {
            case .normal: return .green
            case .fair: return .orange
            case .service: return .red
            case .unknown: return .secondary
            }
        }()
        return HStack(spacing: 5) {
            Circle().fill(tint).frame(width: 7, height: 7)
            Text(snap.condition.label)
                .font(.caption.weight(.medium))
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 3)
        .insetSurfaceBackground(
            Capsule(),
            legacyFill: tint.opacity(0.12),
            glassFill: AnyShapeStyle(tint.opacity(0.20)),
            stroke: tint.opacity(0.35)
        )
        .foregroundStyle(tint)
    }

    private var primaryStateTitle: String {
        if controller.phase == .heatProtected {
            return L("battery.state.heatProtected")
        }
        if controller.dischargeActive || probe.isAdapterInhibited {
            return L("battery.state.dischargingForced")
        }
        if probe.isChargeInhibited {
            return L("battery.state.pausedAtLimit")
        }
        if snap.isCharging {
            return L("battery.state.charging")
        }
        if snap.isFullyCharged {
            return L("battery.state.charged")
        }
        if snap.externalConnected {
            return L("battery.state.acPower")
        }
        return L("battery.state.discharging")
    }

    private var primaryGaugeTint: Color {
        if controller.phase == .heatProtected { return .orange }
        if controller.dischargeActive { return .orange }
        if snap.currentPercent < 20 { return .red }
        if controller.phase == .holdingAtLimit || controller.phase == .sailing || controller.phase == .adapterCycleHolding {
            return Color.appAccent
        }
        if snap.isCharging { return .green }
        return Color.appAccent
    }

    private var phaseTint: Color {
        switch controller.phase {
        case .inactive: return .secondary
        case .charging, .topUpCharging: return .green
        case .holdingAtLimit, .sailing, .adapterCycleHolding: return Color.appAccent
        case .forceDischarging, .heatProtected: return .orange
        }
    }

    private var remainingTimeText: String? {
        if let full = snap.timeToFullMinutes, let formatted = BatteryInfo.formatMinutes(full) {
            return L("battery.time.toFull", formatted)
        }
        if let empty = snap.timeToEmptyMinutes, let formatted = BatteryInfo.formatMinutes(empty) {
            return L("battery.time.toEmpty", formatted)
        }
        return nil
    }

    private var batteryFlowArrow: String {
        guard let w = snap.batteryPowerWatts else { return "minus" }
        if w > 0.3 { return "arrow.right" }
        if w < -0.3 { return "arrow.left" }
        return "equal"
    }

    private var batteryFlowTint: Color {
        guard let w = snap.batteryPowerWatts else { return .secondary }
        if w > 0.3 { return .green }
        if w < -0.3 { return .orange }
        return Color.appAccent
    }

    private var batteryPowerSubtitle: String {
        guard let w = snap.batteryPowerWatts else { return L("battery.powerFlow.idle") }
        if w > 0.3 { return L("battery.powerFlow.charging") }
        if w < -0.3 { return L("battery.powerFlow.discharging") }
        return L("battery.powerFlow.idle")
    }

    private var smcKeySummary: String {
        var keys: [String] = []
        if probe.hasBCLM { keys.append("BCLM") }
        if probe.hasCHTE { keys.append("CHTE") }
        if probe.hasCH0B { keys.append("CH0B") }
        if probe.hasCH0C { keys.append("CH0C") }
        if probe.hasCHIE { keys.append("CHIE") }
        if probe.hasCH0I { keys.append("CH0I") }
        if probe.hasACLC { keys.append("ACLC") }
        return keys.isEmpty ? "—" : keys.joined(separator: " · ")
    }

    private func formatWatts(_ watts: Double?) -> String {
        guard let watts else { return "—" }
        return String(format: "%.1f W", watts)
    }

    private func formatSignedWatts(_ watts: Double?) -> String {
        guard let watts else { return "—" }
        if abs(watts) < 0.05 { return "0.0 W" }
        return String(format: "%+.1f W", watts)
    }
}

// MARK: - 环形电量与上限标记表盘

private struct BatteryRingGauge: View {
    let percent: Int
    let limitPercent: Int?
    let isCharging: Bool
    let isDischarging: Bool
    let isHeatProtected: Bool
    let tint: Color

    private let lineWidth: CGFloat = 10

    var body: some View {
        GeometryReader { geo in
            let size = min(geo.size.width, geo.size.height)
            let inset = lineWidth / 2
            let radius = (size - lineWidth) / 2
            let clampedPercent = min(100, max(0, percent))
            let currentFraction = CGFloat(clampedPercent) / 100.0
            let clampedLimit = limitPercent.map { min(100, max(0, $0)) }
            let limitFraction = clampedLimit.map { CGFloat($0) / 100.0 }
            let primaryArcFraction: CGFloat = {
                if let limitFraction, currentFraction > limitFraction {
                    return limitFraction
                }
                return currentFraction
            }()
            let ringGradient = LinearGradient(
                colors: [tint.opacity(0.72), tint],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            ZStack {
                // 内环轻柔色晕，增强表盘层次
                Circle()
                    .fill(tint.opacity(0.045))
                    .padding(lineWidth + 2)

                // 底轨
                Circle()
                    .inset(by: inset)
                    .stroke(Color.primary.opacity(0.08), lineWidth: lineWidth)

                // 上限辅助区段：
                // - 电量高于上限（如 100% 放电至 80%）时，用柔和半透明弧段呈现超出上限的待放电部分
                // - 电量低于上限时，用极浅同色弧段标示允许充入的目标区间
                if let limitFraction {
                    if currentFraction > limitFraction {
                        Circle()
                            .inset(by: inset)
                            .trim(from: 0, to: currentFraction)
                            .stroke(
                                tint.opacity(0.24),
                                style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                            )
                            .rotationEffect(.degrees(-90))
                            .animation(.easeOut(duration: 0.35), value: clampedPercent)
                    } else if limitFraction > 0.001 {
                        Circle()
                            .inset(by: inset)
                            .trim(from: 0, to: limitFraction)
                            .stroke(
                                tint.opacity(0.14),
                                style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                            )
                            .rotationEffect(.degrees(-90))
                            .animation(.interactiveSpring(response: 0.25, dampingFraction: 0.88), value: clampedLimit)
                    }
                }

                // 主电量进度弧
                if primaryArcFraction > 0.001 {
                    Circle()
                        .inset(by: inset)
                        .trim(from: 0, to: primaryArcFraction)
                        .stroke(
                            ringGradient,
                            style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                        )
                        .rotationEffect(.degrees(-90))
                        .animation(.easeOut(duration: 0.35), value: clampedPercent)
                        .animation(.interactiveSpring(response: 0.25, dampingFraction: 0.88), value: clampedLimit)
                }

                // 充电上限圆点标记：内嵌于环轨中心，柔和白芯 + 主色描边，取代突兀黑线
                if let limitFraction {
                    let angle = Double(limitFraction) * 360.0 - 90.0
                    Circle()
                        .fill(Color.white)
                        .frame(width: 7.5, height: 7.5)
                        .overlay(
                            Circle()
                                .strokeBorder(tint.opacity(0.95), lineWidth: 1.75)
                        )
                        .shadow(color: Color.black.opacity(0.16), radius: 2, x: 0, y: 0.5)
                        .offset(x: radius)
                        .rotationEffect(.degrees(angle))
                        .animation(.interactiveSpring(response: 0.22, dampingFraction: 0.88), value: clampedLimit)
                }

                VStack(spacing: 2) {
                    if isHeatProtected {
                        Image(systemName: "flame.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    } else if isDischarging {
                        Image(systemName: "arrow.down")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(tint)
                    } else if isCharging {
                        Image(systemName: "bolt.fill")
                            .font(.caption)
                            .foregroundStyle(.green)
                    }
                    Text("\(clampedPercent)%")
                        .font(.system(size: 24, weight: .bold, design: .rounded).monospacedDigit())
                    if let clampedLimit {
                        Text("≤ \(clampedLimit)%")
                            .font(.system(size: 11, weight: .medium, design: .rounded).monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }
}

// MARK: - 现代胶囊充电上限滑块（去除 macOS step 滑块密集灰刻度）

private struct ChargeLimitSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    let sailingLowerValue: Double?
    let tint: Color
    let isEnabled: Bool
    let accessibilityLabel: String
    let onEditingChanged: (Bool) -> Void

    @State private var isDragging = false

    private let trackHeight: CGFloat = 6
    private let thumbSize: CGFloat = 18

    var body: some View {
        GeometryReader { geo in
            let span = max(1, range.upperBound - range.lowerBound)
            let thumbRadius = thumbSize / 2
            let trackWidth = max(1, geo.size.width - thumbSize)
            let normalized = min(1, max(0, (value - range.lowerBound) / span))
            let thumbX = thumbRadius + trackWidth * normalized

            ZStack(alignment: .leading) {
                // 底轨
                Capsule()
                    .fill(Color.primary.opacity(0.09))
                    .frame(width: trackWidth, height: trackHeight)
                    .offset(x: thumbRadius)

                // 已选上限填充轨
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [tint.opacity(0.68), tint],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: max(trackHeight, trackWidth * normalized), height: trackHeight)
                    .offset(x: thumbRadius)

                // 航行区间高亮段（例如 75% - 80%）
                if let sailingLowerValue, sailingLowerValue < value {
                    let lowerNorm = min(normalized, max(0, (sailingLowerValue - range.lowerBound) / span))
                    let lowerX = thumbRadius + trackWidth * lowerNorm
                    let bandWidth = max(3, thumbX - lowerX)
                    Capsule()
                        .fill(Color.white.opacity(0.35))
                        .frame(width: bandWidth, height: trackHeight - 2)
                        .offset(x: lowerX)
                }

                // 白色圆润滑块手柄
                Circle()
                    .fill(Color.white)
                    .frame(width: thumbSize, height: thumbSize)
                    .overlay(
                        Circle()
                            .strokeBorder(
                                isDragging ? tint.opacity(0.85) : Color.primary.opacity(0.14),
                                lineWidth: isDragging ? 1.5 : 0.75
                            )
                    )
                    .shadow(
                        color: Color.black.opacity(isDragging ? 0.22 : 0.15),
                        radius: isDragging ? 4 : 2.5,
                        x: 0,
                        y: 1
                    )
                    .scaleEffect(isDragging ? 1.08 : 1.0)
                    .position(x: thumbX, y: geo.size.height / 2)
                    .animation(.easeOut(duration: 0.14), value: isDragging)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { gesture in
                        guard isEnabled else { return }
                        if !isDragging {
                            isDragging = true
                            onEditingChanged(true)
                        }
                        let ratio = min(1, max(0, (gesture.location.x - thumbRadius) / trackWidth))
                        let stepped = (range.lowerBound + ratio * span).rounded()
                        if stepped != value {
                            value = stepped
                        }
                    }
                    .onEnded { _ in
                        guard isEnabled else { return }
                        isDragging = false
                        onEditingChanged(false)
                    }
            )
        }
        .frame(height: 24)
        .opacity(isEnabled ? 1 : 0.5)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityValue("\(Int(value.rounded()))%")
        .accessibilityAdjustableAction { direction in
            guard isEnabled else { return }
            switch direction {
            case .increment:
                value = min(range.upperBound, value + 1)
                onEditingChanged(false)
            case .decrement:
                value = max(range.lowerBound, value - 1)
                onEditingChanged(false)
            @unknown default:
                break
            }
        }
    }
}

// MARK: - 快捷预设胶囊按钮

private struct ChargePresetPill: View {
    let title: String
    let selected: Bool
    let active: Bool
    let disabled: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(selected ? .semibold : .medium).monospacedDigit())
                .foregroundStyle(foregroundColor)
                .padding(.horizontal, 11)
                .padding(.vertical, 4)
                .insetSurfaceBackground(
                    Capsule(),
                    legacyFill: legacyFill,
                    glassFill: AnyShapeStyle(glassFill),
                    stroke: strokeColor
                )
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.5 : 1)
        .onHover { isHovered = $0 }
    }

    private var foregroundColor: Color {
        if selected {
            return active ? Color.appAccent : .primary
        }
        return isHovered ? .primary : .secondary
    }

    private var legacyFill: Color {
        if selected {
            return active ? Color.appAccent.opacity(0.15) : Color.primary.opacity(0.10)
        }
        return Color.primary.opacity(isHovered ? 0.08 : 0.04)
    }

    private var glassFill: Color {
        if selected {
            return active ? Color.appAccent.opacity(0.22) : Color.primary.opacity(0.14)
        }
        return Color.primary.opacity(isHovered ? 0.11 : 0.06)
    }

    private var strokeColor: Color {
        if selected {
            return active ? Color.appAccent.opacity(0.45) : Color.primary.opacity(0.20)
        }
        return Color.primary.opacity(isHovered ? 0.14 : 0.08)
    }
}

// MARK: - 容量三段堆叠条（当前 / 最大 / 设计）

private struct BatteryCapacityBar: View {
    let current: Int
    let fullMax: Int
    let design: Int

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let maxRatio = min(1.0, max(0.0, Double(fullMax) / Double(max(design, 1))))
            let curRatio = min(maxRatio, max(0.0, Double(current) / Double(max(design, 1))))
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.primary.opacity(0.08))
                Capsule()
                    .fill(Color.blue.opacity(0.28))
                    .frame(width: max(6, w * maxRatio))
                Capsule()
                    .fill(Color.green)
                    .frame(width: max(6, w * curRatio))
            }
        }
        .frame(height: 10)
    }
}

// MARK: - 实时功耗折线

private struct PowerSparkline: View {
    let values: [Double]
    let tint: Color

    var body: some View {
        GeometryReader { geo in
            let maxV = max(values.max() ?? 1, 1)
            let minV = min(values.min() ?? 0, 0)
            let span = max(maxV - minV, 1)
            Path { path in
                for (idx, val) in values.enumerated() {
                    let x = geo.size.width * CGFloat(idx) / CGFloat(max(values.count - 1, 1))
                    let y = geo.size.height * (1 - CGFloat((val - minV) / span))
                    if idx == 0 {
                        path.move(to: CGPoint(x: x, y: y))
                    } else {
                        path.addLine(to: CGPoint(x: x, y: y))
                    }
                }
            }
            .stroke(tint, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
        }
        .frame(width: 96, height: 18)
    }
}
