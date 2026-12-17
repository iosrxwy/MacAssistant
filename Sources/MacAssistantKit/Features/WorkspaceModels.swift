import Combine
import Foundation

public enum WorkspaceItemKind: String, Codable, Sendable {
    case debArchive
    case debEntry
    case machO
    case dylib
    case framework
    case resource
}

public enum WorkspaceItemState: String, Codable, Sendable {
    case scanned
    case extracted
    case modified
    case verified
    case failed
}

public struct WorkspaceOrigin: Codable, Hashable, Sendable {
    public let archiveID: UUID?
    public let archiveURL: URL?
    public let relativePath: String?

    public init(archiveID: UUID? = nil, archiveURL: URL? = nil, relativePath: String? = nil) {
        self.archiveID = archiveID
        self.archiveURL = archiveURL
        self.relativePath = relativePath
    }
}

public struct WorkspaceItem: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    public var kind: WorkspaceItemKind
    public var displayName: String
    public var fileURL: URL
    public var companionURLs: [URL]
    public var origin: WorkspaceOrigin?
    public var state: WorkspaceItemState

    public init(
        id: UUID = UUID(),
        kind: WorkspaceItemKind,
        displayName: String,
        fileURL: URL,
        companionURLs: [URL] = [],
        origin: WorkspaceOrigin? = nil,
        state: WorkspaceItemState
    ) {
        self.id = id
        self.kind = kind
        self.displayName = displayName
        self.fileURL = fileURL
        self.companionURLs = companionURLs
        self.origin = origin
        self.state = state
    }
}

public struct DebDraft: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    public let itemIDs: [WorkspaceItem.ID]

    public init(id: UUID = UUID(), itemIDs: [WorkspaceItem.ID]) {
        self.id = id
        self.itemIDs = itemIDs
    }
}

/// App 范围内的类型安全工作区。页面只交换 item ID，不通过通知字符串传裸路径。
@MainActor
public final class WorkspaceStore: ObservableObject {
    @Published public private(set) var items: [WorkspaceItem.ID: WorkspaceItem] = [:]
    @Published public private(set) var requestedDestination: AppDestination?
    @Published public private(set) var pendingSearchQuery: String?
    @Published public private(set) var pendingDylibItemID: WorkspaceItem.ID?
    @Published public private(set) var pendingDebDraft: DebDraft?
    @Published public private(set) var pendingDebInspectURL: URL?
    @Published public private(set) var pendingDebConvertURL: URL?
    @Published public private(set) var pendingDebRepackDirectoryURL: URL?
    @Published public private(set) var pendingBinaryInspectURL: URL?
    @Published public private(set) var pendingAppCloneURL: URL?
    #if DEV_APP_DECRYPT
    /// 脱壳页把工作台目标交接到 IPA 插件注入。
    @Published public private(set) var pendingIPATargetHandoff: URL?
    @Published public private(set) var pendingIPASubtab: String?
    /// 从工作台 / 安装页跳到「应用脱壳」时预填的 IPA。
    @Published public private(set) var pendingDecryptPrefillIPA: URL?
    #endif
    private var managedRoots: [URL] = []

    public init() {}

    deinit {
        for root in managedRoots { try? FileManager.default.removeItem(at: root) }
    }

    @discardableResult
    public func add(_ item: WorkspaceItem) -> WorkspaceItem.ID {
        items[item.id] = item
        return item.id
    }

    public func item(id: WorkspaceItem.ID) -> WorkspaceItem? {
        items[id]
    }

    @discardableResult
    public func openInDylib(
        fileURL: URL,
        companionURLs: [URL] = [],
        origin: WorkspaceOrigin? = nil
    ) -> WorkspaceItem.ID {
        let item = WorkspaceItem(
            kind: fileURL.pathExtension.lowercased() == "dylib" ? .dylib : .machO,
            displayName: fileURL.lastPathComponent,
            fileURL: fileURL,
            companionURLs: companionURLs,
            origin: origin,
            state: .extracted
        )
        add(item)
        pendingDylibItemID = item.id
        requestedDestination = .dylib
        return item.id
    }

    /// 把归档临时条目复制到 Store 自己持有的 0700 工作区，跨页后来源 session 可安全释放。
    @discardableResult
    public func importForDylib(
        fileURL: URL,
        companionURLs: [URL] = [],
        origin: WorkspaceOrigin? = nil
    ) throws -> WorkspaceItem.ID {
        let root = try FileSystemHelper.makeTemporaryDirectory(prefix: "workspace-dylib")
        do {
            let copiedFile = root.appendingPathComponent(fileURL.lastPathComponent)
            try FileManager.default.copyItem(at: fileURL, to: copiedFile)
            var copiedCompanions: [URL] = []
            for companion in companionURLs {
                let output = root.appendingPathComponent(companion.lastPathComponent)
                guard !FileManager.default.fileExists(atPath: output.path) else { continue }
                try FileManager.default.copyItem(at: companion, to: output)
                copiedCompanions.append(output)
            }
            managedRoots.append(root)
            return openInDylib(
                fileURL: copiedFile,
                companionURLs: copiedCompanions,
                origin: origin
            )
        } catch {
            try? FileManager.default.removeItem(at: root)
            throw error
        }
    }

    public func openInDylib(itemID: WorkspaceItem.ID) {
        guard items[itemID] != nil else { return }
        pendingDylibItemID = itemID
        requestedDestination = .dylib
    }

    public func createDebDraft(from itemIDs: [WorkspaceItem.ID]) {
        let valid = itemIDs.filter { items[$0] != nil }
        guard !valid.isEmpty else { return }
        pendingDebDraft = DebDraft(itemIDs: valid)
        requestedDestination = .deb
    }

    public func createDebDraft(fileURL: URL, companionURLs: [URL] = []) {
        let kind: WorkspaceItemKind = switch fileURL.pathExtension.lowercased() {
        case "framework": .framework
        case "bundle": .resource
        default: .dylib
        }
        let item = WorkspaceItem(
            kind: kind,
            displayName: fileURL.lastPathComponent,
            fileURL: fileURL,
            companionURLs: companionURLs,
            state: .extracted
        )
        createDebDraft(from: [add(item)])
    }

    public func createDebDraft(fileURLs: [URL]) {
        let ids = fileURLs.map { url in
            let kind: WorkspaceItemKind = switch url.pathExtension.lowercased() {
            case "framework": .framework
            case "bundle": .resource
            default: .dylib
            }
            return add(WorkspaceItem(
                kind: kind,
                displayName: url.lastPathComponent,
                fileURL: url,
                state: .extracted
            ))
        }
        createDebDraft(from: ids)
    }

    public func request(_ destination: AppDestination, searchQuery: String? = nil) {
        pendingSearchQuery = searchQuery
        requestedDestination = destination
    }

    public func acknowledgeNavigation() {
        requestedDestination = nil
    }

    public func consumePendingSearchQuery() -> String? {
        defer { pendingSearchQuery = nil }
        return pendingSearchQuery
    }

    public func consumePendingDylib() -> WorkspaceItem? {
        defer { pendingDylibItemID = nil }
        guard let id = pendingDylibItemID else { return nil }
        return items[id]
    }

    public func openDebInspector(fileURL: URL) {
        pendingDebInspectURL = fileURL
        requestedDestination = .deb
    }

    public func consumePendingDebInspectURL() -> URL? {
        defer { pendingDebInspectURL = nil }
        return pendingDebInspectURL
    }

    public func openDebConverter(fileURL: URL) {
        pendingDebConvertURL = fileURL
        requestedDestination = .deb
    }

    public func consumePendingDebConvertURL() -> URL? {
        defer { pendingDebConvertURL = nil }
        return pendingDebConvertURL
    }

    public func openDebRepack(directoryURL: URL) {
        pendingDebRepackDirectoryURL = directoryURL
        requestedDestination = .deb
    }

    public func consumePendingDebRepackDirectoryURL() -> URL? {
        defer { pendingDebRepackDirectoryURL = nil }
        return pendingDebRepackDirectoryURL
    }

    public func openInBinary(fileURL: URL) {
        pendingBinaryInspectURL = fileURL
        requestedDestination = .binary
    }

    public func consumePendingBinaryInspectURL() -> URL? {
        defer { pendingBinaryInspectURL = nil }
        return pendingBinaryInspectURL
    }

    public func requestAppClone(source: URL) {
        pendingAppCloneURL = source
        requestedDestination = .appClone
    }

    public func consumePendingAppCloneURL() -> URL? {
        defer { pendingAppCloneURL = nil }
        return pendingAppCloneURL
    }

    #if DEV_APP_DECRYPT
    /// 脱壳完成后送到 IPA 插件注入工作台。
    public func handoffDecryptedIPAToInjection(_ url: URL, injectionSubtab: String) {
        pendingIPATargetHandoff = url
        pendingIPASubtab = injectionSubtab
        requestedDestination = .ipa
    }

    public func openAppDecrypt(prefillIPA: URL? = nil) {
        pendingDecryptPrefillIPA = prefillIPA
        requestedDestination = .appDecrypt
    }

    public func consumePendingDecryptPrefillIPA() -> URL? {
        defer { pendingDecryptPrefillIPA = nil }
        return pendingDecryptPrefillIPA
    }

    public func consumePendingIPATargetHandoff() -> URL? {
        defer { pendingIPATargetHandoff = nil }
        return pendingIPATargetHandoff
    }

    public func consumePendingIPASubtab() -> String? {
        defer { pendingIPASubtab = nil }
        return pendingIPASubtab
    }
    #endif

    public func consumePendingDebDraft() -> [WorkspaceItem] {
        defer { pendingDebDraft = nil }
        guard let draft = pendingDebDraft else { return [] }
        return draft.itemIDs.compactMap { items[$0] }
    }
}
