import 'dart:async';
import 'package:socket_io_client/socket_io_client.dart' as io;
import '../config.dart';
import 'auth_store.dart';

/// Thin wrapper over socket.io for online matches.
class SocketService {
  SocketService._();
  static final SocketService instance = SocketService._();

  io.Socket? socket;

  Future<io.Socket> connect() async {
    if (socket != null && socket!.connected) return socket!;
    socket?.dispose();
    final s = io.io(
      apiBase,
      io.OptionBuilder()
          .setTransports(['websocket'])
          .setAuth({'token': AuthStore.instance.token})
          .disableAutoConnect()
          .enableReconnection()
          .build(),
    );
    socket = s;
    final c = Completer<io.Socket>();
    s.onConnect((_) {
      if (!c.isCompleted) c.complete(s);
    });
    s.onConnectError((e) {
      if (!c.isCompleted) c.completeError('Could not connect to game server');
    });
    s.connect();
    return c.future.timeout(const Duration(seconds: 12), onTimeout: () => throw 'Connection timed out');
  }

  /// emit with acknowledgement
  Future<Map<String, dynamic>> request(String event, [Map<String, dynamic>? data]) {
    final c = Completer<Map<String, dynamic>>();
    socket!.emitWithAck(event, data ?? {}, ack: (res) {
      c.complete(Map<String, dynamic>.from(res as Map));
    });
    return c.future.timeout(const Duration(seconds: 10), onTimeout: () => {'error': 'Server did not respond'});
  }

  void emit(String event, [dynamic data]) => socket?.emit(event, data ?? {});

  void off(String event) => socket?.off(event);

  void disconnect() {
    socket?.dispose();
    socket = null;
  }
}
