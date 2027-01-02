# agy-acct

**適用於 Antigravity CLI（`agy`）、`Antigravity.app` 與 `Antigravity IDE`（`>= 2.6`）的跨主機多帳號切換、額度監控與離線用量統計工具（macOS / Linux）。**

[English](README.md) · **繁體中文**

---

## 為什麼需要 `agy-acct`？

直接在 `agy` 內執行 `/logout` 登出會撤銷權杖，讓其他主機或裝置跟著被迫重登。`agy-acct` 會將官方登入取得的原生 OAuth 憑證安全備份在本機（`0600` 權限），讓你能在多組 Google 帳號之間安全切換 **Antigravity CLI（`agy`）**、**Antigravity 2.0（`Antigravity.app`）**、**Antigravity IDE（`>= 2.6`）**、獨立 `agy --hub` 服務與 Linux SSH 遠端 Hub，不會彼此踢下線。

### 主要特色

- **安全的 macOS 切換順序（`stop -> write -> restart`）**：先檢查是否有執行中 AI 任務，再依序關閉執行中的 `Antigravity.app` 與共用登入的 `Antigravity IDE.app`（`>= 2.6`）、停止獨立 `agy --hub`（同時支援 `~/.local/bin/agy` 與 `~/.gemini/bin/agy`），寫入憑證後再恢復先前執行的程式，並在 `use --restart-app --json` 誠實回報 `reopen_status`。
- **跨行程鎖與防符號連結寫入**：所有切換、新增、中繼資料更新與查詢時的 token 輪換回寫皆受 `~/.gemini/antigravity-cli/accounts/.switch.lock` 保護（鎖衝突時立即回傳離開碼 `5`），寫入憑證時拒絕 symlink 目標。
- **本機 Hub RPC 身分驗證與忙碌保護**：讀取本機 `127.0.0.1` 的 `daemon/hub_*.json`，透過 `GetUserStatus` 確認執行中用戶端的真實帳號與訂閱方案，並以 `GetAllCascadeTrajectories` 檢查是否有進行中的 AI 對話（存在活體 Hub 但 RPC 無法連線時採 fail-closed 保護），避免中斷進行中的工作。
- **帳號方案偵測（`Pro` / `Ultra` / `Free`）與 `Pro First` 排序**：依手動設定、本機 Hub RPC 觀測或額度群組結構自動判別方案；以標準 `bucket.id` 隔離共用 Gemini 池與專屬模型池（`gemini-shared` vs `gemini-dedicated`）；支援 `--pro-first` 排序、`--ready-scope gemini|any` 與線上 `refresh_token` 輪換回寫。
- **帳號治理與無密鑰設定備份**：透過 `agy-acct meta` 編輯備註、暫停／啟用帳號與覆寫方案；透過 `config-export` / `config-import` 匯出與還原主機清單與帳號偏好設定（**完全不含任何 OAuth / refresh token**）。
- **純離線本機與跨主機用量統計（`agy-acct stats`）**：以唯讀方式解析本機 `~/.gemini/antigravity/conversations/*.db` 與 `~/.gemini/antigravity-cli/conversations/*.db`，統計 Token 用量、快取命中率、TTFT 中位數與生成速度（tok/s），並支援 `--all-hosts` 透過 SSH 彙整遠端主機用量（依 `machine_id` 自動去重、備援別名自動容錯切換、2% 對數直方圖還原跨主機中位數），零 Google API 呼叫、無任何計費估算。
- **單機零設定即用，也支援跨主機 SSH 切換（`set`）**：不建立設定檔就能管理 `local`，也可透過免密碼 SSH（`BatchMode=yes`）一次切換全部或混搭主機帳號（如 `local=work dev-linux=personal`）。
- **雙環境憑證對齊**：
  - **macOS**：同步更新 Keychain（`service="gemini"`, `account="antigravity"`）、`antigravity-oauth-token` 與 `jetski-standalone-oauth-token`；透過 SSH 遠端切換另一台 Mac 時，會透過桌面 `Aqua` LaunchAgent 代理讀寫 Keychain，避開 `User interaction is not allowed (rc=36)` 限制。
  - **Linux**：同步寫入 `~/.gemini/antigravity-cli/antigravity-oauth-token` 與 `~/.gemini/jetski-standalone-oauth-token`，並安全停止屬於自己 UID 的 `agy-hub-ssh` `language_server`，下次 SSH 重連即套用新帳號。
- **原生 macOS 選單列 App（`AgyAcct.app`）**：原生 SwiftUI ＋ AppKit 浮動面板，包含 `Hosts`、`Accounts`、`Stats`、`Settings` 四個分頁，支援英文／繁體中文即時切換、開機自動啟動、隱私模式與視窗開啟時檔案監聽自動重整。

---

## 系統架構

```mermaid
flowchart LR
    U["使用者 / AgyAcct.app"] --> CLI["agy-acct CLI (Python 3.9+ 標準函式庫)"]
    CLI -->|"本機或 SSH (BatchMode)"| MAC["macOS 主機"]
    CLI -->|"SSH (BatchMode + stdin JSON)"| LIN["Linux 遠端主機"]

    subgraph MAC ["macOS 主機"]
        direction TB
        AQUA["Aqua LaunchAgent (隨需觸發)"] --> KC["macOS Keychain (gemini/antigravity)"]
        CLI_M["憑證檔 (0600) + .switch.lock"]
        HUB["本機 Hub RPC (127.0.0.1 daemon/hub_*.json)"]
        STATS["離線 SQLite 統計 (唯讀 conversations/*.db)"]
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

### 方式一：透過 Homebrew Cask 安裝（macOS — 一次裝好選單列 App 與 CLI）

透過 Homebrew Cask 可一次安裝 `/Applications/AgyAcct.app`，並自動將 `AgyAcct.app/Contents/Resources/agy-acct` 連結為終端機可直接呼叫的 `agy-acct` 指令：

```zsh
brew tap chilung-cgu/tap https://github.com/chilung-cgu/agy-acct.git
brew install --cask chilung-cgu/tap/agy-acct
```

- **首次開啟 macOS Gatekeeper 說明**：本開源專案採 ad-hoc 簽章、未搭配付費 Apple Developer 公證，macOS 預設會替下載的 App 加上隔離屬性。安裝時可直接加上 `--no-quarantine`：
  ```zsh
  brew install --cask --no-quarantine chilung-cgu/tap/agy-acct
  ```
  或安裝完成後手動解除隔離一次再開啟：
  ```zsh
  xattr -dr com.apple.quarantine /Applications/AgyAcct.app
  open /Applications/AgyAcct.app
  ```
- **移除方式**：`brew uninstall --cask agy-acct` 會移除 App 與 CLI 連結；若加上 `--zap`，只會額外清除偏好設定與 `~/.cache/agy-acct`，**不會刪除** `~/.gemini/antigravity-cli/accounts/` 內的帳號憑證或 `~/.config/agy-acct/` 主機設定。

### 方式二：直接下載預編譯版（GitHub Releases）

我們在 [GitHub Releases](https://github.com/chilung-cgu/agy-acct/releases/latest) 提供 macOS Universal Binary（同時支援 Apple Silicon 與 Intel，需 macOS 14 以上）以及跨平台 CLI 壓縮包：

- **macOS 選單列 App**：下載 `AgyAcct-vX.Y.Z-macos-universal.dmg`（或 `.zip`），將 `AgyAcct.app` 拖進 `/Applications`。可搭配 `shasum -a 256 -c SHA256SUMS.txt` 驗證完整性。
- **已內建 CLI**：`AgyAcct.app/Contents/Resources/agy-acct` 已內包 CLI 主程式，單純使用 GUI 不必再 clone repo；若想在終端機直接輸入 `agy-acct`，可改用上方 Homebrew Cask 安裝，或自行建立連結到 `~/.local/bin/agy-acct`。
- **首次開啟解除隔離**（或改用下方從原始碼本機編譯）：
  ```zsh
  xattr -dr com.apple.quarantine /Applications/AgyAcct.app
  open /Applications/AgyAcct.app
  ```
- **Linux / 純 CLI 使用者**：下載 `agy-acct-vX.Y.Z-cli.tar.gz` 解壓後執行 `./scripts/install-cli.sh`。

### 方式三：從原始碼安裝

**環境需求：**
- **Python 3.9 以上**（僅使用標準函式庫，免裝第三方套件；macOS 內建 `/usr/bin/python3` 即可執行）
- 需要新增帳號（`agy-acct add`）或查詢額度（`agy-acct quota`）的主機上已安裝官方 [`agy`](https://antigravity.google) CLI
- 若要管理遠端主機，需已設定 SSH 免密碼登入（`BatchMode=yes`）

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

你**不需要**手動去翻系統檔案，也不需要從其他工具複製貼上 Token。所有帳號都直接由官方 `agy` 瀏覽器 OAuth 登入取得：

1. **確認本機已有官方 `agy`**：執行 `agy --version` 確認可正常啟動。
2. **執行新增指令**：
   ```zsh
   agy-acct add work
   ```
   工具會自動完成以下步驟：
   - 取得 `.switch.lock` 並備份目前作用中的本機憑證（若中途按 Ctrl+C 取消或失敗會自動還原）。
   - 只清理本機暫存登入檔，**不呼叫 `/logout`**，避免其他設備被登出。
   - 啟動官方 `agy`，引導你在瀏覽器點擊 Google 帳號完成原生授權。
3. **登入完成後退出 `agy`**：確認登入成功後，連按兩次 `Ctrl+D` 或輸入 `/exit` 離開，憑證即會以 `0600` 權限存檔。
4. **確認結果**：
   ```zsh
   agy-acct list
   ```
   若有第二、第三組帳號，再執行 `agy-acct add personal` 依序登入即可。

> 若本機已經登入好、或剛在 `Antigravity.app` 內重新驗證取得新 Token，只要執行 `agy-acct save`（或在 macOS 選單列 GUI 點擊 **Update Saved Token**），就會自動更新儲存庫內的最新 Token 並重新對齊本機憑證。

---

## 多主機設定（選用）

如果只在單台電腦使用，**不需要任何設定檔**。若想跨多台 Mac 與 Linux 主機切換：

1. **執行設定精靈**（自動掃描 `~/.ssh/config` 讓你挑選主機）：
   ```zsh
   agy-acct init
   ```
   設定檔會保存在 `~/.config/agy-acct/config.json`（權限 `0600`），格式可參考 [config.example.json](config.example.json)。

2. **一鍵把 `agy-acct` 工具與已儲存帳號部署到遠端主機**：
   ```zsh
   agy-acct sync --with-script
   ```
   遠端若為 macOS，會自動安裝並啟動 Aqua LaunchAgent（預設 label 為 `io.github.agy-acct.keychain`）。

3. **隨時增刪或查詢主機清單**：
   ```zsh
   agy-acct hosts list
   agy-acct hosts scan-ssh
   agy-acct hosts add dev-linux --ssh-target dev-box
   agy-acct hosts rm dev-linux
   ```

---

## 常用指令速查

| 指令 | 用途 | 範例 |
| :--- | :--- | :--- |
| `list` (`ls`) | 列出已儲存帳號、方案、備註、暫停狀態與更新時間 | `agy-acct list --json` |
| `quota` | 免切換帳號查詢所有已存帳號剩餘額度、方案與 CD 時間 | `agy-acct quota --sort cd --pro-first` |
| `status` | 檢查目前主機 Keychain / CLI / App2 / IDE / Hub RPC 狀態 | `agy-acct status --json` |
| `all-status` | 一次檢查所有已設定主機並顯示總覽表 | `agy-acct all-status --json` |
| `use` | 只切換當前這台主機（macOS 採 `stop -> write -> restart`） | `agy-acct use work --restart-app --json` |
| `set` | 跨主機統一切換或各主機混搭切換 | `agy-acct set local=work dev-linux=personal` |
| `sync` | 同步帳號至遠端（預設依時間保留較新 token） | `agy-acct sync --with-script` |
| `add` | 透過官方登入安全新增帳號（不呼叫 `/logout`） | `agy-acct add personal --restore-prev` |
| `save` | 從目前作用中憑證儲存或更新已存 Token | `agy-acct save [work]` |
| `rm` | 刪除已儲存的備份檔（不影響使用中的登入） | `agy-acct rm personal --all-hosts` |
| `meta` | 設定帳號備註、暫停／啟用狀態或覆寫方案標籤 | `agy-acct meta work --note "主力" --tier pro` |
| `config-export` | 匯出無密鑰的主機設定與帳號偏好（零 token） | `agy-acct config-export --output backup.json` |
| `config-import` | 匯入無密鑰的主機設定與帳號偏好 | `agy-acct config-import backup.json` |
| `stats` | 純離線解析本機或跨主機 SQLite 對話庫的 Token 與速度統計 | `agy-acct stats --all-hosts --days 7` |
| `hosts` | 列出、增刪主機或掃描 `~/.ssh/config` | `agy-acct hosts list` |
| `init` | 互動式產生 `~/.config/agy-acct/config.json` | `agy-acct init` |

常用切換範例：

```zsh
# 切換全部已設定主機為同一帳號
agy-acct set work

# 只切換指定的幾台主機
agy-acct set work --hosts local,dev-linux

# 混搭不同帳號（沒寫到的主機保持原狀）
agy-acct set local=work dev-linux=personal

# 混搭幾台，其餘已設定主機套用 --default
agy-acct set local=work --default personal

# 切換目前 macOS 主機並安全重啟相關 App，同時輸出 JSON 結果
agy-acct use work --restart-app --json
```

> **離開碼 `5`（鎖衝突）**：若有另一個 `agy-acct`（CLI 或 GUI）正在執行切換或寫入憑證，新呼叫會立即回傳離開碼 `5` 避免競爭破壞 Keychain 或憑證檔。

---

## 額度監控、方案偵測與 `Pro First` 排序

不必切換目前使用中的帳號，即可一次查詢所有已儲存帳號的方案等級、每週與 5 小時剩餘額度及重置倒數：

```zsh
agy-acct quota                                   # 預設使用 10 分鐘快取（~/.cache/agy-acct/quota.json）
agy-acct quota --refresh                         # 忽略快取，重新向官方查詢全部帳號
agy-acct quota --sort cd --pro-first             # 付費方案（Pro/Ultra）優先，依 Gemini 最快重置排序
agy-acct quota --sort cd --no-pro-first          # 維持四層 Gemini CD 排序（暫停帳號仍置底）
agy-acct quota --ready-only                      # 只列出共用 Gemini 尚有 100%（Ready 待起算）的帳號
agy-acct quota --ready-only --ready-scope any    # 任一群組額度區間為 Ready 即納入顯示
agy-acct quota --json                            # 輸出結構化 JSON
```

### 帳號方案偵測（`Pro` / `Ultra` / `Free`）

系統依序透過下列來源決定每個帳號的方案（`ultra`、`pro`、`free` 或 `unknown`），並支援升／降級自動校正：
1. **手動覆寫（`manual`）**：使用 `agy-acct meta <別名> --tier ultra|pro|free` 指定（透過 `--tier auto` 重設時亦會一併清除快取的 `hub_tier`）。
2. **額度與 Hub 自動校正（`inferred`）**：當帳號中途升級（如 `Free -> Pro`）或降級（`Pro/Ultra -> Free`），而 `.meta.json` 仍殘留未重啟 Hub 的舊 `hub_tier` 時，最新額度結構會自動覆蓋並清理過期的 `hub_tier`，同時防止舊 Hub 回寫矛盾標籤造成 ping-pong 迴圈；即使付費帳號的 `5h`/`3p` 區間已耗盡而呈 `disabled`，仍會正確辨識為 `Pro`。
3. **本機 Hub RPC 觀測（`hub`）**：執行 `status`、`save` 或 `quota` 時，若本機執行中的 Hub 回報相符的帳號信箱且未與最新額度結構矛盾，自動將 `GetUserStatus` 取得的方案寫入 `.meta.json`（保留 `Pro` 與 `Ultra` 區分）。
4. **額度結構推論（`inferred`）**：具備 `5h` 區間或 `3p`/Claude 群組者推論為 `Pro`；僅具備 `gemini-weekly` 者推論為 `Free`。

### 標準額度池隔離（Canonical Pool Isolation）

每個額度項目皆會標記標準 `pool` 分類（`gemini-shared`、`gemini-dedicated`、`claude-gpt` 或 `other`）。共用 Gemini 排序（`cd`、`ready`、`gemini`）與 `--ready-scope gemini` 會嚴格略過 `gemini-dedicated` 專屬池（例如 Argon/Carbon 專屬區間），避免專屬池狀態干擾共用 Gemini 的冷卻判讀。

### 排序規則（`Gemini CD Soonest` 搭配 `Pro First`）

啟用 `--sort cd --pro-first`（macOS App 預設開啟 **Pro First**）時，依下列七層規則排序：
1. **付費帳號（`Pro`/`Ultra`）可用額度**（顯示餘額 `>= 1%` 且倒數中）— 最早重置者優先（同時間依剩餘比例高者、再依別名排序）。
2. **付費帳號 `Ready`**（`100%` 尚未起算冷卻）— 依別名排序。
3. **免費／未知帳號可用額度**（`>= 1%` 且倒數中）— 最早重置者優先。
4. **免費／未知帳號 `Ready`**（`100%`）— 依別名排序。
5. **已耗盡（顯示 `0%`）且倒數中** — 最早恢復者優先（同時間付費帳號優先於免費帳號）。
6. **無額度資料、查詢錯誤或需重新登入** — 依別名排序。
7. **已暫停（`disabled`）帳號** — 永遠置於最底端。

關閉 `--no-pro-first`（或關閉 App 內的 **Pro First**）時，啟用中帳號回到四層 CD 排序（可用 -> `Ready` -> 已耗盡 -> 錯誤／缺資料），已暫停帳號同樣置底。

> **`Ready` 與 `100%` 倒數中的差異**：僅當 `reset_time` 缺省或距離 `fetched_at` 符合完整未起算週期（每週約 `7d`、5 小時約 `5h`）時，該額度才會標記為 `Ready`。若遇到保留既有週期排程的獨立 `100%` 補額（例如全站重置或 banked quota 重置），系統仍會顯示真實的 `100% ↻<倒數>`，並在 `Gemini CD Soonest` 排序中歸類至第一層（可用且倒數中）。

### 運作方式與合規性說明

- **僅透過官方 `agy` 執行期查詢**：不同於部分第三方工具直接拿 OAuth token 呼叫內部 API，`agy-acct quota` 是逐一透過未修改的官方 `agy usage --json` 指令查詢，憑證僅由官方執行檔本身使用。
- **隔離執行與線上 Token 輪換回寫**：非作用中帳號會在權限 `0700` 的獨立暫存 `HOME` 內搭配 `AGY_CLI_FORCE_FILE_TOKEN_STORAGE=1` 執行（完成後立即刪除暫存目錄），不動到正式 Keychain 或作用中登入；不論是目前登入中或非作用中帳號，只要查詢過程中官方輪換了 `refresh_token`，`agy-acct` 都會在 `.switch.lock` 保護下安全回寫至 `~/.gemini/antigravity-cli/accounts/<別名>.json`（`0600`）。
- **已知限制**：
  - 需本機安裝官方 `agy` **1.5.22 以上**（支援 `agy usage --json`）。
  - 隔離機制仰賴 `agy` 內部的未公開環境變數 `AGY_CLI_FORCE_FILE_TOKEN_STORAGE`，未來官方改版可能調整或移除（屆時僅額度查詢降級顯示錯誤，不影響帳號切換核心功能）。
  - 僅在本機執行（絕不透過 SSH 查詢），成功結果預設快取 10 分鐘（`--max-age 600`）。

---

## 帳號治理與無密鑰設定備份

可為帳號加上備註、將不常輪換的帳號設為暫停，或覆寫方案標籤，完全不影響憑證檔案：

```zsh
# 設定帳號備註與方案覆寫
agy-acct meta work --note "主力工作帳號" --tier pro

# 暫停或恢復帳號（暫停後自動移至清單底端並顯示 PAUSED 標籤）
agy-acct meta backup --disable
agy-acct meta backup --enable

# 恢復為自動偵測方案（Hub RPC -> 額度結構推論）
agy-acct meta work --tier auto
```

安全備份或移轉主機清單與帳號偏好設定到新電腦：

```zsh
agy-acct config-export --output agy-acct-config.json
agy-acct config-import agy-acct-config.json
```

> **零密鑰匯出保證**：`config-export` 僅包含 `schema_version`、主機清單（`config.json`）與非機敏 `account_meta`（`note`、`disabled`、`tier_override`），**絕不匯出**任何 OAuth access token、refresh token 或 CSRF token。

---

## 離線本機與跨主機用量統計（`stats`）

完全離線統計本機與各台遠端開發機（SSH Remote）的 Antigravity 對話 Token 用量與生成效能：

```zsh
agy-acct stats                          # 本機預設 7 天摘要
agy-acct stats --days 30                # 本機最近 30 天
agy-acct stats --all-hosts --days 7     # 彙整本機與全部已設定遠端 SSH 主機
agy-acct stats --all-hosts --days all --json
```

- **100% 離線且唯讀**：同時掃描 `~/.gemini/antigravity/conversations/*.db` 與 `~/.gemini/antigravity-cli/conversations/*.db`（依對話檔名自動去重；嚴格排除 `antigravity-ide`），僅使用 Python 標準函式庫 `sqlite3` 與精簡 protobuf 解析器。若資料庫有非空 `.db-wal`，會先複製 db/wal/shm 至暫存目錄再讀取，**絕不修改**原始資料庫檔案。
- **跨主機彙整（`--all-hosts`）**：
  - 透過 SSH 平行向已設定主機查詢 `~/.local/bin/agy-acct stats --days <window> --json --include-hist`。
  - **`machine_id` 自動去重與備援別名容錯切換**：每台主機回報非機敏 12 碼 SHA-256 `machine_id`（依 `/etc/machine-id`、`/var/lib/dbus/machine-id`、macOS `IOPlatformUUID` 或 FQDN 推算）。指向同一台實體主機的多組 SSH 別名（如內網、Tailnet、公網 IP）會自動分組——僅查詢主別名，成功時略過備援別名，失敗時自動切換至備援別名，絕不重複計算用量。
  - **跨主機中位數還原**：各模型以精簡 2% 對數直方圖（`ttft_log_hist`、`tps_log_hist`）傳遞分布，無需回傳原始樣本陣列即可準確還原全局與各模型中位數。
  - **單機優雅降級**：遠端結果與 `host -> machine_id` 對映快取於 `~/.cache/agy-acct/remote_stats.json`（`0600`）；各主機清楚標示 `ok`、`cached`、`offline` 或 `needs_script_sync`（遠端仍為舊版腳本時，執行 `agy-acct sync --with-script` 即可啟用）。
- **增量本機快取**：本機解析結果依 `(db_mtime, db_size, wal_mtime, wal_size)` 快取於 `~/.cache/agy-acct/stats.json`（暫時性 DB 讀取錯誤不會污染快取）。
- **統計指標**：掃描對話數、生成次數、Input / Output / Cache Read 總 Token 數、快取命中率（%）、TTFT 中位數（ms）、生成速度中位數（tok/s）、各主機明細與各模型明細。
- **零外部 API 呼叫、無計費估算**：不發送任何外部 API 請求，也不附帶任何價格或匯率試算。

---

## macOS 選單列 GUI（`AgyAcct.app`）

`macos/` 目錄提供原生 macOS 選單列介面，採用 **SwiftPM ＋ AppKit `NSStatusItem` ＋ 浮動半透明 `NSPanel` ＋ SwiftUI** 打造（無 Dock 圖示、不依賴 Electron）。

### 四大功能分頁

- **Hosts（主機狀態與切換）**：
  - 清楚區分憑證寫入狀態與執行中用戶端驗證結果（**`Hub Verified`** / **`Unconfirmed`**），並在遠端卡片直接顯示零額外 SSH 成本的 CLI 版本標籤（最新版顯示低干擾 `vX.Y.Z`，舊版以橘色 `需同步` 提醒）。
  - 偵測到 AI 代理執行中時顯示 **`Busy`** 保護標籤並阻擋誤觸重啟。
  - 重開 `Antigravity.app` 時如實顯示並保留 `reopen_status`（如成功重啟、忙碌略過、關閉逾時或失敗），單一主機切換改採單機快速重整，不必等待全部遠端 SSH。
  - **Switch** 選單沿用你的排序設定（不套用 `Ready` 隱藏篩選，確保所有帳號皆可切換），並顯示付費方案徽章（`[Pro]`/`[Ultra]`）、精簡額度與 Gemini 每週重置倒數。
- **Accounts（帳號與額度）**：
  - 頂部精簡 **群組摘要列**（`Pro · Free · Ready · Avg W%`）與即時搜尋列（可搜尋別名、信箱或備註）。
  - 工具列提供可記憶狀態的 **`Pro First`** 開關（預設開啟）、**`Ready (N)`** 篩選、排序選單與手動重新整理。
  - 帳號卡片顯示 **`PRO`** / **`ULTRA`** / **`FREE`** 與 **`PAUSED`** 徽章、備註文字，並可透過行內 **`...`** 選單直接編輯備註、暫停／啟用或指定方案（`Auto` / `Pro` / `Ultra` / `Free`）。
  - 輕量化設計：面板關閉時完全卸載 SwiftUI 計時器與視覺特效（背景待機零 CPU 消耗），並抑制內部寫入觸發的自我重整，僅在開啟時監聽 `quota.json` 與 `.meta.json`。
- **Stats（離線統計）**：
  - 隨需載入離線統計（切換至 **Stats** 分頁時才讀取），支援 **本機 / 全部主機** 切換（預設 **全部主機**，可記憶偏好）與 `7 天` / `30 天` / `全部` 區間，呈現總 Token、快取命中率、TTFT、tok/s、精簡 **各主機明細**（`OK` / `快取` / `離線` / `需同步`）與各模型明細。
- **Settings（設定與隱私）**：
  - **Launch at Login（開機自動啟動）**（`SMAppService.mainApp`）、**English / 繁體中文** 介面語言切換、**Privacy Mode（隱私模式，僅顯示別名、隱藏信箱）**、**匯出／匯入無密鑰設定**、GitHub Releases 更新檢查（最多每 24 小時或手動點擊檢查），以及清楚區分「本機 `agy usage` 查詢」與「手動觸發 SSH 同步」的隱私與安全說明。

### 本機編譯與啟動

```zsh
./scripts/build-app.sh
open build/AgyAcct.app
```

若要編譯 Universal Binary（`arm64` + `x86_64`）並安裝到 `/Applications`：

```zsh
./scripts/build-app.sh --universal
cp -R build/AgyAcct.app /Applications/
```

> **關於簽章說明**：GitHub Release 與 `scripts/build-app.sh` 均採用 ad-hoc 簽章（`codesign --sign -`），未搭配付費 Apple Developer 公證。從 Releases 下載的 `.dmg`/`.zip`（或未加 `--no-quarantine` 的 Homebrew 安裝）只需在首次開啟前執行一次 `xattr -dr com.apple.quarantine /Applications/AgyAcct.app` 即可正常使用；若不希望解除隔離，也可直接在本機執行 `./scripts/build-app.sh` 自行編譯。

---

## 安全切換機制、隱私守則與已知限制

- **macOS 安全切換流程**：加上 `--restart-app` 時，會先經由本機 Hub RPC（`GetAllCascadeTrajectories`）確認無執行中對話（若存在活體 Hub 但 RPC 無法連線則採 fail-closed 保護略過）。確認安全後才依序關閉 `Antigravity.app` 與共用登入的 `Antigravity IDE.app`（`>= 2.6`）、停止獨立 `agy --hub`、寫入憑證並重開原本執行的程式，且會實際驗證 PID 結束狀態後再回報精確 `reopen_status`（`restarted`、`not-running`、`skipped-active-agent`、`skipped-busy-hub`、`quit-failed`、`quit-timeout`、`not-requested`）。
- **本機 Hub 回環 RPC 安全性**：僅讀取權限 `0600` 的 `~/.gemini/antigravity/daemon/hub_*.json`，檢查 PID 存活、UID 一致與執行檔路徑符合 Antigravity/`agy`，只連往 `127.0.0.1` 並停用 proxy 與重導向，且絕不在日誌或輸出中印出 CSRF token。
- **本機與遠端行為界線透明**：額度查詢（`agy usage`）、本機 Hub RPC 與離線 `stats` 皆只在本機執行；只有當你明確執行跨主機指令（`all-status`、`set`、`sync`）或在 Hosts 分頁點擊重整／切換時才會透過 SSH 連線遠端主機。
- **嚴禁將憑證與個人設定推進 Git**：OAuth `refresh_token` 存放在 `~/.gemini/antigravity-cli/accounts/`（目錄 `0700`、檔案 `0600`），主機清單在 `~/.config/agy-acct/config.json`（`0600`），請勿納入版本控制。
- **不在命令列傳遞密鑰**：跨主機同步與寫入皆透過 SSH `stdin` JSON 傳遞並搭配 `0600` 原子寫入保護。
- **相依於官方本地格式**：本工具仰賴 Antigravity 目前的 Keychain、JSON 憑證、本機 Hub 設定檔與對話 SQLite 結構，未來官方改版時可能需要同步調整。

---

## 測試、封裝與開發驗證

所有 Python 與 Swift 測試皆在獨立暫存 `HOME` 隔離執行，**不會讀取也不會改動**正式環境的 `~/.gemini`、`~/.config`、`~/Library/Preferences` 或 Keychain：

```zsh
python3 -m unittest discover -s tests -v
cd macos && swift test
# 若只裝 Command Line Tools（無 Xcode）且遇到 TestingMacros 找不到，可改執行：
# swift test -Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing
```

檢查 Homebrew Cask 與封裝腳本語法：

```zsh
ruby -c Casks/agy-acct.rb
bash -n scripts/update-cask.sh scripts/package-release.sh scripts/build-app.sh
```

執行 `./scripts/package-release.sh <version>` 產生發行包後，可用下列指令自動更新 [Casks/agy-acct.rb](Casks/agy-acct.rb) 的版本號與 SHA-256：

```zsh
./scripts/update-cask.sh 0.3.0
```

## 授權

[MIT](LICENSE)
