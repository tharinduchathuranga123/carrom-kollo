import 'dart:async';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import '../config.dart';
import '../screens/admin_settings_screen.dart';
import '../services/api.dart';
import '../services/auth_store.dart';
import '../theme.dart';

/// Call before starting any game.
/// Not logged in -> popup 1 (mobile number) -> popup 2 (OTP, skipped when the admin switched
/// OTP off) -> popup 3 (name, first time only). An admin is then taken to the Settings page.
/// Returns true when the user is logged in.
Future<bool> ensureLoggedIn(BuildContext context) async {
  if (AuthStore.instance.loggedIn) return true;

  while (context.mounted) {
    final otpInfo = await _showPopup<Map<String, dynamic>>(context, const _PhoneDialog(), dismissible: false);
    if (otpInfo == null || !context.mounted) return false;

    Map<String, dynamic> login;
    if (otpInfo['otpRequired'] == false) {
      login = otpInfo; // OTP switched off: the server already logged us in
    } else {
      final result = await _showPopup<Object>(context, _OtpDialog(info: otpInfo), dismissible: false);
      if (result == null || !context.mounted) return false;
      if (result == 'change') continue; // user tapped "change number"
      login = result as Map<String, dynamic>;
    }

    await AuthStore.instance.setSession(login['token'], Map<String, dynamic>.from(login['user']));
    if (login['isNew'] == true && context.mounted) {
      await _showPopup(context, const _NameDialog(), dismissible: false);
    }
    // admin: close any running game and go straight to Settings (home stays underneath)
    if (AuthStore.instance.user?.isAdmin == true && context.mounted) {
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const AdminSettingsScreen()),
        (route) => route.isFirst,
      );
    }
    return true;
  }
  return false;
}

Future<T?> _showPopup<T>(BuildContext context, Widget child, {bool dismissible = true}) {
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: dismissible,
    barrierLabel: 'login',
    barrierColor: Colors.black.withOpacity(0.7),
    transitionDuration: const Duration(milliseconds: 320),
    // not dismissible -> Back can't close it either; only the dialog's own buttons pop it
    pageBuilder: (_, __, ___) => PopScope(canPop: dismissible, child: child),
    transitionBuilder: (_, anim, __, w) => ScaleTransition(
      scale: CurvedAnimation(parent: anim, curve: Curves.easeOutBack),
      child: FadeTransition(opacity: anim, child: w),
    ),
  );
}

/// Shared popup card style.
class _PopupCard extends StatelessWidget {
  final String emoji, title, subtitle;
  final Widget child;
  const _PopupCard({required this.emoji, required this.title, required this.subtitle, required this.child});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: SingleChildScrollView(
        padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
        child: Material(
          color: Colors.transparent,
          child: Container(
            width: MediaQuery.of(context).size.width * 0.88,
            constraints: const BoxConstraints(maxWidth: 420),
            padding: const EdgeInsets.fromLTRB(24, 22, 24, 24),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0xFF3B2585), Color(0xFF1E1150)],
              ),
              borderRadius: BorderRadius.circular(28),
              border: Border.all(color: AppColors.gold.withOpacity(0.6), width: 2),
              boxShadow: [BoxShadow(color: AppColors.accent.withOpacity(0.4), blurRadius: 40)],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 74,
                  height: 74,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: const LinearGradient(colors: [AppColors.gold, AppColors.goldDark]),
                    boxShadow: [BoxShadow(color: AppColors.gold.withOpacity(0.5), blurRadius: 20)],
                  ),
                  child: Text(emoji, style: const TextStyle(fontSize: 36)),
                ),
                const SizedBox(height: 14),
                Text(title, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w900)),
                const SizedBox(height: 6),
                Text(subtitle, textAlign: TextAlign.center, style: const TextStyle(color: AppColors.muted, fontSize: 14)),
                const SizedBox(height: 22),
                child,
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------- 1. phone
class _PhoneDialog extends StatefulWidget {
  const _PhoneDialog();
  @override
  State<_PhoneDialog> createState() => _PhoneDialogState();
}

class _PhoneDialogState extends State<_PhoneDialog> {
  final _ctrl = TextEditingController();
  bool _loading = false;
  String? _error;

  Future<void> _submit() async {
    final digits = _ctrl.text.replaceAll(RegExp(r'\D'), '');
    if (digits.length < 9) {
      setState(() => _error = 'Enter a valid mobile number');
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final r = await Api.requestOtp('+94${digits.startsWith('0') ? digits.substring(1) : digits}');
      if (mounted) Navigator.of(context).pop(r);
    } on ApiException catch (e) {
      setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return _PopupCard(
      emoji: '📱',
      title: 'Login to Play',
      subtitle: 'Enter your mobile number to continue.',
      child: Column(
        children: [
          const _LoginMessage(),
          TextField(
            controller: _ctrl,
            autofocus: true,
            keyboardType: TextInputType.phone,
            inputFormatters: [
              FilteringTextInputFormatter.digitsOnly,
              // +94 is already shown, so a leading 0 is dropped (0719981665 -> 719981665)
              TextInputFormatter.withFunction((_, v) {
                final t = v.text.replaceFirst(RegExp(r'^0+'), '');
                return t == v.text ? v : TextEditingValue(text: t, selection: TextSelection.collapsed(offset: t.length));
              }),
              LengthLimitingTextInputFormatter(9),
            ],
            style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700, letterSpacing: 2),
            onSubmitted: (_) => _submit(),
            decoration: InputDecoration(
              hintText: '7X XXX XXXX',
              hintStyle: TextStyle(color: Colors.white.withOpacity(0.3), letterSpacing: 2),
              prefixIcon: Container(
                margin: const EdgeInsets.only(left: 6, right: 10),
                padding: const EdgeInsets.symmetric(horizontal: 12),
                alignment: Alignment.center,
                width: 82,
                decoration: const BoxDecoration(border: Border(right: BorderSide(color: Colors.white24))),
                child: const Text('🇱🇰 +94', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
              ),
              errorText: _error,
            ),
          ),
          const SizedBox(height: 22),
          GameButton(label: 'CONTINUE', icon: Icons.arrow_forward_rounded, loading: _loading, onTap: _submit),
          const SizedBox(height: 12),
          TextButton(
            onPressed: () => launchUrl(Uri.parse(privacyUrl), mode: LaunchMode.externalApplication),
            child: const Text('By continuing you agree to our Terms & Privacy Policy',
                textAlign: TextAlign.center, style: TextStyle(color: AppColors.gold, fontSize: 11)),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------- 2. OTP
class _OtpDialog extends StatefulWidget {
  final Map<String, dynamic> info;
  const _OtpDialog({required this.info});
  @override
  State<_OtpDialog> createState() => _OtpDialogState();
}

class _OtpDialogState extends State<_OtpDialog> with SingleTickerProviderStateMixin {
  final _ctrl = TextEditingController();
  final _focus = FocusNode();
  late final AnimationController _shake =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 400));
  late String _phone = widget.info['phone'];
  late int _len = widget.info['length'] ?? 6;
  late String? _devCode = widget.info['devCode'];
  late Map? _provider = widget.info['provider'] as Map?; // OTP_DEBUG: operator's answer
  int _resendIn = 30;
  Timer? _timer;
  bool _loading = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _startTimer(widget.info['resendIn'] ?? 30);
    WidgetsBinding.instance.addPostFrameCallback((_) => _focus.requestFocus());
  }

  void _startTimer(int s) {
    _resendIn = s;
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) return t.cancel();
      setState(() => _resendIn--);
      if (_resendIn <= 0) t.cancel();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _shake.dispose();
    _ctrl.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _verify() async {
    if (_ctrl.text.length != _len || _loading) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final r = await Api.verifyOtp(_phone, _ctrl.text);
      HapticFeedback.mediumImpact();
      if (mounted) Navigator.of(context).pop(r);
    } on ApiException catch (e) {
      HapticFeedback.heavyImpact();
      _shake.forward(from: 0);
      setState(() => _error = e.message);
      _ctrl.clear();
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _resend() async {
    setState(() => _error = null);
    try {
      final r = await Api.requestOtp(_phone);
      setState(() {
        _phone = r['phone'];
        _len = r['length'] ?? _len;
        _devCode = r['devCode'];
        _provider = r['provider'] as Map?;
      });
      _startTimer(r['resendIn'] ?? 30);
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(content: Text('New code sent')));
      }
    } on ApiException catch (e) {
      setState(() => _error = e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    return _PopupCard(
      emoji: '🔐',
      title: 'Enter OTP',
      subtitle: 'We sent a $_len-digit code to\n$_phone',
      child: Column(
        children: [
          const _LoginMessage(),
          AnimatedBuilder(
            animation: _shake,
            builder: (_, child) => Transform.translate(
              offset: Offset(sin(_shake.value * pi * 6) * 12 * (1 - _shake.value), 0),
              child: child,
            ),
            child: Stack(
              children: [
                // hidden real input
                Opacity(
                  opacity: 0,
                  child: TextField(
                    controller: _ctrl,
                    focusNode: _focus,
                    keyboardType: TextInputType.number,
                    autofillHints: const [AutofillHints.oneTimeCode],
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(_len)],
                    onChanged: (v) {
                      setState(() {});
                      if (v.length == _len) _verify();
                    },
                  ),
                ),
                GestureDetector(
                  onTap: () => _focus.requestFocus(),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: List.generate(_len, (i) {
                      final ch = i < _ctrl.text.length ? _ctrl.text[i] : '';
                      final active = i == _ctrl.text.length && _focus.hasFocus;
                      return AnimatedContainer(
                        duration: const Duration(milliseconds: 150),
                        width: 42,
                        height: 52,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: Colors.white.withOpacity(ch.isEmpty ? 0.07 : 0.16),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: _error != null
                                ? AppColors.red
                                : active
                                    ? AppColors.gold
                                    : Colors.white24,
                            width: active ? 2.2 : 1.2,
                          ),
                        ),
                        child: Text(ch, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w900)),
                      );
                    }),
                  ),
                ),
              ],
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(_error!, style: const TextStyle(color: AppColors.red, fontWeight: FontWeight.w600)),
          ],
          if (_provider != null) ...[
            const SizedBox(height: 10),
            _ProviderBox(_provider!),
          ],
          if (_devCode != null) ...[
            const SizedBox(height: 10),
            Text('${_provider != null ? 'Test code (SMS not sent)' : 'Dev mode code'}: $_devCode',
                style: const TextStyle(color: AppColors.gold, fontSize: 12)),
          ],
          const SizedBox(height: 20),
          GameButton(
            label: 'VERIFY & PLAY',
            icon: Icons.play_arrow_rounded,
            loading: _loading,
            colors: const [Color(0xFF3BE07F), Color(0xFF1E9E54)],
            onTap: _ctrl.text.length == _len ? _verify : null,
          ),
          const SizedBox(height: 14),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              TextButton(
                onPressed: () => Navigator.of(context).pop('change'),
                child: const Text('Change number', style: TextStyle(color: AppColors.muted)),
              ),
              TextButton(
                onPressed: _resendIn > 0 ? null : _resend,
                child: Text(
                  _resendIn > 0 ? 'Resend in ${_resendIn}s' : 'Resend OTP',
                  style: TextStyle(color: _resendIn > 0 ? AppColors.muted : AppColors.gold, fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// The admin's message for all players. Shows nothing when empty or unreachable.
class _LoginMessage extends StatefulWidget {
  const _LoginMessage();
  @override
  State<_LoginMessage> createState() => _LoginMessageState();
}

class _LoginMessageState extends State<_LoginMessage> {
  String _text = '';

  @override
  void initState() {
    super.initState();
    Api.loginMessage().then((r) {
      if (mounted) setState(() => _text = r['message'] as String? ?? '');
    }).catchError((_) {});
  }

  @override
  Widget build(BuildContext context) {
    if (_text.isEmpty) return const SizedBox.shrink();
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: AppColors.gold.withOpacity(0.12),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.gold.withOpacity(0.6)),
      ),
      child: Text(_text, textAlign: TextAlign.center, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
    );
  }
}

/// OTP_DEBUG only: what Ideamart / mSpace answered when the code was requested.
class _ProviderBox extends StatelessWidget {
  final Map p;
  const _ProviderBox(this.p);

  @override
  Widget build(BuildContext context) {
    final sent = p['sent'] == true;
    final color = sent ? AppColors.green : AppColors.red;
    final platform = p['platform'] == 'mspace' ? 'mSpace' : 'Ideamart';
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: color.withOpacity(0.12),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withOpacity(0.6)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            sent ? '✅ $platform: SMS sent' : '❌ $platform: SMS not sent',
            style: TextStyle(fontWeight: FontWeight.w900, color: color, fontSize: 13),
          ),
          const SizedBox(height: 2),
          Text('${p['statusCode'] ?? '-'}  ${p['statusDetail'] ?? ''}', style: const TextStyle(fontSize: 11)),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------- 3. name (new users)
class _NameDialog extends StatefulWidget {
  const _NameDialog();
  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  final _ctrl = TextEditingController();
  int _avatar = 0;
  bool _loading = false;

  Future<void> _save() async {
    setState(() => _loading = true);
    try {
      final name = _ctrl.text.trim().isEmpty ? 'Player' : _ctrl.text.trim();
      final r = await Api.updateMe(name: name, avatar: _avatar);
      await AuthStore.instance.setUser(Map<String, dynamic>.from(r['user']));
    } catch (_) {}
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return _PopupCard(
      emoji: avatars[_avatar],
      title: 'Welcome!',
      subtitle: 'Pick an avatar and your player name',
      child: Column(
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.center,
            children: List.generate(avatars.length, (i) {
              final sel = i == _avatar;
              return GestureDetector(
                onTap: () => setState(() => _avatar = i),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 150),
                  width: 46,
                  height: 46,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: sel ? AppColors.gold.withOpacity(0.3) : Colors.white10,
                    border: Border.all(color: sel ? AppColors.gold : Colors.transparent, width: 2),
                  ),
                  child: Text(avatars[i], style: const TextStyle(fontSize: 24)),
                ),
              );
            }),
          ),
          const SizedBox(height: 18),
          TextField(
            controller: _ctrl,
            maxLength: 20,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(hintText: 'Your name', counterText: ''),
          ),
          const SizedBox(height: 18),
          GameButton(label: "LET'S PLAY", loading: _loading, onTap: _save),
        ],
      ),
    );
  }
}
