import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'api.dart';

class UserProfile {
  final String id, phone, name;
  final int avatar, coins, wins, losses, gamesPlayed, rating;
  final bool isAdmin;
  UserProfile.fromJson(Map<String, dynamic> j)
      : id = j['id'] ?? '',
        phone = j['phone'] ?? '',
        name = (j['name'] as String?)?.isNotEmpty == true ? j['name'] : 'Player',
        avatar = j['avatar'] ?? 0,
        coins = j['coins'] ?? 0,
        wins = j['wins'] ?? 0,
        losses = j['losses'] ?? 0,
        gamesPlayed = j['gamesPlayed'] ?? 0,
        rating = j['rating'] ?? 1000,
        isAdmin = j['isAdmin'] == true;
  Map<String, dynamic> toJson() => {
        'id': id, 'phone': phone, 'name': name, 'avatar': avatar, 'coins': coins,
        'wins': wins, 'losses': losses, 'gamesPlayed': gamesPlayed, 'rating': rating, 'isAdmin': isAdmin,
      };
}

/// Holds the logged-in user. Saved on device so the OTP popup only shows once.
class AuthStore extends ChangeNotifier {
  AuthStore._();
  static final AuthStore instance = AuthStore._();

  UserProfile? user;
  String? token;
  bool get loggedIn => token != null && user != null;

  Future<void> load() async {
    final sp = await SharedPreferences.getInstance();
    token = sp.getString('token');
    final u = sp.getString('user');
    if (u != null) user = UserProfile.fromJson(jsonDecode(u));
    Api.token = token;
    notifyListeners();
    if (token != null) refresh(); // update coins in background
  }

  Future<void> setSession(String t, Map<String, dynamic> u) async {
    token = t;
    Api.token = t;
    await setUser(u);
  }

  Future<void> setUser(Map<String, dynamic> u) async {
    user = UserProfile.fromJson(u);
    final sp = await SharedPreferences.getInstance();
    if (token != null) await sp.setString('token', token!);
    await sp.setString('user', jsonEncode(user!.toJson()));
    notifyListeners();
  }

  Future<void> refresh() async {
    try {
      final r = await Api.me();
      await setUser(r['user']);
    } on ApiException catch (e) {
      if (e.status == 401) await logout();
    }
  }

  /// Logout button: the server unsubscribes the number at the operator, then this device forgets
  /// the login. Returns the server's answer, or null if it could not be reached.
  Future<Map<String, dynamic>?> signOut() async {
    Map<String, dynamic>? r;
    try {
      r = await Api.logout();
    } catch (_) {}
    await logout();
    return r;
  }

  Future<void> logout() async {
    token = null;
    user = null;
    Api.token = null;
    final sp = await SharedPreferences.getInstance();
    await sp.remove('token');
    await sp.remove('user');
    notifyListeners();
  }
}
