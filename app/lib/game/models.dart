import 'dart:math';

/// All board coordinates are normalised: the playing surface is 1.0 x 1.0.
class C {
  static const coinR = 0.0215;
  static const strikerR = 0.029;
  static const pocketR = 0.034; // drawn size
  static const pocketCapture = 0.030; // centre distance that counts as pocketed
  static const coinMass = 1.0;
  static const strikerMass = 2.6;
  static const friction = 1.45; // deceleration (board/sec^2)
  static const wallRestitution = 0.72;
  static const pieceRestitution = 0.92;
  static const maxSpeed = 4.4; // striker launch speed at 100% power
  static const baselineBottom = 0.845;
  static const baselineTop = 0.155;
  static const strikerMinX = 0.19;
  static const strikerMaxX = 0.81;
  static const pointsCoin = 10;
  static const pointsQueen = 50;

  static final pockets = <Point<double>>[
    const Point(pocketR, pocketR),
    const Point(1 - pocketR, pocketR),
    const Point(pocketR, 1 - pocketR),
    const Point(1 - pocketR, 1 - pocketR),
  ];

  static double baselineFor(int player) => player == 0 ? baselineBottom : baselineTop;
}

enum PieceType { white, black, queen, striker }

class Piece {
  final int id;
  final PieceType type;
  double x, y;
  double vx = 0, vy = 0;
  bool pocketed = false;

  Piece(this.id, this.type, this.x, this.y);

  double get r => type == PieceType.striker ? C.strikerR : C.coinR;
  double get m => type == PieceType.striker ? C.strikerMass : C.coinMass;
  double get speed => sqrt(vx * vx + vy * vy);
  bool get isCoin => type == PieceType.white || type == PieceType.black;

  Piece copy() => Piece(id, type, x, y)
    ..vx = vx
    ..vy = vy
    ..pocketed = pocketed;

  Map<String, dynamic> toJson() => {'id': id, 't': type.index, 'x': x, 'y': y, 'p': pocketed};

  static Piece fromJson(Map<String, dynamic> j) =>
      Piece(j['id'] as int, PieceType.values[j['t'] as int], (j['x'] as num).toDouble(), (j['y'] as num).toDouble())
        ..pocketed = j['p'] == true;
}

PieceType colorOf(int player) => player == 0 ? PieceType.white : PieceType.black;

/// Standard 19-piece hexagonal layout around the queen.
List<Piece> initialLayout() {
  final pieces = <Piece>[];
  int id = 0;
  const cx = 0.5, cy = 0.5;
  const d = C.coinR * 2.02;
  pieces.add(Piece(id++, PieceType.queen, cx, cy));
  // inner ring: 6 coins, alternating
  for (int k = 0; k < 6; k++) {
    final a = k * pi / 3 + pi / 6;
    pieces.add(Piece(id++, k.isEven ? PieceType.white : PieceType.black, cx + d * cos(a), cy + d * sin(a)));
  }
  // outer ring: 6 corner positions (2d) + 6 edge positions (d*sqrt3)
  for (int k = 0; k < 6; k++) {
    final a = k * pi / 3 + pi / 6;
    pieces.add(Piece(id++, k.isEven ? PieceType.black : PieceType.white, cx + 2 * d * cos(a), cy + 2 * d * sin(a)));
    final b = a + pi / 6;
    pieces.add(Piece(id++, k.isEven ? PieceType.white : PieceType.black, cx + sqrt(3) * d * cos(b), cy + sqrt(3) * d * sin(b)));
  }
  pieces.add(Piece(id++, PieceType.striker, 0.5, C.baselineBottom));
  return pieces;
}
