import Foundation
import Darwin

public enum CleanupPathError: LocalizedError, Equatable {
    case invalidURL
    case outsideHome
    case outsideAllowedRoots
    case protectedRoot
    case missing
    case permissionDenied
    case symbolicLink
    case changedSinceScan
    case denied

    public var errorDescription: String? {
        switch self {
        case .invalidURL: return L("cleanup.path.error.invalid-url")
        case .outsideHome: return L("cleanup.path.error.outside-home")
        case .outsideAllowedRoots: return L("cleanup.path.error.outside-allowed-roots")
        case .protectedRoot: return L("cleanup.path.error.protected-root")
        case .missing: return L("cleanup.path.error.missing")
        case .permissionDenied: return L("cleanup.path.error.permission-denied")
        case .symbolicLink: return L("cleanup.path.error.symbolic-link")
        case .changedSinceScan: return L("cleanup.path.error.changed-since-scan")
        case .denied: return L("cleanup.path.error.denied")
        }
    }
}

/// 清理文件的唯一边界守卫：限定 home/允许根，拒绝 symlink，并以 dev+inode 复核 TOCTOU。
/// home 与允许根的 canonical 形式在构造时计算一次；validate 每次只需解析待检路径本身。
public struct CleanupPathPolicy: Sendable {
    public let homeDirectory: URL
    public let allowedRoots: [URL]

    private let homeComponents: [String]
    private let canonicalHome: URL
    private let canonicalHomeComponents: [String]
    private let allowedRootComponents: [[String]]
    private let canonicalRootComponents: [[String]]

    public init(homeDirectory: URL, allowedRoots: [URL]) {
        let home = homeDirectory.standardizedFileURL
        self.homeDirectory = home
        self.allowedRoots = allowedRoots.map(\.standardizedFileURL)
        let homeComps = home.pathComponents
        let canonHome = home.resolvingSymlinksInPath().standardizedFileURL
        let canonHomeComps = canonHome.pathComponents
        homeComponents = homeComps
        canonicalHome = canonHome
        canonicalHomeComponents = canonHomeComps
        allowedRootComponents = self.allowedRoots.map(\.pathComponents)
        // 对于位于主目录下的允许根，由 canonicalHome + 相对分量构造预期规范根，
        // 绝不在构造期跟随主目录内部的中间符号链接。
        canonicalRootComponents = self.allowedRoots.map { root in
            let comps = root.pathComponents
            if comps.count >= homeComps.count && comps.starts(with: homeComps) {
                return canonHomeComps + Array(comps.dropFirst(homeComps.count))
            }
            if comps.count >= canonHomeComps.count && comps.starts(with: canonHomeComps) {
                return comps
            }
            return comps
        }
    }

    public func validate(_ url: URL) throws -> CleanupValidatedPath {
        guard url.isFileURL, url.path.hasPrefix("/") else {
            throw CleanupPathError.invalidURL
        }

        let requested = url.standardizedFileURL
        let requestedComponents = requested.pathComponents
        let relativeComponents: [String]
        if isDescendantOrEqual(requestedComponents, of: homeComponents) {
            guard requestedComponents != homeComponents else {
                throw CleanupPathError.protectedRoot
            }
            guard allowedRootComponents.contains(where: {
                isDescendantOrEqual(requestedComponents, of: $0)
            }) else {
                throw CleanupPathError.outsideAllowedRoots
            }
            relativeComponents = Array(requestedComponents.dropFirst(homeComponents.count))
        } else if isDescendantOrEqual(requestedComponents, of: canonicalHomeComponents) {
            guard requestedComponents != canonicalHomeComponents else {
                throw CleanupPathError.protectedRoot
            }
            guard canonicalRootComponents.contains(where: {
                isDescendantOrEqual(requestedComponents, of: $0)
            }) else {
                throw CleanupPathError.outsideAllowedRoots
            }
            relativeComponents = Array(requestedComponents.dropFirst(canonicalHomeComponents.count))
        } else {
            throw CleanupPathError.outsideHome
        }
        guard !isDenied(requested) else {
            throw CleanupPathError.denied
        }

        // 逐级 lstat 校验 canonicalHome 到目标之间的每一个路径分量，防止中间段符号链接绕过。
        var current = canonicalHome
        var walkedInfo: (identity: CleanupFileIdentity, isDirectory: Bool, isSymbolicLink: Bool)?
        for component in relativeComponents {
            current.appendPathComponent(component)
            let stepInfo = try identity(at: current)
            guard !stepInfo.isSymbolicLink else {
                throw CleanupPathError.symbolicLink
            }
            walkedInfo = stepInfo
        }
        guard let targetInfo = walkedInfo else {
            throw CleanupPathError.protectedRoot
        }

        let fileInfo = try identity(at: requested)
        guard !fileInfo.isSymbolicLink else {
            throw CleanupPathError.symbolicLink
        }
        guard fileInfo.identity == targetInfo.identity,
              fileInfo.isDirectory == targetInfo.isDirectory
        else {
            throw CleanupPathError.outsideHome
        }

        let canonical = requested.resolvingSymlinksInPath().standardizedFileURL
        let canonicalComponents = canonical.pathComponents
        guard canonicalComponents != canonicalHomeComponents,
              isDescendantOrEqual(canonicalComponents, of: canonicalHomeComponents)
        else {
            throw CleanupPathError.outsideHome
        }
        guard canonicalRootComponents.contains(where: {
            isDescendantOrEqual(canonicalComponents, of: $0)
        }) else {
            throw CleanupPathError.outsideAllowedRoots
        }
        guard !isDenied(canonical) else {
            throw CleanupPathError.denied
        }

        return CleanupValidatedPath(
            requestedURL: requested,
            canonicalURL: canonical,
            identity: fileInfo.identity,
            isDirectory: fileInfo.isDirectory
        )
    }

    public func revalidate(_ path: CleanupValidatedPath) throws {
        let current = try validate(path.requestedURL)
        guard current.canonicalURL == path.canonicalURL,
              current.identity == path.identity,
              current.isDirectory == path.isDirectory
        else {
            throw CleanupPathError.changedSinceScan
        }
    }

    public func isReadable(_ path: CleanupValidatedPath) -> Bool {
        FileManager.default.isReadableFile(atPath: path.canonicalURL.path)
    }

    public func isWritable(_ path: CleanupValidatedPath) -> Bool {
        FileManager.default.isWritableFile(atPath: path.canonicalURL.path)
    }

    public func isDenied(_ url: URL) -> Bool {
        CleanupDeniedPaths.contains(url, homeDirectory: homeDirectory)
    }

    public func contains(_ child: CleanupValidatedPath, within root: CleanupValidatedPath) -> Bool {
        let canonicalWithin = child.canonicalURL != root.canonicalURL
            && isDescendantOrEqual(child.canonicalURL, of: root.canonicalURL)
        let requestedWithin = (child.requestedURL != root.requestedURL
            && isDescendantOrEqual(child.requestedURL, of: root.requestedURL))
            || (child.requestedURL != root.canonicalURL
                && isDescendantOrEqual(child.requestedURL, of: root.canonicalURL))
        return canonicalWithin && requestedWithin
    }

    private func identity(
        at url: URL
    ) throws -> (identity: CleanupFileIdentity, isDirectory: Bool, isSymbolicLink: Bool) {
        var info = stat()
        guard lstat(url.path, &info) == 0 else {
            switch errno {
            case ENOENT, ENOTDIR:
                throw CleanupPathError.missing
            case EACCES, EPERM:
                throw CleanupPathError.permissionDenied
            default:
                throw CleanupPathError.permissionDenied
            }
        }

        let kind = info.st_mode & mode_t(S_IFMT)
        return (
            CleanupFileIdentity(device: UInt64(info.st_dev), inode: UInt64(info.st_ino)),
            kind == mode_t(S_IFDIR),
            kind == mode_t(S_IFLNK)
        )
    }

    private func isDescendantOrEqual(_ candidate: URL, of root: URL) -> Bool {
        isDescendantOrEqual(
            candidate.standardizedFileURL.pathComponents,
            of: root.standardizedFileURL.pathComponents
        )
    }

    private func isDescendantOrEqual(_ candidate: [String], of root: [String]) -> Bool {
        guard candidate.count >= root.count else { return false }
        return candidate.starts(with: root)
    }
}
