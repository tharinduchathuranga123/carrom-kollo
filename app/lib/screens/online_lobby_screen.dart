import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../services/socket_service.dart';
import '../theme.dart';
import 'game_screen.dart';

enum _LobbyState { connecting, menu, searching, hosting, error }

class OnlineLobbyScreen extends StatefulWidget {
  const OnlineLobbyScreen({super.key});
  @override
  State<OnlineLobbyScreen> createState() => _OnlineLobbyScreenState();
}

class _OnlineLobbyScreenState extends State<OnlineLobbyScreen> with SingleTickerProviderStateMixin {
  final _sock = SocketService.instance;
  late final AnimationController _spin = AnimationController(vsync: this, duration: const Duration(seconds: 2))..repeat();
  _LobbyState _state = _LobbyState.connecting;
  String? _error, _code;
  bool _started = false;

  @override
  void initState() {
    super.initState();
    _connect();
  }

  Future<void> _connect() async {
    setState(() => _state = _LobbyState.connecting);
    try {
      final s = await _sock.connect();
      s.off('game:start');
      s.off('game:resume');
      s.on('game:start', (d) => _go(Map<String, dynamic>.from(d as Map)));
      s.on('game:resume', (d) => _go(Map<String, dynamic>.from(d as Map)));
      if (mounted) setState(() => _state = _LobbyState.menu);
    } catch (e) {
      if (mounted) {
        setState(() {
          _state = _LobbyState.error;
          _error = e.toString();
        });
      }
    }
  }

  void _go(Map<String, dynamic> room) {
    if (_started || !mounted) return;
    _started = true;
    HapticFeedback.heavyImpact();
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(builder: (_) => GameScreen(mode: GameMode.online, room: room)),
    );
  }

  Future<void> _quick() async {
    setState(() => _state = _LobbyState.searching);
    final r = await _sock.request('match:quick');
    if (r['error'] != null) _fail(r['error']);
  }

  Future<void> _create() async {
    final r = await _sock.request('room:create');
    if (r['error'] != null) return _fail(r['error']);
    setState(() {
      _code = r['code'];
      _state = _LobbyState.hosting;
    });
  }

  Future<void> _join() async {
    final ctrl = TextEditingController();
    final code = await showDialog<String>(
      context: context,
      builder: (_) => AlertDialog(
        backgroundColor: AppColors.card,
        title: const Text('Enter room code'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          keyboardType: TextInputType.number,
          maxLength: 4,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 30, letterSpacing: 12, fontWeight: FontWeight.w900),
          decoration: const InputDecoration(counterText: ''),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(context, ctrl.text), child: const Text('JOIN')),
        ],
      ),
    );
    if (code == null || code.length != 4) return;
    final r = await _sock.request('room:join', {'code': code});
    if (r['error'] != null) _fail(r['error']);
  }

  void _cancel() {
    _sock.emit('match:cancel');
    setState(() => _state = _LobbyState.menu);
  }

  void _fail(Object msg) {
    if (!mounted) return;
    setState(() => _state = _LobbyState.menu);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg.toString()), backgroundColor: AppColors.red));
  }

  @override
  void dispose() {
    _spin.dispose();
    if (!_started) {
      _sock.emit('match:cancel');
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Play Online'), backgroundColor: Colors.transparent),
      extendBodyBehindAppBar: true,
      body: Container(
        decoration: const BoxDecoration(gradient: appGradient),
        padding: const EdgeInsets.symmetric(horizontal: 28),
        child: SafeArea(child: Center(child: _body())),
      ),
    );
  }

  Widget _spinner(String text) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          RotationTransition(turns: _spin, child: const Text('🎯', style: TextStyle(fontSize: 80))),
          const SizedBox(height: 20),
          Text(text, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
        ],
      );

  Widget _body() {
    switch (_state) {
      case _LobbyState.connecting:
        return _spinner('Connecting…');
      case _LobbyState.error:
        return Column(mainAxisSize: MainAxisSize.min, children: [
          const Text('📡', style: TextStyle(fontSize: 70)),
          const SizedBox(height: 12),
          Text(_error ?? 'Error', textAlign: TextAlign.center),
          const SizedBox(height: 20),
          GameButton(label: 'RETRY', onTap: _connect),
        ]);
      case _LobbyState.searching:
        return Column(mainAxisSize: MainAxisSize.min, children: [
          _spinner('Finding an opponent…'),
          const SizedBox(height: 30),
          GameButton(label: 'CANCEL', colors: const [AppColors.red, Color(0xFFA93226)], onTap: _cancel),
        ]);
      case _LobbyState.hosting:
        return Column(mainAxisSize: MainAxisSize.min, children: [
          const Text('Share this code with your friend', style: TextStyle(color: AppColors.muted)),
          const SizedBox(height: 14),
          GestureDetector(
            onTap: () {
              Clipboard.setData(ClipboardData(text: _code!));
              ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Code copied')));
            },
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 30, vertical: 16),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: AppColors.gold, width: 2),
                color: Colors.white10,
              ),
              child: Text(_code ?? '', style: const TextStyle(fontSize: 48, fontWeight: FontWeight.w900, letterSpacing: 14)),
            ),
          ),
          const SizedBox(height: 30),
          _spinner('Waiting for friend…'),
          const SizedBox(height: 30),
          GameButton(label: 'CANCEL', colors: const [AppColors.red, Color(0xFFA93226)], onTap: _cancel),
        ]);
      case _LobbyState.menu:
        return Column(mainAxisSize: MainAxisSize.min, children: [
          const Text('🌍', style: TextStyle(fontSize: 80)),
          const SizedBox(height: 8),
          const Text('Entry: 100 coins  •  Win: 200 coins', style: TextStyle(color: AppColors.gold, fontWeight: FontWeight.w700)),
          const SizedBox(height: 30),
          GameButton(label: 'QUICK MATCH', icon: Icons.flash_on_rounded, onTap: _quick),
          const SizedBox(height: 16),
          GameButton(
            label: 'CREATE ROOM',
            icon: Icons.add_circle_outline_rounded,
            colors: const [Color(0xFF7C4DFF), Color(0xFF512DA8)],
            onTap: _create,
          ),
          const SizedBox(height: 16),
          GameButton(
            label: 'JOIN ROOM',
            icon: Icons.login_rounded,
            colors: const [Color(0xFF26C6DA), Color(0xFF00838F)],
            onTap: _join,
          ),
        ]);
    }
  }
}
