import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import '../config.dart';

class ApiException implements Exception {
  final String message;
  final int status;
  final Map<String, dynamic> data;
  ApiException(this.message, this.status, [this.data = const {}]);
  @override
  String toString() => message;
}

class Api {
  static String? token;

  static Map<String, String> get _headers => {
        'Content-Type': 'application/json',
        if (token != null) 'Authorization': 'Bearer $token',
      };

  static Future<Map<String, dynamic>> _handle(Future<http.Response> f) async {
    http.Response r;
    try {
      r = await f.timeout(const Duration(seconds: 15));
    } catch (_) {
      throw ApiException('Cannot reach server. Check your internet connection.', 0);
    }
    Map<String, dynamic> body = {};
    try {
      body = jsonDecode(r.body) as Map<String, dynamic>;
    } catch (_) {}
    // A redirect or a non-JSON reply is not a success: screens rely on the fields in the body.
    if (r.statusCode >= 300 || body.isEmpty) {
      throw ApiException(body['error']?.toString() ?? 'Something went wrong (${r.statusCode})', r.statusCode, body);
    }
    return body;
  }

  static Future<Map<String, dynamic>> post(String path, Map<String, dynamic> data) =>
      _handle(http.post(Uri.parse('$apiBase$path'), headers: _headers, body: jsonEncode(data)));

  static Future<Map<String, dynamic>> patch(String path, Map<String, dynamic> data) =>
      _handle(http.patch(Uri.parse('$apiBase$path'), headers: _headers, body: jsonEncode(data)));

  static Future<Map<String, dynamic>> get(String path) =>
      _handle(http.get(Uri.parse('$apiBase$path'), headers: _headers));

  // ---- auth ----
  static Future<Map<String, dynamic>> requestOtp(String phone) => post('/api/auth/request-otp', {
        'phone': phone,
        'device': kIsWeb ? 'web' : 'mobile',
        'os': defaultTargetPlatform.name,
      });
  static Future<Map<String, dynamic>> verifyOtp(String phone, String code) =>
      post('/api/auth/verify-otp', {'phone': phone, 'code': code});

  static Future<Map<String, dynamic>> loginMessage() => get('/api/auth/login-message');

  // ---- user ----
  static Future<Map<String, dynamic>> me() => get('/api/users/me');
  static Future<Map<String, dynamic>> logout() => post('/api/users/me/logout', {});
  static Future<Map<String, dynamic>> deleteAccount() =>
      _handle(http.delete(Uri.parse('$apiBase/api/users/me'), headers: _headers));
  static Future<Map<String, dynamic>> updateMe({String? name, int? avatar}) =>
      patch('/api/users/me', {if (name != null) 'name': name, if (avatar != null) 'avatar': avatar});
  static Future<Map<String, dynamic>> singleResult(bool won) => post('/api/users/me/single-result', {'won': won});
  static Future<Map<String, dynamic>> leaderboard() => get('/api/users/leaderboard');

  // ---- admin ----
  static Future<Map<String, dynamic>> adminSettings() => get('/api/admin/settings');
  static Future<Map<String, dynamic>> adminUpdateSettings({bool? otpEnabled, String? loginMessage}) =>
      patch('/api/admin/settings', {
        if (otpEnabled != null) 'otpEnabled': otpEnabled,
        if (loginMessage != null) 'loginMessage': loginMessage,
      });
  static Future<Map<String, dynamic>> adminUsers() => get('/api/admin/users');
  static Future<Map<String, dynamic>> adminAddUser(String phone) => post('/api/admin/users', {'phone': phone});
  static Future<Map<String, dynamic>> adminUnsubscribe(String id) => post('/api/admin/users/$id/unsubscribe', {});
  static Future<Map<String, dynamic>> adminIdeamartTest(String phone) => post('/api/admin/ideamart-test', {'phone': phone});
}
