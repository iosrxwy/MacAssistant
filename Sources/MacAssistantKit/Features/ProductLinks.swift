import Foundation

public enum ProductLinks {
    /// 开源仓库坐标的唯一来源:改名或迁移账号只需要动这里的 owner / name。
    public enum Repository {
        public static let owner = "iosrxwy"
        public static let name = "MacAssistant"

        public static var slug: String { "\(owner)/\(name)" }

        /// 仓库主页。
        public static var homepage: URL {
            URL(string: "https://github.com/\(slug)")!
        }

        /// Releases 列表页,没有任何发布版本时也能正常打开。
        public static var releasesPage: URL {
            homepage.appendingPathComponent("releases")
        }

        /// 最新正式版接口。仓库不存在或尚未发布任何 release 时返回 404。
        public static var latestReleaseAPI: URL {
            URL(string: "https://api.github.com/repos/\(slug)/releases/latest")!
        }
    }

    public static let github = Repository.homepage
    public static let twitter = URL(string: "https://x.com/iOSRXWY")!
    public static let releaseChannel = URL(string: "https://t.me/iosrxwy")!
    public static let classDumpProject = URL(string: "https://github.com/nygard/class-dump")!
    public static let dsdumpProject = URL(string: "https://github.com/DerekSelander/dsdump")!
    public static let applePlatformSecurity = URL(string: "https://support.apple.com/guide/security/welcome/web")!
    /// Apple ID 签名协议参考：xtool / XKit（Kabir Oberai）。
    public static let xtoolProject = URL(string: "https://github.com/xtool-org/xtool")!
    /// Apple ID 签名协议参考：AltSign（Riley Testut / AltStore）。不捆绑其二进制。
    public static let altSignProject = URL(string: "https://github.com/rileytestut/AltSign")!
    public static let altStore = URL(string: "https://altstore.io")!
    public static let altStoreGitHub = URL(string: "https://github.com/altstoreio/AltStore")!
    public static let libimobiledevice = URL(string: "https://libimobiledevice.org")!
    public static let theosProject = URL(string: "https://github.com/theos/theos")!
    public static let zsignProject = URL(string: "https://github.com/zhlynn/zsign")!
    /// 开源致谢：应用分身隔离思路参考 ATBClone（GPL-3.0），不捆绑其 Python 运行时。
    public static let atbCloneProject = URL(string: "https://github.com/aitobox/ATBClone")!
    /// 菜单栏三合一图标的构图参考 Status Trio（Apache-2.0），在本应用内重绘，不捆绑其程序。
    public static let statusTrioProject = URL(string: "https://github.com/lingyired/status-trio")!
    /// 导航管理分区折叠与布局思路参考开源项目 Ice（MIT）。
    public static let iceProject = URL(string: "https://github.com/jordanbaird/Ice")!
    /// 导航管理分隔符展开/收起交互参考开源项目 Hidden Bar（MIT）。
    public static let hiddenBarProject = URL(string: "https://github.com/dwarvesf/hidden")!
    /// 电池充电限制、航行模式、高温保护与放电交互参考开源项目 AlDente（GPL-3.0）。
    public static let alDenteProject = URL(string: "https://github.com/AppHouseKitchen/AlDente-Charge-Limiter")!
    /// Apple Silicon SMC 充电键（CHTE / CH0B / CHIE / ACLC）控制思路参考开源项目 batt（GPL-2.0）。
    public static let battProject = URL(string: "https://github.com/charlie0129/batt")!
    /// 文件夹造型的灵感来自月维「文件夹换装」。重新绘制，不收录对方的图。
    public static let moonvyFolderDressing = URL(string: "https://moonvy.com/apps/dir-hz/")!
}
