# AGENTS.md — AzadiTunnel (iOS)

Instructions and operational context for AI coding agents working on **AzadiTunnel (iOS)** (`polamgh/AzadiTunnel`).

## Paired Repositories & Store Metadata

| Platform | GitHub Repo | Local Default Path | App Identifier | Store Status (as of 2026-12-13) |
|---|---|---|---|---|
| **iOS** (this repo) | `polamgh/AzadiTunnel` (`main`) | `~/Documents/GitHub/AzadiTunnel-main` | Bundle ID: `com.polamgh.ali.AzadiTunnel`<br>App Store Connect ID: `6776486891` | **1.7.0 (Build 1)** submitted (`Waiting for Review`) |
| **Android** (sibling) | `polamgh/shirokhorshid-android` (`master`) | `~/Documents/GitHub/shirokhorshid-android` | Package: `com.azaditunnel.vpn` | **2.6 (Version Code 14)** signed AAB ready; waiting on Google Play upload key reset cooldown until **2026-12-15 20:47 EST (`America/Toronto`)** |

Keep iOS and Android features, localization (English + Persian/RTL), Psiphon core commit, and Shiro config in parity whenever updating either platform.

---

## Security & Secret Hygiene (PUBLIC REPOSITORY)

This repository is **public**. **NEVER** commit or push secrets, keys, or private credentials:
- `AzadiTunnel/Resources/Bundled/psiphon-config.local.json`
- `AzadiTunnel/Resources/Bundled/psiphon-embedded-server-entries.local.txt`
- `AzadiTunnel/Resources/Bundled/psiphon-embedded-server-entries.remote-supplement.txt`
- `Tooling/psiphon/remote-server-list-urls.json`
- `AzadiTunnel/GoogleService-Info.plist`
- `Vendor/PsiphonTunnelCore.xcframework/` (vendored build output, gitignored)
- Any `*.p12`, `*.cer`, `*.pem`, `*.key`, `*.mobileprovision`, `.env*`

Always check `git status` and `git diff` before staging or pushing.

---

## Core Architecture & Engineering Invariants

### 1. Psiphon Core & Shiro Config
- **Pinned tunnel-core:** `shirokhorshid/psiphon-tunnel-core` commit `520f37c980df6909830ad541b42c305e648ed60d` (see `Tooling/psiphon/PSIPHON_PINNED_COMMIT`), built with **Go 1.26.8**.
- Build XCFramework via `Tooling/psiphon/build-ios-xcframework.sh` (or CI script `ci_scripts/build-psiphon-vendor.sh`).
- Public default config lives in `AzadiTunnel/Resources/Bundled/psiphon-config.json` (`ClientVersion: 453`, `PropagationChannelId: EE0B7486ACAE75AA`, `SponsorId: 07D1ACD69B3AC7A2`). Full remote server list / OSL / keys are supplied locally via gitignored `psiphon-config.local.json`.

### 2. DNS-Level Ad Blocker
- Implemented in `AzadiTunnelShared/AdBlockerEngine.swift`, `AzadiTunnelShared/BundledAdBlockDomains.swift`, `AzadiTunnel/Services/AdBlockerListService.swift`, and `AzadiTunnel/Views/AdBlockerView.swift`, wired inside `AzadiTunnelPacketTunnel/TunnelDnsForwarder.swift`.
- Uses OISD Small (~64k domains, downloaded & cached in App Group container) plus curated global & Iranian ad/tracker domains.
- Supports live enable/disable without VPN reconnect, custom allowlist/blocklist, and live blocked-query counters (EN + FA).

### 3. Bypass Iran Routing & Local DNS
- Collapsed IPv4 CIDRs in `AzadiTunnelShared/BundledIranCIDR.swift` + aggregation in `AzadiTunnelShared/BypassRoutes.swift`.
- Iranian domains (`AzadiTunnelShared/IranBypassDomains.swift`) resolve directly via `AzadiTunnelPacketTunnel/DirectLocalDNSResolver.swift` (with AAAA `NODATA` suppression so bypassed domains don't leak over IPv6 through the tunnel).
- Do not break direct local DNS resolution or route aggregation when editing `PacketTunnelProvider.swift` or `TunnelDnsForwarder.swift`.

### 4. Outside-Iran Optional Donation Sheet
- `AzadiTunnel/Views/OutsideIranDonationSheet.swift` displays a non-blocking branded glass prompt when the user's source IP is detected outside Iran (using `GeoLite2-Country.mmdb` / geo lookup), respecting the user's chosen language (EN / FA).
- **Invariant:** Must NEVER block the user from connecting (`Continue & Connect` must always proceed immediately).

---

## Build, Test & App Store Release Workflow

### Run Unit Tests
```bash
xcodebuild test \
  -project AzadiTunnel.xcodeproj \
  -scheme AzadiTunnel \
  -destination 'platform=iOS Simulator,name=iPhone 16'
```
Key test suites:
- `AzadiTunnelTests/AdBlockerEngineTests.swift`
- `AzadiTunnelTests/IranBypassTests.swift`
- `AzadiTunnelTests/OutsideIranDonationPolicyTests.swift`

### Archive & Upload to App Store Connect
> **Important SPM workaround:** `xcodebuild archive` can hang on Swift Package resolution unless packages are pre-resolved with `-scmProvider system`:
```bash
xcodebuild -resolvePackageDependencies \
  -project AzadiTunnel.xcodeproj \
  -scheme AzadiTunnel \
  -onlyUsePackageVersionsFromResolvedFile \
  -scmProvider system

xcodebuild archive \
  -project AzadiTunnel.xcodeproj \
  -scheme AzadiTunnel \
  -configuration Release \
  -destination 'generic/platform=iOS' \
  -skipPackageUpdates \
  -archivePath build/AzadiTunnel.xcarchive
```
Then export/upload using `xcodebuild -exportArchive` with `destination=upload` and `method=app-store-connect` (App Store Connect uses `App Uses Non-Exempt Encryption: No` and Age Rating `4+`).

---

## Pending Release Follow-Up (Android Sibling Repo)

- **iOS `1.7.0 (1)`:** Already uploaded and submitted (`Waiting for Review` on App Store Connect).
- **Android `2.6 (14)`:** Signed AAB is already built at `~/Documents/GitHub/shirokhorshid-android/app/build/outputs/bundle/release/app-release.aab`, waiting on Google Play's 48-hour upload key reset cooldown until **December 15, 2026 at 8:47 PM EST (`America/Toronto`)**. See `~/Documents/GitHub/shirokhorshid-android/AGENTS.md` for full Play Console release & signing details.
