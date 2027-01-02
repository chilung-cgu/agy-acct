# agy-acct

**Multi-account switcher, quota monitor, and offline usage inspector for Antigravity CLI (`agy`), `Antigravity.app`, and `Antigravity IDE` (`>= 2.6`) across macOS and Linux hosts.**

**English** · [繁體中文](README.zh-TW.md)

---

## Why `agy-acct`?

Switching Google accounts directly inside `agy` with `/logout` revokes active sessions and forces repetitive browser logins across every machine. `agy-acct` backs up native OAuth credentials locally (`0600`) and swaps them cleanly across **Antigravity CLI (`agy`)**, **Antigravity 2.0 (`Antigravity.app`)**, **Antigravity IDE (`>= 2.6`)**, standalone `agy --hub` daemons, and Linux SSH remote hubs — without revoking your other machines' login sessions.

### Key Capabilities

- **Safe macOS switch order (`stop -> write -> restart`)**: Checks busy state first, closes running `Antigravity.app` and shared `Antigravity IDE.app` (`>= 2.6`), stops standalone `agy --hub` (supporting both `~/.local/bin/agy` and `~/.gemini/bin/agy`), writes credentials atomically, and restores previously running apps with honest `reopen_status` reporting (`--json` on `use`).
- **Cross-process lock & symlink safety**: Coordinates switches, onboarding, metadata updates, and live token rotation write-backs through `~/.gemini/antigravity-cli/accounts/.switch.lock` (exits with code `5` on contention) and refuses symlink targets when writing credentials.
- **Local Hub RPC verification & busy-agent guard**: Queries local loopback `daemon/hub_*.json` (`127.0.0.1`) to confirm live client identity and exact subscription tier (`GetUserStatus`), and inspects running AI trajectories (`GetAllCascadeTrajectories`, fail-closed) so switching never interrupts an active agent.
- **Tier-aware quota monitor (`Pro` / `Ultra` / `Free`)**: Detects account tiers via Hub RPC, quota bucket structure, or manual override; isolates dedicated Gemini pools from shared Gemini pools via canonical `bucket.id` tags; supports `--pro-first` sorting, unified `--ready-scope gemini|any`, and automatic live refresh-token rotation write-back.
- **Account governance & non-secret config backup**: Annotate, pause/enable, or override tiers with `agy-acct meta`, and back up host/metadata settings with `config-export` / `config-import` (zero refresh tokens).
- **Pure offline local & cross-host usage stats (`agy-acct stats`)**: Inspects local `~/.gemini/antigravity/conversations/*.db` and `~/.gemini/antigravity-cli/conversations/*.db` strictly read-only for token totals, cache hit rate, median TTFT, and median tok/s — and aggregates configured SSH hosts with `--all-hosts` (`machine_id` deduplication, automatic alias failover, and 2% log-histogram medians) with zero Google API calls and zero pricing/currency estimates.
- **Zero-config single host or SSH multi-host (`set`)**: Works immediately on `local`, or switches one host, all hosts, or per-host mixes (`local=work dev-linux=personal`) over passwordless SSH (`BatchMode=yes`).
- **Dual storage synchronization**:
  - **macOS**: Keeps macOS Keychain (`service="gemini"`, `account="antigravity"`), `antigravity-oauth-token`, and `jetski-standalone-oauth-token` aligned — even over SSH, using an on-demand GUI `Aqua` LaunchAgent so `security(1)` never fails with `User interaction is not allowed`.
  - **Linux**: Updates both `~/.gemini/antigravity-cli/antigravity-oauth-token` and `~/.gemini/jetski-standalone-oauth-token`, and gracefully stops your own `agy-hub-ssh` `language_server` so the next SSH reconnect picks up the new account.
- **Native macOS Menu Bar App (`AgyAcct.app`)**: Lightweight SwiftUI + AppKit floating popover with `Hosts`, `Accounts`, `Stats`, and `Settings` tabs, English / 繁體中文 UI switch, Launch at Login, Privacy Mode, and file-watch auto-refresh while open.

---

## Architecture

```mermaid
flowchart LR
    U["User / AgyAcct.app"] --> CLI["agy-acct CLI (Python 3.9+ stdlib)"]
    CLI -->|"Local or SSH (BatchMode)"| MAC["macOS Host"]
    CLI -->|"SSH (BatchMode + stdin JSON)"| LIN["Linux Remote Host"]

    subgraph MAC ["macOS Host"]
        direction TB
        AQUA["Aqua LaunchAgent (on-demand)"] --> KC["macOS Keychain (gemini/antigravity)"]
        CLI_M["Token Files (0600) + .switch.lock"]
        HUB["Local Hub RPC (127.0.0.1 daemon/hub_*.json)"]
        STATS["Local SQLite Stats (read-only conversations/*.db)"]
    end

    subgraph LIN ["Linux Remote Host"]
        direction TB
        F1["~/.gemini/antigravity-cli/antigravity-oauth-token"]
        F2["~/.gemini/jetski-standalone-oauth-token"]
        LS["Stop own agy-hub-ssh language_server"]
    end
```

---

## Installation

### Option 1: Homebrew Cask (macOS — Installs BOTH App and CLI)

Install both the native macOS Menu Bar App (`/Applications/AgyAcct.app`) and the `agy-acct` CLI binary (linked onto your `PATH` from `AgyAcct.app/Contents/Resources/agy-acct`) in one step:

```sh
brew tap chilung-cgu/tap https://github.com/chilung-cgu/agy-acct.git
brew install --cask chilung-cgu/tap/agy-acct
```

- **First-launch Gatekeeper note**: Because open-source release artifacts are ad-hoc signed without paid Apple Developer notarization, macOS quarantines downloaded apps on first open. Either install with `--no-quarantine`:
  ```sh
  brew install --cask --no-quarantine chilung-cgu/tap/agy-acct
  ```
  or clear the quarantine attribute once after installation:
  ```sh
  xattr -dr com.apple.quarantine /Applications/AgyAcct.app
  open /Applications/AgyAcct.app
  ```
- **Uninstall**: `brew uninstall --cask agy-acct` removes the app and CLI symlink; adding `--zap` also clears app preferences and `~/.cache/agy-acct` while leaving saved credentials in `~/.gemini/antigravity-cli/accounts/` and host config in `~/.config/agy-acct/` untouched.

### Option 2: Download Pre-built Binary (GitHub Releases)

Pre-built Universal Binaries (Apple Silicon + Intel, macOS 14+) are published on [GitHub Releases](https://github.com/chilung-cgu/agy-acct/releases/latest).

- **macOS Menu Bar App**: Download `AgyAcct-vX.Y.Z-macos-universal.dmg` (or `.zip`), drag `AgyAcct.app` into `/Applications`, and verify checksums with `shasum -a 256 -c SHA256SUMS.txt` if desired.
- **Bundled CLI**: `AgyAcct.app` already bundles the CLI inside `AgyAcct.app/Contents/Resources/agy-acct`, so GUI users do not need to clone the repository. If you also want `agy-acct` in your shell `PATH`, symlink or copy it to `~/.local/bin/agy-acct` (or install via Homebrew Cask above).
- **First-launch Gatekeeper note**: Remove quarantine once before launching (or build locally from source):
  ```sh
  xattr -dr com.apple.quarantine /Applications/AgyAcct.app
  open /Applications/AgyAcct.app
  ```
- **Linux / CLI-only**: Download `agy-acct-vX.Y.Z-cli.tar.gz`, extract it, and run `./scripts/install-cli.sh`.

### Option 3: From Source

**Requirements:**
- Python **3.9+** (standard library only; works out of the box with macOS `/usr/bin/python3`)
- Official [`agy`](https://antigravity.google) CLI installed on machines where you sign in (`agy-acct add`) or query quotas (`agy-acct quota`)
- Passwordless SSH (`BatchMode=yes`, e.g., SSH keys in `~/.ssh/config`) for multi-host management

```sh
git clone https://github.com/chilung-cgu/agy-acct.git
cd agy-acct
./scripts/install-cli.sh
```

On macOS, pass `--setup-aqua` if you want another Mac to read/write this Mac's Keychain over SSH:

```sh
./scripts/install-cli.sh --setup-aqua
```

---

## How to Obtain Auth Credentials Safely (Onboarding)

You **do not** need to extract tokens manually or copy credentials from third-party tools. Each saved account comes directly from the official Antigravity browser OAuth flow:

1. **Install official `agy` CLI** and confirm `agy --version` works on your machine.
2. **Create your first saved account**:
   ```sh
   agy-acct add work
   ```
   What happens automatically:
   - `agy-acct` acquires `.switch.lock` and backs up your currently active local credential (so cancelling restores it safely).
   - It clears local active storage **without calling `/logout`** (preserving other devices).
   - It launches official `agy` so you can sign in through Google's browser OAuth screen.
3. **Exit `agy` once login finishes** (press `Ctrl+D` twice or type `/exit`).
4. **Verify**:
   ```sh
   agy-acct list
   ```
   Repeat `agy-acct add personal` for any additional accounts.

> If you are already signed in right now or just re-authenticated inside `Antigravity.app`, run `agy-acct save` (or click **Update Saved Token** in the macOS menu bar app) to capture the fresh token into your saved vault and re-align local credential files automatically.

---

## Multi-Host Setup (Optional)

Single-machine use requires **zero configuration**. To manage multiple Macs and Linux servers:

1. **Run the interactive setup wizard** (scans `~/.ssh/config` automatically):
   ```sh
   agy-acct init
   ```
   This creates `~/.config/agy-acct/config.json` (`0600`). See [config.example.json](config.example.json) for the JSON schema.

2. **Deploy `agy-acct` and push saved accounts to your remote hosts**:
   ```sh
   agy-acct sync --with-script
   ```
   On macOS targets, `--with-script` automatically installs and bootstraps the `Aqua` LaunchAgent (`io.github.agy-acct.keychain` by default).

3. **Manage hosts anytime from CLI**:
   ```sh
   agy-acct hosts list
   agy-acct hosts scan-ssh
   agy-acct hosts add dev-linux --ssh-target dev-box
   agy-acct hosts rm dev-linux
   ```

---

## Command Reference

| Command | Purpose | Example |
| :--- | :--- | :--- |
| `list` (`ls`) | Show saved aliases, emails, tiers, notes, pause state, hashes | `agy-acct list --json` |
| `quota` | Query remaining quota, tier & cooldown (no switching) | `agy-acct quota --sort cd --pro-first` |
| `status` | Inspect Keychain / CLI / App2 / IDE / local Hub RPC state | `agy-acct status --json` |
| `all-status` | Inspect all configured hosts + overview table | `agy-acct all-status --json` |
| `use` | Switch current host only (`stop -> write -> restart` on macOS) | `agy-acct use work --restart-app --json` |
| `set` | Switch all, subset, or per-host accounts | `agy-acct set local=work dev-linux=personal` |
| `sync` | Sync saved accounts (keeps newer tokens unless `--force`) | `agy-acct sync --with-script` |
| `add` | Sign in via official `agy` without `/logout` | `agy-acct add personal --restore-prev` |
| `save` | Save or update saved copy from active local credential | `agy-acct save [work]` |
| `rm` | Remove a saved backup copy (keeps active session) | `agy-acct rm personal --all-hosts` |
| `meta` | Set account note, pause/enable state, or tier override | `agy-acct meta work --note "Main" --tier pro` |
| `config-export` | Export non-secret hosts & account metadata (zero tokens) | `agy-acct config-export --output backup.json` |
| `config-import` | Import non-secret hosts & account metadata | `agy-acct config-import backup.json` |
| `stats` | Pure offline local or cross-host usage & performance stats | `agy-acct stats --all-hosts --days 7` |
| `hosts` | List, add, remove hosts or scan `~/.ssh/config` | `agy-acct hosts list` |
| `init` | Guided multi-host setup wizard | `agy-acct init` |

Common switching patterns:

```sh
# Switch all configured hosts to one account
agy-acct set work

# Switch specific hosts only
agy-acct set work --hosts local,dev-linux

# Mix different accounts per host (unspecified hosts stay untouched)
agy-acct set local=work dev-linux=personal

# Mix specific hosts and apply --default to remaining configured hosts
agy-acct set local=work --default personal

# Switch current macOS host with safe stop -> write -> restart and structured JSON output
agy-acct use work --restart-app --json
```

> **Exit code `5` (Lock Contention)**: If another `agy-acct` process (CLI or GUI) is currently switching credentials or writing metadata, `agy-acct` fails fast with exit code `5` instead of racing on Keychain or token files.

---

## Quota Monitor, Tier Detection & Pro-First Sorting

Check remaining weekly and 5-hour quotas, account tiers, and reset countdowns across all saved accounts without switching your active session:

```sh
agy-acct quota                                   # 10-minute cache (~/.cache/agy-acct/quota.json)
agy-acct quota --refresh                         # bypass cache and query all saved accounts
agy-acct quota --sort cd --pro-first             # Paid (Pro/Ultra) first, ordered by soonest Gemini CD
agy-acct quota --sort cd --no-pro-first          # standard 4-tier Gemini CD order (paused still at bottom)
agy-acct quota --ready-only                      # untouched 100% (Ready) shared Gemini buckets (default scope: gemini)
agy-acct quota --ready-only --ready-scope any    # untouched 100% (Ready) in any quota group/bucket
agy-acct quota --json                            # structured JSON output
```

### Account Tier Detection (`Pro` / `Ultra` / `Free`)

Each account resolves a normalized tier (`ultra`, `pro`, `free`, or `unknown`) using ordered sources with automatic upgrade/downgrade reconciliation:
1. **Manual override (`manual`)**: Set explicitly via `agy-acct meta <alias> --tier ultra|pro|free` (reset with `--tier auto`, which also clears cached `hub_tier`).
2. **Quota-vs-Hub reconciliation (`inferred`)**: If an account upgrades (`Free -> Pro`) or downgrades (`Pro/Ultra -> Free`) while a cached `hub_tier` in `.meta.json` is still stale from an un-restarted Hub, fresh quota structure automatically overrides and cleans up the stale `hub_tier` (while skipping contradicting Hub write-backs to prevent ping-pong loops). Depleted paid accounts whose `5h`/`3p` buckets are marked `disabled` are still recognized as `Pro`.
3. **Live Hub RPC (`hub`)**: Observed from local `GetUserStatus` (`userTier` / `planName`) and cached automatically in `.meta.json` (preserving `Pro` vs `Ultra` distinction).
4. **Quota structure inference (`inferred`)**: Accounts with a `5h` bucket or `3p`/Claude group infer `Pro`; accounts with `gemini-weekly` only infer `Free`.

### Canonical Pool Isolation

Each quota bucket carries a canonical `pool` tag (`gemini-shared`, `gemini-dedicated`, `claude-gpt`, or `other`). Shared Gemini sorting (`--sort cd`, `ready`, `gemini`) and `--ready-scope gemini` strictly ignore `gemini-dedicated` pools (such as dedicated Argon/Carbon buckets), so shared Gemini cooldowns and `Ready` status stay accurate.

### Sorting Order (`Gemini CD Soonest` + `Pro First`)

With `--sort cd --pro-first` (and in the macOS app with **Pro First** toggled ON by default), accounts are ordered in 7 tiers:
1. **Paid (`Pro`/`Ultra`) usable** (`>= 1%` displayed quota remaining, active countdown) — earliest `reset_time` first (tie-break: higher remaining fraction, then alias).
2. **Paid `Ready`** (untouched `100%`, rolling cooldown not started yet) — alias order.
3. **Free / unknown usable** (`>= 1%` active countdown) — earliest `reset_time` first.
4. **Free / unknown `Ready`** (`100%`) — alias order.
5. **Depleted (`0%` displayed)** and actively counting down — earliest `reset_time` first (Paid before Free).
6. **Missing quota data, errors, or re-login needed** — alias order.
7. **Paused (`disabled`) accounts** — always at the bottom.

With `--no-pro-first` (or **Pro First** OFF), active accounts use the 4-tier CD order (usable -> `Ready` -> depleted -> error/missing), keeping paused accounts at the bottom.

> **Ready vs. active `100%` countdown**: A bucket is marked `Ready` only when its `reset_time` is omitted or spans a full untouched window (`~7d` for weekly / `~5h` for 5-hour from `fetched_at`). Decoupled `100%` refills that preserve an existing schedule (such as global resets or banked quota resets) continue showing `100% ↻<countdown>` and rank in Tier 1 under `Gemini CD Soonest`.

### How It Works & Terms of Service Compliance

- **Official runtime only**: Unlike third-party monitors that call internal Google APIs directly with extracted tokens, `agy-acct quota` runs the unmodified official `agy usage --json` command per account so OAuth credentials are only ever processed by the official `agy` binary.
- **Isolated execution & live token rotation write-back**: Non-active accounts run inside a temporary `0700` `HOME` directory (cleaned up immediately) with `AGY_CLI_FORCE_FILE_TOKEN_STORAGE=1`, without touching your Keychain or active session. Whenever `agy` rotates a `refresh_token` — including on the currently active account — `agy-acct` writes the refreshed token back to `~/.gemini/antigravity-cli/accounts/<alias>.json` (`0600`) under `.switch.lock`.
- **Known limits**:
  - Requires official `agy` **1.5.22+** (supports `agy usage --json`).
  - Uses the undocumented `AGY_CLI_FORCE_FILE_TOKEN_STORAGE` flag inside `agy`; future `agy` updates may change or remove this behavior, in which case `quota` degrades gracefully to an error message without affecting account switching.
  - Runs **locally only** (never over SSH) and caches successful readings for 10 minutes (`--max-age 600`).

---

## Account Governance & Non-Secret Config Backup

Annotate accounts, pause accounts you want kept out of active rotation, or override tier labels without touching credentials:

```sh
# Add a note and set an explicit tier override
agy-acct meta work --note "Primary workspace" --tier pro

# Pause an account (moves to bottom of quota lists and shows PAUSED badge)
agy-acct meta backup --disable
agy-acct meta backup --enable

# Return tier detection to automatic (Hub RPC -> structural inference)
agy-acct meta work --tier auto
```

Back up or migrate your host list and per-account preferences safely across machines:

```sh
agy-acct config-export --output agy-acct-config.json
agy-acct config-import agy-acct-config.json
```

> **Zero secrets exported**: `config-export` writes only `schema_version`, host configuration (`config.json`), and non-secret `account_meta` (`note`, `disabled`, `tier_override`). It **never** includes OAuth access tokens, refresh tokens, or CSRF tokens.

---

## Offline Local & Cross-Host Usage Stats (`stats`)

Analyze your Antigravity token usage and generation latency completely offline — locally or aggregated across all configured SSH hosts:

```sh
agy-acct stats                          # local summary (default 7d)
agy-acct stats --days 30                # local last 30 days
agy-acct stats --all-hosts --days 7     # aggregate local + all configured SSH hosts
agy-acct stats --all-hosts --days all --json
```

- **100% offline & read-only**: Scans both `~/.gemini/antigravity/conversations/*.db` and `~/.gemini/antigravity-cli/conversations/*.db` (deduped by conversation filename; strictly excluding `antigravity-ide`) using Python stdlib `sqlite3` and a minimal protobuf wire parser. When a conversation database has a non-empty `.db-wal`, `agy-acct` copies the db/wal/shm files to a temporary directory before reading so it **never** modifies source database files.
- **Cross-host aggregation (`--all-hosts`)**:
  - Queries configured SSH hosts in parallel via `~/.local/bin/agy-acct stats --days <window> --json --include-hist`.
  - **Automatic `machine_id` deduplication & alias failover**: Each host reports a non-secret 12-char SHA-256 `machine_id` (from `/etc/machine-id`, `/var/lib/dbus/machine-id`, macOS `IOPlatformUUID`, or FQDN). Multiple SSH aliases pointing to the same physical machine (e.g., LAN + Tailnet + public IP) are grouped automatically — only the primary alias is queried, backups are skipped on success and automatically used for failover if primary is unreachable, and physical machines are never double-counted.
  - **Accurate cross-host medians**: Per-model compact 2% log-binned sparse histograms (`ttft_log_hist`, `tps_log_hist`) allow accurate global and per-model median reconstruction across hosts without transmitting raw sample arrays.
  - **Graceful per-host degradation**: Caches remote reports and `host -> machine_id` mappings in `~/.cache/agy-acct/remote_stats.json` (`0600`), reporting per-host status `ok`, `cached`, `offline`, or `needs_script_sync` (when a remote host runs an older `agy-acct` version — run `agy-acct sync --with-script` to enable it).
- **Incremental local cache**: Caches parsed local metrics in `~/.cache/agy-acct/stats.json` keyed by `(db_mtime, db_size, wal_mtime, wal_size)` (transient DB read errors are never poisoned into cache).
- **Metrics reported**: Conversations scanned, generation count, total input / output / cache-read tokens, cache hit rate %, median TTFT (ms), median generation speed (tok/s), per-host breakdown, and per-model breakdown.
- **Zero Google API calls & zero billing guesses**: Makes no external API requests and reports raw token/latency metrics only (no pricing or currency conversions).

---

## macOS Menu Bar App (`AgyAcct.app`)

`macos/` provides a native macOS menu bar GUI built with **SwiftPM + AppKit `NSStatusItem` + floating translucent `NSPanel` + SwiftUI** (no Dock icon, no Electron).

### Four Focused Tabs

- **Hosts**:
  - Honest split status per host: credential written state vs live client verification (**`Hub Verified`** / **`Unconfirmed`**), plus zero-extra-SSH remote CLI version indicators (`vX.Y.Z` or orange `Needs sync` badge when outdated).
  - **`Busy`** guard pill when active AI trajectories are running (`client_busy`), preventing accidental restarts of live agent sessions.
  - Honest `reopen_status` feedback (e.g., restarted, busy-skipped, quit timeout/failure) preserved across follow-up refreshes, with fast single-host scoped refreshes on individual host switches.
  - **Switch** menu ordered by your chosen sort mode (without hiding non-Ready accounts), displaying paid tier badges (`[Pro]`/`[Ultra]`), compact quota percentages, and Gemini weekly reset countdowns.
- **Accounts**:
  - Compact **Group Summary** bar (`Pro · Free · Ready · Avg W%`) and **live search** across alias, email, and note.
  - Toolbar controls: persisted **`Pro First`** toggle (default ON), **`Ready (N)`** filter pill, sort mode menu, and manual refresh.
  - Account cards with **`PRO`** / **`ULTRA`** / **`FREE`** and **`PAUSED`** badges, inline notes, and a quick **`...`** menu to edit Note, Pause/Enable, or set Tier (`Auto` / `Pro` / `Ultra` / `Free`).
  - Lightweight architecture: unmounts SwiftUI timers and visual effects completely when closed (zero idle CPU burn), suppresses self-triggered file-watch reloads, and watches `quota.json`/`.meta.json` only while open.
- **Stats**:
  - On-demand offline dashboard supporting **Local / All Hosts** toggle (persisted, default **All Hosts**) and `7d` / `30d` / `All` windows, showing total tokens, cache hit rate %, median TTFT ms, median tok/s, a compact **Per-Host Breakdown** card (`OK` / `Cached` / `Offline` / `Needs Sync`), and per-model breakdown. Never runs until you open the **Stats** tab.
- **Settings**:
  - **Launch at Login** toggle (`SMAppService.mainApp`), **English / 繁體中文** language switcher, **Privacy Mode** toggle (alias-only view hiding emails), **Export / Import Non-Secret Config** buttons, GitHub Release update check (at most once every 24 hours or on click), and a clear Privacy & Security disclosure separating local `agy usage` checks from explicit SSH credential sync.

### Build & Launch Locally

```sh
./scripts/build-app.sh
open build/AgyAcct.app
```

To build a Universal Binary (`arm64` + `x86_64`) and install into `/Applications`:

```sh
./scripts/build-app.sh --universal
cp -R build/AgyAcct.app /Applications/
```

> **Note on code signing**: GitHub Release builds and `scripts/build-app.sh` use an ad-hoc signature (`codesign --sign -`) rather than paid Apple Developer notarization. Downloaded `.dmg`/`.zip` releases (or Homebrew installs without `--no-quarantine`) work after clearing quarantine once (`xattr -dr com.apple.quarantine /Applications/AgyAcct.app`), or you can build locally from source with `./scripts/build-app.sh`.

---

## Safe Switching, Security & Known Limitations

- **Safe macOS switch lifecycle**: When `--restart-app` is requested, `agy-acct` first checks busy state via local Hub RPC (`GetAllCascadeTrajectories`, fail-closed when a live hub exists but RPC is unreachable). Only when safe does it quit `Antigravity.app` and shared `Antigravity IDE.app` (`>= 2.6`), stop standalone `agy --hub`, write credentials, and restart previously running processes — verifying PIDs actually exited and reporting exact `reopen_status` (`restarted`, `not-running`, `skipped-active-agent`, `skipped-busy-hub`, `quit-failed`, `quit-timeout`, `not-requested`).
- **Local Hub loopback RPC security**: Reads `0600` `~/.gemini/antigravity/daemon/hub_*.json`, validates live PID, matching UID, and Antigravity/`agy` executable path, connects strictly to `127.0.0.1` with proxies/redirects disabled and short timeouts, and never logs CSRF tokens.
- **Local vs remote transparency**: Quota checks (`agy usage`), local Hub RPC, and offline `stats` stay strictly on your local machine. SSH connections only occur when you explicitly run multi-host commands (`all-status`, `set`, `sync`) or click refresh/switch in the Hosts tab.
- **Never commit credentials**: Stored OAuth refresh tokens live in `~/.gemini/antigravity-cli/accounts/` (`0700` dir, `0600` files) and config lives in `~/.config/agy-acct/config.json` (`0600`). Keep both out of Git repositories.
- **No CLI secret arguments**: Cross-host sync sends tokens over SSH `stdin` (`0600` atomic temp files) rather than shell command arguments.
- **Upstream storage format**: Relies on Antigravity's local Keychain (`gemini`/`antigravity`), JSON token schema, local daemon hub files, and conversation SQLite layout; future upstream changes may require updates.

---

## Development, Packaging & Tests

Run all isolated CLI and Swift tests (never touches real `~/.gemini`, `~/.config`, `~/Library/Preferences`, or Keychain):

```sh
python3 -m unittest discover -s tests -v
cd macos && swift test
# If using Apple Command Line Tools without Xcode and TestingMacros is not found:
# swift test -Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing
```

Validate Homebrew Cask and packaging scripts:

```sh
ruby -c Casks/agy-acct.rb
bash -n scripts/update-cask.sh scripts/package-release.sh scripts/build-app.sh
```

After running `./scripts/package-release.sh <version>`, update [Casks/agy-acct.rb](Casks/agy-acct.rb) with the release SHA-256:

```sh
./scripts/update-cask.sh 0.3.0
```

## License

[MIT](LICENSE)
