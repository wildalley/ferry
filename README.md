# 渡 Ferry

English | [简体中文](README.zh-CN.md)

A Flutter sing-box client for **Android**, **Linux**, and **Windows**, formerly
**SingBox Client**. Matte industrial monochrome with Signal Orange accents, a
full-bleed interactive 3D geodesic routing globe, light and dark themes, and
English/Chinese localization. See the [design notes](docs/design/README.md) and
the [changelog](CHANGELOG.md).

All three platforms run the proxy, by different means. Android embeds the
engine: a Kotlin `VpnService` drives sing-box through a self-built
`libbox.aar`. Linux supervises a `sing-box` binary and drives it over
its Clash API, because `libbox.aar` is Android-only and a desktop tun needs a
capability no in-process library can grant itself. Windows supervises a bundled
`sing-box.exe` the same way. Windows system-proxy mode exposes its loopback mixed
proxy through WinINet; TUN mode uses sing-box's embedded Wintun support and UAC
elevation.

## Current release

**v0.5.4** reconciles `selector.default` across Android, Linux, and Windows on
startup and reload so `sing-box`'s `cache.db` no longer overrides offline node
or policy-group selections, hardens Android `BoxPlatform` network monitoring
and per-interface DNS/gateway reporting (fixing Wi-Fi false-constrained
detection and deduplicating RSSI updates), and updates Gradle Wrapper (`9.9.4`),
`http` (`1.7.0`), and `mobile_scanner` (`7.5.1`). All platforms continue
shipping the **1.14.4-ferry.3** core. See the
[changelog](CHANGELOG.md#054--2026-12-17).

## Features

**Proxy runtime (Android)**

- Foreground `VpnService` owning the VPN lifecycle, with a notification and a
  stop action
- sing-box 1.14.4 driven through `CommandServer` / `CommandClient`
- Live status, traffic counters, and a bounded, clearable log stream in the UI
- Runtime node switching via the `selector` outbound, without restarting the
  tunnel
- `urltest` group as a selectable exit, so the engine can pick the fastest node
  itself
- The tunnel survives the Flutter engine being killed; reopening the app
  reattaches to the running service
- Routing rule-sets ship inside the APK, so a start needs no network; stale ones
  update themselves once the tunnel is up

**Proxy runtime (Windows)**

- A checksum-pinned `sing-box.exe` is supervised beside the Flutter executable
- Supervises the bundled core over its Clash API: node switching, per-node URL
  tests, traffic, connection count, and memory
- Two modes. System proxy is the default and needs no privileges; it points
  WinINet at the loopback inbound automatically. TUN captures everything and
  asks for administrator rights through a UAC prompt; its optional System HTTP
  proxy setting can also expose that loopback inbound to WinINet applications.
  The pinned sing-box runtime carries its Wintun support, so no separate
  `wintun.dll` copy is required
- Restores the user's previous WinINet proxy settings on stop, on quit, and on
  next launch after an unclean exit
- Job object supervision: when the UI closes unexpectedly, the process supervisor
  reaps the supervised process
- Process output, Clash API traffic counters, selector changes, and URL tests
  feed the same bounded UI streams as Android

**Proxy runtime (Linux)**

- Supervises the bundled or a system `sing-box` (≥ 1.12), driven over its Clash API: node
  switching, per-node URL tests, traffic, connection count, and memory
- Two modes. System proxy is the default and needs no privileges at all, pointing
  GNOME or KDE at the loopback inbound; TUN captures everything and asks for
  file capabilities through polkit when needed (see the Linux TUN guide)
- Restores the desktop's previous proxy settings on stop, on quit, and on next
  launch after an unclean exit
- Engine stdout/stderr streams into the log page, so a failed start is readable
  rather than silent
- Missing binary, too-old binary, and a tun the kernel refused are each reported
  with the fix, in the user's language

**Desktop shell**

Shared by Linux and Windows.

- Tray icon reflecting connection state, with show/hide, connect/disconnect, and
  a checked proxy-mode group in its menu
- Closing the window hides it and leaves the tunnel running; it falls back to
  quitting when no tray icon could be installed, so the window is never hidden
  behind an icon that cannot bring it back
- Hiding or minimizing pauses painting, animations, and the dashboard clock;
  restoring the window keeps the selected page and scroll position. Proxy
  traffic and bounded statistics continue in the background
- Quitting stops the engine and restores the desktop proxy settings before the
  process exits, rather than leaving the machine pointed at a dead port
- A second launch raises the first instance's window instead of starting a
  process whose engine cannot bind its ports

**Import**

- Subscription URL, including `subscription-userinfo` quota and expiry, with
  selectable client `User-Agent` presets (`sing-box`, `FlClash`, `clash.meta`,
  `mihomo`, `clash-verge`, `v2rayN`) or a custom identity during initial import
- Clash / mihomo YAML (`proxies:`), pasted, fetched or from a file: vless
  (reality, flow, uTLS), vmess, trojan, shadowsocks (obfs, v2ray-plugin),
  hysteria2, tuic v5, anytls, socks5 and http, with ws/httpupgrade/grpc/h2/http
  transports. Ids match the share-link parser's, so an endpoint keeps its
  latency and favourite in either format
- QR codes: scanned with the camera on Android, or read from an image file on
  every platform (a screenshot, on the desktop). The text lands in the import
  field for checking before anything is fetched
- Share links: vless, vmess, trojan, shadowsocks, hysteria2, tuic, anytls,
  socks, http — with reality, uTLS, and ws/grpc/h2/httpupgrade transports.
  A `fp=` fingerprint the engine would reject (panels emit junk like `unsafe`,
  which makes sing-box 1.14 refuse the whole config) is dropped at import and
  again when the config is rendered, so one bad node cannot take down a start
- sing-box JSON config, whole file or a bare `outbounds` array
- Config file from disk

Node ids are derived from server identity, so re-importing a subscription keeps
measured latency and favourites.

**Interface**

- Home, Nodes, Rules, Logs, Settings; a persistent full-bleed interactive **3D
  geodesic routing globe** with a floating capsule dock and frosted right sheets
  on desktop (`ESC` to close), and a compact bottom bar with rounded bottom
  sheets on phones
- Open-canvas home HUD floating over the globe: connection stage, active exit,
  flat connect/disconnect pill, inline `Rule / Global / Direct` switcher, live
  throughput sparkline and counters, and exit IP
- Dark (Matte Carbon) and light (Raw Aluminium) themes with Signal Orange
  accents, following the system setting or pinned manually
- English and Chinese, following the system locale or pinned manually
- Latency measured through the tunnel when it is up — the engine URL-tests each
  proxy — and by bounded TCP handshakes for TCP nodes when it is not; UDP/QUIC
  nodes are measured after the tunnel starts so they are not falsely marked
  unreachable
- Nodes grouped by source, foldable, searchable, and sortable by latency, built
  lazily so a subscription of hundreds of nodes opens instantly; each shows a
  flat **circular vector region flag** rendered identically on Windows, Linux,
  and Android, and previews its route on the 3D globe on hover
- Per-node chain proxy selection: route one node through another, with multi-hop
  chains visualized on the 3D globe and loop protection
- Event-driven motion that follows tunnel activity and stays still when idle or
  when reduced motion is enabled
- Exit-IP readout, fetched through the tunnel, which is the one check that says
  whether traffic is really leaving by the node rather than the user's own line
- Subscriptions refresh themselves on connect when they have gone stale
- Generated-config inspector for diagnostics
- **Optional update check**: once a day, silently, the app asks GitHub for the
  latest release; a newer one shows a dismissible card on the dashboard and in
  Settings → About. It never downloads or installs anything, and the sing-box
  core is never updated on its own — it ships inside each release, matched to
  the config that release renders

**Routing rules**

- Bundled rule-sets answer the general case: China direct, ads blocked,
  everything else proxied
- Your own rules cover the specific one — one matcher, one destination each.
  Match on domain, domain-and-subdomains, domain substring, IP/CIDR, port, or
  process name; send to proxy, direct, or block
- Matched in the order shown, above the bundled lists, so a rule you typed for
  one domain beats a list of millions
- Reorderable, individually switchable off without being deleted, and validated
  before they reach the engine — a mistyped port is reported in the UI instead of
  becoming a tunnel that will not start
- Editing one reloads a running tunnel, so a rule applies immediately
- **Policy groups**: named exits, each with its own node (or Auto), such as
  "AI" through a US node and "Streaming" through Hong Kong while everything else
  keeps the main node. A rule can send to a group instead of proxy/direct/block.
  Each group switches live, without touching the main node or dropping
  connections. Deleting a group moves its rules to the main exit, and a group
  whose node disappeared falls back to Auto, so a stale reference can never stop
  the engine from starting
- A group can also carry **rule-sets**: a geosite category (`openai`,
  `netflix`), a geoip country (`geoip:jp`) or a link to any `.srs` file. They
  are downloaded by the app and referenced as local files, so a list that has
  not downloaded is left out rather than stopping the engine

## Requirements

```text
Flutter 3.50+
Dart 3.14+
```

For Android builds: JDK 17, Android SDK with NDK, and Go to build
`libbox.aar`. Native builds pin Go 1.27.5 and NDK 28.2.13676358 and require Python 3.11+.

For Linux builds, install X11/Xi and libsecret headers on top of Flutter's
usual desktop toolchain:

```bash
sudo apt-get install libx11-dev libxi-dev libsecret-1-dev   # Debian, Ubuntu
sudo pacman -S --needed libx11 libxi libsecret             # Arch
```

At runtime, credential storage needs an unlocked Secret Service, such as GNOME
Keyring or a compatible KWallet service. If it is unavailable, startup offers a
retry and preserves the data; it does not fall back to plaintext storage. On
Android, an install whose Keystore fails before it ever held data uses
app-private, backup-excluded storage instead, since a broken OEM Keystore cannot
be fixed by the user.

## Build

`android/app/libs/libbox.aar` is not in the repository. It is built from sing-box
source and measured about 13.5 MiB in the current arm64 build. Build it first:

```bash
./scripts/build-libbox.sh
```

The script applies the reviewed security and Hysteria congestion patches from
[`scripts/core-pins.json`](scripts/core-pins.json), runs loopback protocol tests,
and writes the AAR plus build/source manifests to `android/app/libs/`.
Tailscale is disabled by default because the node
model does not support it; `WITH_TAILSCALE=1` restores it for comparison. It needs
`ANDROID_HOME` and `ANDROID_NDK_HOME` set, or a standard SDK location it can discover.

For Windows, run `scripts/build-windows-core.sh` in Git Bash before the Flutter
build. It uses the same patched sources and writes `sing-box.exe` and its
manifests to `windows/runner/resources/`. To bundle the patched Linux core in a
local package, run `scripts/build-linux-core.sh` and pass
`FERRY_LINUX_CORE="$PWD/build/linux-core/sing-box"` to `scripts/package.sh`.
See [patch provenance and validation](patches/sing-box/README.md).

Then:

```bash
flutter pub get
flutter build apk --release --target-platform android-arm64
```

`--target-platform android-arm64` matters: the aar is built for arm64 only, so a
universal APK would ship other ABIs without `libbox.so` and crash on launch.

Desktop builds need no aar:

```bash
flutter run -d linux
flutter run -d windows
```

On Windows, import a subscription and press **Connect**. System-proxy mode is the
default and automatically configures WinINet. For transparent TCP/UDP capture,
choose **Settings → Proxy mode → TUN**; the optional **System HTTP proxy** setting
also configures WinINet for applications that ignore the virtual adapter. Windows
will request UAC elevation on the first TUN start, and the new elevated instance
will continue the requested connection automatically.

### Packaging

`scripts/package.sh` builds the Linux and Android packages into `dist/`:

```bash
scripts/package.sh            # everything this host can manage
scripts/package.sh deb apk    # or a named subset
```

| Artifact | Needs |
| --- | --- |
| `ferry_<version>-<build>_amd64.deb` | nothing past the Linux toolchain above — `dpkg-deb` when present, otherwise `ar` + `tar` |
| `ferry-<version>-<build>-x86_64.pkg.tar.zst` | `makepkg` and `fakeroot`, so an Arch host |
| `ferry-<version>-<build>-arm64.apk` | a JDK, an Android SDK, and `android/app/libs/libbox.aar` |
| `ferry-windows-x64-<version>-<build>-setup.exe` | Windows with Visual Studio's C++ toolchain, Inno Setup 6, and the patched core built with Go 1.27.5 |
| `ferry-windows-x64-<version>-<build>.zip` | produced alongside the EXE from the same Windows release bundle |

On Windows, after building the core and running `flutter build windows --release`,
run `pwsh -File scripts/package-windows.ps1` to produce both the ZIP and EXE.
Extract the ZIP and run `ferry.exe`, keeping its DLLs and data directory together.
The installer includes the Flutter
bundle, sing-box and the app-local Visual C++ runtime. It installs for the current
user under `%LOCALAPPDATA%\Programs\Ferry`, adds a Start menu entry and an optional
desktop shortcut, supports upgrades in place, and preserves settings and
credentials when uninstalled. Exit Ferry from its tray menu before upgrading or
uninstalling. CI checks silent installation, payload hashes, shortcuts,
registration, repair and uninstallation, and compares the extracted ZIP against
the release bundle on its Windows runner.

Whatever is missing a tool is skipped with the reason printed; the rest still
build. Every icon — launcher, tray, Windows, and the Linux hicolor sizes in
`docs/design/icon/linux/` — is rendered from the same code the app draws its
mark with:

```bash
RENDER_ICONS=1 flutter test test/render_icons_test.dart
```

Both Linux packages install the same layout: the bundle under
`/usr/lib/ferry/`, reached through a `/usr/bin/ferry` symlink,
plus a desktop entry and hicolor icons. Neither needs root to build — the deb
falls back to `ar`+`tar`, and `makepkg` refuses to run as root anyway. Both
declare the X11/Xi and libsecret runtime libraries as hard dependencies, because the
binary links them and will not load without them. Both also declare that they
replace the old `singbox-client` package, so an upgrade swaps it out rather than
installing the two side by side.

## Continuous integration

`.github/workflows/build.yml` runs six jobs:

| Job | Runner | Produces |
| --- | --- | --- |
| `verify` | `ubuntu-24.04` | static analysis, Flutter/Python tests, locked Dart dependency scan |
| `linux-core` | `ubuntu-24.04` | patched core and dependency scan for both Linux packages |
| `package` | `ubuntu-24.04` | the deb and the arm64 APK |
| `windows` | `windows-latest` | Windows x64 ZIP and EXE installer, with ZIP/install/repair/uninstall checks |
| `arch` | `archlinux:base-devel` container | the `.pkg.tar.zst` |
| `release` | `ubuntu-24.04` | on a `v*` tag, one GitHub Release after all four prerequisite jobs succeed |

The Ubuntu job configures JDK 17 and the pinned NDK using the runner's Android
SDK. The AAR cache key includes source commits, toolchain versions, patches,
build scripts, and core tests. Both Linux jobs install their distribution's X11/Xi and libsecret
development packages. Flutter downloads and the Gradle wrapper are checksum-verified.

The Arch package gets its own job because `makepkg` — which is what writes
`.PKGINFO`, `.MTREE` and `.BUILDINFO` — exists only on Arch, and because a deb
built there would link a glibc newer than Debian ships. Inside the container
everything runs as an unprivileged user: neither `makepkg` nor `flutter` will
run as root.

Successful build jobs upload their own artifacts. A release requires every
prerequisite job to pass, including dependency scans and APK validation. Go
advisories and scan failures block both development builds and version tags. Dependency
reports are retained even when a scan fails. Release downloads contain only the
APK, deb, Arch package, Windows ZIP, Windows installer and `SHA256SUMS`; build provenance is
recorded through GitHub attestations. Dependency inventories, core source/build
records, installer test logs and Android/Linux Dart symbols are retained in
separate CI artifacts.

**Signing.** Only version tags restore the release key from four secrets in the
protected `release` environment: `FERRY_KEYSTORE_BASE64` (the `.jks`, base64-encoded),
`FERRY_KEYSTORE_PASSWORD`, `FERRY_KEY_ALIAS` and `FERRY_KEY_PASSWORD`. Maintainers
must configure environment ref restrictions/approvals and move these secrets out
of repository scope. Other CI builds use a debug key. Version tags fail if
signing configuration is missing or the certificate differs from the pinned
production signer. Locally, put the same four
values in `android/key.properties` (gitignored) as `storeFile`, `storePassword`,
`keyAlias` and `keyPassword`. Keep the keystore backed up: releases signed with
any other key cannot update an installed copy.

## Verification

```bash
flutter analyze
flutter test
```

As of 2026-11-10, 719 tests pass and 19 are skipped: share-link parsing — including the uTLS
fingerprint whitelist — config rendering, chain-proxy detours and loop
protection, duplicate endpoint-tag handling, custom-rule validation and
placement, policy-group rendering, live switching and rule-sets, Clash YAML import (with
`sing-box check` run on its output during development), QR decoding, lazy node
rows, the update check, the
desktop data migration from SingBox Client, import format detection, the Clash API client both desktop runtimes
drive, the polkit capability grant, the Linux system-proxy backend against fakes,
the shutdown path, the single-instance socket, tray menu construction, background
animation suspension and bounded log-follow callbacks, UI interaction against a
fake controller, live-throughput artwork, and
localization/theme coverage including palette contrast ratios. Windows privilege
decisions have unit coverage; its WinINet bridge, Job Object, and live TUN
adapter still need a Windows session.

Visual regression snapshots are gated behind an environment variable, because
they render on the host's font stack and are only meaningful where they were
recorded:

```bash
VISUAL_SNAPSHOTS=1 flutter test test/visual_snapshot_test.dart
```

End-to-end tunnel behaviour — a real node carrying real traffic — has not been
verified in an automated way and needs a real subscription to exercise. The same
holds for anything that depends on what the engine reports at runtime, including
the URL-test delays behind latency sorting.

Automated coverage of the tray menu, first-start polkit/UAC prompt, and window
hide/show cycle uses fakes for menu contents, quit ordering, `pkexec` arguments,
and socket handoff. These checks still need broader live validation across
desktop environments and Windows installations.

The `0.1.5-12` Linux build includes background presentation fixes following a
report of roughly 1.2 GiB client memory after prolonged tray use. The package was
installed and its loaded application library verified after restart; long-run
memory stability is still unverified. See the
[memory investigation and verification notes](docs/memory-investigation-2026-10.md).

## Upgrading from SingBox Client

The app was renamed in 0.3.0. Its identifiers changed with it: the Dart package
and binaries are `ferry`, the Linux package is `ferry` (installed under
`/usr/lib/ferry`), and the application ID is `com.wildalley.ferry`.

- **Linux and Windows** keep your data. On first launch the new version copies
  preferences (subscriptions, nodes, settings, rules), rule-sets and the engine
  cache from the old locations — `~/.local/share/com.wildalley.singbox_client/`
  and `~/.local/share/singbox-client/` on Linux, `%APPDATA%\com.wildalley\SingBox Client`
  and `%LOCALAPPDATA%\SingBox Client` on Windows. The old copies are left in place.
  Quit the old version before starting the new one: their single-instance locks
  live in different places.
- **Android** is a new app to the system, because its application ID changed:
  the old install cannot be upgraded or read. Install 0.3.0, import your
  subscription again, then uninstall the old SingBox Client.

## Localization

Strings live in `lib/l10n/app_en.arb` and `app_zh.arb`. After editing:

```bash
flutter gen-l10n
```

`AppState` never builds user-facing sentences; it reports a `NoticeKind` that the
UI translates, so business logic stays free of `BuildContext`.

## Platform status

| Platform | Proxy runtime | UI |
| --- | --- | --- |
| Android (arm64) | sing-box via libbox + VpnService | yes |
| Linux (x86_64) | supervised `sing-box` process + Clash API | yes |
| Windows (x64) | supervised `sing-box.exe` + WinINet system proxy or elevated Wintun TUN | yes |

Both desktop runtimes are the same supervised-process adapter over the Clash API,
described in [`docs/architecture.md`](docs/architecture.md); they differ in how
the system proxy is set — `gsettings`/`kwriteconfig` on Linux, WinINet on Windows
— and in their privilege flow. Linux grants file capabilities to its installed
core; Windows relaunches the app through UAC when TUN is selected.

Local Linux packages built without a bundled core use `sing-box` 1.12 or
newer on `PATH`. The rendered config uses 1.12
schema. `SINGBOX_BINARY` overrides the lookup. Which mode to run:

| Mode | Privileges | Catches |
| --- | --- | --- |
| System proxy | none | applications that honour the desktop proxy settings; TCP only |
| TUN | `CAP_NET_ADMIN` | everything, UDP included |

**System proxy is the default**, so connecting in that mode needs no elevation.
TUN first checks `cap_net_admin` and `cap_net_raw` on the actual core executable.
If they are absent, trusted system installations can request them through
`pkexec --disable-internal-agent` and `setcap`. A running desktop polkit agent
and suitable administrator policy are required for a graphical prompt. Existing
capabilities or cached authorization may mean no password dialog appears.

The app validates root ownership and directory permissions before granting,
then rechecks the capabilities. Missing tools, cancellation, authentication
failure, unsafe paths and failed verification have separate recovery messages.
The capability applies to the executable and can be lost when it is replaced;
Ferry's packages do not grant it automatically during installation.

Debian/Ubuntu packages include the authorization tools and recommend a desktop
authentication agent; Arch packages depend on polkit and libcap. NixOS uses a
trusted `/run/wrappers/bin/sing-box` capability wrapper ahead of `PATH`, while
an explicit `SINGBOX_BINARY` still takes precedence. Configure that wrapper in
NixOS instead of modifying `/nix/store`.

See the [Linux TUN guide](docs/linux-tun.md) for distribution differences,
recovery instructions and a NixOS configuration example, and
[architecture](docs/architecture.md) for the runtime interface.

## Known gaps

- APKs up to 0.3.0 were signed with throwaway CI debug keys, so updating one of
  them means a reinstall; from 0.3.1 on, releases share one key and update in
  place.
- arm64 only. Other ABIs need another `scripts/build-libbox.sh` run with a
  different `-target`.
- Android per-app proxy can exclude selected launchable apps from the VPN.
- Both Linux packages are verified structurally — deb member order and control
  fields, `pacman -Qip` metadata, root ownership, the `/usr/bin` symlink, the
  desktop entry. The Arch package has seen daily-driver use; the deb has not
  been installed on a live system.
- The Linux runtime is covered by unit tests against fakes, not by a live tunnel:
  no automated test starts a real `sing-box`, creates a tun, or writes real
  desktop proxy settings.
- The Windows runtime is covered by static and unit checks, not a live UAC/TUN
  session; a Windows machine is still needed to verify adapter creation and
  route rollback end to end.
- Linux has no privileged helper. TUN depends on a file capability on the
  `sing-box` binary, granted through polkit and potentially cleared by a package
  upgrade, which requires another capability check and authorization. A systemd or polkit-installed helper would
  survive that.
- Only GNOME and KDE system-proxy backends are implemented. Elsewhere the mode
  starts the engine and says in the log page that it could not set the
  desktop's proxy.
- The tray needs something on the panel to host it. On GNOME that is an
  AppIndicator extension, which is not installed by default; without one the icon
  never appears, and the close button then quits instead of hiding.
- Tray tooltips and click events are Windows-only. Linux's AppIndicator hands the
  menu to the panel and reports no clicks, so the menu's first item is the way
  back to the window.
- The exit-IP readout asks a third-party echo service (`ip.sb`, `ifconfig.co`),
  which sees the address the request leaves from. It runs automatically on connect
  and on node switch, and goes through the tunnel; there is no setting to turn it
  off yet. The refresh button beside it also works while disconnected, where the
  request goes direct and reports your own address — that only happens when you
  press it, never on its own.
- Android cannot carry data across the 0.3.0 rename; see "Upgrading from
  SingBox Client".
- Han characters in titles use the system's CJK serif on Linux; on Android
  Flutter does not reach it, and they render in the sans face.
- Custom rules cover one matcher and one destination each. Anything needing two
  conditions at once is a config file, which this app renders but does not accept
  hand edits to.

## Security

Nodes, subscriptions, and local API/proxy secrets are persisted through the
platform credential store. Migration removes old preference values only after
all vault writes have been read back and validated. An inaccessible vault stops
startup without clearing data, and the recovery screen shows the failure code
(never a stored value). The one exception is an Android Keystore that fails
before it ever held Ferry's data: that install keeps credentials in app-private,
backup-excluded preferences instead, because users cannot repair an OEM Keystore. Runtime memory and temporary engine configs still
contain credentials. Node credentials remain visible in the generated-config
viewer after its warning; local API/proxy secrets are masked there.

Android requires a random password for the local HTTP/SOCKS proxy. Desktop
authentication is optional and off by default for system-proxy compatibility.
Settings exposes credentials only on explicit request; external clients must
support authentication when it is enabled. Android backup and device transfer
exclude application credentials.

The patched Android and Windows cores use the same pinned sources, with
security dependency upgrades and the Hysteria low-RTT window fix. Their actual
linked inventories returned no known OSV advisories in the 2026-11-10 local
rescan. Local module patches retain their original identity in scans, and CI
checks that the packaged APK core matches its source manifest. This does not
replace device, reachability, or long-running memory validation. See the
[implementation and verification record](docs/optimization-implementation-2026-11-10.md)
for measured size/performance changes and outstanding device and memory checks.

Never commit subscription URLs containing tokens, keystores, or generated
runtime state.

## License

GPL-3.0-or-later — see [`LICENSE`](LICENSE). Copyright 2026 WildAlley.

The choice is not free: the Android build links `libbox.aar`, compiled from
[sing-box](https://github.com/SagerNet/sing-box) source, which is GPLv3 *or
later*. The distributed APK is a combined work, so its terms have to be
compatible. Two consequences worth knowing before publishing a binary:

- Anyone who receives the APK is entitled to the corresponding source. The
  repository is public, which is what meets that obligation.
- sing-box adds a clause of its own: no derivative work may use its name or
  imply association with it without prior consent.

The official Linux packages include a patched sing-box executable. The pinned
source and patches are listed in the [core build notes](patches/sing-box/README.md).
The deb declares the license in `usr/share/doc/ferry/copyright` and the Arch
package includes it at `usr/share/licenses/ferry/LICENSE`.
