# agy-acct

**適用於 Antigravity CLI（`agy`）與 Antigravity 2.0 的跨主機多帳號管理與快速切換工具（macOS / Linux）。**

[English](README.md) · **繁體中文**

---

## 為什麼需要 `agy-acct`？

直接在 `agy` 內執行 `/logout` 登出會撤銷權杖，讓其他主機或裝置跟著被迫重登。`agy-acct` 會把官方登入取得的原生 OAuth 憑證安全備份在本機（`0600` 權限），讓你能在多組 Google 帳號之間快速切換 **Antigravity CLI（`agy`）** 與 **Antigravity 2.0**（macOS 桌面版與 Linux SSH 遠端 Hub），不會彼此踢下線。

### 主要特色

- **單機零設定即用**：不建立任何設定檔時，預設只管理目前本機（`local`）。
- **彈性跨主機切換（`set`）**：可一鍵切換全部主機、指定幾台主機，或混搭不同帳號（如 `local=work dev-linux=personal`）。
- **雙環境憑證對齊**：
  - **macOS**：同步更新 Keychain（`service="gemini"`, `account="antigravity"`）、`antigravity-oauth-token` 與 `jetski-standalone-oauth-token`；遠端透過 SSH 切換另一台 Mac 時，會自動透過桌面 `Aqua` LaunchAgent 代理讀寫 Keychain，避開 SSH 下的 `User interaction is not allowed (rc=36)` 限制。
  - **Linux**：同步寫入 `~/.gemini/antigravity-cli/antigravity-oauth-token` 與 `~/.gemini/jetski-standalone-oauth-token`，並安全停止屬於你本人 UID 的 `agy-hub-ssh` `language_server`，下次 SSH 重新連線即自動套用新帳號。
- **不呼叫 `/logout` 的安全新增流程**：`agy-acct add <別名>` 會先暫時備份並清空本機暫存，啟動官方 `agy` 走瀏覽器 OAuth 登入，完成後自動存檔。
- **提供完整 `--json` 輸出**：供第二階段 macOS 原生選單列 GUI 直接呼叫整合。

---

## 系統架構

```mermaid
flowchart LR
    U["使用者 / GUI"] --> CLI["agy-acct CLI (Python 3.9+ 標準函式庫)"]
    CLI -->|"本機或 SSH (BatchMode)"| MAC["macOS 主機"]
    CLI -->|"SSH (BatchMode + stdin JSON)"| LIN["Linux 遠端主機"]

    subgraph MAC ["macOS 主機"]
        direction TB
        AQUA["Aqua LaunchAgent (隨需觸發)"] --> KC["macOS Keychain (gemini/antigravity)"]
        CLI_M["憑證檔 (0600)"]
    end

    subgraph LIN ["Linux 遠端主機"]
        direction TB
        F1["~/.gemini/antigravity-cli/antigravity-oauth-token"]
        F2["~/.gemini/jetski-standalone-oauth-token"]
        LS["優雅停止自己的 agy-hub-ssh language_server"]
    end
```

---

## 安裝方式

### 直接下載預編譯版（GitHub Releases）

我們在 [GitHub Releases](https://github.com/chilung-cgu/agy-acct/releases/latest) 提供 macOS Universal Binary（同時支援 Apple Silicon 與 Intel，需 macOS 14 以上）以及 CLI 壓縮包：

- **macOS 選單列 App（建議桌面使用者下載）**：下載 `AgyAcct-vX.Y.Z-macos-universal.dmg`（或 `.zip`），將 `AgyAcct.app` 拖進 `/Applications`。需要檢查檔案完整性時可比對 `SHA256SUMS.txt`（`shasum -a 256 -c SHA256SUMS.txt`）。
- **已內建 CLI**：`AgyAcct.app/Contents/Resources/agy-acct` 已內包主程式，單純使用 GUI 不必再另行 clone repo；若要在終端機直接呼叫 `agy-acct`，可再安裝 CLI 到 `~/.local/bin`。
- **首次開啟 macOS Gatekeeper 說明**：公開免費專案未搭配付費 Apple Developer 公證簽章，從瀏覽器下載後 macOS 會加上隔離屬性而提示無法驗證開發者。首次啟動前執行一次解除隔離即可（或改用下方從原始碼本機編譯）：
  ```zsh
  xattr -dr com.apple.quarantine /Applications/AgyAcct.app
  open /Applications/AgyAcct.app
  ```
- **Linux / 純 CLI 使用者**：下載 `agy-acct-vX.Y.Z-cli.tar.gz` 解壓後執行 `./scripts/install-cli.sh`。

### 環境需求（從原始碼編譯或執行 CLI）

- **Python 3.9 以上**（僅使用標準函式庫，完全免裝第三方套件；macOS 內建 `/usr/bin/python3` 即可執行）
- 需要登入新帳號的主機上已安裝官方 `agy` CLI
- 若要管理遠端主機，需已設定好 SSH 免密碼登入（`BatchMode=yes`）

### 安裝 CLI

```zsh
git clone https://github.com/chilung-cgu/agy-acct.git
cd agy-acct
./scripts/install-cli.sh
```

若這台 Mac 之後會被另一台電腦透過 SSH 遠端讀寫 Keychain，可加上 `--setup-aqua`：

```zsh
./scripts/install-cli.sh --setup-aqua
```

---

## 新手教學：如何安全取得 Auth 憑證（Onboarding）

你**不需要**手動去翻系統檔案、也不需要從別的工具複製貼上 Token。所有帳號都直接由官方 `agy` 瀏覽器登入取得：

1. **確認本機已有官方 `agy`**：執行 `agy --version` 確認可正常啟動。
2. **執行新增指令**：
   ```zsh
   agy-acct add work
   ```
   工具會自動幫你完成三件事：
   - 備份目前作用中的本機憑證（若中途按 Ctrl+C 取消或失敗會自動還原）。
   - 只清理本機登入檔，**不呼叫 `/logout`**，避免其他設備被登出。
   - 啟動官方 `agy`，引導你在瀏覽器點擊 Google 帳號完成原生授權。
3. **登入完成後退出 `agy`**：看到 CLI 顯示登入成功後，連按兩次 `Ctrl+D` 或輸入 `/exit` 離開，憑證就會自動加密／`0600` 存檔。
4. **確認結果**：
   ```zsh
   agy-acct list
   ```
   若有第二、第三組帳號，再執行 `agy-acct add personal` 依序登入即可。

> 若目前本機已經登入好、或剛在 `Antigravity.app` 內重新驗證取得新 Token，只要執行 `agy-acct save`（或在 macOS 選單列 GUI 點擊 **Update Saved Token**），就會自動推斷帳號、更新儲存庫內的最新 Token 並重新對齊本機憑證。

---

## 多主機設定（選用）

如果只在單台電腦使用，**不需要任何設定檔**。若想跨多台 Mac 與 Linux 主機切換：

1. **執行設定精靈**（會自動掃描 `~/.ssh/config` 讓你挑選主機）：
   ```zsh
   agy-acct init
   ```
   設定檔會保存在 `~/.config/agy-acct/config.json`（權限 `0600`），格式可參考 [config.example.json](config.example.json)。

2. **一鍵把 `agy-acct` 工具與已儲存帳號部署到遠端主機**：
   ```zsh
   agy-acct sync --with-script
   ```
   遠端若為 macOS，工具會自動幫它裝好 Aqua LaunchAgent（預設 label 為 `io.github.agy-acct.keychain`）。

3. **隨時增刪或查詢主機清單**：
   ```zsh
   agy-acct hosts list
   agy-acct hosts scan-ssh
   agy-acct hosts add dev-linux --ssh-target dev-ssh
   agy-acct hosts rm dev-linux
   ```

---

## 常用指令速查

| 指令 | 用途 | 範例 |
| :--- | :--- | :--- |
| `list` (`ls`) | 列出所有已儲存帳號、更新時間與啟用標記 | `agy-acct list` |
| `quota` | 不切換帳號直接查詢所有已存帳號剩餘額度與冷卻時間 | `agy-acct quota --refresh` |
| `status` | 檢查目前主機 Keychain / CLI / App2 憑證狀態 | `agy-acct status` |
| `all-status` | 一次檢查所有已設定主機並顯示總覽表 | `agy-acct all-status` |
| `use` | 只切換當前這台主機 | `agy-acct use work` |
| `set` | 跨主機統一切換或各主機混搭切換 | `agy-acct set local=work dev=personal` |
| `sync` | 同步帳號至遠端（預設依時間保留較新 token） | `agy-acct sync --with-script` |
| `add` | 透過官方登入安全新增帳號（不呼叫 `/logout`） | `agy-acct add personal --restore-prev` |
| `save` | 從目前作用中憑證儲存或更新已存 Token | `agy-acct save [work]` |
| `rm` | 刪除已儲存的備份檔（不影響使用中的登入） | `agy-acct rm personal --all-hosts` |
| `hosts` | 列出、增刪主機或掃描 `~/.ssh/config` | `agy-acct hosts list` |
| `init` | 互動式產生 `~/.config/agy-acct/config.json` | `agy-acct init` |

`set` 常用切法：

```zsh
# 切換全部已設定主機為同一帳號
agy-acct set work

# 只切換指定的幾台主機
agy-acct set work --hosts local,dev-linux

# 混搭不同帳號（沒寫到的主機保持原狀）
agy-acct set local=work dev-linux=personal

# 混搭幾台，其餘已設定主機套用 --default
agy-acct set local=work --default personal
```

---

## 額度監控（免切換帳號查詢餘額與 CD 時間）

不必切換目前使用中的帳號，即可一次查詢所有已儲存帳號的每週與 5 小時剩餘額度及重置倒數時間：

```zsh
agy-acct quota              # 預設使用 10 分鐘快取（~/.cache/agy-acct/quota.json）
agy-acct quota --refresh    # 忽略快取，重新向官方查詢全部帳號
agy-acct quota --sort cd    # 依 Gemini 每週冷卻最快重置排序（可選：name, cd, ready, gemini, claude）
agy-acct quota --ready-only # 只列出尚有 untouched 100%（Ready 待起算）額度的帳號
agy-acct quota --json       # 輸出結構化 JSON
```

在 macOS 選單列 App 的 **Accounts** 分頁中，可直接看到各組模型（Gemini 與 Claude/GPT）的色彩進度條與即時倒數時間；對於剛重置回到 `100%`、尚未送出第一筆請求起算冷卻的區間，會自動標示為 **`Ready`**（並略過尚未真正開始的假性滑動倒數）。工具列支援一鍵切換 **Ready** 篩選與依 **Name**、**Gemini CD Soonest**、**Gemini Ready**、**Most Gemini left**、**Most Claude left** 排序；所選排序模式會保存在 `UserDefaults`（重開 App 後記住上次選擇），並同步套用於 **Hosts** 分頁的 `Switch` 選單（不套用 `Ready` 隱藏篩選，保留所有帳號可切換），選單項目同時顯示精簡額度與 Gemini 每週重置倒數（例如 `alias · G 83% ↻4d 11h · C 100%`）。

**Gemini CD Soonest**（CLI `agy-acct quota --sort cd`）依 Gemini 每週（`W`）重置時間分四層排序：
1. 顯示餘額 `>= 1%` 且倒數中 — 最早重置者優先（同時間依剩餘比例高者、再依別名排序）。
2. 尚未起算冷卻的 `Ready`（`100%`）— 依別名排序。
3. 顯示餘額 `0%` 且倒數中 — 最早重置恢復者優先。
4. 無額度資料、查詢錯誤或需重新登入 — 依別名排序。

### 運作方式與合規性說明

- **僅透過官方 `agy` 執行期查詢**：不同於部分第三方工具直接拿 OAuth token 呼叫內部 API，`agy-acct quota` 是逐一透過未修改的官方 `agy usage --json` 指令查詢，憑證僅由官方執行檔本身使用。
- **獨立暫存隔離執行**：非作用中帳號會在權限 `0700` 的獨立暫存 `HOME` 內搭配 `AGY_CLI_FORCE_FILE_TOKEN_STORAGE=1` 執行（完成後立即刪除暫存目錄），不會動到正式 Keychain 或正在登入的 session；若查詢過程中官方自動輪換 `refresh_token`，會安全回寫至 `~/.gemini/antigravity-cli/accounts/`（`0600`）。
- **已知限制**：
  - 需本機安裝官方 `agy` **1.5.22 以上**（支援 `agy usage --json`）。
  - 隔離機制仰賴 `agy` 內部的未公開環境變數 `AGY_CLI_FORCE_FILE_TOKEN_STORAGE`，未來官方改版可能失效（屆時僅額度查詢會降級顯示錯誤，不影響帳號切換核心功能）。
  - 僅在本機執行（不經 SSH），且成功結果預設快取 10 分鐘（`--max-age 600`）。

---

## 安全守則與已知限制

- **嚴禁將憑證與個人設定推進 Git**：OAuth `refresh_token` 存放在 `~/.gemini/antigravity-cli/accounts/`（目錄 `0700`、檔案 `0600`），主機清單在 `~/.config/agy-acct/config.json`（`0600`），請勿納入版本控制。
- **不在命令列傳遞密鑰**：跨主機同步與寫入皆透過 `stdin` JSON 傳遞並以原子寫入保護。
- **macOS `Antigravity.app` 需重開生效**：桌面版 `Antigravity.app` 會快取記憶體中的登入狀態，切換完成後 `agy` CLI 會立即生效，桌面版請按 `Cmd+Q` 完全關閉再重開（若加 `--restart-app` 也會在偵測到 AI 對話執行中時自動保護略過）。
- **相依於官方本地憑證格式**：本工具仰賴 Antigravity 目前的 Keychain 與 JSON 憑證格式，若未來官方調整儲存機制需同步更新。

---

## macOS 選單列 GUI（`AgyAcct.app`）

`macos/` 目錄提供原生 macOS 選單列介面，採用 **SwiftPM ＋ AppKit `NSStatusItem` ＋ 浮動半透明 `NSPanel` ＋ SwiftUI** 打造（無 Dock 圖示、不依賴 Electron）。

- **展開或手動才重整**：不做背景 SSH 輪詢；若某台主機暫時連線失敗，畫面會保留上次已知帳號並顯示 `CACHED` 標記。
- **版本顯示與更新檢查**：標題列與 **Settings → About** 會顯示目前 App 版本，並最多每 24 小時（或手動點擊檢查）向 GitHub Releases 檢查是否有新版可下載。
- **官方 OAuth 安全新增**：點擊登入會在 Terminal 啟動 `agy-acct add <別名>`，不呼叫 `/logout`。
- **免裝 Xcode 即可編譯**：只需 Apple Swift Command Line Tools（`xcode-select --install`）即可本機建置。

### 本機編譯與啟動

```zsh
./scripts/build-app.sh
open build/AgyAcct.app
```

若要放到 `/Applications` 長駐使用：

```zsh
cp -R build/AgyAcct.app /Applications/
```

> **關於簽章說明**：GitHub Release 與 `scripts/build-app.sh` 均採用 ad-hoc 簽章（`codesign --sign -`），未搭配付費 Apple Developer 公證。從 Releases 下載的 `.dmg`/`.zip` 只需在首次開啟前執行一次 `xattr -dr com.apple.quarantine /Applications/AgyAcct.app` 即可正常使用；若不希望解除隔離，也可改用 `./scripts/build-app.sh` 在自己電腦本機編譯（加上 `--universal` 可編譯 `arm64` + `x86_64`）。

---

## 測試與開發驗證

所有 Python 與 Swift 測試皆在獨立暫存 `HOME` 隔離執行，**不會讀取也不會改動**你正式環境的 `~/.gemini`、`~/.config` 或 Keychain：

```zsh
python3 -m unittest discover -s tests -v
cd macos && swift test
# 若只裝 Command Line Tools（無 Xcode）且遇到 TestingMacros 找不到，可改執行：
# swift test -Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing
```

## 授權

[MIT](LICENSE)
