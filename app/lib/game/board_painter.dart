import 'dart:math';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'engine.dart';
import 'models.dart';

/// Aim preview, in board coordinates.
class AimInfo {
  final double angle;
  final double power; // 0..1
  const AimInfo(this.angle, this.power);
}

/// Draws the wooden frame, the playing surface, coins and the aim guide.
/// The board area passed in is the playing surface; [frame] is the outer border width in px.
class BoardPainter extends CustomPainter {
  final CarromGame game;
  final bool flipped;
  final AimInfo? aim;
  final bool showStrikerHint;
  final int tick; // forces repaint
  BoardPainter(this.game, {this.flipped = false, this.aim, this.showStrikerHint = false, required this.tick});

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width;
    canvas.save();
    if (flipped) {
      canvas.translate(s, s);
      canvas.rotate(pi);
    }
    _surface(canvas, s);
    _markings(canvas, s);
    _pockets(canvas, s);
    if (aim != null) _aim(canvas, s);
    for (final p in game.pieces) {
      if (!p.pocketed && p.type != PieceType.striker) _coin(canvas, s, p);
    }
    final st = game.striker;
    if (!st.pocketed) _striker(canvas, s, st);
    canvas.restore();
  }

  void _surface(Canvas c, double s) {
    final rect = Rect.fromLTWH(0, 0, s, s);
    c.drawRect(
      rect,
      Paint()
        ..shader = const RadialGradient(
          colors: [Color(0xFFF7DEAE), Color(0xFFE9C487), Color(0xFFD9A863)],
          stops: [0, 0.65, 1],
        ).createShader(rect),
    );
    // subtle wood grain
    final grain = Paint()
      ..color = const Color(0xFFB98544).withOpacity(0.08)
      ..strokeWidth = 1;
    for (double y = 0; y < s; y += s / 70) {
      final path = Path()..moveTo(0, y);
      for (double x = 0; x <= s; x += s / 20) {
        path.lineTo(x, y + sin(x / s * 9 + y / s * 23) * s * 0.004);
      }
      c.drawPath(path, grain..style = PaintingStyle.stroke);
    }
  }

  void _markings(Canvas c, double s) {
    final line = Paint()
      ..color = const Color(0xFF3B2410)
      ..style = PaintingStyle.stroke
      ..strokeWidth = s * 0.0035;
    final red = Paint()..color = const Color(0xFFC0392B);

    // centre circles
    final ctr = Offset(s / 2, s / 2);
    c.drawCircle(ctr, s * 0.085, line);
    c.drawCircle(ctr, s * 0.022, line);
    c.drawCircle(ctr, s * 0.016, red);
    // star decoration
    final star = Path();
    for (int i = 0; i < 16; i++) {
      final a = i * pi / 8;
      final r = i.isEven ? s * 0.075 : s * 0.035;
      final p = ctr + Offset(cos(a) * r, sin(a) * r);
      if (i == 0) {
        star.moveTo(p.dx, p.dy);
      } else {
        star.lineTo(p.dx, p.dy);
      }
    }
    star.close();
    c.drawPath(star, Paint()..color = const Color(0xFFC0392B).withOpacity(0.18));
    c.drawPath(star, line..strokeWidth = s * 0.002);
    line.strokeWidth = s * 0.0035;

    // base lines on all 4 sides
    const inset = 0.13, inset2 = 0.17, from = 0.19, to = 0.81;
    for (int side = 0; side < 4; side++) {
      c.save();
      c.translate(s / 2, s / 2);
      c.rotate(side * pi / 2);
      c.translate(-s / 2, -s / 2);
      final y1 = s * (1 - inset2), y2 = s * (1 - inset);
      c.drawLine(Offset(s * from, y1), Offset(s * to, y1), line);
      c.drawLine(Offset(s * from, y2), Offset(s * to, y2), line);
      final rr = (y2 - y1) / 2;
      for (final x in [from, to]) {
        c.drawCircle(Offset(s * x, (y1 + y2) / 2), rr, red);
        c.drawCircle(Offset(s * x, (y1 + y2) / 2), rr, line);
      }
      c.restore();
    }
    // diagonal arrows
    for (final pk in C.pockets) {
      final dir = Offset(0.5 - pk.x, 0.5 - pk.y);
      final n = dir / dir.distance;
      final a = Offset(pk.x, pk.y) * s + n * s * 0.075;
      final b = Offset(pk.x, pk.y) * s + n * s * 0.25;
      c.drawLine(a, b, line);
      c.drawCircle(b + n * s * 0.012, s * 0.012, line);
      final perp = Offset(-n.dy, n.dx);
      c.drawLine(a, a + (n + perp) * s * 0.012, line);
      c.drawLine(a, a + (n - perp) * s * 0.012, line);
    }
  }

  void _pockets(Canvas c, double s) {
    for (final pk in C.pockets) {
      final o = Offset(pk.x * s, pk.y * s);
      c.drawCircle(o, C.pocketR * s * 1.08, Paint()..color = const Color(0xFF6B4423));
      c.drawCircle(
        o,
        C.pocketR * s,
        Paint()
          ..shader = ui.Gradient.radial(o, C.pocketR * s, [Colors.black, const Color(0xFF2B1A0E)], [0.6, 1]),
      );
    }
  }

  void _shadow(Canvas c, Offset o, double r) {
    c.drawCircle(
      o + Offset(r * 0.18, r * 0.22),
      r,
      Paint()
        ..color = Colors.black.withOpacity(0.35)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, r * 0.25),
    );
  }

  void _coin(Canvas c, double s, Piece p) {
    final o = Offset(p.x * s, p.y * s);
    final r = p.r * s;
    _shadow(c, o, r);
    final (base, light, ring) = switch (p.type) {
      PieceType.white => (const Color(0xFFF3E6C8), const Color(0xFFFFFDF5), const Color(0xFFC9B48A)),
      PieceType.black => (const Color(0xFF231A15), const Color(0xFF5A4A40), const Color(0xFF0E0A08)),
      _ => (const Color(0xFFC0182B), const Color(0xFFFF6F7D), const Color(0xFF7A0D18)),
    };
    c.drawCircle(o, r, Paint()..shader = ui.Gradient.radial(o - Offset(r * 0.35, r * 0.35), r * 1.4, [light, base]));
    final rp = Paint()
      ..style = PaintingStyle.stroke
      ..color = ring
      ..strokeWidth = r * 0.12;
    c.drawCircle(o, r * 0.92, rp);
    c.drawCircle(o, r * 0.55, rp..strokeWidth = r * 0.08);
    c.drawCircle(o, r * 0.2, rp);
  }

  void _striker(Canvas c, double s, Piece p) {
    final o = Offset(p.x * s, p.y * s);
    final r = p.r * s;
    if (showStrikerHint) {
      c.drawCircle(
        o,
        r * 1.55,
        Paint()
          ..color = const Color(0xFFFFD54F).withOpacity(0.35 + 0.25 * sin(tick / 6).abs())
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6),
      );
    }
    _shadow(c, o, r);
    c.drawCircle(
      o,
      r,
      Paint()
        ..shader = ui.Gradient.radial(
          o - Offset(r * 0.3, r * 0.3),
          r * 1.3,
          [const Color(0xFF8FD3FF), const Color(0xFF1565C0), const Color(0xFF0D3C7A)],
          [0, 0.6, 1],
        ),
    );
    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = r * 0.1
      ..color = const Color(0xFFFFD54F);
    c.drawCircle(o, r * 0.9, ring);
    // star in centre
    final star = Path();
    for (int i = 0; i < 10; i++) {
      final a = -pi / 2 + i * pi / 5;
      final rr = i.isEven ? r * 0.45 : r * 0.2;
      final pt = o + Offset(cos(a) * rr, sin(a) * rr);
      if (i == 0) {
        star.moveTo(pt.dx, pt.dy);
      } else {
        star.lineTo(pt.dx, pt.dy);
      }
    }
    c.drawPath(star..close(), Paint()..color = const Color(0xFFFFD54F));
  }

  void _aim(Canvas c, double s) {
    final a = aim!;
    final st = game.striker;
    final o = Offset(st.x * s, st.y * s);
    final dir = Offset(cos(a.angle), sin(a.angle));
    final color = Color.lerp(const Color(0xFF2ECC71), const Color(0xFFE74C3C), a.power)!;

    // dotted direction guide (bounces once off walls)
    final guide = Paint()..color = Colors.white.withOpacity(0.75);
    var p = o + dir * st.r * s * 1.4;
    var d = dir;
    final step = s * 0.018;
    for (int i = 0; i < 28; i++) {
      var np = p + d * step;
      if (np.dx < 0 || np.dx > s) d = Offset(-d.dx, d.dy);
      if (np.dy < 0 || np.dy > s) d = Offset(d.dx, -d.dy);
      np = p + d * step;
      c.drawCircle(np, s * 0.0035 * (1 - i / 34), guide);
      p = np;
    }
    // power arrow behind striker (pull-back indicator)
    final back = o - dir * (st.r * s + s * 0.18 * a.power);
    c.drawLine(
      o - dir * st.r * s,
      back,
      Paint()
        ..color = color
        ..strokeWidth = s * 0.012
        ..strokeCap = StrokeCap.round,
    );
    c.drawCircle(o, st.r * s * (1.2 + a.power * 0.6), Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = s * 0.004
      ..color = color.withOpacity(0.8));
  }

  @override
  bool shouldRepaint(covariant BoardPainter old) => true;
}

/// Wooden outer frame around the board.
class BoardFrame extends StatelessWidget {
  final Widget child;
  const BoardFrame({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, c) {
      final side = min(c.maxWidth, c.maxHeight);
      final border = side * 0.055;
      return Center(
        child: Container(
          width: side,
          height: side,
          padding: EdgeInsets.all(border),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(border * 0.7),
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFF8B4A1F), Color(0xFF5A2B0E), Color(0xFF7A3E17)],
            ),
            boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 30, offset: Offset(0, 14))],
            border: Border.all(color: const Color(0xFF3A1A06), width: 2),
          ),
          child: Container(
            decoration: BoxDecoration(
              border: Border.all(color: const Color(0xFF2A1205), width: border * 0.12),
            ),
            child: child,
          ),
        ),
      );
    });
  }
}
