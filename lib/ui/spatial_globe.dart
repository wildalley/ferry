/// Interactive 3D dotted geodesic routing globe for the spatial shell.
///
/// Projects real continent outlines, great-circle routing arcs (including
/// 2-hop chain proxy relays and policy-group splits), and clickable city
/// beacons onto a lightweight [CustomPainter]. Animations are bounded and
/// event-driven (traffic beats, camera glides, drag inertia) so reduced-motion
/// preferences and `pumpAndSettle()` tests always settle cleanly.
library;

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../models/app_settings.dart';
import '../models/node.dart';
import '../state/app_state.dart';
import 'flag_badge.dart' show normalizeRegionCode;
import 'theme.dart';

/// Geographic coordinates and 3-letter aviation code for a proxy region.
class GeoPoint {
  const GeoPoint(this.lat, this.lon, this.iata);

  final double lat;
  final double lon;
  final String iata;
}

/// Local origin anchor (East China) used when plotting outbound trajectories.
const _localOrigin = GeoPoint(31.23, 121.47, 'LOC');

/// Lookup table mapping ISO 3166-1 alpha-2 region codes to globe coordinates.
const regionGeoPoints = <String, GeoPoint>{
  'HK': GeoPoint(22.32, 114.17, 'HKG'),
  'JP': GeoPoint(35.68, 139.69, 'TYO'),
  'SG': GeoPoint(1.35, 103.82, 'SIN'),
  'TW': GeoPoint(25.03, 121.56, 'TPE'),
  'US': GeoPoint(37.33, -121.88, 'SJC'),
  'DE': GeoPoint(50.11, 8.68, 'FRA'),
  'GB': GeoPoint(51.50, -0.12, 'LHR'),
  'KR': GeoPoint(37.56, 126.97, 'ICN'),
  'CA': GeoPoint(49.28, -123.12, 'YVR'),
  'FR': GeoPoint(48.86, 2.35, 'CDG'),
  'NL': GeoPoint(52.37, 4.90, 'AMS'),
  'AU': GeoPoint(-33.87, 151.21, 'SYD'),
  'RU': GeoPoint(55.75, 37.62, 'MOW'),
  'IN': GeoPoint(19.08, 72.88, 'BOM'),
  'TR': GeoPoint(41.01, 28.98, 'IST'),
  'CH': GeoPoint(47.37, 8.54, 'ZRH'),
  'SE': GeoPoint(59.33, 18.07, 'ARN'),
  'IT': GeoPoint(45.46, 9.19, 'MIL'),
  'ES': GeoPoint(40.42, -3.70, 'MAD'),
  'BR': GeoPoint(-23.55, -46.63, 'GRU'),
  'VN': GeoPoint(10.82, 106.63, 'SGN'),
  'TH': GeoPoint(13.76, 100.50, 'BKK'),
  'MY': GeoPoint(3.14, 101.69, 'KUL'),
  'ID': GeoPoint(-6.21, 106.85, 'CGK'),
  'CN': GeoPoint(31.23, 121.47, 'SHA'),
  'FI': GeoPoint(60.17, 24.94, 'HEL'),
  'NO': GeoPoint(59.91, 10.75, 'OSL'),
  'PL': GeoPoint(52.23, 21.01, 'WAW'),
  'IE': GeoPoint(53.35, -6.26, 'DUB'),
  'AE': GeoPoint(25.20, 55.27, 'DXB'),
  'UA': GeoPoint(50.45, 30.52, 'IEV'),
  'PH': GeoPoint(14.60, 120.98, 'MNL'),
};

/// Returns geographic coordinates for [node], or null if region is unknown.
GeoPoint? geoForNode(ProxyNode? node) {
  final code = node?.regionCode;
  if (code == null) return null;
  return regionGeoPoints[normalizeRegionCode(code)];
}

/// Interactive full-bleed 3D geodesic routing globe.
class SpatialGlobe extends StatefulWidget {
  const SpatialGlobe({
    super.key,
    required this.state,
    required this.sheetOpen,
    required this.isMobile,
    this.previewNodeId,
    this.onSelectNode,
  });

  final AppState state;

  /// When true, the globe smoothly pans aside to frame the floating sheet.
  final bool sheetOpen;
  final bool isMobile;

  /// Optional node id currently hovered in the Nodes or Rules sheet.
  final String? previewNodeId;
  final ValueChanged<ProxyNode>? onSelectNode;

  @override
  State<SpatialGlobe> createState() => _SpatialGlobeState();
}

class _SpatialGlobeState extends State<SpatialGlobe>
    with TickerProviderStateMixin {
  // Camera glide controller (smoothly interpolates yaw, pitch, center, scale).
  late final AnimationController _camera = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 520),
  );

  // Bounded packet-flight & shockwave beat triggered per traffic reading or
  // connection/node switch. Never repeat() so pumpAndSettle() always settles.
  late final AnimationController _beat = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );

  // Drag release inertia controller.
  late final AnimationController _inertia = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 620),
  );

  double _fromYaw = -2.25;
  double _fromPitch = 0.44;
  double _toYaw = -2.25;
  double _toPitch = 0.44;

  double _fromCx = 0.50;
  double _fromCy = 0.51;
  double _fromR = 0.41;
  double _toCx = 0.50;
  double _toCy = 0.51;
  double _toR = 0.41;

  // Live yaw/pitch used during interactive drag + inertia.
  bool _freeOrbit = false;
  double _dragYaw = -2.25;
  double _dragPitch = 0.44;
  double _inertiaStartYaw = -2.25;
  double _inertiaStartPitch = 0.44;
  double _inertiaDeltaYaw = 0;
  double _inertiaDeltaPitch = 0;

  bool _shockActive = false;
  String? _hoveredBeaconId;
  final _hitTargets = <_BeaconHit>[];
  final _labelCache = _CalloutLabelCache();
  late final _animationListenable =
      Listenable.merge([_camera, _beat, _inertia]);

  String? _lastFocusKey;
  bool _lastConnected = false;

  double get _currentYaw {
    if (_freeOrbit) {
      if (_inertia.isAnimating) {
        final t = Curves.easeOutCubic.transform(_inertia.value);
        return _inertiaStartYaw + _inertiaDeltaYaw * t;
      }
      return _dragYaw;
    }
    final t = Curves.easeOutCubic.transform(_camera.value);
    final diff = math.atan2(
      math.sin(_toYaw - _fromYaw),
      math.cos(_toYaw - _fromYaw),
    );
    return _fromYaw + diff * t;
  }

  double get _currentPitch {
    if (_freeOrbit) {
      if (_inertia.isAnimating) {
        final t = Curves.easeOutCubic.transform(_inertia.value);
        return (_inertiaStartPitch + _inertiaDeltaPitch * t).clamp(-0.9, 0.9);
      }
      return _dragPitch;
    }
    final t = Curves.easeOutCubic.transform(_camera.value);
    return _fromPitch + (_toPitch - _fromPitch) * t;
  }

  double get _currentCx =>
      _fromCx + (_toCx - _fromCx) * Curves.easeOutCubic.transform(_camera.value);
  double get _currentCy =>
      _fromCy + (_toCy - _fromCy) * Curves.easeOutCubic.transform(_camera.value);
  double get _currentR =>
      _fromR + (_toR - _fromR) * Curves.easeOutCubic.transform(_camera.value);

  @override
  void initState() {
    super.initState();
    _lastConnected = widget.state.isConnected;
    widget.state.addListener(_onStateChanged);
    widget.state.trafficChanges.addListener(_onTrafficBeat);
    _snapTargets();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_canAnimate) {
      _camera.value = 1;
      _beat.stop();
      _inertia.stop();
    }
  }

  @override
  void didUpdateWidget(covariant SpatialGlobe oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.state != widget.state) {
      oldWidget.state.removeListener(_onStateChanged);
      oldWidget.state.trafficChanges.removeListener(_onTrafficBeat);
      widget.state.addListener(_onStateChanged);
      widget.state.trafficChanges.addListener(_onTrafficBeat);
    }
    if (oldWidget.sheetOpen != widget.sheetOpen ||
        oldWidget.isMobile != widget.isMobile ||
        oldWidget.previewNodeId != widget.previewNodeId) {
      _animateToTargets(
        reaim: oldWidget.previewNodeId != widget.previewNodeId,
      );
    }
  }

  @override
  void dispose() {
    widget.state.removeListener(_onStateChanged);
    widget.state.trafficChanges.removeListener(_onTrafficBeat);
    _labelCache.dispose();
    _camera.dispose();
    _beat.dispose();
    _inertia.dispose();
    super.dispose();
  }

  bool get _canAnimate {
    if (!mounted) return false;
    return !MediaQuery.of(context).disableAnimations &&
        TickerMode.valuesOf(context).enabled;
  }

  ProxyNode? get _focusNode {
    final preview = widget.previewNodeId;
    if (preview != null) {
      for (final n in widget.state.nodes) {
        if (n.id == preview) return n;
      }
    }
    if (widget.state.selectedNode != null) return widget.state.selectedNode;
    // Under auto-select, highlight the fastest geo-mapped node if available.
    ProxyNode? fastest;
    for (final n in widget.state.nodes) {
      if (geoForNode(n) == null) continue;
      if (fastest == null) {
        fastest = n;
      } else {
        final a = n.latencyMs;
        final b = fastest.latencyMs;
        if (a != null && a >= 0 && (b == null || b < 0 || a < b)) {
          fastest = n;
        }
      }
    }
    return fastest;
  }

  (double yaw, double pitch) _aimFor(ProxyNode? node) {
    final geo = geoForNode(node);
    if (geo == null) return (-2.25, 0.44);
    var midLon = (_localOrigin.lon + geo.lon) * 0.5;
    if ((_localOrigin.lon - geo.lon).abs() > 180) {
      midLon = (_localOrigin.lon + geo.lon + 360) * 0.5;
      if (midLon > 180) midLon -= 360;
    }
    final midLat = (_localOrigin.lat + geo.lat) * 0.5;
    final theta = (midLon + 180) * math.pi / 180;
    final yaw = math.pi * 0.5 - theta;
    final pitch = (midLat * math.pi / 180 * 0.82).clamp(-0.48, 0.70);
    return (yaw, pitch);
  }

  (double cx, double cy, double r) _layoutTargets() {
    if (widget.isMobile) {
      return widget.sheetOpen ? (0.50, 0.14, 0.27) : (0.50, 0.50, 0.41);
    }
    return widget.sheetOpen ? (0.22, 0.55, 0.28) : (0.50, 0.51, 0.41);
  }

  void _snapTargets() {
    final (cx, cy, r) = _layoutTargets();
    final (yaw, pitch) = _aimFor(_focusNode);
    _fromCx = _toCx = cx;
    _fromCy = _toCy = cy;
    _fromR = _toR = r;
    _fromYaw = _toYaw = _dragYaw = yaw;
    _fromPitch = _toPitch = _dragPitch = pitch;
    _camera.value = 1;
    _lastFocusKey = _focusNode?.id;
  }

  void _animateToTargets({bool reaim = false, bool shock = false}) {
    final curCx = _currentCx;
    final curCy = _currentCy;
    final curR = _currentR;
    final curYaw = _currentYaw;
    final curPitch = _currentPitch;

    final (cx, cy, r) = _layoutTargets();
    _fromCx = curCx;
    _fromCy = curCy;
    _fromR = curR;
    _toCx = cx;
    _toCy = cy;
    _toR = r;

    if (reaim) {
      _freeOrbit = false;
      _inertia.stop();
      final (yaw, pitch) = _aimFor(_focusNode);
      _fromYaw = curYaw;
      _fromPitch = curPitch;
      _toYaw = yaw;
      _toPitch = pitch;
    } else if (!_freeOrbit) {
      _fromYaw = curYaw;
      _fromPitch = curPitch;
    }

    if (!_canAnimate) {
      _camera.value = 1;
      if (mounted) setState(() {});
      return;
    }

    _camera.forward(from: 0);
    if (shock) {
      _shockActive = true;
      _beat.forward(from: 0);
    }
  }

  void _onStateChanged() {
    if (!mounted) return;
    if (widget.state.lastChange != StateChange.general) return;
    final connected = widget.state.isConnected;
    final focusId = _focusNode?.id;
    final connectionFlipped = connected != _lastConnected;
    final nodeChanged = focusId != _lastFocusKey;
    _lastConnected = connected;
    _lastFocusKey = focusId;
    if (connectionFlipped || nodeChanged) {
      _animateToTargets(reaim: nodeChanged, shock: true);
    } else {
      setState(() {});
    }
  }

  void _onTrafficBeat() {
    if (!mounted || !widget.state.isConnected) return;
    final traffic = widget.state.traffic;
    if ((traffic.downlink + traffic.uplink) <= 0) return;
    if (!_canAnimate) return;
    _shockActive = false;
    if (!_beat.isAnimating) {
      _beat.forward(from: 0);
    }
  }

  void _handlePanStart(DragStartDetails details) {
    final curYaw = _currentYaw;
    final curPitch = _currentPitch;
    _inertia.stop();
    _freeOrbit = true;
    _dragYaw = curYaw;
    _dragPitch = curPitch;
  }

  void _handlePanUpdate(DragUpdateDetails details) {
    setState(() {
      _dragYaw += details.delta.dx * 0.0068;
      _dragPitch = (_dragPitch + details.delta.dy * 0.0068).clamp(-0.9, 0.9);
    });
  }

  void _handlePanEnd(DragEndDetails details) {
    if (!_canAnimate) return;
    final v = details.velocity.pixelsPerSecond;
    _inertiaStartYaw = _dragYaw;
    _inertiaStartPitch = _dragPitch;
    _inertiaDeltaYaw = (v.dx * 0.00055).clamp(-0.9, 0.9);
    _inertiaDeltaPitch = (v.dy * 0.00035).clamp(-0.4, 0.4);
    if (_inertiaDeltaYaw.abs() > 0.01 || _inertiaDeltaPitch.abs() > 0.01) {
      _inertia.forward(from: 0).whenComplete(() {
        if (!mounted) return;
        _dragYaw = _inertiaStartYaw + _inertiaDeltaYaw;
        _dragPitch = (_inertiaStartPitch + _inertiaDeltaPitch).clamp(-0.9, 0.9);
      });
    }
  }

  void _handleTapUp(TapUpDetails details) {
    final onSelect = widget.onSelectNode;
    if (onSelect == null) return;
    final pos = details.localPosition;
    for (final hit in _hitTargets) {
      if ((hit.center - pos).distance <= 20) {
        onSelect(hit.node);
        return;
      }
    }
  }

  void _handleHover(Offset pos) {
    String? found;
    for (final hit in _hitTargets) {
      if ((hit.center - pos).distance <= 20) {
        found = hit.node.id;
        break;
      }
    }
    if (found != _hoveredBeaconId && mounted) {
      setState(() => _hoveredBeaconId = found);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final dark = Theme.of(context).brightness == Brightness.dark;

    return MouseRegion(
      cursor: _hoveredBeaconId != null
          ? SystemMouseCursors.click
          : SystemMouseCursors.grab,
      onHover: (event) => _handleHover(event.localPosition),
      onExit: (_) {
        if (_hoveredBeaconId != null && mounted) {
          setState(() => _hoveredBeaconId = null);
        }
      },
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onPanStart: _handlePanStart,
        onPanUpdate: _handlePanUpdate,
        onPanEnd: _handlePanEnd,
        onTapUp: _handleTapUp,
        child: RepaintBoundary(
          child: AnimatedBuilder(
            animation: _animationListenable,
            builder: (context, _) => CustomPaint(
              size: Size.infinite,
              painter: _GlobePainter(
                palette: palette,
                dark: dark,
                connected: widget.state.isConnected,
                routingMode: widget.state.settings.routingMode,
                nodes: widget.state.nodes,
                focusNode: _focusNode,
                isPreview: widget.previewNodeId != null &&
                    widget.previewNodeId != widget.state.selectedNodeId,
                policyGroupNodeIds: [
                  for (final g in widget.state.policyGroups)
                    if (g.nodeId != null) g.nodeId!,
                ],
                yaw: _currentYaw,
                pitch: _currentPitch,
                cxRatio: _currentCx,
                cyRatio: _currentCy,
                rScale: _currentR,
                beat: _beat.value,
                shock: _shockActive && _beat.isAnimating
                    ? (1 - _beat.value)
                    : 0,
                hoveredBeaconId: _hoveredBeaconId,
                hitTargets: _hitTargets,
                labelCache: _labelCache,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Bounded cache of laid-out beacon callout [TextPainter]s.
///
/// Creating a fresh [TextPainter] inside `paint()` on every 60 FPS frame without
/// calling `dispose()` leaves native Skia/HarfBuzz paragraphs accumulating on
/// the C++ heap until finalization. Reusing painters across frames eliminates
/// both per-frame shaping work and native heap growth.
class _CalloutLabelCache {
  final _entries = <(String, int), TextPainter>{};

  TextPainter obtain(String label, Color color) {
    final key = (label, color.toARGB32());
    final existing = _entries[key];
    if (existing != null) return existing;
    final painter = TextPainter(
      text: TextSpan(
        text: label,
        style: monoStyle(size: 9.5, weight: FontWeight.w600, color: color),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    _entries[key] = painter;
    return painter;
  }

  void retainOnly(Set<(String, int)> activeKeys) {
    if (_entries.length == activeKeys.length) return;
    final stale = [
      for (final key in _entries.keys)
        if (!activeKeys.contains(key)) key,
    ];
    for (final key in stale) {
      _entries.remove(key)?.dispose();
    }
  }

  void dispose() {
    for (final painter in _entries.values) {
      painter.dispose();
    }
    _entries.clear();
  }
}

class _BeaconHit {
  const _BeaconHit(this.node, this.center);

  final ProxyNode node;
  final Offset center;
}

class _GlobeDot {
  const _GlobeDot(this.x, this.y, this.z, this.land);

  final double x;
  final double y;
  final double z;
  final bool land;
}

/// Precomputed continent dots so zero trig/polygon work happens during paint.
final List<_GlobeDot> _cachedGlobeDots = _buildGlobeDots();

const _continentPolys = <List<(double, double)>>[
  // Eurasia
  [
    (-9, 36), (-9, 43), (2, 49), (8, 54), (14, 55), (20, 60), (30, 70),
    (60, 70), (105, 74), (140, 72), (170, 66), (160, 55), (141, 53),
    (135, 44), (129, 35), (122, 37), (121, 31), (120, 23), (109, 20),
    (105, 10), (100, 14), (97, 17), (89, 22), (78, 8), (72, 21), (66, 25),
    (57, 26), (48, 30), (44, 13), (35, 31), (28, 36), (23, 38), (14, 45),
    (6, 43), (-5, 36),
  ],
  // Japan
  [(130, 31), (136, 34), (141, 38), (145, 44), (141, 45), (138, 39), (132, 35)],
  // UK
  [(-6, 50), (2, 51), (0, 58), (-6, 57)],
  // Maritime SE Asia
  [(95, 5), (105, -6), (115, -8), (118, 5), (126, 7), (122, 18), (119, 14), (109, 1)],
  // Africa
  [
    (-17, 15), (-6, 36), (10, 37), (32, 31), (43, 12), (51, 12), (40, -10),
    (33, -26), (20, -35), (14, -22), (9, -4), (9, 4), (-8, 5),
  ],
  // North America
  [
    (-166, 60), (-160, 71), (-125, 70), (-95, 68), (-78, 62), (-62, 52),
    (-55, 47), (-70, 42), (-80, 25), (-88, 21), (-84, 10), (-92, 15),
    (-105, 20), (-117, 32), (-124, 42), (-130, 54), (-150, 60),
  ],
  // Greenland
  [(-52, 60), (-42, 60), (-20, 70), (-22, 82), (-55, 81), (-60, 70)],
  // South America
  [
    (-78, 9), (-62, 10), (-50, 0), (-35, -6), (-38, -18), (-48, -26),
    (-58, -38), (-68, -54), (-74, -48), (-71, -18), (-81, -5),
  ],
  // Australia
  [(114, -22), (130, -12), (142, -11), (153, -28), (148, -38), (136, -35), (115, -34)],
];

bool _pointInPoly(double lon, double lat, List<(double, double)> poly) {
  var inside = false;
  for (var i = 0, j = poly.length - 1; i < poly.length; j = i++) {
    final (xi, yi) = poly[i];
    final (xj, yj) = poly[j];
    final crosses = (yi > lat) != (yj > lat);
    if (crosses && lon < ((xj - xi) * (lat - yi)) / (yj - yi + 1e-9) + xi) {
      inside = !inside;
    }
  }
  return inside;
}

bool _isLand(double lat, double lon) {
  for (final poly in _continentPolys) {
    if (_pointInPoly(lon, lat, poly)) return true;
  }
  return false;
}

List<_GlobeDot> _buildGlobeDots() {
  const count = 2100;
  final golden = math.pi * (3 - math.sqrt(5));
  final dots = <_GlobeDot>[];
  for (var i = 0; i < count; i++) {
    final y = 1 - (i / (count - 1)) * 2;
    final rad = math.sqrt(math.max(0.0, 1 - y * y));
    final theta = golden * i;
    final x = math.cos(theta) * rad;
    final z = math.sin(theta) * rad;
    final lat = math.asin(y) * 180 / math.pi;
    final rawLon = math.atan2(z, -x) * 180 / math.pi - 180;
    final lon = ((rawLon + 540) % 360) - 180;
    final land = _isLand(lat, lon);
    if (land || i % 7 == 0) {
      dots.add(_GlobeDot(x, y, z, land));
    }
  }
  return dots;
}

(double, double, double) _latLon3D(double lat, double lon, [double r = 1]) {
  final phi = (90 - lat) * math.pi / 180;
  final theta = (lon + 180) * math.pi / 180;
  return (
    -r * math.sin(phi) * math.cos(theta),
    r * math.cos(phi),
    r * math.sin(phi) * math.sin(theta),
  );
}

class _GlobePainter extends CustomPainter {
  _GlobePainter({
    required this.palette,
    required this.dark,
    required this.connected,
    required this.routingMode,
    required this.nodes,
    required this.focusNode,
    required this.isPreview,
    required this.policyGroupNodeIds,
    required this.yaw,
    required this.pitch,
    required this.cxRatio,
    required this.cyRatio,
    required this.rScale,
    required this.beat,
    required this.shock,
    required this.hoveredBeaconId,
    required this.hitTargets,
    required this.labelCache,
  });

  final AppPalette palette;
  final bool dark;
  final bool connected;
  final RoutingMode routingMode;
  final List<ProxyNode> nodes;
  final ProxyNode? focusNode;
  final bool isPreview;
  final List<String> policyGroupNodeIds;
  final double yaw;
  final double pitch;
  final double cxRatio;
  final double cyRatio;
  final double rScale;
  final double beat;
  final double shock;
  final String? hoveredBeaconId;
  final List<_BeaconHit> hitTargets;
  final _CalloutLabelCache labelCache;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final cx = size.width * cxRatio;
    final cy = size.height * cyRatio;
    final radius = math.min(size.width, size.height) * rScale;
    if (radius < 20) return;

    final signal = dark ? const Color(0xFFFF550D) : palette.violet;
    final ink = palette.text;
    final dim = palette.text.withValues(alpha: dark ? .28 : .26);

    final cyw = math.cos(yaw);
    final syw = math.sin(yaw);
    final cp = math.cos(pitch);
    final sp = math.sin(pitch);

    (double x, double y, double z) project(double vx, double vy, double vz) {
      final x1 = vx * cyw - vz * syw;
      final z1 = vx * syw + vz * cyw;
      final y2 = vy * cp - z1 * sp;
      final z2 = vy * sp + z1 * cp;
      return (cx + x1 * radius, cy - y2 * radius, z2);
    }

    // Outer precision compass ring with 12 ticks.
    final ringPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = ink.withValues(alpha: dark ? .055 : .075);
    canvas.drawCircle(Offset(cx, cy), radius * 1.075, ringPaint);
    for (var i = 0; i < 12; i++) {
      final ang = (i / 12) * math.pi * 2;
      final major = i % 3 == 0;
      final r1 = radius * (major ? 1.045 : 1.062);
      final r2 = radius * (major ? 1.11 : 1.088);
      canvas.drawLine(
        Offset(cx + math.cos(ang) * r1, cy + math.sin(ang) * r1),
        Offset(cx + math.cos(ang) * r2, cy + math.sin(ang) * r2),
        ringPaint,
      );
    }

    // Expanding shockwave ring on connect/node change.
    if (shock > 0.01) {
      canvas.drawCircle(
        Offset(cx, cy),
        radius * (1 + (1 - shock) * 0.45),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2
          ..color = signal.withValues(alpha: shock * 0.40),
      );
    }

    // Fresnel sphere volume & rim glow.
    final sphereRect = Rect.fromCircle(center: Offset(cx, cy), radius: radius);
    canvas.drawCircle(
      Offset(cx, cy),
      radius,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(-0.24, -0.24),
          radius: 1.0,
          colors: dark
              ? [
                  Colors.white.withValues(alpha: .035),
                  Colors.white.withValues(alpha: .006),
                  Colors.white.withValues(alpha: .068),
                ]
              : [
                  Colors.white.withValues(alpha: .52),
                  ink.withValues(alpha: .012),
                  ink.withValues(alpha: .075),
                ],
          stops: const [0, 0.76, 1],
        ).createShader(sphereRect),
    );

    // Subtle latitude & longitude graticule arcs.
    final gratPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.75
      ..color = ink.withValues(alpha: dark ? .04 : .055);
    for (final lat in const [-30.0, 0.0, 30.0, 60.0]) {
      final path = Path();
      var started = false;
      for (var lon = -180.0; lon <= 180.0; lon += 8) {
        final (vx, vy, vz) = _latLon3D(lat, lon);
        final (px, py, pz) = project(vx, vy, vz);
        if (pz < 0) {
          started = false;
          continue;
        }
        if (!started) {
          path.moveTo(px, py);
          started = true;
        } else {
          path.lineTo(px, py);
        }
      }
      canvas.drawPath(path, gratPaint);
    }
    for (var lon = -135.0; lon <= 180.0; lon += 45) {
      final path = Path();
      var started = false;
      for (var lat = -84.0; lat <= 84.0; lat += 8) {
        final (vx, vy, vz) = _latLon3D(lat, lon);
        final (px, py, pz) = project(vx, vy, vz);
        if (pz < 0) {
          started = false;
          continue;
        }
        if (!started) {
          path.moveTo(px, py);
          started = true;
        } else {
          path.lineTo(px, py);
        }
      }
      canvas.drawPath(path, gratPaint);
    }

    // Cartographic dotted continents.
    final dotPaint = Paint();
    for (final dot in _cachedGlobeDots) {
      final (px, py, pz) = project(dot.x, dot.y, dot.z);
      if (pz < -0.06) continue;
      final depth = (pz + 0.06) / 1.06;
      final rDot = (dot.land ? 1.4 : 0.6) * (0.65 + 0.38 * depth);
      dotPaint.color = ink.withValues(
        alpha: dot.land ? (0.14 + 0.44 * depth) : (0.042 * depth),
      );
      canvas.drawCircle(Offset(px, py), rDot, dotPaint);
    }

    // Great-circle arc helper.
    void drawArc(
      GeoPoint from,
      GeoPoint to,
      Color color, {
      double width = 1.8,
      double lift = 0.24,
      bool dashed = false,
      bool animatePacket = true,
      double alpha = 0.92,
    }) {
      const steps = 42;
      final (ax, ay, az) = _latLon3D(from.lat, from.lon);
      final (bx, by, bz) = _latLon3D(to.lat, to.lon);
      final dotVal = (ax * bx + ay * by + az * bz).clamp(-1.0, 1.0);
      final omega = math.acos(dotVal);
      final sinO = math.sin(omega);

      final projected = <(double, double, double)>[];
      for (var i = 0; i <= steps; i++) {
        final t = i / steps;
        double x, y, z;
        if (sinO < 0.001) {
          x = ax;
          y = ay;
          z = az;
        } else {
          final w1 = math.sin((1 - t) * omega) / sinO;
          final w2 = math.sin(t * omega) / sinO;
          x = ax * w1 + bx * w2;
          y = ay * w1 + by * w2;
          z = az * w1 + bz * w2;
        }
        final elev =
            1 + math.sin(t * math.pi) * lift * math.min(1.4, omega / 1.15 + .3);
        projected.add(project(x * elev, y * elev, z * elev));
      }

      final stroke = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..strokeCap = StrokeCap.round
        ..color = color.withValues(alpha: alpha);

      if (dashed) {
        for (var i = 0; i < projected.length - 1; i += 2) {
          final a = projected[i];
          final b = projected[i + 1];
          if (a.$3 < -0.12 || b.$3 < -0.12) continue;
          canvas.drawLine(Offset(a.$1, a.$2), Offset(b.$1, b.$2), stroke);
        }
      } else {
        final path = Path();
        var started = false;
        for (final p in projected) {
          if (p.$3 < -0.12) {
            started = false;
            continue;
          }
          if (!started) {
            path.moveTo(p.$1, p.$2);
            started = true;
          } else {
            path.lineTo(p.$1, p.$2);
          }
        }
        canvas.drawPath(path, stroke);
      }

      if (connected && animatePacket && beat > 0 && beat < 1) {
        final idx = (beat * (projected.length - 1)).round();
        final p = projected[idx];
        if (p.$3 > -0.04) {
          canvas.drawCircle(
            Offset(p.$1, p.$2),
            6.5,
            Paint()..color = color.withValues(alpha: .22),
          );
          canvas.drawCircle(Offset(p.$1, p.$2), 2.6, Paint()..color = color);
        }
      }
    }

    // Resolve detour node if the focused node uses chain proxy.
    ProxyNode? relayNode;
    if (focusNode?.detourNodeId != null) {
      for (final n in nodes) {
        if (n.id == focusNode!.detourNodeId) {
          relayNode = n;
          break;
        }
      }
    }

    // Policy-group secondary split arcs (in Rule mode when connected).
    final focusGeo = geoForNode(focusNode);
    if (connected && routingMode == RoutingMode.rule) {
      for (final id in policyGroupNodeIds) {
        if (id == focusNode?.id) continue;
        ProxyNode? target;
        for (final n in nodes) {
          if (n.id == id) {
            target = n;
            break;
          }
        }
        final gGeo = geoForNode(target);
        if (gGeo != null && gGeo.iata != focusGeo?.iata) {
          drawArc(
            _localOrigin,
            gGeo,
            dim,
            width: 1.1,
            dashed: true,
            lift: 0.28,
            alpha: 0.65,
          );
        }
      }
    }

    // Primary active or previewed route arc (supports 2-hop chain proxy).
    if (routingMode != RoutingMode.direct && focusGeo != null) {
      final arcColor = isPreview ? ink : (connected ? signal : dim);
      final relayGeo = geoForNode(relayNode);
      if (relayGeo != null && relayGeo.iata != focusGeo.iata) {
        drawArc(_localOrigin, relayGeo, ink,
            width: 1.5, lift: 0.16, alpha: 0.78);
        drawArc(relayGeo, focusGeo, arcColor,
            width: 2.1, lift: 0.27, alpha: 0.96);
      } else {
        drawArc(_localOrigin, focusGeo, arcColor,
            width: 2.1, lift: 0.24, alpha: 0.96);
      }
    }

    // Origin reticle.
    final (ox, oy, oz) = _latLon3D(_localOrigin.lat, _localOrigin.lon, 1.008);
    final (opx, opy, opz) = project(ox, oy, oz);
    if (opz > -0.04) {
      canvas.drawCircle(
        Offset(opx, opy),
        4.2,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2
          ..color = ink.withValues(alpha: .75),
      );
      canvas.drawCircle(Offset(opx, opy), 1.7, Paint()..color = ink);
    }

    // Pick one representative node per region so beacons stay clean.
    final byRegion = <String, ProxyNode>{};
    for (final n in nodes) {
      final code = n.regionCode;
      if (code == null) continue;
      final iso = normalizeRegionCode(code);
      if (!regionGeoPoints.containsKey(iso)) continue;
      final existing = byRegion[iso];
      if (existing == null ||
          n.id == focusNode?.id ||
          n.id == relayNode?.id ||
          (existing.id != focusNode?.id &&
              existing.id != relayNode?.id &&
              (n.latencyMs ?? 9999) < (existing.latencyMs ?? 9999))) {
        byRegion[iso] = n;
      }
    }

    hitTargets.clear();
    final activeLabels = <(String, int)>{};
    for (final entry in byRegion.entries) {
      final n = entry.value;
      final geo = regionGeoPoints[entry.key]!;
      final (vx, vy, vz) = _latLon3D(geo.lat, geo.lon, 1.01);
      final (px, py, pz) = project(vx, vy, vz);
      if (pz < -0.02) continue;

      hitTargets.add(_BeaconHit(n, Offset(px, py)));

      final isFocus = focusNode?.id == n.id;
      final isRelay = relayNode?.id == n.id;
      final isHover = hoveredBeaconId == n.id;
      final col = isFocus ? (connected ? signal : ink) : ink;
      final dotR = (isFocus || isHover) ? 3.8 : 2.2;

      if (isFocus || isHover) {
        canvas.drawCircle(
          Offset(px, py),
          8.5,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.1
            ..color = col.withValues(alpha: .42),
        );
      }
      canvas.drawCircle(Offset(px, py), dotR, Paint()..color = col);

      if (isFocus || isHover || isRelay) {
        final latency = n.latencyMs;
        final suffix = isRelay
            ? 'RELAY'
            : (latency != null && latency >= 0 ? '${latency}MS' : 'EXIT');
        final label = '${geo.iata}  $suffix';
        activeLabels.add((label, col.toARGB32()));
        final tp = labelCache.obtain(label, col);

        // Flip callout left near right rim so it never clips under the sheet.
        final flipLeft = px > cx + radius * 0.25;
        final dir = flipLeft ? -1.0 : 1.0;
        final lx = px + dir * 13;
        final ly = py - 13;
        final lineLen = tp.width + 8;

        final leader = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.9
          ..color = col.withValues(alpha: .65);
        canvas.drawLine(Offset(px + dir * 3, py - 3), Offset(lx, ly), leader);
        canvas.drawLine(Offset(lx, ly), Offset(lx + dir * lineLen, ly), leader);

        tp.paint(
          canvas,
          Offset(
            flipLeft ? (lx - lineLen + 2) : (lx + 3),
            ly - tp.height - 2,
          ),
        );
      }
    }
    labelCache.retainOnly(activeLabels);
  }

  @override
  bool shouldRepaint(covariant _GlobePainter oldDelegate) =>
      oldDelegate.palette != palette ||
      oldDelegate.dark != dark ||
      oldDelegate.connected != connected ||
      oldDelegate.routingMode != routingMode ||
      oldDelegate.focusNode?.id != focusNode?.id ||
      oldDelegate.focusNode?.detourNodeId != focusNode?.detourNodeId ||
      oldDelegate.isPreview != isPreview ||
      oldDelegate.yaw != yaw ||
      oldDelegate.pitch != pitch ||
      oldDelegate.cxRatio != cxRatio ||
      oldDelegate.cyRatio != cyRatio ||
      oldDelegate.rScale != rScale ||
      oldDelegate.beat != beat ||
      oldDelegate.shock != shock ||
      oldDelegate.hoveredBeaconId != hoveredBeaconId ||
      oldDelegate.nodes.length != nodes.length;
}
