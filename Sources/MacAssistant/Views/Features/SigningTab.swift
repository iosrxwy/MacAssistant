import SwiftUI
import AppKit
import UniformTypeIdentifiers
import MacAssistantKit

/// 签名:越狱(ldid / ad-hoc)与真机(真实证书由内向外逐层重签)。
struct SigningTab: View {
    enum Mode: String, CaseIterable, Identifiable {
        case jailbreak = "越狱 / 本地"
        case realDevice = "P12 证书侧载"
        case appleID = "Apple ID 侧载"
        var id: String { rawValue }

        /// rawValue 同时是选中态的标识,展示一律走这里。
        var title: String {
            switch self {
            case .jailbreak: return L("signingtab.mode.jailbreak")
            case .realDevice: return L("signingtab.mode.realDevice")
            case .appleID: return L("signingtab.mode.appleID")
            }
        }
    }

    @State private var mode: Mode = .appleID
    @State private var ipaURL: URL?

    // 越狱
    @State private var jbMethod: SignMethod = .codesignAdhoc

    // 真机
    @State private var identities: [SigningIdentity] = []
    @State private var selectedIdentity: SigningIdentity?
    @State private var targetSession: InjectionTargetSession?
    @State private var profilesByBundleID: [String: URL] = [:]
    @State private var overrideBundleID = ""
    @State private var bundlesLoading = false
    @State private var bundleLoadError: String?

    // Apple ID
    @State private var appleID = ""
    @State private var appleIDPassword = ""
    @State private var rememberAppleID = true
    @State private var twoFactorCode = ""
    @State private var devices: [ConnectedDevice] = []
    @State private var selectedDeviceID: String?
    @State private var manualUDID = ""
    @State private var manualDeviceName = ""
    @State private var teams: [AppleDeveloperServices.Team] = []
    @State private var selectedTeamID: String?
    @State private var portalDevices: [AppleDeveloperServices.RemoteDevice] = []
    @State private var portalCertificates: [AppleDeveloperServices.RemoteCertificate] = []
    @State private var portalAppIDs: [AppleDeveloperServices.RemoteAppID] = []
    @State private var installToDevice = true
    @State private var addRenewal = true
    @State private var renewalJobs: [AppleIDRenewalJob] = []
    @State private var deviceMessage = ""

    @State private var busy = false
    @State private var ok: Bool?
    @State private var log = ""
    @State private var selectionTask: Task<Void, Never>?
    @State private var portalTask: Task<Void, Never>?

    var body: some View {
        Group {
            Card {
                VStack(alignment: .leading, spacing: 10) {
                    Text(L("signingtab.chooseIPA")).font(.headline)
                    HStack {
                        FilePickerButton(title: L("signingtab.chooseIPA"), systemImage: "app.gift", types: [.ipaPackage, .data]) { url in
                            selectIPA(url)
                        }
                        Spacer()
                    }
                    PathBadge(url: ipaURL, placeholder: L("signingtab.noIPA")) { urls in
                        if let url = urls.first { selectIPA(url) }
                    }
                }
            }

            PermissionGuideCard(needs: PermissionGuide.signing)

            Text(L("signingtab.sideload.note"))
                .font(.caption)
                .foregroundStyle(.secondary)
            Picker("", selection: $mode) {
                ForEach([Mode.appleID, .realDevice, .jailbreak]) { Text($0.title).tag($0) }
            }.pickerStyle(.segmented).labelsHidden()

            switch mode {
            case .jailbreak: jailbreakSection
            case .realDevice: realDeviceSection
            case .appleID: appleIDSection
            }

            if busy || !log.isEmpty {
                Card {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack { Text(L("signingtab.log")).font(.headline); if busy { ProgressView().controlSize(.small) }; Spacer(); StatusBadge(ok: ok) }
                        ConsoleView(text: log, minHeight: 180)
                    }
                }
            }
        }
    }

    private var jailbreakSection: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                Text(L("signingtab.jailbreak.title")).font(.headline)
                HStack {
                    Text(L("signingtab.method")).frame(width: 120, alignment: .leading)
                    Picker("", selection: $jbMethod) {
                        Text(SignMethod.codesignAdhoc.label).tag(SignMethod.codesignAdhoc)
                        Text(SignMethod.ldid.label).tag(SignMethod.ldid)
                    }.labelsHidden().frame(width: 220)
                    Spacer()
                }
                if jbMethod == .ldid, !ExternalTool.ldid.isAvailable {
                    Label(L("signingtab.ldidMissing"), systemImage: "info.circle")
                        .font(.footnote).foregroundStyle(.orange)
                }
                Text(L("signingtab.jailbreak.detail"))
                    .font(.footnote).foregroundStyle(.secondary)
                Button {
                    signJailbreak()
                } label: {
                    Label(busy ? L("signingtab.signing") : L("signingtab.sign"), systemImage: "signature").frame(maxWidth: .infinity)
                }
                .softActionButtonStyle(.prominent).controlSize(.large)
                .disabled(busy || ipaURL == nil)
            }
        }
    }

    private var realDeviceSection: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                Text(L("signingtab.realDevice.title")).font(.headline)
                DeveloperSigningPicker(
                    bundleIDs: signingBundleIDs,
                    identities: $identities,
                    selectedIdentity: $selectedIdentity,
                    profilesByBundleID: $profilesByBundleID,
                    discovery: profileDiscovery
                )
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("signingtab.overrideBundleID")).font(.subheadline.weight(.medium))
                    TextField(L("signingtab.bundleID.placeholder"), text: $overrideBundleID).textFieldStyle(.soft)
                }
                Text(L("signingtab.realDevice.detail"))
                    .font(.caption).foregroundStyle(.secondary)
                Button {
                    signRealDevice()
                } label: {
                    Label(busy ? L("signingtab.signing") : L("signingtab.resignLayered"), systemImage: "signature").frame(maxWidth: .infinity)
                }
                .softActionButtonStyle(.prominent).controlSize(.large)
                .disabled(
                    busy || ipaURL == nil || selectedIdentity == nil
                        || profilesByBundleID.isEmpty
                )
            }
        }
    }

    private func signJailbreak() {
        guard let ipa = ipaURL else { return }
        let method = jbMethod
        busy = true; ok = nil; log = ""
        Task {
            do {
                let (out, lines) = try await Task.detached {
                    try FileSystemHelper.withSecurityScopedAccess(to: [ipa]) {
                        try SigningService.resignIPAJailbreak(ipaAt: ipa, method: method)
                    }
                }.value
                log = ([L("signingtab.done"), L("signingtab.output", out.path), "———"] + lines).joined(separator: "\n")
                ok = true; revealInFinder(out)
            } catch { ok = false; log = "❌ " + operationError(error, paths: [ipa]) }
            busy = false
        }
    }

    private func signRealDevice() {
        guard let ipa = ipaURL, let identity = selectedIdentity, !profilesByBundleID.isEmpty else { return }
        let bid = overrideBundleID.trimmingCharacters(in: .whitespaces)
        let activeProfiles = profilesByBundleID
        let recipe = RealDeviceSigningRecipe(
            identityID: identity.id,
            identityName: identity.name,
            profilesByBundleID: activeProfiles
        )
        busy = true; ok = nil; log = ""
        Task {
            do {
                let (out, lines) = try await Task.detached {
                    try FileSystemHelper.withSecurityScopedAccess(to: [ipa] + Array(recipe.profilesByBundleID.values)) {
                        try SigningService.resignIPARealDeviceGraph(
                            ipaAt: ipa,
                            recipe: recipe,
                            overrideBundleID: bid.isEmpty ? nil : bid
                        )
                    }
                }.value
                log = ([L("signingtab.realDevice.done"), L("signingtab.output", out.path), "———"] + lines).joined(separator: "\n")
                ok = true; revealInFinder(out)
            } catch {
                ok = false
                log = "❌ " + operationError(
                    error,
                    paths: [ipa] + Array(recipe.profilesByBundleID.values)
                )
            }
            busy = false
        }
    }

    private var appleIDSection: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                Text(L("signingtab.appleID.title")).font(.headline)
                Text(L("signingtab.appleID.detail"))
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    TextField(L("signingtab.appleID.account"), text: $appleID)
                        .textFieldStyle(.soft)
                    SecureField(L("signingtab.appleID.password"), text: $appleIDPassword)
                        .textFieldStyle(.soft)
                }
                HStack {
                    Toggle(L("signingtab.appleID.remember"), isOn: $rememberAppleID)
                    Spacer()
                    if AppleIDSigningService.rememberedAccount() != nil {
                        Button(L("signingtab.appleID.forget")) {
                            AppleIDSigningService.forgetAccount()
                            appleID = ""
                            appleIDPassword = ""
                        }
                        .buttonStyle(.borderless)
                    }
                }
                VStack(alignment: .leading, spacing: 4) {
                    TextField(L("signingtab.appleID.twoFactor"), text: $twoFactorCode)
                        .textFieldStyle(.soft)
                    Text(L("signingtab.appleID.twoFactor.hint"))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Button {
                    loginAppleID()
                } label: {
                    Label(L("signingtab.appleID.login"), systemImage: "person.badge.key")
                }
                .disabled(busy || appleID.isEmpty || appleIDPassword.isEmpty)

                if !teams.isEmpty {
                    HStack {
                        Text(L("signingtab.appleID.team")).frame(width: 120, alignment: .leading)
                        Picker("", selection: $selectedTeamID) {
                            ForEach(teams) { team in
                                Text("\(team.name) (\(team.id))").tag(Optional(team.id))
                            }
                        }
                        .labelsHidden()
                    }
                }

                HStack {
                    Text(L("signingtab.appleID.devices")).font(.subheadline.weight(.medium))
                    Spacer()
                    Button {
                        refreshDevices()
                    } label: {
                        Label(L("signingtab.appleID.refreshDevices"), systemImage: "arrow.clockwise")
                    }
                    .disabled(busy)
                }
                if devices.isEmpty {
                    Text(deviceMessage.isEmpty ? L("signingtab.appleID.noDevices") : deviceMessage)
                        .font(.footnote).foregroundStyle(.secondary)
                } else {
                    Picker(L("signingtab.appleID.devices"), selection: $selectedDeviceID) {
                        Text(L("signingtab.appleID.devices")).tag(String?.none)
                        ForEach(devices) { device in
                            Text(device.summary).tag(Optional(device.udid))
                        }
                    }
                    .labelsHidden()
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("signingtab.appleID.manualUDID")).font(.subheadline.weight(.medium))
                    HStack {
                        TextField(L("signingtab.appleID.manualUDID.placeholder"), text: $manualUDID)
                            .textFieldStyle(.soft)
                        TextField(L("signingtab.appleID.manualName.placeholder"), text: $manualDeviceName)
                            .textFieldStyle(.soft)
                            .frame(maxWidth: 180)
                    }
                    Text(L("signingtab.appleID.manualUDID.hint"))
                        .font(.caption).foregroundStyle(.secondary)
                }

                if !portalDevices.isEmpty || !portalCertificates.isEmpty || !portalAppIDs.isEmpty {
                    Divider()
                    portalResourceLists
                }

                Toggle(L("signingtab.appleID.install"), isOn: $installToDevice)
                Toggle(L("signingtab.appleID.renew"), isOn: $addRenewal)
                if !ConnectedDeviceService.canListDevices {
                    Label(L("signingtab.appleID.toolsMissing"), systemImage: "info.circle")
                        .font(.footnote).foregroundStyle(.orange)
                }

                Button {
                    signWithAppleID()
                } label: {
                    Label(
                        busy ? L("signingtab.appleID.signing") : L("signingtab.appleID.signAndInstall"),
                        systemImage: "iphone.and.arrow.forward"
                    )
                    .frame(maxWidth: .infinity)
                }
                .softActionButtonStyle(.prominent).controlSize(.large)
                .disabled(busy || ipaURL == nil || appleID.isEmpty || appleIDPassword.isEmpty || resolvedDevice == nil)

                if !renewalJobs.isEmpty {
                    Divider()
                    Text(L("signingtab.appleID.jobs")).font(.subheadline.weight(.medium))
                    ForEach(renewalJobs) { job in
                        renewalRow(job)
                    }
                }
            }
        }
        .onAppear {
            restoreAppleID()
            renewalJobs = AppleIDRenewalStore.load()
            refreshDevices()
        }
    }

    private func renewalRow(_ job: AppleIDRenewalJob) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(job.displayName).font(.callout.weight(.medium))
                Spacer()
                if job.isDue() {
                    Text(L("signingtab.appleID.jobDue")).font(.caption).foregroundStyle(.orange)
                }
            }
            Text(L("signingtab.appleID.jobExpires", job.deviceName, shortDate(job.expiresAt)))
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Toggle(L("signingtab.appleID.autoRenew"), isOn: Binding(
                    get: { job.autoRenew },
                    set: { AppleIDRenewalStore.setAutoRenew(id: job.id, enabled: $0); reloadJobs() }
                ))
                Spacer()
                Button(L("signingtab.appleID.renewNow")) {
                    renewJob(job)
                }
                .disabled(busy)
                Button(L("signingtab.appleID.removeJob"), role: .destructive) {
                    AppleIDRenewalStore.remove(id: job.id)
                    reloadJobs()
                }
                .disabled(busy)
            }
            .font(.caption)
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private var portalResourceLists: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("signingtab.appleID.portalResources")).font(.subheadline.weight(.medium))
            if !portalDevices.isEmpty {
                Text(L("signingtab.appleID.registeredDevices", portalDevices.count))
                    .font(.caption).foregroundStyle(.secondary)
                ForEach(portalDevices.prefix(8)) { device in
                    Text("\(device.name) · \(device.udid)")
                        .font(.caption.monospaced())
                }
            }
            if !portalCertificates.isEmpty {
                Text(L("signingtab.appleID.certificates", portalCertificates.count))
                    .font(.caption).foregroundStyle(.secondary)
                ForEach(portalCertificates.prefix(8)) { cert in
                    Text(cert.name).font(.caption)
                }
            }
            if !portalAppIDs.isEmpty {
                Text(L("signingtab.appleID.appIDs", portalAppIDs.count))
                    .font(.caption).foregroundStyle(.secondary)
                ForEach(portalAppIDs.prefix(8)) { appID in
                    Text(appID.identifier).font(.caption.monospaced())
                }
            }
        }
    }

    private var selectedDevice: ConnectedDevice? {
        devices.first { $0.udid == selectedDeviceID }
    }

    private var resolvedDevice: ConnectedDevice? {
        let manual = manualUDID.trimmingCharacters(in: .whitespacesAndNewlines)
        if ConnectedDeviceService.isLikelyUDID(manual) {
            let name = manualDeviceName.trimmingCharacters(in: .whitespacesAndNewlines)
            return ConnectedDevice(udid: manual, name: name.isEmpty ? manual : name)
        }
        return selectedDevice
    }

    private func restoreAppleID() {
        if let account = AppleIDSigningService.rememberedAccount() {
            appleID = account.appleID
            appleIDPassword = AppleIDSigningService.rememberedPassword(for: account.appleID) ?? ""
            if let session = AppleIDSigningService.currentSession(for: account.appleID) {
                applySession(session)
            }
        }
    }

    private func applySession(_ token: AppleDeveloperServices.LoginToken) {
        teams = token.teams
        selectedTeamID = token.teamID
    }

    private func loginAppleID() {
        let account = appleID.trimmingCharacters(in: .whitespacesAndNewlines)
        let password = appleIDPassword
        let code = twoFactorCode.trimmingCharacters(in: .whitespacesAndNewlines).nilIfBlank
        let remember = rememberAppleID
        busy = true
        ok = nil
        log = L("signingtab.appleID.loggingIn")
        Task {
            do {
                let token = try await Task.detached {
                    try AppleIDSigningService.login(
                        appleID: account,
                        password: password,
                        twoFactorCode: code,
                        remember: remember
                    )
                }.value
                applySession(token)
                log = L("signingtab.appleID.loggedIn", token.teamName, token.teamID)
                ok = true
                refreshPortal(token)
            } catch {
                ok = false
                log = "❌ " + error.localizedDescription
            }
            busy = false
        }
    }

    private func refreshPortal(_ token: AppleDeveloperServices.LoginToken) {
        portalTask?.cancel()
        portalTask = Task {
            let snapshot = await Task.detached {
                try? AppleIDSigningService.fetchSnapshot(token: token)
            }.value
            guard !Task.isCancelled else { return }
            portalDevices = snapshot?.devices ?? []
            portalCertificates = snapshot?.certificates ?? []
            portalAppIDs = snapshot?.appIDs ?? []
            if let snapshot, !snapshot.teams.isEmpty {
                teams = snapshot.teams
            }
        }
    }

    private func refreshDevices() {
        deviceMessage = ""
        Task {
            let listed = await Task.detached {
                (try? ConnectedDeviceService.listDevices()) ?? []
            }.value
            devices = listed
            if selectedDeviceID == nil {
                selectedDeviceID = listed.first?.udid
            }
            if listed.isEmpty {
                deviceMessage = L("signingtab.appleID.noDevices")
            }
        }
    }

    private func reloadJobs() {
        renewalJobs = AppleIDRenewalStore.load()
    }

    private func signWithAppleID() {
        guard let ipa = ipaURL, let device = resolvedDevice else { return }
        let request = AppleIDSignRequest(
            ipaURL: ipa,
            appleID: appleID.trimmingCharacters(in: .whitespacesAndNewlines),
            password: appleIDPassword,
            twoFactorCode: twoFactorCode.trimmingCharacters(in: .whitespacesAndNewlines).nilIfBlank,
            device: device,
            teamID: selectedTeamID,
            installToDevice: installToDevice,
            addRenewal: addRenewal,
            rememberAccount: rememberAppleID
        )
        busy = true
        ok = nil
        log = ""
        Task {
            do {
                let result = try await Task.detached {
                    try FileSystemHelper.withSecurityScopedAccess(to: [ipa]) {
                        try AppleIDSigningService.sign(request)
                    }
                }.value
                log = ([L("signingtab.appleID.done"), L("signingtab.output", result.outputURL.path), "———"] + result.log)
                    .joined(separator: "\n")
                ok = true
                revealInFinder(result.outputURL)
                reloadJobs()
            } catch {
                ok = false
                log = "❌ " + operationError(error, paths: [ipa])
            }
            busy = false
        }
    }

    private func renewJob(_ job: AppleIDRenewalJob) {
        busy = true
        ok = nil
        log = L("signingtab.appleID.signing")
        let code = twoFactorCode.trimmingCharacters(in: .whitespacesAndNewlines).nilIfBlank
        Task {
            do {
                let result = try await Task.detached {
                    try AppleIDSigningService.renew(job, twoFactorCode: code)
                }.value
                log = ([L("signingtab.appleID.done"), L("signingtab.output", result.outputURL.path), "———"] + result.log)
                    .joined(separator: "\n")
                ok = true
                revealInFinder(result.outputURL)
                reloadJobs()
            } catch {
                ok = false
                log = "❌ " + error.localizedDescription
            }
            busy = false
        }
    }

    private func shortDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }

    private var signingBundleIDs: [String] {
        guard let app = targetSession?.appURL else { return [] }
        let bid = overrideBundleID.trimmingCharacters(in: .whitespaces)
        return (try? SigningService.profileBundleIDs(
            in: app,
            overridingRootBundleID: bid.isEmpty ? nil : bid
        )) ?? []
    }

    private var profileDiscovery: DeveloperSigningPicker.Discovery {
        if ipaURL == nil { return .waitingForIPA }
        if bundlesLoading { return .loading }
        if let bundleLoadError { return .failed(bundleLoadError) }
        if signingBundleIDs.isEmpty { return .noBundles }
        return .ready
    }

    private func selectIPA(_ url: URL) {
        selectionTask?.cancel()
        ipaURL = url
        targetSession = nil
        profilesByBundleID = [:]
        bundleLoadError = nil
        bundlesLoading = true
        log = ""
        ok = nil
        selectionTask = Task {
            do {
                let session = try await Task.detached {
                    try FileSystemHelper.withSecurityScopedAccess(to: [url]) {
                        try InjectionTargetDiscovery.open(.ipa(url))
                    }
                }.value
                guard !Task.isCancelled, ipaURL == url else { return }
                targetSession = session
                if let plist = try? IpaService.infoPlist(appBundle: session.appURL) {
                    overrideBundleID = plist["CFBundleIdentifier"] as? String ?? ""
                }
            } catch {
                guard !Task.isCancelled, ipaURL == url else { return }
                bundleLoadError = operationError(error, paths: [url])
                ok = false
                log = "❌ " + (bundleLoadError ?? error.localizedDescription)
            }
            if ipaURL == url {
                bundlesLoading = false
            }
        }
    }

    private func operationError(_ error: Error, paths: [URL]) -> String {
        FileSystemHelper.isAccessPermissionError(error)
            ? FileSystemHelper.userFacingAccessError(error, paths: paths)
            : error.localizedDescription
    }
}

/// 手机 IPA：一份 p12 + 至少一份 mobileprovision，交给 zsign。
struct DeveloperSigningPicker: View {
    enum Discovery {
        case waitingForIPA
        case loading
        case failed(String)
        case noBundles
        case ready
    }

    let bundleIDs: [String]
    @Binding var identities: [SigningIdentity]
    @Binding var selectedIdentity: SigningIdentity?
    @Binding var profilesByBundleID: [String: URL]
    var discovery: Discovery = .waitingForIPA

    @State private var p12URL: URL?
    @State private var p12Password = SigningService.defaultDeveloperCertificatePassword
    @State private var certificateMessage = ""
    @State private var certificateBusy = false
    @State private var library: [StoredSigningCertificate] = []
    @State private var importedProfiles: [URL] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !library.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text(L("signingtab.certificateLibrary")).font(.subheadline.weight(.medium))
                    ForEach(library) { cert in
                        HStack {
                            Button {
                                selectLibraryCertificate(cert)
                            } label: {
                                Label(cert.name, systemImage: selectedIdentity?.id == cert.identityID ? "checkmark.seal.fill" : "seal")
                            }
                            .buttonStyle(.borderless)
                            expiryLabel(cert.expiryStatus)
                            Spacer()
                            Button(L("signingtab.removeCertificate"), role: .destructive) {
                                SigningCertificateLibrary.remove(id: cert.id)
                                library = SigningCertificateLibrary.load()
                            }
                            .buttonStyle(.borderless)
                            .font(.caption)
                        }
                    }
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    MultiFilePickerButton(
                        title: certificatePairPickerTitle,
                        systemImage: "key.fill",
                        types: certificateMaterialTypes
                    ) { urls in
                        adoptCertificateMaterials(urls)
                    }
                    SecureField(L("signingtab.p12Password"), text: $p12Password)
                        .textFieldStyle(.soft)
                        .frame(maxWidth: 220)
                    Button {
                        importP12()
                    } label: {
                        Label(L("signingtab.importP12"), systemImage: "arrow.down.doc")
                    }
                    .disabled(certificateBusy || p12URL == nil)
                }
                HStack {
                    if let selectedIdentity {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Label(L("signingtab.p12Identity", selectedIdentity.name), systemImage: "checkmark.seal")
                                expiryLabel(selectedIdentity.expiryStatus)
                            }
                            CertificateDetailsDisclosure(identity: selectedIdentity)
                        }
                    } else {
                        Text(L("signingtab.p12Hint"))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        exportP12()
                    } label: {
                        Label(L("signingtab.exportP12"), systemImage: "square.and.arrow.up")
                    }
                    .disabled(certificateBusy || selectedIdentity == nil)
                }
                if !certificateMessage.isEmpty {
                    Text(certificateMessage)
                        .font(.caption)
                        .foregroundStyle(certificateMessage.hasPrefix("❌") ? .red : .secondary)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Text(L("signingtab.profileSection")).font(.subheadline.weight(.medium))
                HStack {
                    MultiFilePickerButton(
                        title: L("signingtab.chooseProfile"),
                        systemImage: "doc.badge.gearshape",
                        types: profileContentTypes
                    ) { urls in
                        importProfiles(urls)
                    }
                    Spacer()
                }
                profileDiscoveryHint
                if !importedProfiles.isEmpty {
                    ForEach(importedProfiles, id: \.path) { url in
                        Label(url.lastPathComponent, systemImage: "checkmark.seal")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                if !bundleIDs.isEmpty {
                    ForEach(bundleIDs, id: \.self) { bundleID in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(bundleID).font(.caption.monospaced())
                            FilePickerButton(
                                title: profilesByBundleID[bundleID]?.lastPathComponent
                                    ?? L("signingtab.chooseProfile"),
                                systemImage: "doc.badge.gearshape",
                                types: profileContentTypes
                            ) { url in
                                importProfiles([url])
                                profilesByBundleID[bundleID] = url
                            }
                            if let profileURL = profilesByBundleID[bundleID] {
                                ProfileCapabilitiesLoader(profileURL: profileURL)
                            }
                        }
                    }
                }
                Text(L("signingtab.profileMappingDetail"))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .task { restoreStoredCertificate() }
        .onChange(of: bundleIDs) { _ in remapImportedProfiles() }
    }

    private var profileContentTypes: [UTType] {
        [
            UTType(filenameExtension: "mobileprovision") ?? .data,
            UTType(filenameExtension: "provisionprofile") ?? .data,
        ]
    }

    private var certificateMaterialTypes: [UTType] {
        [.item]
    }

    private var certificatePairPickerTitle: String {
        let cert = p12URL?.lastPathComponent
        let profile = importedProfiles.last?.lastPathComponent
        switch (cert, profile) {
        case let (c?, p?):
            return L("workbench.signing.pair.ready", c, p)
        case let (c?, nil):
            return c
        default:
            return L("signingtab.chooseP12AndProfile")
        }
    }

    private func adoptCertificateMaterials(_ urls: [URL]) {
        var profiles: [URL] = []
        for url in urls {
            switch url.pathExtension.lowercased() {
            case "p12", "pfx":
                p12URL = url
            case "mobileprovision", "provisionprofile":
                profiles.append(url)
            default:
                break
            }
        }
        if !profiles.isEmpty {
            importProfiles(profiles)
        }
        if p12Password.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            p12Password = SigningService.defaultDeveloperCertificatePassword
        }
        certificateMessage = ""
    }

    @ViewBuilder
    private var profileDiscoveryHint: some View {
        switch effectiveDiscovery {
        case .waitingForIPA:
            Text(L("signingtab.needIPAForProfiles"))
                .font(.footnote).foregroundStyle(.secondary)
        case .loading:
            Text(L("signingtab.loadingBundles"))
                .font(.footnote).foregroundStyle(.secondary)
        case let .failed(message):
            Text(message)
                .font(.footnote).foregroundStyle(.red)
        case .noBundles:
            Text(L("signingtab.noEmbeddedBundles"))
                .font(.footnote).foregroundStyle(.orange)
        case .ready:
            EmptyView()
        }
    }

    private var effectiveDiscovery: Discovery {
        if case .waitingForIPA = discovery, !bundleIDs.isEmpty { return .ready }
        if case .loading = discovery { return .loading }
        if case .failed = discovery { return discovery }
        if case .noBundles = discovery { return .noBundles }
        if !bundleIDs.isEmpty { return .ready }
        return discovery
    }

    @ViewBuilder
    private func expiryLabel(_ status: CertificateExpiryStatus) -> some View {
        switch status {
        case .unknown:
            EmptyView()
        case let .valid(days):
            Text(L("signingtab.certificateValid", days))
                .font(.caption).foregroundStyle(.secondary)
        case let .expiringSoon(days):
            Text(L("signingtab.certificateExpiring", days))
                .font(.caption).foregroundStyle(.orange)
        case .expired:
            Text(L("signingtab.certificateExpired"))
                .font(.caption).foregroundStyle(.red)
        }
    }

    private func restoreStoredCertificate() {
        library = SigningCertificateLibrary.load()
        p12URL = SigningService.storedDeveloperCertificateURL()
        p12Password = SigningService.resolvedDeveloperCertificatePassword(
            SigningService.rememberedDeveloperCertificatePassword()
        )
        identities = SigningService.identities()
        if let selected = SigningCertificateLibrary.selected() {
            selectedIdentity = identities.first { $0.id.caseInsensitiveCompare(selected.identityID) == .orderedSame }
            p12URL = SigningCertificateLibrary.p12URL(for: selected)
            p12Password = SigningService.resolvedDeveloperCertificatePassword(
                SigningCertificateLibrary.password(for: selected.id)
            )
        } else if let id = SigningService.rememberedDeveloperCertificateIdentityID() {
            selectedIdentity = identities.first { $0.id.caseInsensitiveCompare(id) == .orderedSame }
        }
    }

    private func importProfiles(_ urls: [URL]) {
        let accepted = urls.filter { ["mobileprovision", "provisionprofile"].contains($0.pathExtension.lowercased()) }
        for url in accepted where !importedProfiles.contains(url) {
            importedProfiles.append(url)
        }
        remapImportedProfiles()
        if bundleIDs.count == 1, let only = bundleIDs.first, let url = accepted.first, profilesByBundleID[only] == nil {
            profilesByBundleID[only] = url
        }
    }

    private func remapImportedProfiles() {
        guard !bundleIDs.isEmpty, !importedProfiles.isEmpty else { return }
        let mapped = SigningService.mapProfiles(importedProfiles, onto: bundleIDs)
        for (bundleID, url) in mapped where profilesByBundleID[bundleID] == nil {
            profilesByBundleID[bundleID] = url
        }
    }

    private func selectLibraryCertificate(_ cert: StoredSigningCertificate) {
        SigningCertificateLibrary.select(cert)
        identities = SigningService.identities()
        selectedIdentity = identities.first { $0.id.caseInsensitiveCompare(cert.identityID) == .orderedSame }
        p12URL = SigningCertificateLibrary.p12URL(for: cert)
        p12Password = SigningService.resolvedDeveloperCertificatePassword(
            SigningCertificateLibrary.password(for: cert.id)
        )
    }

    private func importP12() {
        guard let url = p12URL else { return }
        let password = SigningService.resolvedDeveloperCertificatePassword(p12Password)
        if p12Password.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            p12Password = password
        }
        certificateBusy = true
        certificateMessage = ""
        Task {
            do {
                let identity = try await Task.detached {
                    try FileSystemHelper.withSecurityScopedAccess(to: [url]) {
                        try SigningService.importDeveloperCertificate(p12At: url, password: password)
                    }
                }.value
                identities = SigningService.identities()
                selectedIdentity = identity
                library = SigningCertificateLibrary.load()
                if let profileTeam = SigningService.unmatchedProfileTeams(
                    profiles: importedProfiles,
                    identity: identity
                ).first {
                    let certTeam = SigningService.certificateDetails(for: identity).teamID
                        ?? SigningService.teamID(fromIdentityName: identity.name)
                        ?? ""
                    certificateMessage = "❌ " + L("signingtab.teamMismatch", certTeam, profileTeam)
                } else {
                    certificateMessage = L("signingtab.p12Imported")
                }
            } catch {
                certificateMessage = "❌ " + error.localizedDescription
            }
            certificateBusy = false
        }
    }

    private func exportP12() {
        guard let identity = selectedIdentity else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "p12") ?? .data]
        panel.nameFieldStringValue = "DeveloperCertificate.p12"
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let alert = NSAlert()
        alert.messageText = L("signingtab.exportPasswordTitle")
        alert.informativeText = L("signingtab.exportPasswordHint")
        let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        alert.accessoryView = field
        alert.addButton(withTitle: L("signingtab.exportConfirm"))
        alert.addButton(withTitle: L("signingtab.cancel"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        let password = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !password.isEmpty else {
            certificateMessage = "❌ " + L("signingtab.exportPasswordEmpty")
            return
        }
        certificateBusy = true
        certificateMessage = ""
        Task {
            do {
                try await Task.detached {
                    try FileSystemHelper.withSecurityScopedAccess(to: [url]) {
                        try SigningService.exportDeveloperCertificate(identity: identity, to: url, password: password)
                    }
                }.value
                certificateMessage = L("signingtab.p12Exported", url.path)
            } catch {
                certificateMessage = "❌ " + error.localizedDescription
            }
            certificateBusy = false
        }
    }
}

private extension String {
    var nilIfBlank: String? {
        let value = trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }
}
