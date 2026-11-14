import 'dart:math';
import 'package:flutter/material.dart';
import '../config.dart';
import '../screens/game_screen.dart';
import '../services/auth_store.dart';
import '../theme.dart';

const _suggestedNames = [
  'Kasun', 'Nimal', 'Dilini', 'Sahan', 'Ishara', 'Ruwan', 'Tharushi', 'Chamath',
  'Ama', 'Pasindu', 'Nethmi', 'Lahiru', 'Sanduni', 'Dinesh', 'Hiruni', 'Supun',
];

/// Multiplayer (same phone) setup: Player 1 is the logged-in user, Player 2 gets an
/// auto-suggested name + avatar that can be edited. Returns null if cancelled.
Future<List<PlayerInfo>?> showPlayerSetup(BuildContext context) {
  return showModalBottomSheet<List<PlayerInfo>>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppColors.card,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
    builder: (_) => const _PlayerSetupSheet(),
  );
}

class _PlayerSetupSheet extends StatefulWidget {
  const _PlayerSetupSheet();
  @override
  State<_PlayerSetupSheet> createState() => _PlayerSetupSheetState();
}

class _PlayerSetupSheetState extends State<_PlayerSetupSheet> {
  final _rnd = Random();
  final _name2 = TextEditingController();
  late final String _name1;
  late final int _avatar1;
  late int _avatar2;
  late List<String> _chips;

  @override
  void initState() {
    super.initState();
    final me = AuthStore.instance.user;
    _name1 = (me?.name.isNotEmpty ?? false) ? me!.name : 'Player 1';
    _avatar1 = (me?.avatar ?? 0) % avatars.length;
    _suggest();
  }

  @override
  void dispose() {
    _name2.dispose();
    super.dispose();
  }

  void _suggest() {
    final pool = _suggestedNames.where((n) => n != _name1).toList()..shuffle(_rnd);
    setState(() {
      _name2.text = pool.first;
      _chips = pool.skip(1).take(4).toList();
      do {
        _avatar2 = _rnd.nextInt(avatars.length);
      } while (_avatar2 == _avatar1);
    });
  }

  void _start() {
    final n2 = _name2.text.trim().isEmpty ? 'Player 2' : _name2.text.trim();
    Navigator.pop(context, [
      PlayerInfo(_name1, avatars[_avatar1]),
      PlayerInfo(n2, avatars[_avatar2]),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(24, 20, 24, 24 + MediaQuery.of(context).viewInsets.bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('Multiplayer', textAlign: TextAlign.center, style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900)),
          const SizedBox(height: 4),
          const Text('Two players on this phone', textAlign: TextAlign.center, style: TextStyle(color: AppColors.muted)),
          const SizedBox(height: 20),
          _playerRow('1', avatars[_avatar1], 'WHITE • plays first', Text(_name1, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800))),
          const SizedBox(height: 12),
          _playerRow(
            '2',
            avatars[_avatar2],
            'BLACK',
            TextField(
              controller: _name2,
              maxLength: 16,
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
              decoration: const InputDecoration(isDense: true, counterText: '', border: InputBorder.none, hintText: 'Player 2 name'),
            ),
            trailing: IconButton(
              tooltip: 'Suggest another',
              icon: const Icon(Icons.casino_rounded, color: AppColors.gold),
              onPressed: _suggest,
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              for (final n in _chips)
                ActionChip(
                  label: Text(n),
                  backgroundColor: Colors.white10,
                  onPressed: () => setState(() => _name2.text = n),
                ),
            ],
          ),
          const SizedBox(height: 20),
          GameButton(label: 'START GAME', icon: Icons.play_arrow_rounded, onTap: _start),
        ],
      ),
    );
  }

  Widget _playerRow(String n, String avatar, String role, Widget name, {Widget? trailing}) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: Colors.white.withOpacity(0.06),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: Colors.white12),
        ),
        child: Row(
          children: [
            CircleAvatar(radius: 22, backgroundColor: Colors.white12, child: Text(avatar, style: const TextStyle(fontSize: 22))),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('PLAYER $n  •  $role', style: const TextStyle(fontSize: 11, color: AppColors.muted, fontWeight: FontWeight.w700)),
                  name,
                ],
              ),
            ),
            if (trailing != null) trailing,
          ],
        ),
      );
}
