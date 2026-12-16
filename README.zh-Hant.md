<p align="center">
  <img src="docs/assets/Server.png" alt="micaGOServer" width="120" />
</p>

<div align="center">

# micaGO

[English](README.md) · [简体中文](README.zh-Hans.md) · **繁體中文**

*一個自架的 iMessage 橋接工具。*

[![文件](https://img.shields.io/badge/%E6%96%87%E4%BB%B6-0064E0?style=for-the-badge)](https://github.com/cinmou/micaGO/blob/main/docs/index.zh-Hant.md)
[![官網](https://img.shields.io/badge/%E5%AE%98%E7%B6%B2-007AFF?style=for-the-badge)](https://micago.cinmou.uk)
[![快速上手](https://img.shields.io/badge/%E5%BF%AB%E9%80%9F%E4%B8%8A%E6%89%8B-0A1317?style=for-the-badge)](https://github.com/cinmou/micaGO/blob/main/docs/getting-started.zh-Hant.md)
[![安全模型](https://img.shields.io/badge/%E5%AE%89%E5%85%A8%E6%A8%A1%E5%9E%8B-31A24C?style=for-the-badge)](#安全)
[![遠端存取](https://img.shields.io/badge/%E9%81%A0%E7%AB%AF%E5%AD%98%E5%8F%96-5D6C7B?style=for-the-badge)](https://github.com/cinmou/micaGO/blob/main/docs/remote-access-cloudflare.md)
[![Releases](https://img.shields.io/badge/Releases-B89B5E?style=for-the-badge)](https://github.com/cinmou/micaGO/releases)

</div>

---

## 概覽

micaGO 把 Android、Linux、Windows 與選用網頁端連接到 Mac Messages。Go 後端讀取訊息並內嵌網頁端，原生 micaGO Companion 管理配對、通道與設定，Windows 使用獨立 WinUI 程式。

## 應用程式截圖

### Android 用戶端

|  |  |  |
|:---:|:---:|:---:|
| <img src="docs/assets/Android%201.png" alt="Android 對話列表" width="240" /> | <img src="docs/assets/Android%202.png" alt="Android 設定畫面" width="240" /> | <img src="docs/assets/Android%203.png" alt="Android 對話畫面" width="240" /> |

### 平板用戶端

<p align="center">
  <a href="docs/assets/Pad%201.png"><img src="docs/assets/Pad%201.png" alt="平板分割畫面" width="260" /></a>
  <a href="docs/assets/Pad%202.png"><img src="docs/assets/Pad%202.png" alt="平板對話畫面" width="260" /></a>
  <a href="docs/assets/Pad%203.png"><img src="docs/assets/Pad%203.png" alt="平板設定畫面" width="260" /></a>
</p>

### Windows

<p align="center">
  <a href="docs/assets/windows-chat.png"><img src="docs/assets/windows-chat.png" alt="Windows 用戶端聊天介面" width="260" /></a>
  <a href="docs/assets/windows-chat-dark.png"><img src="docs/assets/windows-chat-dark.png" alt="Windows 用戶端深色聊天介面" width="260" /></a>
  <a href="docs/assets/windows-appearance.png"><img src="docs/assets/windows-appearance.png" alt="Windows 用戶端外觀設定" width="260" /></a>
</p>

### 內嵌網頁端

<p align="center">
  <a href="docs/assets/web-chat.png"><img src="docs/assets/web-chat.png" alt="網頁端淺色模式" width="380" /></a>
  <a href="docs/assets/web-chat-dark.png"><img src="docs/assets/web-chat-dark.png" alt="網頁端深色模式" width="380" /></a>
</p>

### micaGO Companion

<p align="center">
  <a href="docs/assets/Companion1.png"><img src="docs/assets/Companion1.png" alt="micaGO Companion儀表板" width="260" /></a>
  <a href="docs/assets/Companion2.png"><img src="docs/assets/Companion2.png" alt="micaGO Companion配對畫面" width="260" /></a>
  <a href="docs/assets/Companion3.png"><img src="docs/assets/Companion3.png" alt="micaGO Companion設定畫面" width="260" /></a>
</p>

---

## 系統需求

micaGO Companion 需要 macOS 13 或更新版本，以及 Messages 資料的完整磁碟存取權。傳送時 Messages 需執行，並取得相應 Automation 權限。Android 最低 Android 7.0 / API 24。Linux 使用 Flutter 用戶端；Windows 使用原生用戶端，介面主要在 Windows 11 環境驗收。

初次配對建議使用同一 Wi-Fi。公開 HTTPS 為選用功能，使用自己的代理或通道。儲存庫內有某個平台工程不代表它具有相同支援程度。

## 目前功能

收發文字、附件與語音，瀏覽歷史、回覆、回應、貼圖與媒體，支援全域／對話內搜尋及應用程式內檢查更新。用戶端使用本機快取，重新連線後補齊變更。隱藏聊天、隱藏訊息、靜音規則、已讀狀態，以及選用的 Mac 聯絡人姓名與縮圖頭像單向同步（遵循同步控制過濾，本機聯絡人優先）可在多裝置協同。

Android 選用推播支援 UnifiedPush（Web Push）或自建 Firebase（FCM）。內嵌網頁端、Tailscale Serve／Cloudflare Tunnel 遠端存取、保活與 IMCore 訊息操作預設皆關閉，依需求開啟並受系統權限與能力檢測限制。

## 安全

有效期 5 分鐘的一次性邀請給每台裝置發放獨立憑據。遺失裝置可在 Companion 撤銷。LAN HTTPS/WSS 校驗配對憑證指紋，公開 HTTPS 校驗系統信任鏈。預設 HTTP 3000 只用於本機控制/代理，裝置使用 TLS 3001。

FCM 預覽可能包含名字與內容，公開代理可能終止 TLS；這不是應用層端對端加密。詳見[連線](docs/features/connection.md)與[推播隱私](docs/features/notifications.md)。

## 安裝與開發

在 macOS 上用 Homebrew 安裝 micaGO Companion：

```sh
brew tap cinmou/micago https://github.com/cinmou/micaGO.git
brew trust --cask cinmou/micago/micago
brew install --cask cinmou/micago/micago
```

在 Linux（x64）上可從 [Releases](https://github.com/cinmou/micaGO/releases) 下載對應系統安裝包（`.deb`／`.rpm`／可攜式 `.tar.gz`）：

```sh
# Debian / Ubuntu / Linux Mint
sudo apt install ./micaGO-<version>-Linux-amd64.deb

# Fedora
sudo dnf install ./micaGO-<version>-Linux-x86_64.rpm

# openSUSE
sudo zypper install ./micaGO-<version>-Linux-x86_64.rpm

# Arch Linux（使用儲存庫內建的 PKGBUILD 本機打包安裝）
cd MicaGoFlutterClient/linux/packaging/aur && makepkg -si
```

> `.deb` 與 `.rpm` 會自動安裝至 `/opt/micago`、建立 `/usr/bin/micaGO` 指令並註冊桌面啟動器與圖示（隨後續 CI 發版產物提供；各發行版仍可繼續使用可攜版 `micaGO-<version>-Linux.tar.gz`）。

下載 Mac 與對應用戶端，把 Companion 放進應用程式，授權並啟動後端，再產生邀請供用戶端掃碼或貼上 JSON。[快速上手](docs/getting-started.zh-Hant.md)有完整步驟。

開發從[架構](docs/ARCHITECTURE.md)、[建置測試發布](docs/DEVELOPMENT.md)進入，再依任務閱讀功能與平台說明，不必先讀全部文件。

## 致謝

[BlueBubbles](https://github.com/BlueBubblesApp) 與 [imsg](https://imsg.sh) 為 Messages 行為研究提供參考，它們是獨立專案。第三方圖形與函式庫保留各自[聲明](MicaGoWindowsClient/THIRD-PARTY-NOTICES.md)與[符號來源](MicaGoFlutterClient/tool/compat_symbols/NOTICE.md)。

Made with ❤️ for everyone.
