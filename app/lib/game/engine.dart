import 'dart:math';
import 'models.dart';

/// Result of one shot, after the board has stopped moving.
class TurnSummary {
  final String message;
  final bool keptTurn;
  final bool foul;
  final int? winner;
  TurnSummary(this.message, {this.keptTurn = false, this.foul = false, this.winner});
}

/// Carrom rules + physics. Player 0 = white (bottom), Player 1 = black (top).
class CarromGame {
  List<Piece> pieces;
  int turn = 0;
  int? queenOwner;
  int? queenPendingBy; // player who pocketed queen and must cover it next shot
  int? winner;
  bool moving = false;
  bool strikerFoul = false;
  final List<Piece> pocketedThisTurn = [];

  /// Called on every collision with impact speed (for sound / haptics).
  void Function(double impact)? onHit;
  void Function(Piece p)? onPocket;

  CarromGame() : pieces = initialLayout();

  Piece get striker => pieces.firstWhere((p) => p.type == PieceType.striker);
  Piece get queen => pieces.firstWhere((p) => p.type == PieceType.queen);

  int remaining(PieceType t) => pieces.where((p) => p.type == t && !p.pocketed).length;
  int pocketedOf(PieceType t) => pieces.where((p) => p.type == t && p.pocketed).length;

  int score(int player) =>
      pocketedOf(colorOf(player)) * C.pointsCoin + (queenOwner == player ? C.pointsQueen : 0);

  // ---------------------------------------------------------------- striker
  bool canPlaceStriker(double x, [int? player]) {
    final y = C.baselineFor(player ?? turn);
    for (final p in pieces) {
      if (p.pocketed || p.type == PieceType.striker) continue;
      final dx = p.x - x, dy = p.y - y;
      if (dx * dx + dy * dy < pow(p.r + C.strikerR, 2)) return false;
    }
    return true;
  }

  /// Moves the striker on the current player's baseline. Returns false if blocked.
  bool placeStriker(double x) {
    x = x.clamp(C.strikerMinX, C.strikerMaxX).toDouble();
    if (!canPlaceStriker(x)) return false;
    final s = striker;
    s
      ..x = x
      ..y = C.baselineFor(turn)
      ..vx = 0
      ..vy = 0
      ..pocketed = false;
    return true;
  }

  /// Puts the striker on the closest free spot to [preferred].
  void resetStriker([double preferred = 0.5]) {
    for (int i = 0; i < 200; i++) {
      final off = (i ~/ 2) * 0.006 * (i.isEven ? 1 : -1);
      final x = preferred + off;
      if (x >= C.strikerMinX && x <= C.strikerMaxX && placeStriker(x)) return;
    }
    striker
      ..x = preferred
      ..y = C.baselineFor(turn)
      ..pocketed = false;
  }

  /// angle in radians (board coordinates), power 0..1
  void shoot(double angle, double power) {
    final double v = power.clamp(0.0, 1.0).toDouble() * C.maxSpeed;
    final s = striker;
    s.vx = cos(angle) * v;
    s.vy = sin(angle) * v;
    pocketedThisTurn.clear();
    strikerFoul = false;
    moving = true;
  }

  // ---------------------------------------------------------------- physics
  /// Advances the simulation. Returns true on the frame the board comes to rest.
  bool update(double dt) {
    if (!moving) return false;
    const sub = 1 / 480;
    double t = dt.clamp(0.0, 0.05).toDouble();
    bool anyMoving = true;
    while (t > 0 && anyMoving) {
      final h = min(sub, t);
      anyMoving = _step(h);
      t -= h;
    }
    if (!anyMoving) {
      moving = false;
      return true;
    }
    return false;
  }

  bool _step(double dt) {
    final active = pieces.where((p) => !p.pocketed).toList();
    // integrate + friction
    for (final p in active) {
      final sp = p.speed;
      if (sp == 0) continue;
      p.x += p.vx * dt;
      p.y += p.vy * dt;
      final ns = sp - C.friction * dt;
      if (ns <= 0.004) {
        p.vx = 0;
        p.vy = 0;
      } else {
        p.vx *= ns / sp;
        p.vy *= ns / sp;
      }
    }
    // pockets
    for (final p in active) {
      for (final pk in C.pockets) {
        final dx = p.x - pk.x, dy = p.y - pk.y;
        if (dx * dx + dy * dy < C.pocketCapture * C.pocketCapture) {
          p.pocketed = true;
          p.vx = 0;
          p.vy = 0;
          p.x = pk.x;
          p.y = pk.y;
          if (p.type == PieceType.striker) {
            strikerFoul = true;
          } else {
            pocketedThisTurn.add(p);
          }
          onPocket?.call(p);
          break;
        }
      }
    }
    // walls
    for (final p in active) {
      if (p.pocketed) continue;
      final r = p.r;
      if (p.x < r) {
        p.x = r;
        if (p.vx < 0) { onHit?.call(-p.vx * 0.5); p.vx = -p.vx * C.wallRestitution; }
      } else if (p.x > 1 - r) {
        p.x = 1 - r;
        if (p.vx > 0) { onHit?.call(p.vx * 0.5); p.vx = -p.vx * C.wallRestitution; }
      }
      if (p.y < r) {
        p.y = r;
        if (p.vy < 0) { onHit?.call(-p.vy * 0.5); p.vy = -p.vy * C.wallRestitution; }
      } else if (p.y > 1 - r) {
        p.y = 1 - r;
        if (p.vy > 0) { onHit?.call(p.vy * 0.5); p.vy = -p.vy * C.wallRestitution; }
      }
    }
    // piece collisions
    for (int i = 0; i < active.length; i++) {
      final a = active[i];
      if (a.pocketed) continue;
      for (int j = i + 1; j < active.length; j++) {
        final b = active[j];
        if (b.pocketed) continue;
        final dx = b.x - a.x, dy = b.y - a.y;
        final minD = a.r + b.r;
        final d2 = dx * dx + dy * dy;
        if (d2 >= minD * minD || d2 == 0) continue;
        final d = sqrt(d2);
        final nx = dx / d, ny = dy / d;
        // separate by inverse mass
        final overlap = minD - d;
        final im = 1 / a.m + 1 / b.m;
        a.x -= nx * overlap * (1 / a.m) / im;
        a.y -= ny * overlap * (1 / a.m) / im;
        b.x += nx * overlap * (1 / b.m) / im;
        b.y += ny * overlap * (1 / b.m) / im;
        // impulse
        final vrel = (a.vx - b.vx) * nx + (a.vy - b.vy) * ny;
        if (vrel <= 0) continue;
        final jImp = (1 + C.pieceRestitution) * vrel / im;
        a.vx -= jImp / a.m * nx;
        a.vy -= jImp / a.m * ny;
        b.vx += jImp / b.m * nx;
        b.vy += jImp / b.m * ny;
        onHit?.call(vrel);
      }
    }
    for (final p in active) {
      if (!p.pocketed && p.speed > 0) return true;
    }
    return false;
  }

  // ---------------------------------------------------------------- rules
  /// Puts a pocketed piece back near the centre.
  void returnToCenter(Piece p) {
    p.pocketed = false;
    p.vx = 0;
    p.vy = 0;
    for (int ring = 0; ring < 12; ring++) {
      final rad = ring * C.coinR * 2.1;
      final steps = ring == 0 ? 1 : 6 * ring;
      for (int k = 0; k < steps; k++) {
        final a = 2 * pi * k / steps;
        final x = 0.5 + rad * cos(a), y = 0.5 + rad * sin(a);
        final free = pieces.every((o) {
          if (o == p || o.pocketed) return true;
          final dx = o.x - x, dy = o.y - y;
          return dx * dx + dy * dy >= pow(o.r + p.r + 0.001, 2);
        });
        if (free) {
          p.x = x;
          p.y = y;
          return;
        }
      }
    }
    p.x = 0.5;
    p.y = 0.5;
  }

  /// Apply carrom rules after the board settles. Advances the turn.
  TurnSummary endTurn() {
    final me = turn, opp = 1 - turn;
    final own = colorOf(me), other = colorOf(opp);
    final ownIn = pocketedThisTurn.where((p) => p.type == own).toList();
    final oppIn = pocketedThisTurn.where((p) => p.type == other).toList();
    final queenIn = pocketedThisTurn.any((p) => p.type == PieceType.queen);
    final msgs = <String>[];
    bool keep = false;
    bool foul = false;

    if (strikerFoul) {
      foul = true;
      msgs.add('Foul! Striker pocketed');
      // own coins of this shot come back + one penalty coin
      for (final c in ownIn) {
        returnToCenter(c);
      }
      final penalty = pieces.where((p) => p.type == own && p.pocketed).toList();
      if (penalty.isNotEmpty) returnToCenter(penalty.first);
      if (queenIn || queenPendingBy == me) {
        returnToCenter(queen);
        queenPendingBy = null;
      }
    } else {
      // covering a queen pocketed on the previous shot
      if (queenPendingBy == me) {
        if (ownIn.isNotEmpty) {
          queenOwner = me;
          msgs.add('Queen covered! +${C.pointsQueen}');
        } else {
          returnToCenter(queen);
          msgs.add('Queen not covered');
        }
        queenPendingBy = null;
      }
      if (queenIn) {
        if (ownIn.isNotEmpty) {
          queenOwner = me;
          msgs.add('Queen pocketed & covered! +${C.pointsQueen}');
        } else {
          queenPendingBy = me;
          keep = true;
          msgs.add('Queen pocketed! Cover it now');
        }
      }
      if (ownIn.isNotEmpty) {
        keep = true;
        msgs.add('+${ownIn.length * C.pointsCoin}');
      }
      if (oppIn.isNotEmpty) msgs.add('Opponent coin pocketed');
    }

    // can't finish while queen is still in play
    final queenOpen = queenInPlay;
    for (final pl in [me, opp]) {
      if (remaining(colorOf(pl)) == 0 && queenOpen) {
        final last = pieces.lastWhere((p) => p.type == colorOf(pl) && p.pocketed);
        returnToCenter(last);
        msgs.add('Queen must be pocketed first');
        if (pl == me) keep = false;
      }
    }

    if (remaining(own) == 0 && !queenInPlay) {
      winner = me;
    } else if (remaining(other) == 0 && !queenInPlay) {
      winner = opp;
    }

    if (msgs.isEmpty) msgs.add(pocketedThisTurn.isEmpty ? 'Missed' : '');
    if (!keep) turn = opp;
    pocketedThisTurn.clear();
    strikerFoul = false;
    if (winner == null) resetStriker();
    return TurnSummary(msgs.where((m) => m.isNotEmpty).join('  •  '), keptTurn: keep, foul: foul, winner: winner);
  }

  bool get queenInPlay => !queen.pocketed || queenPendingBy != null;

  // ---------------------------------------------------------------- serialisation
  Map<String, dynamic> toJson() => {
        'pieces': pieces.map((p) => p.toJson()).toList(),
        'turn': turn,
        'queenOwner': queenOwner,
        'queenPendingBy': queenPendingBy,
        'winner': winner,
      };

  void loadJson(Map<String, dynamic> j) {
    pieces = (j['pieces'] as List).map((e) => Piece.fromJson(Map<String, dynamic>.from(e as Map))).toList();
    turn = j['turn'] as int? ?? turn;
    queenOwner = j['queenOwner'] as int?;
    queenPendingBy = j['queenPendingBy'] as int?;
    winner = j['winner'] as int?;
    moving = false;
    pocketedThisTurn.clear();
  }

  CarromGame clone() {
    final g = CarromGame();
    g.pieces = pieces.map((p) => p.copy()).toList();
    g.turn = turn;
    g.queenOwner = queenOwner;
    g.queenPendingBy = queenPendingBy;
    g.winner = winner;
    return g;
  }

  /// Fast-forward a full shot (used by the AI).
  void simulateToRest({double maxSeconds = 12}) {
    double t = 0;
    while (moving && t < maxSeconds) {
      update(1 / 60);
      t += 1 / 60;
    }
    moving = false;
  }
}
