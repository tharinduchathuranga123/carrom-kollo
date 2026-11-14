import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../config.dart';
import '../services/api.dart';
import '../theme.dart';

/// Admin only: switch the OTP popup on/off for every player, 
/// send a real Ideamart test SMS, see all registered phone
/// numbers and add a number by hand.
class AdminSettingsScreen extends StatefulWidget {
  const AdminSettingsScreen({super.key});
  @override
  State<AdminSettingsScreen> createState() => _AdminSettingsScreenState();
}

class _AdminSettingsScreenState extends State<AdminSettingsScreen> {
  final _phone = TextEditingController();
  final _loginMessage = TextEditingController();
  bool _messageLoaded = false, _savingMessage = false;
  final _smsPhone = TextEditingController();
  bool? _otpEnabled;
  bool _onlineOnly = false;
  bool _saving = false, _adding = false, _sending = false;
  Map<String, dynamic>? _smsResult;
  List<Map<String, dynamic>>? _users;
  String? _error, _addError;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _phone.dispose();
    _loginMessage.dispose();
    _smsPhone.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final r = await Future.wait([Api.adminSettings(), Api.adminUsers()]);
      if (!mounted) return;
      setState(() {
        _applySettings(r[0]['settings']);
        // first load only, so a refresh never overwrites text being typed
        if (!_messageLoaded) _loginMessage.text = r[0]['settings']['loginMessage'] as String? ?? '';
        _messageLoaded = true;
        _users = (r[1]['users'] as List).map((e) => Map<String, dynamic>.from(e as Map)).toList();
        _error = null;
      });
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  void _applySettings(dynamic s) {
    _otpEnabled = s['otpEnabled'] as bool;
  }

  static String? _toPhone(String text) {
    final digits = text.replaceAll(RegExp(r'\D'), '');
    if (digits.length < 9) return null;
    return '+94${digits.startsWith('0') ? digits.substring(1) : digits}';
  }

  Future<void> _sendTestSms() async {
    final phone = _toPhone(_smsPhone.text);
    if (phone == null) {
      return setState(() => _smsResult = {'ok': false, 'message': 'Enter a valid mobile number'});
    }
    setState(() {
      _sending = true;
      _smsResult = null;
    });
    try {
      final r = await Api.adminIdeamartTest(phone);
      if (mounted) setState(() => _smsResult = r);
    } on ApiException catch (e) {
      if (mounted) setState(() => _smsResult = {'ok': false, 'message': e.message});
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _unsubscribe(Map<String, dynamic> u) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.card,
        title: const Text('Unsubscribe?'),
        content: Text('Unsubscribe ${u['phone']} from this app at the operator?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Unsubscribe', style: TextStyle(color: AppColors.red)),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    String message;
    try {
      await Api.adminUnsubscribe(u['id'] as String);
      message = '${u['phone']} unsubscribed';
    } on ApiException catch (e) {
      message = e.message;
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _saveMessage() async {
    setState(() => _savingMessage = true);
    String result;
    try {
      final r = await Api.adminUpdateSettings(loginMessage: _loginMessage.text);
      if (!mounted) return;
      _loginMessage.text = r['settings']['loginMessage'] as String? ?? '';
      result = _loginMessage.text.isEmpty ? 'Message removed' : 'Message saved';
    } on ApiException catch (e) {
      result = e.message;
    }
    if (!mounted) return;
    setState(() => _savingMessage = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(result)));
  }

  Future<void> _toggleOtp(bool v) async {
    final before = _otpEnabled;
    setState(() {
      _otpEnabled = v;
      _saving = true;
    });
    try {
      final r = await Api.adminUpdateSettings(otpEnabled: v);
      if (mounted) setState(() => _applySettings(r['settings']));
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _otpEnabled = before);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _add() async {
    final digits = _phone.text.replaceAll(RegExp(r'\D'), '');
    if (digits.length < 9) {
      setState(() => _addError = 'Enter a valid mobile number');
      return;
    }
    setState(() {
      _adding = true;
      _addError = null;
    });
    try {
      final r = await Api.adminAddUser('+94${digits.startsWith('0') ? digits.substring(1) : digits}');
      if (!mounted) return;
      _phone.clear();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(r['isNew'] == true ? 'Number added' : 'Number is already in the list')),
      );
      await _load();
    } on ApiException catch (e) {
      if (mounted) setState(() => _addError = e.message);
    } finally {
      if (mounted) setState(() => _adding = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Container(
        decoration: const BoxDecoration(gradient: appGradient),
        child: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 4, 8, 0),
                child: Row(
                  children: [
                    IconButton(icon: const Icon(Icons.arrow_back_ios_new_rounded), onPressed: () => Navigator.pop(context)),
                    const Text('Admin Settings', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900)),
                    const Spacer(),
                    IconButton(icon: const Icon(Icons.refresh_rounded), onPressed: _load),
                  ],
                ),
              ),
              Expanded(child: _body()),
            ],
          ),
        ),
      ),
    );
  }

  Widget _body() {
    if (_error != null) {
      return Center(child: Text(_error!, style: const TextStyle(color: AppColors.red)));
    }
    if (_otpEnabled == null || _users == null) return const Center(child: CircularProgressIndicator());
    final all = _users!;
    final online = all.where((u) => u['loggedIn'] == true).length;
    final users = _onlineOnly ? all.where((u) => u['loggedIn'] == true).toList() : all;
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          _card(
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: _otpEnabled!,
              onChanged: _saving ? null : _toggleOtp,
              activeColor: AppColors.gold,
              title: const Text('OTP verification', style: TextStyle(fontWeight: FontWeight.w800)),
              subtitle: Text(
                _otpEnabled!
                    ? 'ON: every player verifies their number with an OTP'
                    : 'OFF: no OTP; players only enter their mobile number (admins still use OTP)',
                style: const TextStyle(color: AppColors.muted, fontSize: 12),
              ),
            ),
          ),
          const SizedBox(height: 14),
          _card(Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Login screen message', style: TextStyle(fontWeight: FontWeight.w800)),
              const Text('Every player sees this on the mobile number and OTP screens. Leave empty to hide it.',
                  style: TextStyle(color: AppColors.muted, fontSize: 12)),
              const SizedBox(height: 8),
              TextField(
                controller: _loginMessage,
                maxLength: 200,
                minLines: 1,
                maxLines: 3,
                decoration: const InputDecoration(isDense: true, hintText: 'Type a message for all players'),
              ),
              const SizedBox(height: 8),
              GameButton(label: 'SAVE MESSAGE', height: 46, loading: _savingMessage, onTap: _saveMessage),
            ],
          )),
          const SizedBox(height: 14),
          _card(Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Add a number', style: TextStyle(fontWeight: FontWeight.w800)),
              const SizedBox(height: 8),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: TextField(
                      controller: _phone,
                      keyboardType: TextInputType.phone,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(10)],
                      onSubmitted: (_) => _add(),
                      decoration: InputDecoration(isDense: true, hintText: '07X XXX XXXX', errorText: _addError),
                    ),
                  ),
                  const SizedBox(width: 10),
                  SizedBox(
                    width: 96,
                    child: GameButton(label: 'ADD', height: 46, loading: _adding, onTap: _add),
                  ),
                ],
              ),
            ],
          )),
          const SizedBox(height: 14),
          _card(Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Ideamart SMS test', style: TextStyle(fontWeight: FontWeight.w800)),
              const Text("Sends a real OTP SMS through Ideamart / mSpace and shows the operator's answer.",
                  style: TextStyle(color: AppColors.muted, fontSize: 12)),
              const SizedBox(height: 8),
              _inputRow(_smsPhone, 'SEND', _sending, _sendTestSms),
              if (_smsResult != null) ...[
                const SizedBox(height: 10),
                _smsResultBox(_smsResult!),
              ],
            ],
          )),
          const SizedBox(height: 18),
          Text('Players (${all.length})  •  Logged in now: $online',
              style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16)),
          const SizedBox(height: 6),
          Align(
            alignment: Alignment.centerLeft,
            child: FilterChip(
              label: const Text('Logged in only'),
              selected: _onlineOnly,
              onSelected: (v) => setState(() => _onlineOnly = v),
            ),
          ),
          const SizedBox(height: 6),
          const SizedBox(height: 8),
          if (users.isEmpty) const Text('No players yet', style: TextStyle(color: AppColors.muted)),
          for (final u in users) _userTile(u),
        ],
      ),
    );
  }

  Widget _userTile(Map<String, dynamic> u) {
    final name = (u['name'] as String?)?.isNotEmpty == true ? u['name'] as String : 'No name yet';
    final created = DateTime.tryParse(u['createdAt']?.toString() ?? '')?.toLocal();
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.white.withOpacity(0.06),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white12),
      ),
      child: Row(
        children: [
          CircleAvatar(
            radius: 18,
            backgroundColor: Colors.white12,
            child: Text(avatars[(u['avatar'] as int? ?? 0) % avatars.length], style: const TextStyle(fontSize: 18)),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(u['phone'] as String? ?? '', style: const TextStyle(fontWeight: FontWeight.w800, letterSpacing: 0.5)),
                Text(
                  '$name${created != null ? '  •  ${created.year}-${_two(created.month)}-${_two(created.day)}' : ''}',
                  style: const TextStyle(color: AppColors.muted, fontSize: 12),
                ),
                const SizedBox(height: 4),
                Wrap(spacing: 6, runSpacing: 4, children: [
                  _badge(u['loggedIn'] == true ? 'LOGGED IN' : 'LOGGED OUT',
                      u['loggedIn'] == true ? AppColors.green : AppColors.muted),
                  if (u['subscribed'] == true) _badge('SUBSCRIBED', AppColors.gold),
                ]),
              ],
            ),
          ),
          if (u['isAdmin'] == true)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(color: AppColors.gold.withOpacity(0.2), borderRadius: BorderRadius.circular(8)),
              child: const Text('ADMIN', style: TextStyle(color: AppColors.gold, fontSize: 11, fontWeight: FontWeight.w900)),
            ),
          TextButton(
            onPressed: () => _unsubscribe(u),
            child: const Text('Unsubscribe', style: TextStyle(color: AppColors.red, fontSize: 12)),
          ),
        ],
      ),
    );
  }

  Widget _inputRow(TextEditingController c, String label, bool loading, VoidCallback onTap, {String? error}) => Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: TextField(
              controller: c,
              keyboardType: TextInputType.phone,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(10)],
              onSubmitted: (_) => onTap(),
              decoration: InputDecoration(isDense: true, hintText: '07X XXX XXXX', errorText: error),
            ),
          ),
          const SizedBox(width: 10),
          SizedBox(width: 96, child: GameButton(label: label, height: 46, loading: loading, onTap: onTap)),
        ],
      );

  Widget _smsResultBox(Map<String, dynamic> r) {
    final ok = r['ok'] == true;
    final color = ok ? AppColors.green : AppColors.red;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withOpacity(0.12),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withOpacity(0.6)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(ok ? '✅ SMS sent' : '❌ SMS not sent', style: TextStyle(fontWeight: FontWeight.w900, color: color)),
          const SizedBox(height: 4),
          if (r['platform'] != null)
            Text('${r['platform']} • ${r['appId']}${r['statusCode'] != null ? ' • ${r['statusCode']}' : ''}',
                style: const TextStyle(color: AppColors.muted, fontSize: 12)),
          Text(r['message']?.toString() ?? '', style: const TextStyle(fontSize: 13)),
          if (r['hint'] != null) ...[
            const SizedBox(height: 4),
            Text('Fix: ${r['hint']}', style: const TextStyle(color: AppColors.gold, fontSize: 12, fontWeight: FontWeight.w700)),
          ],
        ],
      ),
    );
  }

  Widget _badge(String text, Color color) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(color: color.withOpacity(0.18), borderRadius: BorderRadius.circular(6)),
        child: Text(text, style: TextStyle(color: color, fontSize: 10, fontWeight: FontWeight.w900)),
      );

  static String _two(int n) => n.toString().padLeft(2, '0');

  Widget _card(Widget child) => Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: AppColors.card,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: Colors.white12),
        ),
        child: child,
      );
}
