import 'dart:math';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import '../config.dart';
import '../game/ai.dart';
import '../game/board_painter.dart';
import '../game/engine.dart';
import '../services/api.dart';
import '../services/auth_store.dart';
import '../theme.dart';
import '../widgets/login_flow.dart';
import '../widgets/player_setup.dart';
import 'admin_settings_screen.dart';
import 'game_screen.dart';
import 'online_lobby_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with SingleTickerProviderStateMixin {
  late final AnimationController _rot = AnimationController(vsync: this, duration: const Duration(seconds: 40))..repeat();
  final _demo = CarromGame();
  final _auth = AuthStore.instance;

  @override
  void initState() {
    super.initState();
    _auth.addListener(_onAuth);
  }

  void _onAuth() => setState(() {});

  @override
  void dispose() {
    _rot.dispose();
    _auth.removeListener(_onAuth);
    super.dispose();
  }

  // Offline games start straight away; a guest is asked for the mobile number during play.
  Future<void> _play(Future<void> Function() start) => start();

  Future<void> _vsComputer() async {
    final level = await showModalBottomSheet<AiLevel>(
      context: context,
      backgroundColor: AppColors.card,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(24, 20, 24, 30),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('Choose difficulty', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900)),
            const SizedBox(height: 20),
            GameButton(label: 'EASY', colors: const [Color(0xFF3BE07F), Color(0xFF1E9E54)], onTap: () => Navigator.pop(ctx, AiLevel.easy)),
            const SizedBox(height: 12),
            GameButton(label: 'MEDIUM', onTap: () => Navigator.pop(ctx, AiLevel.medium)),
            const SizedBox(height: 12),
            GameButton(label: 'HARD', colors: const [AppColors.red, Color(0xFFA93226)], onTap: () => Navigator.pop(ctx, AiLevel.hard)),
          ],
        ),
      ),
    );
    if (level == null || !mounted) return;
    await Navigator.push(context, MaterialPageRoute(builder: (_) => GameScreen(mode: GameMode.vsComputer, aiLevel: level)));
  }

  Future<void> _multiplayer() async {
    final online = await showModalBottomSheet<bool>(
      context: context,
      backgroundColor: AppColors.card,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(24, 20, 24, 30),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('Multiplayer', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900)),
            const SizedBox(height: 20),
            GameButton(
              label: 'ON THIS PHONE',
              icon: Icons.people_alt_rounded,
              colors: const [Color(0xFF7C4DFF), Color(0xFF512DA8)],
              onTap: () => Navigator.pop(ctx, false),
            ),
            const SizedBox(height: 12),
            GameButton(
              label: 'ONLINE',
              icon: Icons.public_rounded,
              colors: const [Color(0xFF3BE07F), Color(0xFF1E9E54)],
              onTap: () => Navigator.pop(ctx, true),
            ),
          ],
        ),
      ),
    );
    if (online == null || !mounted) return;
    if (online) {
      if (!await ensureLoggedIn(context) || !mounted) return; // online needs an account
      await Navigator.push(context, MaterialPageRoute(builder: (_) => const OnlineLobbyScreen()));
      return;
    }
    final players = await showPlayerSetup(context);
    if (players == null || !mounted) return;
    await Navigator.push(
        context, MaterialPageRoute(builder: (_) => GameScreen(mode: GameMode.passAndPlay, players: players)));
  }

  void _openPrivacy() => launchUrl(Uri.parse(privacyUrl), mode: LaunchMode.externalApplication);

  Future<void> _signOut() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.card,
        title: const Text('Logout?'),
        content: const Text(
            'Logging out also unsubscribes your number from this service. You can log in again any time with an OTP.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Logout', style: TextStyle(color: AppColors.red)),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final r = await _auth.signOut();
    final message = r == null
        ? 'Logged out. The server could not be reached, so the number was not unsubscribed.'
        : r['unsubscribed'] == true
            ? 'Logged out and unsubscribed'
            : 'Logged out. ${r['message'] ?? ''}'.trim();
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _deleteAccount() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.card,
        title: const Text('Delete account?'),
        content: const Text(
            'This permanently deletes your number, name, coins and game stats, and unsubscribes your number from this service. This cannot be undone.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete', style: TextStyle(color: AppColors.red)),
          ),
        ],
      ),
    );
    if (ok != true) return;
    String message = 'Your account was deleted';
    try {
      await Api.deleteAccount();
      await _auth.logout();
    } on ApiException catch (e) {
      message = e.message;
    }
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _leaderboard() async {
    showModalBottomSheet(
      context: context,
      backgroundColor: AppColors.card,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
      builder: (_) => SizedBox(
        height: MediaQuery.of(context).size.height * 0.7,
        child: FutureBuilder<Map<String, dynamic>>(
          future: Api.leaderboard(),
          builder: (_, snap) {
            if (snap.hasError) return Center(child: Text(snap.error.toString()));
            if (!snap.hasData) return const Center(child: CircularProgressIndicator());
            final list = (snap.data!['players'] as List).cast<Map>();
            return Column(children: [
              Padding(
                padding: const EdgeInsets.all(18),
                child: Text('🏆 Leaderboard  •  ${list.length} players',
                    style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900)),
              ),
              Expanded(
                child: ListView.builder(
                  itemCount: list.length,
                  itemBuilder: (_, i) {
                    final p = list[i];
                    final me = p['id'] == _auth.user?.id;
                    return ListTile(
                      tileColor: me ? AppColors.gold.withOpacity(0.15) : null,
                      leading: Text(i < 3 ? ['🥇', '🥈', '🥉'][i] : '#${i + 1}', style: const TextStyle(fontSize: 22)),
                      title: Text('${avatars[(p['avatar'] ?? 0) % avatars.length]}  ${p['name']}${me ? '  (You)' : ''}'),
                      subtitle: Text('${p['wins']} wins'),
                      trailing: Text('${p['rating']}', style: const TextStyle(color: AppColors.gold, fontWeight: FontWeight.w900, fontSize: 18)),
                    );
                  },
                ),
              ),
            ]);
          },
        ),
      ),
    );
  }

  void _howTo() {
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        backgroundColor: AppColors.card,
        title: const Text('How to play'),
        content: const Text(
          '• Move the striker with the slider or by dragging it along your baseline.\n'
          '• Touch the striker and PULL BACK – the further you pull, the harder the shot.\n'
          '• White player pockets white coins, Black pockets black.\n'
          '• Pocket your coin = +10 and play again.\n'
          '• Queen (red) = +50, but you must "cover" it by pocketing one of your coins on the next shot.\n'
          '• Pocketing the striker is a foul: one of your coins comes back.\n'
          '• First to clear all 9 coins wins!',
          style: TextStyle(height: 1.5),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('GOT IT'))],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final u = _auth.user;
    return Scaffold(
      body: Container(
        decoration: const BoxDecoration(gradient: appGradient),
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Column(
              children: [
                const SizedBox(height: 10),
                // top bar
                Row(
                  children: [
                    if (u != null) ...[
                      CircleAvatar(
                        backgroundColor: Colors.white12,
                        child: Text(avatars[u.avatar % avatars.length], style: const TextStyle(fontSize: 22)),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(u.name, style: const TextStyle(fontWeight: FontWeight.w800)),
                            Text('⭐ ${u.rating}  •  ${u.wins}W / ${u.losses}L',
                                style: const TextStyle(fontSize: 12, color: AppColors.muted)),
                          ],
                        ),
                      ),
                      _chip('🪙 ${u.coins}'),
                      IconButton(
                        tooltip: 'Logout',
                        icon: const Icon(Icons.logout_rounded, color: AppColors.gold),
                        onPressed: _signOut,
                      ),
                      PopupMenuButton<String>(
                        icon: const Icon(Icons.more_vert_rounded),
                        onSelected: (v) {
                          if (v == 'delete') _deleteAccount();
                          if (v == 'settings') {
                            Navigator.push(context, MaterialPageRoute(builder: (_) => const AdminSettingsScreen()));
                          }
                        },
                        itemBuilder: (_) => [
                          if (u.isAdmin) const PopupMenuItem(value: 'settings', child: Text('Settings')),
                          const PopupMenuItem(value: 'delete', child: Text('Delete account')),
                        ],
                      ),
                    ] else ...[
                      const Spacer(),
                      TextButton.icon(
                        onPressed: () => ensureLoggedIn(context),
                        icon: const Icon(Icons.login_rounded, color: AppColors.gold),
                        label: const Text('Login', style: TextStyle(color: AppColors.gold, fontWeight: FontWeight.w800)),
                      ),
                    ],
                  ],
                ),
                const Spacer(),
                // logo
                ShaderMask(
                  shaderCallback: (r) => const LinearGradient(colors: [AppColors.gold, Color(0xFFFFF3C4), AppColors.goldDark])
                      .createShader(r),
                  child: const Text(
                    'CARROM\nKOLLO',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 48, height: 0.95, fontWeight: FontWeight.w900, letterSpacing: 4, color: Colors.white),
                  ),
                ),
                const SizedBox(height: 20),
                SizedBox(
                  width: 190,
                  height: 190,
                  child: AnimatedBuilder(
                    animation: _rot,
                    builder: (_, child) => Transform.rotate(angle: _rot.value * 2 * pi, child: child),
                    child: BoardFrame(child: CustomPaint(painter: BoardPainter(_demo, tick: 0))),
                  ),
                ),
                const Spacer(),
                GameButton(label: 'SINGLE PLAYER', icon: Icons.smart_toy_rounded, onTap: () => _play(_vsComputer)),
                const SizedBox(height: 14),
                GameButton(
                  label: 'MULTIPLAYER',
                  icon: Icons.people_alt_rounded,
                  colors: const [Color(0xFF7C4DFF), Color(0xFF512DA8)],
                  onTap: () => _play(_multiplayer),
                ),
                const SizedBox(height: 22),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    _iconBtn(Icons.leaderboard_rounded, 'Ranks', _leaderboard),
                    _iconBtn(Icons.help_outline_rounded, 'How to', _howTo),
                    _iconBtn(Icons.privacy_tip_outlined, 'Privacy', _openPrivacy),
                  ],
                ),
                const SizedBox(height: 16),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _chip(String t) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(color: Colors.black26, borderRadius: BorderRadius.circular(20), border: Border.all(color: AppColors.gold)),
        child: Text(t, style: const TextStyle(fontWeight: FontWeight.w800)),
      );

  Widget _iconBtn(IconData i, String label, VoidCallback onTap) => InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Column(children: [
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(shape: BoxShape.circle, color: Colors.white10, border: Border.all(color: Colors.white24)),
              child: Icon(i, color: AppColors.gold),
            ),
            const SizedBox(height: 4),
            Text(label, style: const TextStyle(fontSize: 12, color: AppColors.muted)),
          ]),
        ),
      );
}
