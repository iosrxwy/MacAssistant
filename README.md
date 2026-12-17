<p align="center">
  <img src="docs/assets/app-icon.png" width="96" alt="MacAssistant">
</p>

<h1 align="center">MacAssistant</h1>

<p align="center">
  Native macOS all-in-one toolkit — system care, disk & battery, menu bar manager, AI quota, app clones, and Mach-O / IPA developer workbench.
</p>

<p align="center">
  <a href="docs/README.zh-CN.md">简体中文</a>
  · <a href="docs/README.es.md">Español</a>
  · <a href="docs/README.ko.md">한국어</a>
  · <a href="docs/README.ru.md">Русский</a>
</p>

<p align="center">
  <a href="https://github.com/iosrxwy/MacAssistant/actions/workflows/ci.yml"><img src="https://github.com/iosrxwy/MacAssistant/actions/workflows/ci.yml/badge.svg" alt="CI"></a>
  <img src="https://img.shields.io/badge/macOS-13%2B-111111?logo=apple&logoColor=white" alt="macOS 13+">
  <img src="https://img.shields.io/badge/Swift-5.9%2B-F05138?logo=swift&logoColor=white" alt="Swift 5.9+">
  <a href="LICENSE"><img src="https://img.shields.io/github/license/iosrxwy/MacAssistant" alt="GPL-3.0"></a>
</p>

<p align="center">
  <a href="https://github.com/iosrxwy/MacAssistant/releases"><img src="https://img.shields.io/badge/Download-Releases-0A84FF?style=flat-square&logo=apple&logoColor=white" alt="Download"></a>
  <a href="https://x.com/iOSRXWY"><img src="https://img.shields.io/badge/X-@iOSRXWY-111111?style=flat-square&logo=x&logoColor=white" alt="X"></a>
  <a href="https://t.me/iosrxwy"><img src="https://img.shields.io/badge/Telegram-@iosrxwy-26A5E4?style=flat-square&logo=telegram&logoColor=white" alt="Telegram"></a>
</p>

<p align="center">
  <img src="docs/assets/macassistant-hero-brand.png" alt="System overview" width="880">
</p>

<p align="center">
  <sub>Live CPU, memory, disk, and battery. Screenshots in Simplified Chinese; six languages and six app icons are in About.</sub>
</p>

## Why MacAssistant?

A small native toolbox. Open source, no telemetry. Anything that changes files can be previewed first.

- **An app will not open: drop it in and repair it.** When a download says it is damaged or cannot be opened, drop it on App Repair. The usual cause is the download quarantine flag. One click removes it, and the app’s own data stays untouched.
- **Disk space and cleanup.** Treemap, bubble, and sunburst charts show what is using the disk. Cleanup of caches, old Xcode device support, project builds, and Docker stays inside your home folder.
- **Battery and charge limit.** Health, cycle count, and USB-C PD. While plugged in, charging can stop at 60%–90% and the Mac can run from the adapter.
- **Menu bar.** Icons sit in Visible, Hidden, or Always Hidden, or on a floating shelf. Another icon shows battery, Wi-Fi, volume, Bluetooth, energy mode, and screen cleaning.
- **Finder actions.** Parent folder, new file, Terminal, path, archive. The menu can sit in place or fold into Mac Assistant.
- **AI quota.** The menu bar, or a hover on the Dock icon, shows what is left for Cursor, Codex, Gemini, Antigravity, Claude, Grok, Grok Bot, and Muse.
- **Uninstall, clones, and default apps.** Uninstall moves the app and its Library data to the Trash, and can find leftovers from apps already deleted. WeChat, browsers, and editors can have isolated clones.
- **Developer tools.** Binary inspection, IPA, DEB, DYLIB, and local injection.
- **Appearance.** ⌘K command palette, Liquid Glass, scene backgrounds, 6 icons, and 6 languages.

## Feature tour

<table>
  <tr>
    <td align="center" width="50%" valign="top">
      <img src="docs/assets/showcase/disk-space.png" alt="Disk Space & Cleanup" width="430">
      <br>
      <b>Disk Space &amp; System Cleanup</b><br>
      <sub>Treemap, bubbles, and sunburst for large folders. Cleanup of caches, old DeviceSupport, project builds, and Docker stays in your home folder.</sub>
    </td>
    <td align="center" width="50%" valign="top">
      <img src="docs/assets/showcase/battery-smc.png" alt="Battery & SMC Charge Limit" width="430">
      <br>
      <b>Battery &amp; SMC Charge Limit</b><br>
      <sub>While plugged in, stop charging at 60%–90% and run from the adapter. Health, cycles, temperature, and USB-C PD stay on screen.</sub>
    </td>
  </tr>
  <tr>
    <td align="center" width="50%" valign="top">
      <img src="docs/assets/showcase/menubar-manager.png" alt="Menu Bar Manager & Navigation" width="430">
      <br>
      <b>Menu Bar Manager &amp; Navigation</b><br>
      <sub>Visible, Hidden, and Always Hidden, plus a floating shelf. One icon covers energy, Bluetooth, Wi-Fi, and screen cleaning.</sub>
    </td>
    <td align="center" width="50%" valign="top">
      <img src="docs/assets/showcase/ai-quota.png" alt="AI Quota Lookup" width="430">
      <br>
      <b>AI Quota Lookup</b><br>
      <sub>Cursor, Codex, Gemini, Antigravity, Claude, Grok, Grok Bot, and Muse. The menu bar lists them, and a Dock hover shows the juice level.</sub>
    </td>
  </tr>
  <tr>
    <td align="center" width="50%" valign="top">
      <img src="docs/assets/showcase/app-care-clones.png" alt="App Clones, Repair & Orphan Leftovers" width="430">
      <br>
      <b>Will not open · One-click repair</b><br>
      <sub>Drop in an app that says it is damaged or cannot be opened. You can also make an isolated clone, or scan leftovers from deleted apps.</sub>
    </td>
    <td align="center" width="50%" valign="top">
      <img src="docs/assets/showcase/binary-inspector.png" alt="Binary Inspector & Developer Workbench" width="430">
      <br>
      <b>Binary Inspector &amp; Developer Workbench</b><br>
      <sub>Signing, entitlements, dependencies, suspected injection, Objective-C headers, and binary diff, next to IPA, DEB, DYLIB, and local injection.</sub>
    </td>
  </tr>
</table>

<sub>Screenshots are illustrations. The installed app is what you get.</sub>

## Full feature matrix

Same groups as the sidebar, one feature per row.

<table>
  <thead>
    <tr>
      <th align="left" width="18%">Group</th>
      <th align="left" width="22%">Feature</th>
      <th align="left">What it does</th>
    </tr>
  </thead>
  <tbody>
    <tr>
      <td rowspan="7"><b>System</b></td>
      <td>Overview</td>
      <td>Live CPU, memory, disk, and battery</td>
    </tr>
    <tr>
      <td>Cleanup</td>
      <td>Caches, per-version DeviceSupport, project build folders, Docker, and local snapshots, with a whitelist. Home directory only</td>
    </tr>
    <tr>
      <td>Disk Space</td>
      <td>Treemap, bubbles, sunburst, and large files. The scan is read-only. Items move to the Trash only after confirmation</td>
    </tr>
    <tr>
      <td>Memory</td>
      <td>Pressure, CPU, grouping by app, freeze and resume, stack trace</td>
    </tr>
    <tr>
      <td>Battery</td>
      <td>Health, cycles, cell voltage, power, and USB-PD. Charge limit 60%–90%, sailing mode, and heat protection</td>
    </tr>
    <tr>
      <td>Login Items</td>
      <td>User and global login items and background services. Turn items off, and find leftovers from deleted software</td>
    </tr>
    <tr>
      <td>Network</td>
      <td>Live speed, ports, ping, DNS flush, public IP, system proxy, and hosts profiles</td>
    </tr>
    <tr>
      <td rowspan="4"><b>Apps</b></td>
      <td>Repair</td>
      <td>Diagnose signing and Gatekeeper, clear quarantine, re-sign, and turn off automatic macOS update checks</td>
    </tr>
    <tr>
      <td>Uninstall</td>
      <td>Move an app and its Library data to the Trash, and scan leftovers from apps already deleted</td>
    </tr>
    <tr>
      <td>Clones</td>
      <td>Soft or hard clones, isolated data, per-clone proxy</td>
    </tr>
    <tr>
      <td>Default Apps</td>
      <td>Choose or restore the app that opens a file extension</td>
    </tr>
    <tr>
      <td rowspan="7"><b>Everyday</b></td>
      <td>Navigation</td>
      <td>One menu-bar icon for battery, Wi-Fi, volume, Bluetooth, energy mode, and screen cleaning</td>
    </tr>
    <tr>
      <td>Menu Bar</td>
      <td>Visible, hidden, and always hidden, plus a floating shelf, shortcuts, and icon spacing</td>
    </tr>
    <tr>
      <td>Finder Actions</td>
      <td>Parent folders, pinned locations, new files from templates or the clipboard, Terminal and editors, paths and checksums, archives, send and copy, hidden files, folder icons. Flat, mixed, or a submenu</td>
    </tr>
    <tr>
      <td>Desktop Icons</td>
      <td>Recolor, clay stickers, folder costumes, AI folders</td>
    </tr>
    <tr>
      <td>AI Quota</td>
      <td>Menu bar and Dock hover for Cursor, Codex, Gemini, Antigravity, Claude, Grok, Grok Bot, and Muse</td>
    </tr>
    <tr>
      <td>Commands</td>
      <td>Searchable command library with risk labels</td>
    </tr>
    <tr>
      <td>Quick Toggles</td>
      <td>Finder, screenshots, hidden files, and similar switches</td>
    </tr>
    <tr>
      <td rowspan="5"><b>Developer</b></td>
      <td>Plugins</td>
      <td>Create, inspect, convert, and rebuild DEB packages, including the Theos workflow</td>
    </tr>
    <tr>
      <td>Dylibs</td>
      <td>Dependencies, install names, and rpaths</td>
    </tr>
    <tr>
      <td>IPA</td>
      <td>Workbench, plugin injection, thinning, layered and Apple ID signing, install, and extract as-is. No FairPlay dump</td>
    </tr>
    <tr>
      <td>Inject</td>
      <td>Inject a dylib into a local Mac app, or remove a plugin</td>
    </tr>
    <tr>
      <td>Binary</td>
      <td>Entitlements and signing, dependencies and suspected injection, Objective-C headers, strings and symbols, installed apps, binary diff</td>
    </tr>
    <tr>
      <td rowspan="3"><b>Support</b></td>
      <td>Environment</td>
      <td>See which command-line tools are missing, and how to install them</td>
    </tr>
    <tr>
      <td>About</td>
      <td>Version and check for updates</td>
    </tr>
    <tr>
      <td>Open Source</td>
      <td>License and third-party projects</td>
    </tr>
    <tr>
      <td rowspan="4"><b>Appearance</b></td>
      <td>Command Palette</td>
      <td>Press ⌘K to open a page, run a shortcut, or search commands</td>
    </tr>
    <tr>
      <td>Materials</td>
      <td>Liquid Glass, moving scene backgrounds, light, dark, or match the system</td>
    </tr>
    <tr>
      <td>App Icon</td>
      <td>Classic, Keycap, Retro Mac, Toolbox, Command Window, Chip</td>
    </tr>
    <tr>
      <td>Languages</td>
      <td>简体中文, 繁體中文, English, Español, 한국어, Русский</td>
    </tr>
  </tbody>
</table>

> Preview before every destructive action. System apps and the running copy of MacAssistant are always protected. Open source, no telemetry.

## Download

Universal Apple Silicon + Intel: [Releases](https://github.com/iosrxwy/MacAssistant/releases). macOS 13+.

Updates: [X @iOSRXWY](https://x.com/iOSRXWY) · [Telegram](https://t.me/iosrxwy)

### First launch blocked by macOS?

> [!IMPORTANT]
> This release is **ad-hoc signed and not notarized**. Open the app once, then go to **System Settings → Privacy & Security → Open Anyway**. Do not turn Gatekeeper off.

## Build

```bash
git clone https://github.com/iosrxwy/MacAssistant.git
cd MacAssistant
./build_app.sh release universal
open "dist/Mac小助手.app"
```

## Thanks

[AltSign](https://github.com/rileytestut/AltSign) / [AltStore](https://github.com/altstoreio/AltStore) · [xtool](https://github.com/xtool-org/xtool) · [libimobiledevice](https://libimobiledevice.org) · [Theos](https://github.com/theos/theos) · [zsign](https://github.com/zhlynn/zsign) · [ATBClone](https://github.com/aitobox/ATBClone)

## License

[GNU GPL-3.0](LICENSE). Distributed modifications must remain free software under the same license, with complete corresponding source.

Security reports: [SECURITY.md](SECURITY.md).
