/// Flat matte-tuned circular vector flags rendered via [CustomPainter].
///
/// Drawn with vector primitives rather than system emoji so Windows, Linux, and
/// Android render identical crisp circular badges without font or emoji gaps.
library;

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'theme.dart';

/// Supported ISO 3166-1 alpha-2 codes painted as flat circular vector flags.
const supportedVectorFlagCodes = <String>{
  'JP',
  'HK',
  'SG',
  'TW',
  'US',
  'DE',
  'GB',
  'KR',
  'CA',
  'FR',
  'NL',
  'AU',
  'RU',
  'IN',
  'TR',
  'CH',
  'SE',
  'IT',
  'ES',
  'BR',
  'VN',
  'TH',
  'MY',
  'ID',
  'CN',
  'FI',
  'NO',
  'PL',
  'IE',
  'AE',
  'UA',
  'PH',
};

/// Normalises an input region code (mapping `UK` to `GB`).
String normalizeRegionCode(String code) {
  final upper = code.trim().toUpperCase();
  return upper == 'UK' ? 'GB' : upper;
}

/// Circular flat vector flag badge for [code], or null-safe fallback if unknown.
class CircularFlagBadge extends StatelessWidget {
  const CircularFlagBadge({
    super.key,
    required this.code,
    this.size = 20,
  });

  final String code;
  final double size;

  static bool supports(String code) =>
      supportedVectorFlagCodes.contains(normalizeRegionCode(code));

  @override
  Widget build(BuildContext context) {
    final iso = normalizeRegionCode(code);
    final palette = context.palette;
    return Semantics(
      label: iso,
      child: ExcludeSemantics(
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(
              color: palette.borderStrong.withValues(alpha: .75),
              width: 0.75,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: CustomPaint(
            size: Size.square(size),
            painter: _FlatFlagPainter(iso),
          ),
        ),
      ),
    );
  }
}

class _FlatFlagPainter extends CustomPainter {
  const _FlatFlagPainter(this.iso);

  final String iso;

  // Matte-tuned editorial flag palette so flags harmonise with matte carbon
  // and raw aluminium surfaces without glaring neon primaries.
  static const _white = Color(0xFFF3F2ED);
  static const _red = Color(0xFFC82D3A);
  static const _crimson = Color(0xFFB82430);
  static const _navy = Color(0xFF1D3B7A);
  static const _blue = Color(0xFF215CA8);
  static const _sky = Color(0xFF3E8FD1);
  static const _gold = Color(0xFFE0AF38);
  static const _green = Color(0xFF1E7E4C);
  static const _saffron = Color(0xFFE2852E);
  static const _charcoal = Color(0xFF1D1D1E);

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width;
    final full = Offset.zero & size;

    void fill(Color c) => canvas.drawRect(full, Paint()..color = c);
    void rect(double x, double y, double w, double h, Color c) =>
        canvas.drawRect(
          Rect.fromLTWH(x * s, y * s, w * s, h * s),
          Paint()..color = c,
        );
    void circle(double cx, double cy, double r, Color c) => canvas.drawCircle(
          Offset(cx * s, cy * s),
          r * s,
          Paint()..color = c,
        );
    void hStripes(List<Color> colors) {
      final h = 1.0 / colors.length;
      for (var i = 0; i < colors.length; i++) {
        rect(0, i * h, 1, h + 0.01, colors[i]);
      }
    }

    void vStripes(List<Color> colors) {
      final w = 1.0 / colors.length;
      for (var i = 0; i < colors.length; i++) {
        rect(i * w, 0, w + 0.01, 1, colors[i]);
      }
    }

    switch (iso) {
      case 'JP':
        fill(_white);
        circle(0.5, 0.5, 0.24, _red);
      case 'DE':
        hStripes(const [_charcoal, _red, _gold]);
      case 'RU':
        hStripes(const [_white, _blue, _red]);
      case 'NL':
        hStripes(const [_red, _white, _navy]);
      case 'ID':
        hStripes(const [_red, _white]);
      case 'PL':
        hStripes(const [_white, _red]);
      case 'UA':
        hStripes(const [_sky, _gold]);
      case 'FR':
        vStripes(const [_navy, _white, _red]);
      case 'IT':
        vStripes(const [_green, _white, _red]);
      case 'IE':
        vStripes(const [_green, _white, _saffron]);
      case 'ES':
        rect(0, 0, 1, 0.26, _red);
        rect(0, 0.25, 1, 0.50, _gold);
        rect(0, 0.74, 1, 0.26, _red);
      case 'IN':
        hStripes(const [_saffron, _white, _green]);
        circle(0.5, 0.5, 0.09, _navy);
        circle(0.5, 0.5, 0.055, _white);
      case 'TH':
        rect(0, 0, 1, 0.18, _red);
        rect(0, 0.17, 1, 0.17, _white);
        rect(0, 0.33, 1, 0.34, _navy);
        rect(0, 0.66, 1, 0.17, _white);
        rect(0, 0.82, 1, 0.18, _red);
      case 'CH':
        fill(_red);
        rect(0.41, 0.22, 0.18, 0.56, _white);
        rect(0.22, 0.41, 0.56, 0.18, _white);
      case 'SE':
        fill(_blue);
        rect(0.32, 0, 0.15, 1, _gold);
        rect(0, 0.425, 1, 0.15, _gold);
      case 'FI':
        fill(_white);
        rect(0.32, 0, 0.16, 1, _navy);
        rect(0, 0.42, 1, 0.16, _navy);
      case 'NO':
        fill(_red);
        rect(0.30, 0, 0.20, 1, _white);
        rect(0, 0.40, 1, 0.20, _white);
        rect(0.34, 0, 0.12, 1, _navy);
        rect(0, 0.44, 1, 0.12, _navy);
      case 'SG':
        hStripes(const [_red, _white]);
        circle(0.36, 0.27, 0.145, _white);
        circle(0.42, 0.27, 0.13, _red);
        circle(0.48, 0.22, 0.025, _white);
        circle(0.53, 0.27, 0.025, _white);
        circle(0.50, 0.33, 0.025, _white);
        circle(0.43, 0.33, 0.025, _white);
      case 'HK':
        fill(_crimson);
        canvas.save();
        canvas.translate(s * 0.5, s * 0.5);
        final petal = Paint()..color = _white;
        for (var i = 0; i < 5; i++) {
          canvas.save();
          canvas.rotate(i * math.pi * 2 / 5);
          canvas.drawOval(
            Rect.fromCenter(
              center: Offset(0, -s * 0.15),
              width: s * 0.13,
              height: s * 0.26,
            ),
            petal,
          );
          canvas.restore();
        }
        canvas.drawCircle(Offset.zero, s * 0.055, Paint()..color = _crimson);
        canvas.restore();
      case 'TW':
        fill(_crimson);
        rect(0, 0, 0.54, 0.54, _navy);
        circle(0.28, 0.28, 0.115, _white);
        circle(0.28, 0.28, 0.068, _navy);
        circle(0.28, 0.28, 0.045, _white);
      case 'CN':
        fill(_red);
        circle(0.29, 0.32, 0.10, _gold);
        circle(0.47, 0.20, 0.032, _gold);
        circle(0.53, 0.29, 0.032, _gold);
        circle(0.52, 0.40, 0.032, _gold);
        circle(0.45, 0.47, 0.032, _gold);
      case 'VN':
        fill(_red);
        _drawStar(canvas, Offset(s * 0.5, s * 0.5), s * 0.24, _gold);
      case 'TR':
        fill(_red);
        circle(0.42, 0.5, 0.20, _white);
        circle(0.48, 0.5, 0.16, _red);
        _drawStar(canvas, Offset(s * 0.65, s * 0.5), s * 0.09, _white);
      case 'KR':
        fill(_white);
        final arcRect = Rect.fromCircle(
          center: Offset(s * 0.5, s * 0.5),
          radius: s * 0.23,
        );
        canvas.drawArc(arcRect, math.pi, math.pi, true, Paint()..color = _red);
        canvas.drawArc(arcRect, 0, math.pi, true, Paint()..color = _navy);
        circle(0.385, 0.5, 0.115, _red);
        circle(0.615, 0.5, 0.115, _navy);
      case 'US':
        fill(_white);
        for (var i = 0; i < 6; i++) {
          rect(0, i * 0.18, 1, 0.09, _red);
        }
        rect(0, 0, 0.52, 0.54, _navy);
        for (var r = 0; r < 3; r++) {
          for (var c = 0; c < 3; c++) {
            circle(0.15 + c * 0.12, 0.15 + r * 0.12, 0.026, _white);
          }
        }
      case 'MY':
        fill(_white);
        for (var i = 0; i < 6; i++) {
          rect(0, i * 0.18, 1, 0.09, _red);
        }
        rect(0, 0, 0.54, 0.54, _navy);
        circle(0.24, 0.28, 0.12, _gold);
        circle(0.29, 0.28, 0.10, _navy);
        circle(0.38, 0.28, 0.055, _gold);
      case 'GB':
        fill(_navy);
        final diagW = Paint()
          ..color = _white
          ..strokeWidth = s * 0.17;
        final diagR = Paint()
          ..color = _red
          ..strokeWidth = s * 0.075;
        canvas.drawLine(Offset.zero, Offset(s, s), diagW);
        canvas.drawLine(Offset(s, 0), Offset(0, s), diagW);
        canvas.drawLine(Offset.zero, Offset(s, s), diagR);
        canvas.drawLine(Offset(s, 0), Offset(0, s), diagR);
        rect(0.38, 0, 0.24, 1, _white);
        rect(0, 0.38, 1, 0.24, _white);
        rect(0.43, 0, 0.14, 1, _red);
        rect(0, 0.43, 1, 0.14, _red);
      case 'AU':
        fill(_navy);
        rect(0, 0, 0.5, 0.5, _navy);
        rect(0.19, 0, 0.12, 0.5, _white);
        rect(0, 0.19, 0.5, 0.12, _white);
        rect(0.22, 0, 0.06, 0.5, _red);
        rect(0, 0.22, 0.5, 0.06, _red);
        circle(0.26, 0.72, 0.07, _white);
        circle(0.74, 0.30, 0.04, _white);
        circle(0.82, 0.48, 0.04, _white);
        circle(0.68, 0.56, 0.04, _white);
        circle(0.75, 0.74, 0.045, _white);
      case 'CA':
        rect(0, 0, 0.27, 1, _red);
        rect(0.26, 0, 0.48, 1, _white);
        rect(0.73, 0, 0.27, 1, _red);
        _drawStar(canvas, Offset(s * 0.5, s * 0.5), s * 0.18, _red);
      case 'BR':
        fill(_green);
        final diamond = Path()
          ..moveTo(s * 0.5, s * 0.16)
          ..lineTo(s * 0.86, s * 0.5)
          ..lineTo(s * 0.5, s * 0.84)
          ..lineTo(s * 0.14, s * 0.5)
          ..close();
        canvas.drawPath(diamond, Paint()..color = _gold);
        circle(0.5, 0.5, 0.16, _navy);
      case 'AE':
        rect(0, 0, 0.30, 1, _red);
        rect(0.29, 0, 0.71, 0.34, _green);
        rect(0.29, 0.33, 0.71, 0.34, _white);
        rect(0.29, 0.66, 0.71, 0.34, _charcoal);
      case 'PH':
        hStripes(const [_blue, _red]);
        final tri = Path()
          ..moveTo(0, 0)
          ..lineTo(s * 0.48, s * 0.5)
          ..lineTo(0, s)
          ..close();
        canvas.drawPath(tri, Paint()..color = _white);
        circle(0.20, 0.5, 0.08, _gold);
      default:
        fill(_navy);
    }
  }

  static void _drawStar(Canvas canvas, Offset center, double radius, Color c) {
    final path = Path();
    const points = 5;
    for (var i = 0; i < points * 2; i++) {
      final r = i.isEven ? radius : radius * 0.42;
      final angle = -math.pi / 2 + i * math.pi / points;
      final p = Offset(
        center.dx + math.cos(angle) * r,
        center.dy + math.sin(angle) * r,
      );
      if (i == 0) {
        path.moveTo(p.dx, p.dy);
      } else {
        path.lineTo(p.dx, p.dy);
      }
    }
    path.close();
    canvas.drawPath(path, Paint()..color = c);
  }

  @override
  bool shouldRepaint(covariant _FlatFlagPainter oldDelegate) =>
      oldDelegate.iso != iso;
}
