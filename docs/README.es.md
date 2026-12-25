<p align="center">
  <img src="assets/app-icon.png" width="96" alt="MacAssistant">
</p>

<h1 align="center">MacAssistant</h1>

<p align="center">
  Caja de herramientas nativa de macOS: mantenimiento, clones, reparación, comandos y sideload.
</p>

<p align="center">
  <a href="../README.md">English</a>
  · <a href="README.zh-CN.md">简体中文</a>
  · <a href="README.ko.md">한국어</a>
  · <a href="README.ru.md">Русский</a>
</p>

<p align="center">
  <a href="https://github.com/iosrxwy/MacAssistant/stargazers"><img src="https://img.shields.io/github/stars/iosrxwy/MacAssistant?style=flat-square&logo=github&label=Stars&labelColor=18181B&color=0A84FF" alt="GitHub Stars"></a>
  <a href="https://github.com/iosrxwy/MacAssistant/releases/latest"><img src="https://img.shields.io/github/v/release/iosrxwy/MacAssistant?style=flat-square&logo=apple&label=Release&labelColor=18181B&color=27272A" alt="Release"></a>
  <a href="https://github.com/iosrxwy/MacAssistant/releases"><img src="https://img.shields.io/github/downloads/iosrxwy/MacAssistant/total?style=flat-square&label=Downloads&labelColor=18181B&color=16A34A" alt="Downloads"></a>
  <a href="https://github.com/iosrxwy/MacAssistant/actions/workflows/ci.yml"><img src="https://img.shields.io/github/actions/workflow/status/iosrxwy/MacAssistant/ci.yml?branch=master&style=flat-square&logo=githubactions&logoColor=white&label=CI&labelColor=18181B" alt="CI"></a>
  <img src="https://img.shields.io/badge/macOS-13%2B_Universal-27272A?style=flat-square&logo=apple&logoColor=white&labelColor=18181B" alt="macOS 13+">
  <a href="../LICENSE"><img src="https://img.shields.io/badge/License-GPL--3.0-16A34A?style=flat-square&labelColor=18181B" alt="GPL-3.0"></a>
</p>

<p align="center">
  <a href="https://github.com/iosrxwy/MacAssistant/releases/latest"><img src="https://img.shields.io/badge/Download-Releases-0A84FF?style=for-the-badge&logo=apple&logoColor=white" alt="Download"></a>
  <a href="https://t.me/iosrxwy"><img src="https://img.shields.io/badge/Telegram-@iosrxwy-26A5E4?style=for-the-badge&logo=telegram&logoColor=white" alt="Telegram"></a>
  <a href="https://x.com/iOSRXWY"><img src="https://img.shields.io/badge/X-@iOSRXWY-111111?style=for-the-badge&logo=x&logoColor=white" alt="X"></a>
</p>

<p align="center">
  <img src="assets/macassistant-hero-brand.png" alt="Resumen del sistema" width="880">
</p>

<p align="center">
  <sub>CPU, memoria, disco y batería en vivo. Capturas en chino simplificado; seis idiomas en Acerca de.</sub>
</p>

## Funciones habituales

<table>
  <tr>
    <td align="center" width="50%" valign="top">
      <img src="assets/screenshots/system-cleanup.png" alt="Limpieza" width="430">
      <br>
      <b>Limpieza</b><br>
      Vista previa de cachés, Derived Data, Docker y Time Machine. Solo el directorio de usuario.
    </td>
    <td align="center" width="50%" valign="top">
      <img src="assets/screenshots/app-clones.png" alt="Clones de apps" width="430">
      <br>
      <b>Clones de apps</b><br>
      Copias aisladas de WeChat, navegadores y editores, con proxy opcional.
    </td>
  </tr>
  <tr>
    <td align="center" width="50%" valign="top">
      <img src="assets/screenshots/desktop-icons.png" alt="Iconos de escritorio" width="430">
      <br>
      <b>Iconos de escritorio</b><br>
      Recolorea iconos de Finder para archivos, carpetas y apps.
    </td>
    <td align="center" width="50%" valign="top">
      <img src="assets/screenshots/ipa-workbench.png" alt="IPA" width="430">
      <br>
      <b>Mesa de trabajo IPA</b><br>
      Inyecta plugins, aligera, extrae cabeceras y firma. Beta.
    </td>
  </tr>
  <tr>
    <td align="center" width="50%" valign="top">
      <img src="assets/screenshots/mac-inject.png" alt="Inyección" width="430">
      <br>
      <b>Inyección en apps Mac</b><br>
      Inyecta un dylib en un <code>.app</code> local. Beta.
    </td>
    <td align="center" width="50%" valign="top">
      <img src="assets/screenshots/environment.png" alt="Entorno" width="430">
      <br>
      <b>Comprobación de entorno</b><br>
      Detecta herramientas que faltan y muestra cómo instalarlas.
    </td>
  </tr>
</table>

### Otras funciones

| Día a día | Desarrollo |
| --- | --- |
| Reparación de apps (dañadas, cuarentena, firmas) | DEB: crear, inspeccionar, convertir, reempaquetar |
| Memoria en vivo y gestión de procesos | DYLIB: dependencias, nombres de instalación, rpath |
| Red: velocidad, puertos, ping, DNS, IP pública | IPA: instalar / extraer tal cual (sin FairPlay) |
| Biblioteca de comandos con etiquetas de riesgo | Mach-O y class-dump |
| Interruptores de Finder, capturas, archivos ocultos | Firma por capas y Apple ID |

Vista previa antes de borrar. Código abierto, sin telemetría.

Fondos de página, barra lateral, color de iconos y seis idiomas en **Acerca de**.

## Descarga

[Releases](https://github.com/iosrxwy/MacAssistant/releases) · macOS 13+ · Apple Silicon e Intel.

### ¿macOS bloquea el primer inicio?

> [!IMPORTANT]
> Esta versión está **firmada ad-hoc y no notarizada**. Ábrela una vez, luego **Ajustes del Sistema → Privacidad y seguridad → Abrir de todos modos**. No desactives Gatekeeper.

## Compilar

```bash
git clone https://github.com/iosrxwy/MacAssistant.git
cd MacAssistant
./build_app.sh release universal
```

## Colaboradores

- **Autor y PRs**: [iosrxwy](https://github.com/iosrxwy) ([PR #1](https://github.com/iosrxwy/MacAssistant/pull/1))
- **Issues y feedback**: [ShingmoYeung](https://github.com/ShingmoYeung) ([#7](https://github.com/iosrxwy/MacAssistant/issues/7), [#9](https://github.com/iosrxwy/MacAssistant/issues/9)) · [tonynesss](https://github.com/tonynesss) ([#8](https://github.com/iosrxwy/MacAssistant/issues/8)) · [Airmbi](https://github.com/Airmbi) ([#6](https://github.com/iosrxwy/MacAssistant/issues/6)) · [tomatochaoegg](https://github.com/tomatochaoegg) ([#5](https://github.com/iosrxwy/MacAssistant/issues/5)) · [leafshow](https://github.com/leafshow) ([#3](https://github.com/iosrxwy/MacAssistant/issues/3)) · [cy920820](https://github.com/cy920820) ([#2](https://github.com/iosrxwy/MacAssistant/issues/2))

## Star History

<p align="center">
  <a href="https://star-history.com/#iosrxwy/MacAssistant&Date">
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="https://api.star-history.com/svg?repos=iosrxwy/MacAssistant&type=Date&theme=dark">
      <source media="(prefers-color-scheme: light)" srcset="https://api.star-history.com/svg?repos=iosrxwy/MacAssistant&type=Date">
      <img alt="Star History Chart" src="https://api.star-history.com/svg?repos=iosrxwy/MacAssistant&type=Date" width="640">
    </picture>
  </a>
</p>

Gracias: [AltSign](https://github.com/rileytestut/AltSign) / [AltStore](https://github.com/altstoreio/AltStore) · [xtool](https://github.com/xtool-org/xtool) · [libimobiledevice](https://libimobiledevice.org) · [Theos](https://github.com/theos/theos) · [zsign](https://github.com/zhlynn/zsign) · [ATBClone](https://github.com/aitobox/ATBClone)

[GNU GPL-3.0](../LICENSE). Las modificaciones distribuidas deben seguir siendo software libre bajo la misma licencia, con el código fuente correspondiente. Los proyectos de terceros enlazados conservan sus propias licencias.

[SECURITY.md](../SECURITY.md)
