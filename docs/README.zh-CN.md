<p align="center">
  <img src="assets/app-icon.png" width="96" alt="Mac小助手">
</p>

<h1 align="center">Mac小助手</h1>

<p align="center">
  原生 Mac 全能工具箱：系统清理与磁盘透视、电池充电限制、菜单栏管理、AI 额度速查、应用分身与 Mach-O / IPA 开发工作台。
</p>


<p align="center">
  <a href="../README.md">English</a>
  · <a href="README.es.md">Español</a>
  · <a href="README.ko.md">한국어</a>
  · <a href="README.ru.md">Русский</a>
</p>

<p align="center">
  <a href="https://github.com/iosrxwy/MacAssistant/actions/workflows/ci.yml"><img src="https://github.com/iosrxwy/MacAssistant/actions/workflows/ci.yml/badge.svg" alt="CI"></a>
  <img src="https://img.shields.io/badge/macOS-13%2B-111111?logo=apple&logoColor=white" alt="macOS 13+">
  <img src="https://img.shields.io/badge/Swift-5.9%2B-F05138?logo=swift&logoColor=white" alt="Swift 5.9+">
  <a href="../LICENSE"><img src="https://img.shields.io/github/license/iosrxwy/MacAssistant" alt="GPL-3.0"></a>
</p>

<p align="center">
  <a href="https://github.com/iosrxwy/MacAssistant/releases"><img src="https://img.shields.io/badge/Download-Releases-0A84FF?style=flat-square&logo=apple&logoColor=white" alt="Download"></a>
  <a href="https://x.com/iOSRXWY"><img src="https://img.shields.io/badge/X-@iOSRXWY-111111?style=flat-square&logo=x&logoColor=white" alt="X"></a>
  <a href="https://t.me/iosrxwy"><img src="https://img.shields.io/badge/Telegram-@iosrxwy-26A5E4?style=flat-square&logo=telegram&logoColor=white" alt="Telegram"></a>
</p>

<p align="center">
  <img src="assets/macassistant-hero-brand.png" alt="系统概览" width="880">
</p>

<p align="center">
  <sub>实时 CPU、内存、磁盘、电池。六种界面语言、六套应用图标与氛围背景均可在「关于软件」切换。</sub>
</p>

## 为什么选择 Mac小助手？

一个轻量的原生工具箱。开源，无遥测。会改动文件的操作，执行前都能先看清楚。

- **应用打不开，拖进来一键修复**：下载的 App 提示「已损坏」或「无法打开」时，拖到应用修复里即可体检。最常见的是系统下载隔离，一键去掉后就能打开，不碰里面的个人数据。
- **磁盘透视与清理**：用矩形树图、气泡图、旭日图看是哪里占满了磁盘。清理缓存、旧版 Xcode 设备支持、工程构建产物和 Docker 时，只动个人文件夹。
- **电池与充电上限**：查看健康度、循环和 USB-C PD。插电办公可以把电量停在 60%–90%，由电源直接供电。
- **菜单栏**：图标分成可见、隐藏、始终隐藏，也能收进悬浮托盘。另一个图标集中看电量、Wi-Fi、音量、蓝牙、能耗和屏幕清洁。
- **访达右键**：返回上级、新建文件、打开终端、复制路径、压缩。菜单可以平铺，也可以收进「Mac 小助手」。
- **AI 额度**：在菜单栏或悬停程序坞图标，查看 Cursor、Codex、Gemini、Antigravity、Claude、Grok、Grok Bot、Muse 还剩多少。
- **卸载、分身和默认应用**：卸载时把应用和资料库数据一起移到废纸篓，也能扫出已删应用留下的文件。微信、浏览器、编辑器可以做独立数据的分身。
- **开发者工具**：程序解析、IPA、DEB、DYLIB 和本机注入。
- **外观**：⌘K 命令面板、Liquid Glass、氛围背景、6 套图标、6 种语言。

## 功能预览

<table>
  <tr>
    <td align="center" width="50%" valign="top">
      <img src="assets/showcase/disk-space.png" alt="磁盘透视与系统清理" width="430">
      <br>
      <b>磁盘透视 &amp; 系统清理</b><br>
      <sub>矩形树图、气泡图、旭日图看大目录。清理只动个人文件夹里的缓存、旧版 DeviceSupport、工程产物和 Docker。</sub>
    </td>
    <td align="center" width="50%" valign="top">
      <img src="assets/showcase/battery-smc.png" alt="电池管理与 SMC 充电上限" width="430">
      <br>
      <b>电池管理 &amp; SMC 充电上限</b><br>
      <sub>插电时把电量停在 60%–90%，由电源直接供电。同时看健康度、循环、温度和 USB-C PD。</sub>
    </td>
  </tr>
  <tr>
    <td align="center" width="50%" valign="top">
      <img src="assets/showcase/menubar-manager.png" alt="导航管理与菜单栏优化" width="430">
      <br>
      <b>导航管理 &amp; 菜单栏优化</b><br>
      <sub>图标分成可见、隐藏、始终隐藏，可收进悬浮托盘。一个图标管能耗、蓝牙、Wi-Fi 和屏幕清洁。</sub>
    </td>
    <td align="center" width="50%" valign="top">
      <img src="assets/showcase/ai-quota.png" alt="AI 额度速查" width="430">
      <br>
      <b>AI 额度速查</b><br>
      <sub>Cursor、Codex、Gemini、Antigravity、Claude、Grok、Grok Bot、Muse。菜单栏可看，悬停程序坞图标会显示果汁水位。</sub>
    </td>
  </tr>
  <tr>
    <td align="center" width="50%" valign="top">
      <img src="assets/showcase/app-care-clones.png" alt="应用分身、智能修复与残留清理" width="430">
      <br>
      <b>应用打不开 · 一键修复</b><br>
      <sub>提示「已损坏」或「无法打开」时，拖进来体检并一键修复。也可做独立数据分身，并扫出已删应用的残留。</sub>
    </td>
    <td align="center" width="50%" valign="top">
      <img src="assets/showcase/binary-inspector.png" alt="程序解析与开发者工作台" width="430">
      <br>
      <b>程序解析 &amp; 开发者工作台</b><br>
      <sub>看签名、权限、依赖和疑似注入，导出 ObjC 头文件，对比两份二进制。旁边是 IPA、DEB、DYLIB 和本机注入。</sub>
    </td>
  </tr>
</table>

<sub>截图仅为示意图，以安装的 App 为准。</sub>

## 完整功能一览

和侧栏同一套分组，一行一项。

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
      <td>缓存、按版本清理 DeviceSupport、工程构建目录、Docker、本地快照，可加白名单。只动主目录</td>
    </tr>
    <tr>
      <td>磁盘透视</td>
      <td>矩形树图、气泡图、旭日图和大文件排行。只读扫描，确认后才移入废纸篓</td>
    </tr>
    <tr>
      <td>内存工具</td>
      <td>压力、CPU、按应用分组、冻结与恢复、调用栈</td>
    </tr>
    <tr>
      <td>电池管理</td>
      <td>健康度、循环、电芯电压、功率和 USB-PD。充电上限 60%–90%、航行模式、高温保护</td>
    </tr>
    <tr>
      <td>开机自启</td>
      <td>用户与全局登录项、后台服务。可关闭不需要的项，并找出已删软件留下的孤立项</td>
    </tr>
    <tr>
      <td>网络工具</td>
      <td>实时速率、端口占用、Ping、DNS 刷新、公网 IP、系统代理，以及多份 hosts 方案切换</td>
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
      <td>软/硬分身，独立数据目录，按分身配代理</td>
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
      <td>可见、隐藏、始终隐藏，悬浮托盘、快捷键和系统图标间距</td>
    </tr>
    <tr>
      <td>右键增强</td>
      <td>上级目录、常用位置、模板与剪贴板新建、终端与编辑器、路径与校验、压缩解压、发送与复制、隐藏文件、文件夹图标。菜单可平铺、混合或收进子菜单</td>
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
      <td>可搜索的命令库，带风险标识</td>
    </tr>
    <tr>
      <td>快捷开关</td>
      <td>访达、截图、隐藏文件等一键切换</td>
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
      <td>IPA 工作台、插件注入、架构瘦身、逐层与 Apple ID 签名、安装和原样提取。不含 FairPlay 脱壳</td>
    </tr>
    <tr>
      <td>注入工具</td>
      <td>本机 Mac 应用的 dylib 注入和插件卸除</td>
    </tr>
    <tr>
      <td>程序解析</td>
      <td>权限与签名、依赖与疑似注入、ObjC 头文件、字符串与符号、已装应用、二进制对比</td>
    </tr>
    <tr>
      <td rowspan="3"><b>支持</b></td>
      <td>环境检查</td>
      <td>查看本机还缺哪些命令行工具，并给出安装方式</td>
    </tr>
    <tr>
      <td>关于软件</td>
      <td>版本和检查更新</td>
    </tr>
    <tr>
      <td>开源许可</td>
      <td>许可证和第三方项目</td>
    </tr>
    <tr>
      <td rowspan="4"><b>外观</b></td>
      <td>命令面板</td>
      <td>按 ⌘K 跳转页面、执行快捷操作、搜索命令</td>
    </tr>
    <tr>
      <td>材质与背景</td>
      <td>Liquid Glass、动态氛围背景，浅色、深色或跟随系统</td>
    </tr>
    <tr>
      <td>应用图标</td>
      <td>经典、键帽、复古 Mac、工具箱、命令窗口、芯片</td>
    </tr>
    <tr>
      <td>界面语言</td>
      <td>简体中文、繁體中文、English、Español、한국어、Русский</td>
    </tr>
  </tbody>
</table>

> 破坏性操作前均会预览，系统应用与正在运行的 Mac小助手始终受保护。开源，无遥测。



## 下载

通用版（Apple Silicon + Intel）：[Releases](https://github.com/iosrxwy/MacAssistant/releases)。需要 macOS 13+。

发布动态：[X @iOSRXWY](https://x.com/iOSRXWY) · [Telegram](https://t.me/iosrxwy)



### 首次打开被拦截？

> [!IMPORTANT]
> 正式版是 **ad-hoc 签名，未经 Apple 公证**。先打开一次，再到 **系统设置 → 隐私与安全性 → 仍要打开**。不要全局关闭 Gatekeeper。



## 构建

```bash
git clone https://github.com/iosrxwy/MacAssistant.git
cd MacAssistant
./build_app.sh release universal
open "dist/Mac小助手.app"
```



## 致谢

[AltSign](https://github.com/rileytestut/AltSign) / [AltStore](https://github.com/altstoreio/AltStore) · [xtool](https://github.com/xtool-org/xtool) · [libimobiledevice](https://libimobiledevice.org) · [Theos](https://github.com/theos/theos) · [zsign](https://github.com/zhlynn/zsign) · [ATBClone](https://github.com/aitobox/ATBClone)

## 许可证

[GNU GPL-3.0](../LICENSE)。对外分发的修改版必须继续以同样许可证提供完整对应源代码。

安全问题见 [SECURITY.md](../SECURITY.md)。
