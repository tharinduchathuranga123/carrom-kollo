import 'dart:isolate';
import 'dart:math';
import 'engine.dart';
import 'models.dart';

class ShotPlan {
  final double x, angle, power;
  ShotPlan(this.x, this.angle, this.power);
}

enum AiLevel { easy, medium, hard }

/// Computer opponent: finds "ghost ball" cut shots, then test-simulates the
/// best candidates on a cloned board and picks the one with the best outcome.
class CarromAI {
  final AiLevel level;
  final Random rng;
  CarromAI(this.level, [Random? r]) : rng = r ?? Random();

  double get _noise => switch (level) { AiLevel.easy => 0.06, AiLevel.medium => 0.025, AiLevel.hard => 0.008 };
  int get _simulations => switch (level) { AiLevel.easy => 4, AiLevel.medium => 10, AiLevel.hard => 18 };

  ShotPlan plan(CarromGame g) {
    final me = g.turn;
    final baseY = C.baselineFor(me);
    final own = colorOf(me);
    final targets = g.pieces.where((p) =>
        !p.pocketed && (p.type == own || (p.type == PieceType.queen && g.queenPendingBy == null)));

    final cands = <_Cand>[];
    for (final t in targets) {
      for (final pk in C.pockets) {
        var dx = pk.x - t.x, dy = pk.y - t.y;
        final dPocket = sqrt(dx * dx + dy * dy);
        dx /= dPocket;
        dy /= dPocket;
        final gx = t.x - dx * (t.r + C.strikerR), gy = t.y - dy * (t.r + C.strikerR);
        if (gx < C.strikerR || gx > 1 - C.strikerR || gy < C.strikerR || gy > 1 - C.strikerR) continue;
        if (!_pathClear(g, t.x, t.y, pk.x, pk.y, t.r, ignore: t)) continue;
        for (double x = C.strikerMinX; x <= C.strikerMaxX + 1e-9; x += 0.025) {
          if (!g.canPlaceStriker(x, me)) continue;
          final sx = gx - x, sy = gy - baseY;
          final dist = sqrt(sx * sx + sy * sy);
          if (dist < 0.01) continue;
          final cosCut = (sx * dx + sy * dy) / dist;
          if (cosCut < 0.3) continue;
          if (!_pathClear(g, x, baseY, gx, gy, C.strikerR, ignore: t)) continue;
          // speed needed: coin must travel dPocket, striker must travel dist
          final vCoin = sqrt(2 * C.friction * dPocket) + 0.35;
          const k = (1 + C.pieceRestitution) * C.strikerMass / (C.strikerMass + C.coinMass);
          final vContact = vCoin / (k * cosCut);
          final v0 = sqrt(vContact * vContact + 2 * C.friction * dist);
          final power = (v0 / C.maxSpeed).clamp(0.12, 1.0).toDouble();
          final score = cosCut * cosCut * 2 - (dist + dPocket) * 0.6 + (t.type == PieceType.queen ? 0.3 : 0);
          cands.add(_Cand(ShotPlan(x, atan2(sy, sx), power), score));
        }
      }
    }

    if (cands.isEmpty) return _fallback(g, baseY, own);
    cands.sort((a, b) => b.score.compareTo(a.score));

    // test-simulate the top candidates
    ShotPlan best = cands.first.plan;
    double bestVal = -1e9;
    for (final c in cands.take(_simulations)) {
      for (final pm in [1.0, 1.25]) {
        final p = ShotPlan(c.plan.x, c.plan.angle, (c.plan.power * pm).clamp(0.1, 1.0).toDouble());
        final v = _evaluate(g, p) + c.score * 0.1;
        if (v > bestVal) {
          bestVal = v;
          best = p;
        }
      }
    }
    // human-like error
    return ShotPlan(best.x, best.angle + _gauss() * _noise, (best.power * (1 + _gauss() * _noise)).clamp(0.1, 1.0).toDouble());
  }

  double _evaluate(CarromGame g, ShotPlan p) {
    final sim = g.clone();
    if (!sim.placeStriker(p.x)) return -1e9;
    sim.shoot(p.angle, p.power);
    sim.simulateToRest(maxSeconds: 8);
    final own = colorOf(g.turn), other = colorOf(1 - g.turn);
    double v = 0;
    for (final x in sim.pocketedThisTurn) {
      if (x.type == own) v += 10;
      if (x.type == other) v -= 6;
      if (x.type == PieceType.queen) v += 7;
    }
    if (sim.strikerFoul) v -= 15;
    return v;
  }

  ShotPlan _fallback(CarromGame g, double baseY, PieceType own) {
    double x = 0.5;
    for (int i = 0; i < 40 && !g.canPlaceStriker(x); i++) {
      x = C.strikerMinX + rng.nextDouble() * (C.strikerMaxX - C.strikerMinX);
    }
    final coins = g.pieces.where((p) => !p.pocketed && p.type == own).toList();
    if (coins.isEmpty) return ShotPlan(x, baseY > 0.5 ? -pi / 2 : pi / 2, 0.6);
    coins.sort((a, b) => _d(a.x, a.y, x, baseY).compareTo(_d(b.x, b.y, x, baseY)));
    final t = coins.first;
    return ShotPlan(x, atan2(t.y - baseY, t.x - x), 0.55);
  }

  bool _pathClear(CarromGame g, double x1, double y1, double x2, double y2, double r, {Piece? ignore}) {
    final vx = x2 - x1, vy = y2 - y1;
    final len2 = vx * vx + vy * vy;
    for (final p in g.pieces) {
      if (p.pocketed || p == ignore || p.type == PieceType.striker) continue;
      double t = len2 == 0 ? 0 : ((p.x - x1) * vx + (p.y - y1) * vy) / len2;
      t = t.clamp(0.0, 1.0).toDouble();
      final cx = x1 + vx * t, cy = y1 + vy * t;
      if (_d(cx, cy, p.x, p.y) < r + p.r - 0.002) return false;
    }
    return true;
  }

  double _d(double ax, double ay, double bx, double by) => sqrt(pow(ax - bx, 2) + pow(ay - by, 2));

  double _gauss() {
    final u = 1 - rng.nextDouble(), v = rng.nextDouble();
    return sqrt(-2 * log(u)) * cos(2 * pi * v);
  }
}

class _Cand {
  final ShotPlan plan;
  final double score;
  _Cand(this.plan, this.score);
}

/// Runs the AI on a background isolate so the UI never stutters.
Future<ShotPlan> planInBackground(CarromAI ai, CarromGame g) async {
  try {
    return await Isolate.run(() => ai.plan(g));
  } catch (_) {
    return ai.plan(g); // fallback (e.g. web)
  }
}
