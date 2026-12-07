# Background memory investigation — 2026-10-15

## Report and measurements

A Linux user reported high client memory after prolonged use, mostly with the
window hidden in the tray or minimized. The system monitor showed about 1 GiB;
subsequent reads of the running process showed roughly 1.2 GiB RSS. The supervised
`sing-box` core was a separate process using about 100 MiB.

Summing RSS across **all** mappings labelled `[anon:dart-heap]` gave about 22 MiB.
Most resident memory was in native heap and other anonymous mappings.
These mappings identify where memory resides; they do not identify its allocator
or prove a Flutter engine or graphics-driver leak. Native rendering allocations
remain a hypothesis requiring profiling if growth continues.

The existing data stores were already bounded: the log retains 500 entries and
each traffic history retains 60 samples. They did not explain the observed
gigabyte-scale resident footprint.

## Changes in 0.1.5-12

- Desktop hide/show and minimize/restore explicitly update presentation
  visibility. Flutter hidden/paused/resumed lifecycle events also control it.
- The retained navigator goes offstage and its tickers stop while hidden. This
  prevents painting and animation work without losing the selected page or
  scroll position. The dashboard's one-second uptime timer also stops.
- The log page allows at most one pending follow-scroll callback. Previously,
  every state notification could enqueue another callback while frames were
  suspended, even though the log itself was bounded. The callback also checks
  that its page is still mounted before using the scroll controller.

The tunnel and runtime subscriptions continue running. Statistics keep updating
within their existing caps, and the tray can still reflect connection changes.

## Verification

`test/background_presentation_test.dart` covers four behaviors:

1. Closing into a mocked tray hides presentation without shutdown; activation
   shows and focuses the same application.
2. Minimizing stops animations and uptime frame requests while 1,000 traffic/log
   updates still reach the bounded stores; restoring retains the home element.
3. Hidden/resumed lifecycle events park and restore presentation without
   shutting down the controller.
4. Delivering 2,000 separate traffic/log batches without drawing a frame adds
   exactly one follow-scroll callback. Restoring retains the log page and follows
   its latest entry; disposal before a queued callback is safe.

Validation commands:

```bash
flutter analyze --no-pub
flutter test --no-pub
scripts/package.sh arch
```

The Arch package `singbox-client-0.1.5-12-x86_64.pkg.tar.zst` was installed through
the system package manager. After the user restarted the application, its mapped
`libapp.so` inode matched the installed library, whose SHA-256 matched the release
bundle. This confirmed that the new process loaded the repaired build.

The initial post-restart client reading was approximately 300 MiB RSS and the core
about 84 MiB. This is a fresh-process baseline, **not** evidence that long-running
growth has stopped. RSS fluctuates with sampling and workload, and includes
shared resident pages; it is not interchangeable with PSS or private memory.

## Remaining validation

Repeat the user's normal connected workload with the window mostly in the tray
or minimized, comparing process memory over several hours against the fresh
baseline. Check the visible dashboard and log page separately if growth remains.
Record client and core memory independently, with elapsed time, visibility state,
and consistent RSS/PSS/private-memory measurements. Avoid config files, node
credentials, and API secrets in diagnostic output.

The callback accumulation is bounded by the regression test. The native-memory
root cause and day-long stability remain unconfirmed; resolving those requires a
longer run and, if necessary, native allocation profiling. Desktop interaction
tests use mocked platform channels and do not establish behavior across all
compositors, graphics drivers, or Windows installations.

## Follow-up resolution — 2026-12-07 (v0.5.2)

Live inspection of a long-running Linux client (`0.4.7` on GNOME Wayland)
confirmed the `sing-box` child remained flat (~76 MiB RSS) and `[anon:dart-heap]`
remained bounded (10–22 MiB), while `[heap]` grew monotonically by +13–19 KiB/s
(+72.8 MiB over 2.5 hours) with `ferry` (~16% CPU) and `io.flutter.raster`
(~7% CPU) rendering continuously in the background.

Root causes identified and reproduced:

1. **Undisposed `TextPainter` inside 60 FPS `CustomPainter.paint()`**:
   `TideGauge` (in `0.4.7`) created 4 undisposed `TextPainter`s per frame, and
   `SpatialGlobe` (in `0.5.x`) repeated the pattern for beacon callouts. A
   3,000-frame headless `flutter_tester` comparison showed `+3,340 KiB` native
   `[heap]` growth without `dispose()` vs `+0 KiB` once disposed without blur.
2. **Wayland background rendering & hidden `Offstage` notifications**:
   Wayland `xdg-shell` does not report `GDK_WINDOW_STATE_ICONIFIED`, so
   minimizing or occluding a window left `TickerMode` enabled at 60 FPS. Even
   when hidden to tray or backgrounded on Android, `AppState` continued firing
   high-frequency traffic/log notifications into the `Offstage` subtree.
3. **Uncoalesced Clash API pushes & double 60 FPS backdrop**:
   `/traffic`, `/connections`, and `/memory` emitted 3 separate `ProxyTraffic`
   events per second on Linux, repeatedly restarting overlapping 60 FPS
   animations across `ConsoleBackground` and `SpatialGlobe`.

### Changes in v0.5.2

- Cached and explicitly disposed beacon callout `TextPainter`s in
  `SpatialGlobe`, explicitly disposed `TextPainter`s in `TideGauge`, and
  disabled redundant `ConsoleBackground` 60 FPS drift animation in `AppShell`.
- Unified window visibility and Flutter `AppLifecycleState` in `AppState` to
  defer high-frequency traffic/log UI notifications while hidden or backgrounded
  (flushing once on resume), and wired `DesktopShell.onWindowBlur()` /
  `onWindowFocus()` to pause 60 FPS animations while keeping unfocused live
  readouts updated statically.
- Coalesced Linux Clash API WebSocket updates into one snapshot per 900 ms
  window, added `malloc_trim(0)` on GTK window `hide` in
  `linux/runner/my_application.cc`, and cancelled the Android `EventChannel`
  subscription in `AndroidProxyController.dispose()`.

### Live verification

After installing the repaired Linux release and running continuously for 1 hour
46 minutes, process memory showed zero growth and drifted slightly downward
(`[heap]` 84.7 -> 84.0 MiB, `[anonymous]` 128.5 -> 123.1 MiB, `Private_Dirty`
244.9 -> 235.0 MiB, `RSS` 435.2 -> 424.9 MiB).
