<div align="center">
  <img src="assets/app-icon.png" width="104" height="104" alt="Mac小助手">
  <h1>Mac小助手</h1>
  <p><b>原生 Mac 全能工具箱：系统清理与磁盘透视、电池充电限制、菜单栏管理、AI 额度速查、应用分身与 Mach-O / IPA 开发工作台。</b></p>
  <p><sub>纯原生 SwiftUI 构建 · 通用版（Apple Silicon &amp; Intel）· 无遥测 · 破坏性操作前一律可预览</sub></p>

  <p>
    <a href="../README.md">English</a>
    · <b>简体中文</b>
    · <a href="README.es.md">Español</a>
    · <a href="README.ko.md">한국어</a>
    · <a href="README.ru.md">Русский</a>
  </p>

  <p>
    <a href="https://github.com/iosrxwy/MacAssistant/stargazers"><img src="https://img.shields.io/github/stars/iosrxwy/MacAssistant?style=flat-square&logo=github&label=Stars&labelColor=18181B&color=0A84FF" alt="GitHub Stars"></a>
    <a href="https://github.com/iosrxwy/MacAssistant/releases/latest"><img src="https://img.shields.io/github/v/release/iosrxwy/MacAssistant?style=flat-square&logo=apple&label=Release&labelColor=18181B&color=27272A" alt="最新版本"></a>
    <a href="https://github.com/iosrxwy/MacAssistant/releases"><img src="https://img.shields.io/github/downloads/iosrxwy/MacAssistant/total?style=flat-square&label=Downloads&labelColor=18181B&color=16A34A" alt="总下载量"></a>
    <a href="https://github.com/iosrxwy/MacAssistant/actions/workflows/ci.yml"><img src="https://img.shields.io/github/actions/workflow/status/iosrxwy/MacAssistant/ci.yml?branch=master&style=flat-square&logo=githubactions&logoColor=white&label=CI&labelColor=18181B" alt="CI"></a>
    <img src="https://img.shields.io/badge/macOS-13%2B_Universal-27272A?style=flat-square&logo=apple&logoColor=white&labelColor=18181B" alt="macOS 13+ 通用版">
    <img src="https://img.shields.io/badge/Swift-5.9%2B-F05138?style=flat-square&logo=swift&logoColor=white&labelColor=18181B" alt="Swift 5.9+">
    <a href="../LICENSE"><img src="https://img.shields.io/badge/License-GPL--3.0-16A34A?style=flat-square&labelColor=18181B" alt="GPL-3.0"></a>
  </p>

  <p>
    <a href="https://github.com/iosrxwy/MacAssistant/releases/latest"><img src="https://img.shields.io/badge/下载最新版本-Releases-0A84FF?style=for-the-badge&logo=apple&logoColor=white" alt="下载最新版本"></a>
    <a href="https://t.me/iosrxwy"><img src="https://img.shields.io/badge/Telegram_频道-@iosrxwy-26A5E4?style=for-the-badge&logo=telegram&logoColor=white" alt="Telegram 频道"></a>
    <a href="https://x.com/iOSRXWY"><img src="https://img.shields.io/badge/X-@iOSRXWY-111111?style=for-the-badge&logo=x&logoColor=white" alt="关注 X"></a>
    <a href="https://github.com/iosrxwy/MacAssistant/issues"><img src="https://img.shields.io/badge/反馈与建议-Issues-27272A?style=for-the-badge&logo=github&logoColor=white" alt="提交 Issue"></a>
  </p>

  <p>
    <a href="#核心亮点">核心亮点</a>
    · <a href="#功能预览">功能预览</a>
    · <a href="#完整功能一览">完整功能一览</a>
    · <a href="#下载与安装">下载与安装</a>
    · <a href="#源码构建">源码构建</a>
    · <a href="#频道与社区">频道与社区</a>
    · <a href="#贡献者">贡献者</a>
    · <a href="#星标趋势">星标趋势</a>
  </p>

  <br>

  <img src="assets/macassistant-hero-brand.png" alt="Mac小助手系统概览" width="900">

  <p>
    <sub>实时 CPU、内存、磁盘与电池监控。内置 6 种界面语言、6 套应用图标、Liquid Glass 材质与动态氛围背景，均可在「关于软件」随时切换。</sub>
  </p>
</div>

---

## 核心亮点

<table>
  <tr>
    <td width="50%" valign="top">
      <b>应用打不开，拖进来一键修复</b><br>
      <sub>下载的 App 提示「已损坏」或「无法打开」时，拖入体检即可精准识别隔离属性与签名状态，一键去掉隔离不碰个人数据，也可重签或暂停系统自动更新检查。</sub>
    </td>
    <td width="50%" valign="top">
      <b>磁盘透视与安全清理</b><br>
      <sub>通过矩形树图、气泡图与旭日图直看空间占用；清理缓存、按版本清理 Xcode DeviceSupport、工程产物、Docker 与本地快照时，严格限定在个人主目录内。</sub>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <b>电池健康与 SMC 充电上限</b><br>
      <sub>实时查看健康度、循环次数、电芯电压与 USB-C PD 功率。插电办公可将电量停在 60%–90% 由电源直接供电，并支持航行模式与高温保护。</sub>
    </td>
    <td width="50%" valign="top">
      <b>导航管理与菜单栏优化</b><br>
      <sub>图标分为可见、隐藏、始终隐藏三区，支持悬浮托盘、快捷键与图标间距调节；另以单个图标聚合电量、Wi-Fi、音量、蓝牙、能耗模式与屏幕清洁。</sub>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <b>访达右键增强与桌面图标</b><br>
      <sub>返回上级、常用位置、模板与剪贴板新建、终端与编辑器、路径与校验、压缩解压、隐藏文件，支持平铺或折叠。支持图标改色、粘土贴纸、文件夹换装与 AI 文件夹。</sub>
    </td>
    <td width="50%" valign="top">
      <b>AI 额度速查（菜单栏 &amp; 程序坞悬停）</b><br>
      <sub>直接在菜单栏或鼠标悬停程序坞图标时，用果汁水位实时查看 Cursor、Codex、Gemini、Antigravity、Claude、Grok、Grok Bot 与 Muse 的剩余额度。</sub>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <b>应用卸载、残留清扫与分身多开</b><br>
      <sub>将应用与个人资料库数据安全移入废纸篓、扫描已删应用的孤立残留、按扩展名管理默认打开方式，或创建数据隔离、支持独立代理的软/硬分身。</sub>
    </td>
    <td width="50%" valign="top">
      <b>Mach-O / IPA / DEB 开发者工作台</b><br>
      <sub>签名与权限检查、依赖与疑似注入分析、内置导出 ObjC 头文件、二进制对比，以及 DEB / Theos、DYLIB、IPA 重打包与 Apple ID 签名、本机应用注入。</sub>
    </td>
  </tr>
</table>

> [!TIP]
> **安全边界**：所有破坏性操作执行前均可预览明细，常规清理与卸载均走废纸篓可恢复，系统应用与正在运行的 Mac小助手始终受保护。

---

## 功能预览

<table>
  <tr>
    <td align="center" width="50%" valign="top">
      <img src="assets/showcase/disk-space.png" alt="磁盘透视与系统清理" width="430">
      <br>
      <b>磁盘透视 &amp; 系统清理</b><br>
      <sub>矩形树图、气泡图、旭日图看大目录；清理只动个人文件夹里的缓存、旧版 DeviceSupport、工程产物和 Docker。</sub>
    </td>
    <td align="center" width="50%" valign="top">
      <img src="assets/showcase/battery-smc.png" alt="电池管理与 SMC 充电上限" width="430">
      <br>
      <b>电池管理 &amp; SMC 充电上限</b><br>
      <sub>插电时把电量停在 60%–90% 由电源直接供电，同时实时监测健康度、循环、温度与 USB-C PD。</sub>
    </td>
  </tr>
  <tr>
    <td align="center" width="50%" valign="top">
      <img src="assets/showcase/menubar-manager.png" alt="导航管理与菜单栏优化" width="430">
      <br>
      <b>导航管理 &amp; 菜单栏优化</b><br>
      <sub>图标分成可见、隐藏、始终隐藏，可收进悬浮托盘；一个图标集中管理能耗、蓝牙、Wi-Fi 与屏幕清洁。</sub>
    </td>
    <td align="center" width="50%" valign="top">
      <img src="assets/showcase/ai-quota.png" alt="AI 额度速查" width="430">
      <br>
      <b>AI 额度速查</b><br>
      <sub>支持 Cursor、Codex、Gemini、Antigravity、Claude、Grok、Grok Bot、Muse；菜单栏可看，悬停程序坞图标显示果汁水位。</sub>
    </td>
  </tr>
  <tr>
    <td align="center" width="50%" valign="top">
      <img src="assets/showcase/app-care-clones.png" alt="应用修复、分身与残留清理" width="430">
      <br>
      <b>一键修复、应用分身与孤立残留</b><br>
      <sub>提示「已损坏」或「无法打开」时拖进来一键修复；也可创建独立数据分身，并扫出已删应用残留。</sub>
    </td>
    <td align="center" width="50%" valign="top">
      <img src="assets/showcase/binary-inspector.png" alt="程序解析与开发者工作台" width="430">
      <br>
      <b>程序解析 &amp; 开发者工作台</b><br>
      <sub>查看签名、权限、依赖与疑似注入，导出 ObjC 头文件、对比两份二进制，旁侧整合 IPA、DEB、DYLIB 与本机注入。</sub>
    </td>
  </tr>
</table>

<p align="center"><sub>截图仅为示意图，实际界面随 macOS 版本、浅深外观与语言设置自适应。</sub></p>

---

## 完整功能一览

共 **30 项原生模块**，对应侧栏 **6 大分组**：`系统工具 (7)` · `应用管理 (4)` · `日常工具 (7)` · `开发者工具 (5)` · `支持 (3)` · `外观与交互 (4)`。

<details>
<summary><b>展开查看全部 30 项功能矩阵</b></summary>
<br>

<table>
  <thead>
    <tr>
      <th align="left" width="16%">分类</th>
      <th align="left" width="18%">功能</th>
      <th align="left">说明</th>
    </tr>
  </thead>
  <tbody>
    <tr>
      <td rowspan="7"><b>系统工具</b></td>
      <td>系统概览</td>
      <td>实时 CPU、内存、磁盘和电池</td>
    </tr>
    <tr>
      <td>系统清理</td>
      <td>缓存、按版本清理 DeviceSupport、工程构建目录、Docker、本地快照，可加白名单，仅限主目录</td>
    </tr>
    <tr>
      <td>磁盘透视</td>
      <td>矩形树图、气泡图、旭日图和大文件排行；只读扫描，确认后才移入废纸篓</td>
    </tr>
    <tr>
      <td>内存工具</td>
      <td>内存压力、CPU、按应用分组、进程归属说明、冻结与恢复、调用栈采样</td>
    </tr>
    <tr>
      <td>电池管理</td>
      <td>健康度、循环、电芯电压、功率和 USB-PD；充电上限 60%–90%、航行模式、高温保护</td>
    </tr>
    <tr>
      <td>开机自启</td>
      <td>用户与全局登录项、后台服务；可关闭不需要的项并找出已删软件留下的孤立项</td>
    </tr>
    <tr>
      <td>网络工具</td>
      <td>实时速率、端口占用、Ping、DNS 刷新、公网 IP、系统代理以及多份 <code>/etc/hosts</code> 方案切换</td>
    </tr>
    <tr>
      <td rowspan="4"><b>应用管理</b></td>
      <td>应用修复</td>
      <td>诊断签名与 Gatekeeper、去掉隔离、重新签名，可关闭系统自动更新检查</td>
    </tr>
    <tr>
      <td>应用卸载</td>
      <td>应用和资料库数据移到废纸篓，并可扫描已删应用的孤立残留</td>
    </tr>
    <tr>
      <td>应用分身</td>
      <td>软/硬分身，独立数据目录，按分身配置独立代理</td>
    </tr>
    <tr>
      <td>默认方式</td>
      <td>按扩展名选择或恢复默认打开的应用</td>
    </tr>
    <tr>
      <td rowspan="7"><b>日常工具</b></td>
      <td>导航优化</td>
      <td>一个菜单栏图标整合电量、Wi-Fi、音量、蓝牙、能耗模式和屏幕清洁</td>
    </tr>
    <tr>
      <td>导航管理</td>
      <td>可见、隐藏、始终隐藏三区，悬浮托盘、快捷键和系统图标间距</td>
    </tr>
    <tr>
      <td>右键增强</td>
      <td>上级目录、常用位置、模板与剪贴板新建、终端与编辑器、路径与校验、压缩解压、发送与复制、隐藏文件、文件夹图标</td>
    </tr>
    <tr>
      <td>桌面图标</td>
      <td>改色、粘土贴纸、文件夹造型、AI 文件夹</td>
    </tr>
    <tr>
      <td>额度速查</td>
      <td>菜单栏和程序坞悬停查看 Cursor、Codex、Gemini、Antigravity、Claude、Grok、Grok Bot、Muse 的剩余额度</td>
    </tr>
    <tr>
      <td>命令速查</td>
      <td>可搜索的 macOS 命令库，带安全风险标识</td>
    </tr>
    <tr>
      <td>快捷开关</td>
      <td>访达、截图、隐藏文件等系统开关一键切换</td>
    </tr>
    <tr>
      <td rowspan="5"><b>开发者工具</b></td>
      <td>插件功能</td>
      <td>DEB 制作、检查、转换、重新打包和 Theos 工作流</td>
    </tr>
    <tr>
      <td>依赖工具</td>
      <td>依赖分析，修改 install name 和 rpath</td>
    </tr>
    <tr>
      <td>应用封装</td>
      <td>IPA 工作台、插件注入、架构瘦身、逐层与 Apple ID 签名、安装和原样提取（不含 FairPlay 脱壳）</td>
    </tr>
    <tr>
      <td>注入工具</td>
      <td>本机 Mac 应用的 dylib 注入和已装插件卸除</td>
    </tr>
    <tr>
      <td>程序解析</td>
      <td>权限与签名、依赖与疑似注入、ObjC 头文件、字符串与符号、已装应用、二进制对比</td>
    </tr>
    <tr>
      <td rowspan="3"><b>支持</b></td>
      <td>环境检查</td>
      <td>检测本机缺失的命令行工具并提供安装指引</td>
    </tr>
    <tr>
      <td>关于软件</td>
      <td>版本信息、外观设置与应用内 GitHub Release 检查更新</td>
    </tr>
    <tr>
      <td>开源许可</td>
      <td>许可证说明与第三方开源致谢</td>
    </tr>
    <tr>
      <td rowspan="4"><b>外观与交互</b></td>
      <td>命令面板</td>
      <td>按 <code>⌘K</code> 快速跳转页面、执行快捷操作与搜索命令</td>
    </tr>
    <tr>
      <td>材质与背景</td>
      <td>Liquid Glass、动态氛围背景，支持浅色、深色或跟随系统</td>
    </tr>
    <tr>
      <td>应用图标</td>
      <td>经典、键帽、复古 Mac、工具箱、命令窗口、芯片</td>
    </tr>
    <tr>
      <td>界面语言</td>
      <td>简体中文 · 繁體中文 · English · Español · 한국어 · Русский</td>
    </tr>
  </tbody>
</table>

</details>

---

## 下载与安装

- **运行环境**：macOS 13+ · 通用版（Apple Silicon & Intel）
- **下载地址**：[GitHub Releases](https://github.com/iosrxwy/MacAssistant/releases/latest)
- **应用内更新**：在 **关于软件 → 检查更新** 中可直接从上一版本升级。

> [!IMPORTANT]
> **首次打开被 macOS 拦截？**
> 发行版采用 **ad-hoc 或本机证书签名，未经 Apple 公证**。先双击打开一次，再前往 **系统设置 → 隐私与安全性 → 仍要打开** 即可。请勿全局关闭 Gatekeeper。

---

## 源码构建

```bash
git clone https://github.com/iosrxwy/MacAssistant.git
cd MacAssistant
./build_app.sh release universal
open "dist/Mac小助手.app"
```

运行单元测试：

```bash
swift test
```

---

## 频道与社区

<table>
  <tr>
    <td align="center" width="33%" valign="top">
      <b>Telegram 发布频道</b><br>
      <a href="https://t.me/iosrxwy">@iosrxwy</a><br>
      <sub>新版本发布通知与更新日志推送</sub>
    </td>
    <td align="center" width="33%" valign="top">
      <b>X (Twitter)</b><br>
      <a href="https://x.com/iOSRXWY">@iOSRXWY</a><br>
      <sub>功能预览与日常开发动态</sub>
    </td>
    <td align="center" width="33%" valign="top">
      <b>GitHub Issue 与 PR</b><br>
      <a href="https://github.com/iosrxwy/MacAssistant/issues">Issues</a> · <a href="https://github.com/iosrxwy/MacAssistant/pulls">Pull Requests</a><br>
      <sub>问题反馈、需求建议与代码贡献（<a href="../CONTRIBUTING.md">贡献指南</a>）</sub>
    </td>
  </tr>
</table>

---

## 贡献者

感谢每一位通过代码、Pull Request、Bug 反馈与功能建议帮助 Mac小助手变得更好的朋友：

<table>
  <tr>
    <td align="center" valign="top" width="120">
      <a href="https://github.com/iosrxwy">
        <img src="https://github.com/iosrxwy.png?size=140" width="64" height="64" alt="iosrxwy">
      </a><br>
      <a href="https://github.com/iosrxwy"><b>iosrxwy</b></a><br>
      <sub>作者 · <a href="https://github.com/iosrxwy/MacAssistant/pull/1">PR #1</a></sub>
    </td>
    <td align="center" valign="top" width="120">
      <a href="https://github.com/ShingmoYeung">
        <img src="https://github.com/ShingmoYeung.png?size=140" width="64" height="64" alt="ShingmoYeung">
      </a><br>
      <a href="https://github.com/ShingmoYeung"><b>ShingmoYeung</b></a><br>
      <sub><a href="https://github.com/iosrxwy/MacAssistant/issues/7">#7</a> · <a href="https://github.com/iosrxwy/MacAssistant/issues/9">#9</a></sub>
    </td>
    <td align="center" valign="top" width="120">
      <a href="https://github.com/tonynesss">
        <img src="https://github.com/tonynesss.png?size=140" width="64" height="64" alt="tonynesss">
      </a><br>
      <a href="https://github.com/tonynesss"><b>tonynesss</b></a><br>
      <sub><a href="https://github.com/iosrxwy/MacAssistant/issues/8">#8</a></sub>
    </td>
    <td align="center" valign="top" width="120">
      <a href="https://github.com/Airmbi">
        <img src="https://github.com/Airmbi.png?size=140" width="64" height="64" alt="Airmbi">
      </a><br>
      <a href="https://github.com/Airmbi"><b>Airmbi</b></a><br>
      <sub><a href="https://github.com/iosrxwy/MacAssistant/issues/6">#6</a></sub>
    </td>
    <td align="center" valign="top" width="120">
      <a href="https://github.com/tomatochaoegg">
        <img src="https://github.com/tomatochaoegg.png?size=140" width="64" height="64" alt="tomatochaoegg">
      </a><br>
      <a href="https://github.com/tomatochaoegg"><b>tomatochaoegg</b></a><br>
      <sub><a href="https://github.com/iosrxwy/MacAssistant/issues/5">#5</a></sub>
    </td>
    <td align="center" valign="top" width="120">
      <a href="https://github.com/leafshow">
        <img src="https://github.com/leafshow.png?size=140" width="64" height="64" alt="leafshow">
      </a><br>
      <a href="https://github.com/leafshow"><b>leafshow</b></a><br>
      <sub><a href="https://github.com/iosrxwy/MacAssistant/issues/3">#3</a></sub>
    </td>
    <td align="center" valign="top" width="120">
      <a href="https://github.com/cy920820">
        <img src="https://github.com/cy920820.png?size=140" width="64" height="64" alt="cy920820">
      </a><br>
      <a href="https://github.com/cy920820"><b>cy920820</b></a><br>
      <sub><a href="https://github.com/iosrxwy/MacAssistant/issues/2">#2</a></sub>
    </td>
  </tr>
</table>

<sub>欢迎通过 <a href="https://github.com/iosrxwy/MacAssistant/issues">Issue</a> 或 <a href="https://github.com/iosrxwy/MacAssistant/pulls">Pull Request</a> 参与共建，详见 <a href="../CONTRIBUTING.md">CONTRIBUTING.md</a>。</sub>

---

## 星标趋势

<div align="center">
  <a href="https://star-history.com/#iosrxwy/MacAssistant&Date">
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="https://api.star-history.com/svg?repos=iosrxwy/MacAssistant&type=Date&theme=dark">
      <source media="(prefers-color-scheme: light)" srcset="https://api.star-history.com/svg?repos=iosrxwy/MacAssistant&type=Date">
      <img alt="Star History Chart" src="https://api.star-history.com/svg?repos=iosrxwy/MacAssistant&type=Date" width="680">
    </picture>
  </a>
  <p><sub>如果 Mac小助手为你省下了时间，欢迎点一颗 <a href="https://github.com/iosrxwy/MacAssistant/stargazers">Star</a> 让更多 Mac 用户看到它。</sub></p>
</div>

---

## 致谢

本项目未捆绑下列开源项目的代码或二进制，仅在协议、交互或底层机制上参考其公开实现，特此致谢：

[AltSign](https://github.com/rileytestut/AltSign) / [AltStore](https://github.com/altstoreio/AltStore) · [xtool](https://github.com/xtool-org/xtool) · [libimobiledevice](https://libimobiledevice.org) · [Theos](https://github.com/theos/theos) · [zsign](https://github.com/zhlynn/zsign) · [ATBClone](https://github.com/aitobox/ATBClone) · [Status Trio](https://github.com/Enoch1024/Status-Trio) · [Ice](https://github.com/jordanbaird/Ice) · [Hidden Bar](https://github.com/dwarvesf/hidden) · [AlDente](https://github.com/AppHouseKitchen/AlDente-Charge-Limiter) · [batt](https://github.com/charlie0129/batt)

## 许可证

[GNU GPL-3.0](../LICENSE)。对外分发的修改版必须继续以同样许可证提供完整对应源代码。上方链接的第三方项目仍使用各自的许可证。

安全问题见 [SECURITY.md](../SECURITY.md)。
