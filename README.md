# agy-acct

**Multi-account switcher for Antigravity CLI (`agy`) and Antigravity 2.0 across macOS and Linux hosts.**

**English** · [繁體中文](README.zh-TW.md)

---

## Why `agy-acct`?

Switching Google accounts directly inside `agy` with `/logout` revokes active sessions and forces repetitive browser logins across every machine. `agy-acct` backs up native OAuth credentials locally (`0600`) and swaps them cleanly across both **Antigravity CLI (`agy`)** and **Antigravity 2.0** (macOS desktop + Linux SSH remote hubs) — without touching your other machines' login sessions.

### Key Capabilities

- **Zero-config single host**: Works immediately on `local` with no config file required.
- **Multi-host switching (`set`)**: Switch one host, all hosts, or assign different accounts per host (`local=work dev-linux=personal`) over SSH.
- **Dual storage synchronization**:
  - **macOS**: Keeps macOS Keychain (`service="gemini"`, `account="antigravity"`), `antigravity-oauth-token`, and `jetski-standalone-oauth-token` aligned — even over SSH, using an on-demand GUI `Aqua` LaunchAgent so `security(1)` never fails with `User interaction is not allowed`.
  - **Linux**: Updates both `~/.gemini/antigravity-cli/antigravity-oauth-token` and `~/.gemini/jetski-standalone-oauth-token`, and gracefully stops your own `agy-hub-ssh` `language_server` so the next SSH reconnect picks up the new account.
- **Safe onboarding without `/logout`**: `agy-acct add <alias>` temporarily hides local credentials, runs official `agy` browser OAuth sign-in, and saves the native token.
- **JSON-ready APIs**: `list --json`, `status --json`, `all-status --json`, `set --json`, and `hosts list --json` for native GUI frontends.

---

## Architecture

```mermaid
flowchart LR
    U["User / GUI"] --> CLI["agy-acct CLI (Python 3.9+ stdlib)"]
    CLI -->|"Local or SSH (BatchMode)"| MAC["macOS Host"]
    CLI -->|"SSH (BatchMode + stdin JSON)"| LIN["Linux Remote Host"]

    subgraph MAC ["macOS Host"]
        direction TB
        AQUA["Aqua LaunchAgent (on-demand)"] --> KC["macOS Keychain (gemini/antigravity)"]
        CLI_M["Token Files (0600)"]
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

### Download Pre-built Binary (GitHub Releases)

Pre-built Universal Binaries (Apple Silicon + Intel, macOS 14+) are published on [GitHub Releases](https://github.com/chilung-cgu/agy-acct/releases/latest).

- **macOS Menu Bar App (recommended)**: Download `AgyAcct-vX.Y.Z-macos-universal.dmg` (or `.zip`), drag `AgyAcct.app` into `/Applications`, and verify checksums with `shasum -a 256 -c SHA256SUMS.txt` if desired.
- **Bundled CLI**: `AgyAcct.app` already bundles the CLI inside `AgyAcct.app/Contents/Resources/agy-acct`, so GUI users do not need to clone the repository. If you also want `agy-acct` in your shell `PATH`, copy it to `~/.local/bin/agy-acct` or run `./scripts/install-cli.sh`.
- **First-launch Gatekeeper note**: Because open-source release artifacts are ad-hoc signed without paid Apple Developer notarization, macOS quarantines downloaded apps on first open. Remove the quarantine attribute once before launching (or build locally from source):
  ```sh
  xattr -dr com.apple.quarantine /Applications/AgyAcct.app
  open /Applications/AgyAcct.app
  ```
- **Linux / CLI-only**: Download `agy-acct-vX.Y.Z-cli.tar.gz`, extract it, and run `./scripts/install-cli.sh`.

### Requirements (From Source)

- Python **3.9+** (standard library only; works out of the box with macOS `/usr/bin/python3`)
- Official [`agy`](https://antigravity.google) CLI installed on machines where you sign in (`agy-acct add`)
- Passwordless SSH (`BatchMode=yes`, e.g., SSH keys in `~/.ssh/config`) for multi-host management

### Install the CLI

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
   - `agy-acct` backs up your currently active local credential (so cancelling restores it safely).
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
| `list` (`ls`) | Show saved aliases, emails, timestamps, hashes | `agy-acct list` |
| `quota` | Query remaining quota & cooldown for saved accounts (no switching) | `agy-acct quota --refresh` |
| `status` | Inspect current host Keychain / CLI / App2 state | `agy-acct status` |
| `all-status` | Inspect all configured hosts + overview table | `agy-acct all-status` |
| `use` | Switch current host only | `agy-acct use work` |
| `set` | Switch all, subset, or per-host accounts | `agy-acct set local=work dev=personal` |
| `sync` | Sync saved accounts (keeps newer tokens unless `--force`) | `agy-acct sync --with-script` |
| `add` | Sign in via official `agy` without `/logout` | `agy-acct add personal --restore-prev` |
| `save` | Save or update saved copy from active local credential | `agy-acct save [work]` |
| `rm` | Remove a saved backup copy (keeps active session) | `agy-acct rm personal --all-hosts` |
| `hosts` | List, add, remove hosts or scan `~/.ssh/config` | `agy-acct hosts list` |
| `init` | Guided multi-host setup wizard | `agy-acct init` |

Common `set` patterns:

```sh
# Switch all configured hosts to one account
agy-acct set work

# Switch specific hosts only
agy-acct set work --hosts local,dev-linux

# Mix different accounts per host (unspecified hosts stay untouched)
agy-acct set local=work dev-linux=personal

# Mix specific hosts and apply --default to remaining configured hosts
agy-acct set local=work --default personal
```

---

## Quota Monitor (Without Switching Accounts)

Check remaining weekly and 5-hour quotas plus reset countdowns across all saved accounts without switching your active session:

```sh
agy-acct quota              # uses 10-minute cache (~/.cache/agy-acct/quota.json)
agy-acct quota --refresh    # bypass cache and query all saved accounts
agy-acct quota --sort cd    # sort by Gemini weekly reset soonest (name, cd, ready, gemini, claude)
agy-acct quota --ready-only # show only accounts with untouched 100% (Ready) buckets
agy-acct quota --json       # structured JSON output
```

In the macOS menu bar app, open the **Accounts** tab to view color-coded progress bars, live reset countdowns, and a **Ready** badge on untouched `100%` buckets whose rolling cooldown has not started yet (suppressing misleading sliding reset timestamps). Use the toolbar to toggle the **Ready** filter or sort by **Name**, **Gemini CD Soonest**, **Gemini Ready**, **Most Gemini left**, or **Most Claude left**. Your selected sort mode is persisted in `UserDefaults` across app launches and also orders the **Hosts** tab `Switch` menu (without applying the `Ready` hide filter, so all accounts remain selectable), where each menu item shows compact quota percentages plus the Gemini weekly reset countdown (e.g., `alias · G 83% ↻4d 11h · C 100%`).

**Gemini CD Soonest** (`agy-acct quota --sort cd`) orders accounts by Gemini weekly (`W`) reset time in 4 tiers:
1. Active countdown with `>= 1%` displayed quota remaining — earliest `reset_time` first (tie-break: higher remaining fraction, then alias name).
2. Untouched `Ready` (`100%`, cooldown not started yet) — alias name order.
3. Depleted (`0%` displayed) and actively counting down — earliest `reset_time` first (soonest to recover first).
4. Missing quota data, errors, or accounts needing re-login — alias name order.

### How It Works & Terms of Service Compliance

- **Official runtime only**: Unlike third-party monitors that call internal Google APIs directly with extracted tokens, `agy-acct quota` executes the unmodified official `agy usage --json` command per account so OAuth credentials are only ever processed by the official `agy` binary.
- **Isolated per-account execution**: Saved non-active accounts run inside a temporary `0700` `HOME` directory (cleaned up immediately afterward) with `AGY_CLI_FORCE_FILE_TOKEN_STORAGE=1`, without modifying your Keychain or active session. If `agy` rotates a `refresh_token` during refresh, `agy-acct` writes the updated token back to `~/.gemini/antigravity-cli/accounts/` (`0600`).
- **Known limits**:
  - Requires official `agy` **1.5.22+** (supports `agy usage --json`).
  - Uses the undocumented `AGY_CLI_FORCE_FILE_TOKEN_STORAGE` flag inside `agy`; future `agy` updates may change or remove this behavior, in which case `quota` degrades gracefully to an error message without affecting account switching.
  - Runs **locally only** (not over SSH) and caches successful readings for 10 minutes (`--max-age 600`).

---

## Security & Known Limitations

- **Never commit credentials**: Stored OAuth refresh tokens live in `~/.gemini/antigravity-cli/accounts/` (`0700` dir, `0600` files) and config lives in `~/.config/agy-acct/config.json` (`0600`). Keep both out of Git repositories.
- **No CLI secret arguments**: Cross-host sync sends tokens over SSH `stdin` (`0600` atomic temp files) rather than shell command arguments.
- **macOS `Antigravity.app` restart**: Desktop `Antigravity.app` caches auth in memory until restarted. Switching credentials updates Keychain/token files immediately for `agy` CLI and warns you to reopen `Antigravity.app` with `Cmd+Q` (or pass `--restart-app`, which automatically refuses to kill an active AI agent window).
- **Upstream storage format**: Relies on Antigravity's local Keychain (`gemini`/`antigravity`) and JSON token file schema; future upstream auth changes may require updates.

---

## macOS Menu Bar App (`AgyAcct.app`)

`macos/` provides a native macOS menu bar GUI built with **SwiftPM + AppKit `NSStatusItem` + floating translucent `NSPanel` + SwiftUI** (no Dock icon, no Electron).

- **Refreshes on panel open or manual click**: No background SSH polling; if a host fails refresh, the last known reading is preserved with a `CACHED` badge.
- **Version & update check**: Shows the current app version in the header and **Settings → About**, and checks GitHub Releases at most once every 24 hours (or on click) to show an **Update** button when a newer release is available.
- **Official OAuth onboarding**: Adding an account opens Terminal with `agy-acct add <alias>` (never calls `/logout`).
- **Compiles without Xcode**: Uses Apple Swift Command Line Tools (`xcode-select --install`).

### Build & Launch Locally

```sh
./scripts/build-app.sh
open build/AgyAcct.app
```

To install into `/Applications`:

```sh
cp -R build/AgyAcct.app /Applications/
```

> **Note on code signing**: GitHub Release builds and `scripts/build-app.sh` use an ad-hoc signature (`codesign --sign -`) rather than paid Apple Developer notarization. Downloaded `.dmg`/`.zip` releases work after clearing quarantine once (`xattr -dr com.apple.quarantine /Applications/AgyAcct.app`), or you can build locally from source with `./scripts/build-app.sh` (pass `--universal` for `arm64` + `x86_64`).

---

## Development & Tests

Run all isolated CLI and Swift tests (never touches `~/.gemini`, `~/.config`, or Keychain):

```sh
python3 -m unittest discover -s tests -v
cd macos && swift test
# If using Apple Command Line Tools without Xcode and TestingMacros is not found:
# swift test -Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing
```

## License

[MIT](LICENSE)
