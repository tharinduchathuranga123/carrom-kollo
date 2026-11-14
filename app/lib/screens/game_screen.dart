import 'dart:async';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import '../config.dart';
import '../game/ai.dart';
import '../game/board_painter.dart';
import '../game/engine.dart';
import '../game/models.dart';
import '../services/api.dart';
import '../services/auth_store.dart';
import '../services/socket_service.dart';
import '../theme.dart';
import '../widgets/login_flow.dart';

enum GameMode { vsComputer, passAndPlay, online }

class PlayerInfo {
  final String name;
  final String avatar;
  const PlayerInfo(this.name, this.avatar);
}

class GameScreen extends StatefulWidget {
  final GameMode mode;
  final AiLevel aiLevel;
  final Map<String, dynamic>? room; // online: payload of 'game:start'
  final List<PlayerInfo>? players; // pass & play: names chosen in the player setup
  const GameScreen({super.key, required this.mode, this.aiLevel = AiLevel.medium, this.room, this.players});

  @override
  State<GameScreen> createState() => _GameScreenState();
}

class _GameScreenState extends State<GameScreen> with SingleTickerProviderStateMixin {
  final game = CarromGame();
  late final Ticker _ticker;
  Duration _last = Duration.zero;
  int _tick = 0;

  AimInfo? _aim;
  bool _aiming = false;
  bool _draggingStriker = false;
  bool _aiThinking = false;
  bool _remoteShot = false; // online: animating opponent's shot
  bool _gameOver = false;
  Map<String, dynamic>? _pendingSync;
  bool _iJustShot = false;

  String? _banner;
  int _bannerId = 0;
  Timer? _bannerTimer;

  // online
  int _myIndex = 0;
  int _turnSeconds = 25;
  int _timeLeft = 25;
  Timer? _clock;
  DateTime _lastAimSent = DateTime.fromMillisecondsSinceEpoch(0);
  bool _oppConnected = true;

  late final List<PlayerInfo> _players;
  bool _askingLogin = false;
  bool _guestShot = false; // a guest gets one free shot, then must log in
  late final CarromAI _ai = CarromAI(widget.aiLevel);
  final _sock = SocketService.instance;

  bool get _online => widget.mode == GameMode.online;
  bool get _flipped => switch (widget.mode) {
        GameMode.online => _myIndex == 1,
        GameMode.passAndPlay => game.turn == 1,
        GameMode.vsComputer => false,
      };
  bool get _myTurn => switch (widget.mode) {
        GameMode.online => game.turn == _myIndex,
        GameMode.passAndPlay => true,
        GameMode.vsComputer => game.turn == 0,
      };
  bool get _canInteract =>
      _myTurn &&
      (_online || AuthStore.instance.loggedIn || !_guestShot) && // guests: first shot only
      !game.moving &&
      !_aiThinking &&
      !_remoteShot &&
      !_gameOver &&
      !_askingLogin &&
      game.winner == null;

  @override
  void initState() {
    super.initState();
    final me = AuthStore.instance.user;
    final myInfo = PlayerInfo(me?.name ?? 'You', avatars[(me?.avatar ?? 0) % avatars.length]);
    switch (widget.mode) {
      case GameMode.vsComputer:
        _players = [myInfo, PlayerInfo('Computer (${widget.aiLevel.name})', '🤖')];
      case GameMode.passAndPlay:
        _players = [...widget.players ?? const [PlayerInfo('Player 1', '⚪'), PlayerInfo('Player 2', '⚫')]];
      case GameMode.online:
        final ps = (widget.room!['players'] as List).map((e) => Map<String, dynamic>.from(e as Map)).toList();
        _myIndex = ps.indexWhere((p) => p['id'] == me?.id);
        if (_myIndex < 0) _myIndex = 0;
        _players = ps.map((p) {
          final n = (p['name'] as String?)?.isNotEmpty == true ? p['name'] as String : 'Player';
          return PlayerInfo(n, avatars[(p['avatar'] as int? ?? 0) % avatars.length]);
        }).toList();
        _turnSeconds = widget.room!['turnSeconds'] as int? ?? 25;
        game.turn = widget.room!['turn'] as int? ?? 0;
        if (widget.room!['state'] != null) {
          game.loadJson(Map<String, dynamic>.from(widget.room!['state'] as Map));
          game.turn = widget.room!['turn'] as int? ?? game.turn;
        }
        _bindSocket();
        _restartClock();
    }
    game.resetStriker();
    game.onPocket = (p) {
      HapticFeedback.mediumImpact();
    };
    game.onHit = (impact) {
      if (impact > 1.2) HapticFeedback.selectionClick();
    };
    _ticker = createTicker(_onTick)..start();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _showBanner(_online
          ? (_myTurn ? 'You play WHITE • Your turn' : 'You play BLACK • Opponent starts')
          : widget.mode == GameMode.passAndPlay
              ? '${_players[0].name} starts!'
              : 'White starts!');
    });
  }

  @override
  void dispose() {
    _ticker.dispose();
    _bannerTimer?.cancel();
    _clock?.cancel();
    if (_online) {
      for (final e in ['shot', 'aim', 'turn:sync', 'turn:timeout', 'game:over', 'player:disconnected', 'player:reconnected', 'game:resume', 'chat']) {
        _sock.off(e);
      }
    }
    super.dispose();
  }

  // ------------------------------------------------------------ loop
  void _onTick(Duration now) {
    final dt = _last == Duration.zero ? 0.016 : (now - _last).inMicroseconds / 1e6;
    _last = now;
    _tick++;
    if (game.moving) {
      final settled = game.update(dt);
      if (settled) _onSettled();
    }
    if (mounted) setState(() {});
  }

  void _onSettled() {
    if (_online) {
      if (_remoteShot) {
        _remoteShot = false;
        if (_pendingSync != null) {
          final s = _pendingSync!;
          _pendingSync = null;
          _applySync(s);
        }
        return;
      }
      final sum = game.endTurn();
      _showBanner(sum.message);
      _sock.emit('turn:end', {
        'state': {...game.toJson(), 'msg': sum.message},
        'scores': [game.score(0), game.score(1)],
        'nextTurn': game.turn,
        'winner': game.winner,
      });
      return;
    }
    final sum = game.endTurn();
    if (sum.message.isNotEmpty) _showBanner(sum.message);
    if (sum.winner != null) {
      _finish(sum.winner!);
      return;
    }
    // guest just made the free first move -> mobile-number popup before the game goes on
    if (!AuthStore.instance.loggedIn) {
      _askLogin().then((_) {
        if (mounted && AuthStore.instance.loggedIn) _nextTurn(sum);
      });
      return;
    }
    _nextTurn(sum);
  }

  void _nextTurn(TurnSummary sum) {
    if (widget.mode == GameMode.passAndPlay && !sum.keptTurn) {
      Future.delayed(const Duration(milliseconds: 900), () {
        if (mounted) _showBanner('${_players[game.turn].name}\'s turn');
      });
    }
    if (widget.mode == GameMode.vsComputer && game.turn == 1) _aiTurn();
  }

  // Opens the mobile-number + OTP popup over the board (it cannot be closed).
  Future<void> _askLogin() async {
    if (_askingLogin) return;
    setState(() => _askingLogin = true);
    await Future.delayed(const Duration(milliseconds: 700)); // let the shot's banner show first
    if (!mounted) return;
    final ok = await ensureLoggedIn(context);
    if (!mounted) return; // admin login closes the game and opens Settings
    setState(() => _askingLogin = false);
    if (!ok) return;
    final me = AuthStore.instance.user!;
    setState(() => _players[0] = PlayerInfo(me.name, avatars[me.avatar % avatars.length]));
    _showBanner('Welcome ${me.name}!');
  }

  // ------------------------------------------------------------ AI
  Future<void> _aiTurn() async {
    setState(() => _aiThinking = true);
    await Future.delayed(const Duration(milliseconds: 700));
    final snapshot = game.clone();
    final ai = _ai;
    final plan = await planInBackground(ai, snapshot);
    if (!mounted) return;
    // slide striker to the chosen spot
    final from = game.striker.x;
    for (int i = 1; i <= 12; i++) {
      await Future.delayed(const Duration(milliseconds: 25));
      if (!mounted) return;
      final x = from + (plan.x - from) * i / 12;
      game.striker.x = x;
    }
    if (!game.placeStriker(plan.x)) game.resetStriker(plan.x);
    // show aim for a moment
    for (int i = 1; i <= 20; i++) {
      await Future.delayed(const Duration(milliseconds: 25));
      if (!mounted) return;
      setState(() => _aim = AimInfo(plan.angle, plan.power * i / 20));
    }
    await Future.delayed(const Duration(milliseconds: 200));
    if (!mounted) return;
    setState(() {
      _aim = null;
      _aiThinking = false;
    });
    game.shoot(plan.angle, plan.power);
  }

  // ------------------------------------------------------------ input
  Offset _toBoard(Offset local, double size) {
    var x = local.dx / size, y = local.dy / size;
    if (_flipped) {
      x = 1 - x;
      y = 1 - y;
    }
    return Offset(x, y);
  }

  void _panStart(DragStartDetails d, double size) {
    if (!_canInteract) return;
    final p = _toBoard(d.localPosition, size);
    final s = game.striker;
    final dist = (p - Offset(s.x, s.y)).distance;
    if (dist < 0.07) {
      _aiming = true;
    } else if ((p.dy - C.baselineFor(game.turn)).abs() < 0.06) {
      _draggingStriker = true;
      _moveStriker(p.dx);
    }
  }

  void _panUpdate(DragUpdateDetails d, double size) {
    if (!_canInteract) return;
    final p = _toBoard(d.localPosition, size);
    if (_draggingStriker) {
      _moveStriker(p.dx);
      return;
    }
    if (!_aiming) return;
    final s = game.striker;
    final v = Offset(s.x, s.y) - p; // pull back -> shoot opposite
    final len = v.distance;
    if (len < 0.03) {
      setState(() => _aim = null);
      return;
    }
    final power = ((len - 0.03) / 0.22).clamp(0.0, 1.0).toDouble();
    setState(() => _aim = AimInfo(atan2(v.dy, v.dx), power));
    _sendAim();
  }

  void _panEnd() {
    if (_aiming && _aim != null && _aim!.power > 0.04 && _canInteract) _fire(_aim!);
    _aiming = false;
    _draggingStriker = false;
    setState(() => _aim = null);
  }

  void _moveStriker(double x) {
    if (game.placeStriker(x)) {
      setState(() {});
      _sendAim();
    }
  }

  void _sendAim() {
    if (!_online) return;
    final now = DateTime.now();
    if (now.difference(_lastAimSent).inMilliseconds < 70) return;
    _lastAimSent = now;
    _sock.socket?.emit('aim', {'x': game.striker.x, 'angle': _aim?.angle, 'power': _aim?.power});
  }

  void _fire(AimInfo a) {
    HapticFeedback.heavyImpact();
    if (_online) {
      _iJustShot = true;
      _sock.emit('shot', {'strikerX': game.striker.x, 'angle': a.angle, 'power': a.power});
      _clock?.cancel();
    }
    if (!AuthStore.instance.loggedIn) _guestShot = true;
    game.shoot(a.angle, a.power);
  }

  // ------------------------------------------------------------ online
  void _bindSocket() {
    final s = _sock.socket!;
    s.on('aim', (d) {
      if (_myTurn || game.moving) return;
      final m = Map<String, dynamic>.from(d as Map);
      game.striker.x = (m['x'] as num).toDouble();
      game.striker.y = C.baselineFor(game.turn);
      _aim = m['angle'] == null ? null : AimInfo((m['angle'] as num).toDouble(), (m['power'] as num).toDouble());
    });
    s.on('shot', (d) {
      final m = Map<String, dynamic>.from(d as Map);
      _aim = null;
      _clock?.cancel();
      final st = game.striker;
      st
        ..x = (m['strikerX'] as num).toDouble()
        ..y = C.baselineFor(game.turn)
        ..pocketed = false;
      _remoteShot = true;
      game.shoot((m['angle'] as num).toDouble(), (m['power'] as num).toDouble());
    });
    s.on('turn:sync', (d) {
      final m = Map<String, dynamic>.from(d as Map);
      if (game.moving) {
        _pendingSync = m;
      } else {
        _applySync(m);
      }
    });
    s.on('turn:timeout', (d) {
      final m = Map<String, dynamic>.from(d as Map);
      if (game.moving) return;
      _aim = null;
      game.turn = m['turn'] as int;
      game.resetStriker();
      _restartClock();
      _showBanner(_myTurn ? 'Opponent ran out of time • Your turn' : 'Time up! Turn lost');
    });
    s.on('game:over', (d) {
      final m = Map<String, dynamic>.from(d as Map);
      final reason = m['reason'] == 'opponent_left' ? 'Opponent left the game' : null;
      _finish(m['winner'] as int, reason: reason, prize: m['prize'] as int?);
    });
    s.on('player:disconnected', (_) {
      setState(() => _oppConnected = false);
      _showBanner('Opponent disconnected… waiting 30s');
    });
    s.on('player:reconnected', (_) {
      setState(() => _oppConnected = true);
      _showBanner('Opponent is back');
    });
    s.on('game:resume', (d) {
      final m = Map<String, dynamic>.from(d as Map);
      if (m['state'] != null) game.loadJson(Map<String, dynamic>.from(m['state'] as Map));
      game.turn = m['turn'] as int;
      _restartClock();
    });
  }

  void _applySync(Map<String, dynamic> m) {
    final st = m['state'];
    if (st != null) {
      final map = Map<String, dynamic>.from(st as Map);
      game.loadJson(map);
      if (!_iJustShot && (map['msg'] as String?)?.isNotEmpty == true) _showBanner(map['msg'] as String);
    }
    _iJustShot = false;
    game.turn = m['turn'] as int;
    if (game.winner == null) game.resetStriker(game.striker.x);
    _restartClock();
    if (_myTurn && game.winner == null) {
      Future.delayed(const Duration(milliseconds: 1200), () {
        if (mounted && _myTurn && !game.moving) _showBanner('Your turn');
      });
    }
  }

  void _restartClock() {
    _clock?.cancel();
    _timeLeft = _turnSeconds;
    _clock = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) return t.cancel();
      setState(() => _timeLeft = max(0, _timeLeft - 1));
      if (_timeLeft == 5 && _myTurn) HapticFeedback.vibrate();
    });
  }

  // ------------------------------------------------------------ UI helpers
  void _showBanner(String msg) {
    if (msg.isEmpty) return;
    _bannerTimer?.cancel();
    setState(() {
      _banner = msg;
      _bannerId++;
    });
    _bannerTimer = Timer(const Duration(milliseconds: 2200), () {
      if (mounted) setState(() => _banner = null);
    });
  }

  Future<void> _finish(int winner, {String? reason, int? prize}) async {
    if (_gameOver) return;
    _gameOver = true;
    _clock?.cancel();
    final iWon = switch (widget.mode) {
      GameMode.online => winner == _myIndex,
      GameMode.vsComputer => winner == 0,
      GameMode.passAndPlay => true,
    };
    if (widget.mode == GameMode.vsComputer && AuthStore.instance.loggedIn) {
      Api.singleResult(iWon).then((r) => AuthStore.instance.setUser(Map<String, dynamic>.from(r['user']))).catchError((_) {});
    }
    if (_online) AuthStore.instance.refresh();
    HapticFeedback.heavyImpact();
    await Future.delayed(const Duration(milliseconds: 600));
    if (!mounted) return;
    final again = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _GameOverDialog(
        title: widget.mode == GameMode.passAndPlay ? '${_players[winner].name} Wins!' : (iWon ? 'You Win!' : 'You Lose'),
        win: iWon,
        subtitle: reason ??
            'Score  ${game.score(0)} : ${game.score(1)}${prize != null && iWon ? '\n+$prize coins' : widget.mode == GameMode.vsComputer && iWon ? '\n+50 coins' : ''}',
        canReplay: !_online,
      ),
    );
    if (!mounted) return;
    if (again == true) {
      Navigator.of(context).pushReplacement(MaterialPageRoute(
        builder: (_) => GameScreen(mode: widget.mode, aiLevel: widget.aiLevel, players: widget.players),
      ));
    } else {
      Navigator.of(context).pop();
    }
  }

  Future<bool> _confirmExit() async {
    if (_gameOver) return true;
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        backgroundColor: AppColors.card,
        title: const Text('Leave game?'),
        content: Text(_online ? 'You will lose this match and your entry coins.' : 'Your progress will be lost.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Stay')),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Leave', style: TextStyle(color: AppColors.red)),
          ),
        ],
      ),
    );
    if (ok == true && _online) _sock.emit('game:leave');
    return ok == true;
  }

  // ------------------------------------------------------------ build
  @override
  Widget build(BuildContext context) {
    final topIdx = _flipped ? 0 : 1;
    final bottomIdx = 1 - topIdx;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (await _confirmExit() && context.mounted) Navigator.of(context).pop();
      },
      child: Scaffold(
        body: Container(
          decoration: const BoxDecoration(gradient: appGradient),
          child: SafeArea(
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 4, 8, 0),
                  child: Row(
                    children: [
                      IconButton(
                        icon: const Icon(Icons.arrow_back_ios_new_rounded),
                        onPressed: () async {
                          if (await _confirmExit() && context.mounted) Navigator.of(context).pop();
                        },
                      ),
                      Expanded(child: _playerBar(topIdx)),
                    ],
                  ),
                ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.all(10),
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        BoardFrame(
                          child: LayoutBuilder(builder: (context, c) {
                            final size = c.maxWidth;
                            return GestureDetector(
                              onPanStart: (d) => _panStart(d, size),
                              onPanUpdate: (d) => _panUpdate(d, size),
                              onPanEnd: (_) => _panEnd(),
                              onPanCancel: _panEnd,
                              child: CustomPaint(
                                size: Size.square(size),
                                painter: BoardPainter(
                                  game,
                                  flipped: _flipped,
                                  aim: _aim,
                                  showStrikerHint: _canInteract && _aim == null,
                                  tick: _tick,
                                ),
                              ),
                            );
                          }),
                        ),
                        Positioned(
                          top: 0,
                          child: AnimatedSwitcher(
                            duration: const Duration(milliseconds: 250),
                            transitionBuilder: (w, a) => ScaleTransition(scale: a, child: FadeTransition(opacity: a, child: w)),
                            child: _banner == null
                                ? const SizedBox.shrink()
                                : Container(
                                    key: ValueKey(_bannerId),
                                    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                                    decoration: BoxDecoration(
                                      color: Colors.black.withOpacity(0.75),
                                      borderRadius: BorderRadius.circular(30),
                                      border: Border.all(color: AppColors.gold, width: 1.5),
                                    ),
                                    child: Text(_banner!,
                                        style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15, color: AppColors.gold)),
                                  ),
                          ),
                        ),
                        if (_aiThinking)
                          const Positioned(
                            bottom: 4,
                            child: Text('Computer is thinking…', style: TextStyle(color: AppColors.muted)),
                          ),
                        if (_online && !_oppConnected)
                          const Positioned(
                            bottom: 4,
                            child: Text('Waiting for opponent to reconnect…', style: TextStyle(color: AppColors.red)),
                          ),
                      ],
                    ),
                  ),
                ),
                _strikerSlider(),
                Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 10), child: _playerBar(bottomIdx)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _strikerSlider() {
    final enabled = _canInteract && !_aiming;
    final s = game.striker;
    final v = (_flipped ? 1 - s.x : s.x).clamp(C.strikerMinX, C.strikerMaxX).toDouble();
    return AnimatedOpacity(
      duration: const Duration(milliseconds: 200),
      opacity: enabled ? 1 : 0.25,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 26),
        child: Row(
          children: [
            const Icon(Icons.swap_horiz_rounded, color: AppColors.muted),
            Expanded(
              child: SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  trackHeight: 8,
                  activeTrackColor: AppColors.gold,
                  inactiveTrackColor: AppColors.gold,
                  thumbColor: const Color(0xFF1565C0),
                  overlayColor: AppColors.gold.withOpacity(0.2),
                  thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 14),
                ),
                child: Slider(
                  min: C.strikerMinX,
                  max: C.strikerMaxX,
                  value: v,
                  onChanged: enabled ? (nv) => _moveStriker(_flipped ? 1 - nv : nv) : null,
                ),
              ),
            ),
            Text(enabled ? 'Pull back\nto shoot' : '', style: const TextStyle(fontSize: 10, color: AppColors.muted)),
          ],
        ),
      ),
    );
  }

  Widget _playerBar(int idx) {
    final active = game.turn == idx && game.winner == null;
    final info = _players[idx];
    final color = colorOf(idx);
    final left = game.remaining(color);
    return AnimatedContainer(
      duration: const Duration(milliseconds: 250),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: active ? AppColors.accent.withOpacity(0.35) : Colors.white.withOpacity(0.06),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: active ? AppColors.gold : Colors.white12, width: active ? 2 : 1),
      ),
      child: Row(
        children: [
          Stack(
            alignment: Alignment.center,
            children: [
              if (_online && active)
                SizedBox(
                  width: 46,
                  height: 46,
                  child: CircularProgressIndicator(
                    value: _timeLeft / _turnSeconds,
                    strokeWidth: 3,
                    color: _timeLeft <= 5 ? AppColors.red : AppColors.green,
                    backgroundColor: Colors.white12,
                  ),
                ),
              CircleAvatar(
                radius: 19,
                backgroundColor: Colors.white12,
                child: Text(info.avatar, style: const TextStyle(fontSize: 20)),
              ),
            ],
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(info.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w800)),
                Row(
                  children: [
                    Container(
                      width: 12,
                      height: 12,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: idx == 0 ? const Color(0xFFF3E6C8) : const Color(0xFF231A15),
                        border: Border.all(color: Colors.white54),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text('$left left', style: const TextStyle(color: AppColors.muted, fontSize: 12)),
                    if (game.queenOwner == idx) const Text('  👑', style: TextStyle(fontSize: 12)),
                  ],
                ),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              gradient: const LinearGradient(colors: [AppColors.gold, AppColors.goldDark]),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text('${game.score(idx)}',
                style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 18, color: Colors.white)),
          ),
        ],
      ),
    );
  }
}

class _GameOverDialog extends StatelessWidget {
  final String title, subtitle;
  final bool win, canReplay;
  const _GameOverDialog({required this.title, required this.subtitle, required this.win, required this.canReplay});

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.transparent,
      child: Container(
        padding: const EdgeInsets.all(26),
        decoration: BoxDecoration(
          gradient: const LinearGradient(colors: [Color(0xFF3B2585), Color(0xFF1E1150)]),
          borderRadius: BorderRadius.circular(28),
          border: Border.all(color: AppColors.gold, width: 2),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TweenAnimationBuilder<double>(
              tween: Tween(begin: 0.3, end: 1),
              duration: const Duration(milliseconds: 700),
              curve: Curves.elasticOut,
              builder: (_, v, child) => Transform.scale(scale: v, child: child),
              child: Text(win ? '🏆' : '😞', style: const TextStyle(fontSize: 80)),
            ),
            const SizedBox(height: 8),
            Text(title, style: TextStyle(fontSize: 30, fontWeight: FontWeight.w900, color: win ? AppColors.gold : Colors.white)),
            const SizedBox(height: 8),
            Text(subtitle, textAlign: TextAlign.center, style: const TextStyle(color: AppColors.muted, fontSize: 16)),
            const SizedBox(height: 24),
            if (canReplay) ...[
              GameButton(label: 'PLAY AGAIN', icon: Icons.replay_rounded, onTap: () => Navigator.pop(context, true)),
              const SizedBox(height: 12),
            ],
            GameButton(
              label: 'HOME',
              icon: Icons.home_rounded,
              colors: const [Color(0xFF7C4DFF), Color(0xFF512DA8)],
              onTap: () => Navigator.pop(context, false),
            ),
          ],
        ),
      ),
    );
  }
}
