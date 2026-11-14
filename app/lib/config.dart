/// Backend URL.
/// - Android emulator -> http://10.0.2.2:4000 (default)
/// - Real phone on same Wi-Fi -> http://<your-PC-IP>:4000
/// - Production -> https://your-domain.com
/// Override at build time:  flutter run --dart-define=API_URL=http://192.168.1.10:4000
const String apiBase = String.fromEnvironment('API_URL', defaultValue: 'http://10.0.2.2:4000');

const String privacyUrl = '$apiBase/privacy';

const List<String> avatars = ['😎', '🦁', '🐯', '🦊', '🐼', '🐸', '🐵', '🦄', '🐲', '🤖', '👑', '🎯'];
