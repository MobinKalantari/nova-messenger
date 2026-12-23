import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart' as sqflite;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'models.dart';

class ApiException implements Exception {
  final int status;
  final String code;
  final String message;
  ApiException(this.status, this.code, this.message);

  bool get isNetwork => status == 0;
  @override
  String toString() => message;
}

class ApiClient {
  ApiClient._();
  static final ApiClient instance = ApiClient._();

  String baseUrl = defaultServerUrl;
  String? accessToken;
  String? refreshToken;
  String? userId;
  String? deviceId;
  Future<void> Function()? onSessionExpired;
  Future<void> Function(String accessToken, String? refreshToken)? onTokensChanged;
  Future<bool>? _refreshing;

  static const String envServerUrl = String.fromEnvironment('NOVA_SERVER_URL');
  static String get defaultServerUrl {
    const fromEnv = envServerUrl;
    if (fromEnv.isNotEmpty) return fromEnv;
    try {
      if (Platform.isAndroid) return 'http://10.0.2.2:8787';
    } catch (_) {}
    return 'http://127.0.0.1:8787';
  }

  String get apiBase => '$baseUrl/api/v1';
  String get wsEndpoint {
    final u = Uri.parse(baseUrl);
    final scheme = u.scheme == 'https' ? 'wss' : 'ws';
    return '$scheme://${u.host}${u.hasPort ? ':${u.port}' : ''}/ws';
  }

  void setTokens(String? access, String? refresh) {
    accessToken = access;
    refreshToken = refresh;
  }

  Future<bool> _refresh() {
    if (_refreshing != null) return _refreshing!;
    final completer = _doRefresh();
    _refreshing = completer;
    completer.whenComplete(() => _refreshing = null);
    return completer;
  }

  Future<bool> _doRefresh() async {
    final token = refreshToken;
    if (token == null) return false;
    try {
      final res = await http
          .post(
            Uri.parse('$apiBase/auth/refresh'),
            headers: {'content-type': 'application/json'},
            body: jsonEncode({'refreshToken': token}),
          )
          .timeout(const Duration(seconds: 20));
      if (res.statusCode != 200) {
        await onSessionExpired?.call();
        return false;
      }
      final data = jsonDecode(res.body) as Map<String, dynamic>;
      accessToken = data['accessToken'] as String;
      refreshToken = data['refreshToken'] as String;
      await onTokensChanged?.call(accessToken!, refreshToken);
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<Map<String, dynamic>> request(
    String method,
    String path, {
    Map<String, dynamic>? body,
    Map<String, String>? headers,
    bool auth = true,
    bool retry = true,
  }) async {
    final uri = Uri.parse('$apiBase$path');
    Future<http.Response> send() async {
      final req = http.Request(method, uri);
      if (headers != null) req.headers.addAll(headers);
      if (body != null) req.headers['content-type'] = 'application/json';
      if (auth && accessToken != null) req.headers['authorization'] = 'Bearer $accessToken';
      if (body != null) req.body = jsonEncode(body);
      final streamed = await req.send().timeout(const Duration(seconds: 30));
      return http.Response.fromStream(streamed);
    }

    http.Response res;
    try {
      res = await send();
      if (res.statusCode == 401 && auth && retry && refreshToken != null) {
        if (await _refresh()) {
          return await request(method, path, body: body, headers: headers, auth: auth, retry: false);
        }
      }
    } on TimeoutException {
      throw ApiException(0, 'TIMEOUT', 'Connection timed out');
    } on SocketException {
      throw ApiException(0, 'NETWORK_ERROR', 'Cannot reach the server');
    } catch (e) {
      if (e is ApiException) rethrow;
      throw ApiException(0, 'NETWORK_ERROR', 'Cannot reach the server');
    }
    return _parse(res);
  }

  Map<String, dynamic> _parse(http.Response res) {
    Map<String, dynamic> data = {};
    if (res.body.isNotEmpty) {
      try {
        final decoded = jsonDecode(res.body);
        if (decoded is Map<String, dynamic>) data = decoded;
      } catch (_) {}
    }
    if (res.statusCode >= 400) {
      final err = data['error'];
      if (err is Map<String, dynamic>) {
        throw ApiException(res.statusCode, (err['code'] ?? 'ERROR').toString(), (err['message'] ?? 'Request failed').toString());
      }
      throw ApiException(res.statusCode, 'ERROR', 'Request failed (${res.statusCode})');
    }
    return data;
  }

  Future<Map<String, dynamic>> uploadFile({
    required String conversationId,
    required Uint8List bytes,
    required String fileName,
    required String mime,
    bool encrypted = true,
  }) async {
    final uri = Uri.parse('$apiBase/files/upload?conversationId=$conversationId');
    Future<http.Response> send() async {
      final req = http.Request('POST', uri);
      req.headers.addAll({
        'authorization': 'Bearer $accessToken',
        'x-file-name': Uri.encodeComponent(fileName),
        'x-file-mime': mime,
        'x-encrypted': encrypted ? '1' : '0',
        'content-type': 'application/octet-stream',
      });
      req.bodyBytes = bytes;
      final streamed = await req.send().timeout(const Duration(seconds: 120));
      return http.Response.fromStream(streamed);
    }

    try {
      var res = await send();
      if (res.statusCode == 401 && refreshToken != null) {
        if (await _refresh()) res = await send();
      }
      return _parse(res);
    } on ApiException {
      rethrow;
    } catch (_) {
      throw ApiException(0, 'NETWORK_ERROR', 'Upload failed');
    }
  }

  Future<Uint8List> downloadFile(String attachmentId) async {
    final uri = Uri.parse('$apiBase/files/$attachmentId');
    Future<http.Response> send() async {
      final res = await http
          .get(uri, headers: {'authorization': 'Bearer $accessToken'})
          .timeout(const Duration(seconds: 120));
      return res;
    }

    try {
      var res = await send();
      if (res.statusCode == 401 && refreshToken != null) {
        if (await _refresh()) res = await send();
      }
      if (res.statusCode >= 400) {
        Map<String, dynamic> data = {};
        try {
          data = jsonDecode(res.body) as Map<String, dynamic>;
        } catch (_) {}
        final err = data['error'];
        throw ApiException(
          res.statusCode,
          err is Map ? (err['code'] ?? 'ERROR').toString() : 'ERROR',
          err is Map ? (err['message'] ?? 'Download failed').toString() : 'Download failed',
        );
      }
      return res.bodyBytes;
    } on ApiException {
      rethrow;
    } catch (_) {
      throw ApiException(0, 'NETWORK_ERROR', 'Download failed');
    }
  }
}

class WsClient {
  WebSocket? _ws;
  String? _endpoint;
  String? _token;
  Timer? _reconnectTimer;
  Timer? _pingTimer;
  int _attempt = 0;
  bool _manualClose = false;
  bool _everConnected = false;
  bool connected = false;

  void Function(Map<String, dynamic> event)? onEvent;
  void Function(bool connected)? onConnectionChanged;
  void Function()? onReconnected;

  void connect(String endpoint, String token) {
    _endpoint = endpoint;
    _token = token;
    _manualClose = false;
    _attempt = 0;
    _open();
  }

  Future<void> _open() async {
    if (_manualClose || _endpoint == null || _token == null) return;
    try {
      final ws = await WebSocket.connect('$_endpoint?token=${Uri.encodeQueryComponent(_token!)}')
          .timeout(const Duration(seconds: 15));
      if (_manualClose) {
        ws.close();
        return;
      }
      _ws = ws;
      connected = true;
      _attempt = 0;
      onConnectionChanged?.call(true);
      if (_everConnected) onReconnected?.call();
      _everConnected = true;
      ws.listen(
        (data) {
          try {
            final event = jsonDecode(data as String);
            if (event is Map<String, dynamic>) onEvent?.call(event);
          } catch (_) {}
        },
        onDone: _onDisconnected,
        onError: (_) => _onDisconnected(),
        cancelOnError: true,
      );
      _pingTimer?.cancel();
      _pingTimer = Timer.periodic(const Duration(seconds: 25), (_) {
        send({'type': 'ping'});
      });
    } catch (_) {
      _scheduleReconnect();
    }
  }

  void _onDisconnected() {
    if (!connected && _reconnectTimer != null) return;
    connected = false;
    _pingTimer?.cancel();
    _ws = null;
    onConnectionChanged?.call(false);
    _scheduleReconnect();
  }

  void _scheduleReconnect() {
    if (_manualClose) return;
    _reconnectTimer?.cancel();
    final seconds = [1, 2, 4, 8, 15][_attempt.clamp(0, 4)];
    _attempt += 1;
    _reconnectTimer = Timer(Duration(seconds: seconds), _open);
  }

  void send(Map<String, dynamic> event) {
    final ws = _ws;
    if (ws == null) return;
    try {
      ws.add(jsonEncode(event));
    } catch (_) {}
  }

  void updateToken(String token) {
    _token = token;
  }

  void disconnect() {
    _manualClose = true;
    _reconnectTimer?.cancel();
    _pingTimer?.cancel();
    connected = false;
    try {
      _ws?.close();
    } catch (_) {}
    _ws = null;
  }
}

class LocalDb {
  LocalDb._();
  static final LocalDb instance = LocalDb._();
  Database? _db;

  Future<Database> get db async {
    if (_db != null) return _db!;
    Database db;
    if (Platform.isWindows || Platform.isLinux) {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      final dir = await getApplicationSupportDirectory();
      db = await databaseFactory.openDatabase(
        p.join(dir.path, 'nova.db'),
        options: OpenDatabaseOptions(version: 1, onCreate: _onCreate),
      );
    } else {
      final dir = await sqflite.getDatabasesPath();
      db = await sqflite.openDatabase(p.join(dir, 'nova.db'), version: 1, onCreate: _onCreate);
    }
    _db = db;
    return db;
  }

  Future<void> _onCreate(Database db, int version) async {
    await db.execute('CREATE TABLE kv (key TEXT PRIMARY KEY, value TEXT)');
    await db.execute('CREATE TABLE conversations (id TEXT PRIMARY KEY, data TEXT NOT NULL, updated_at INTEGER NOT NULL)');
    await db.execute(
        'CREATE TABLE messages (id TEXT PRIMARY KEY, conversation_id TEXT NOT NULL, data TEXT NOT NULL, created_at INTEGER NOT NULL)');
    await db.execute('CREATE INDEX idx_messages_conv ON messages (conversation_id, created_at)');
    await db.execute(
        'CREATE TABLE outbox (client_msg_id TEXT PRIMARY KEY, conversation_id TEXT NOT NULL, payload TEXT NOT NULL, local_message TEXT NOT NULL, created_at INTEGER NOT NULL, attempts INTEGER NOT NULL DEFAULT 0)');
    await db.execute('CREATE TABLE notifications (id TEXT PRIMARY KEY, data TEXT NOT NULL, created_at INTEGER NOT NULL)');
  }

  Future<String?> getValue(String key) async {
    final rows = await (await db).query('kv', where: 'key = ?', whereArgs: [key]);
    return rows.isEmpty ? null : rows.first['value'] as String?;
  }

  Future<void> setValue(String key, String value) async {
    await (await db).insert('kv', {'key': key, 'value': value}, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> saveConversation(Conversation c) async {
    await (await db).insert(
      'conversations',
      {'id': c.id, 'data': jsonEncode(c.toJson()), 'updated_at': DateTime.now().millisecondsSinceEpoch},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<List<Conversation>> loadConversations() async {
    final rows = await (await db).query('conversations', orderBy: 'updated_at DESC');
    final list = <Conversation>[];
    for (final r in rows) {
      try {
        list.add(Conversation.fromJson(jsonDecode(r['data'] as String) as Map<String, dynamic>));
      } catch (_) {}
    }
    return list;
  }

  Future<void> deleteConversation(String id) async {
    await (await db).delete('conversations', where: 'id = ?', whereArgs: [id]);
    await (await db).delete('messages', where: 'conversation_id = ?', whereArgs: [id]);
  }

  Future<void> saveMessage(Message m) async {
    await (await db).insert(
      'messages',
      {'id': m.id, 'conversation_id': m.conversationId, 'data': jsonEncode(m.toJson()), 'created_at': m.createdAt},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> saveMessages(List<Message> messages) async {
    final d = await db;
    final batch = d.batch();
    for (final m in messages) {
      batch.insert(
        'messages',
        {'id': m.id, 'conversation_id': m.conversationId, 'data': jsonEncode(m.toJson()), 'created_at': m.createdAt},
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
    await batch.commit(noResult: true);
  }

  Future<List<Message>> loadMessages(String conversationId, {int limit = 300}) async {
    final rows = await (await db).query(
      'messages',
      where: 'conversation_id = ?',
      whereArgs: [conversationId],
      orderBy: 'created_at DESC',
      limit: limit,
    );
    final list = <Message>[];
    for (final r in rows) {
      try {
        list.add(Message.fromJson(jsonDecode(r['data'] as String) as Map<String, dynamic>));
      } catch (_) {}
    }
    return list.reversed.toList();
  }

  Future<void> deleteMessage(String id) async {
    await (await db).delete('messages', where: 'id = ?', whereArgs: [id]);
  }

  Future<void> clearMessages(String conversationId) async {
    await (await db).delete('messages', where: 'conversation_id = ?', whereArgs: [conversationId]);
  }

  Future<void> enqueueOutbox(String clientMsgId, String conversationId, Map<String, dynamic> payload, Message localMessage) async {
    await (await db).insert(
      'outbox',
      {
        'client_msg_id': clientMsgId,
        'conversation_id': conversationId,
        'payload': jsonEncode(payload),
        'local_message': jsonEncode(localMessage.toJson()),
        'created_at': DateTime.now().millisecondsSinceEpoch,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> updateOutboxLocal(String clientMsgId, Message localMessage) async {
    await (await db).update(
      'outbox',
      {'local_message': jsonEncode(localMessage.toJson())},
      where: 'client_msg_id = ?',
      whereArgs: [clientMsgId],
    );
  }

  Future<List<Map<String, dynamic>>> loadOutbox() async {
    final rows = await (await db).query('outbox', orderBy: 'created_at ASC');
    return rows.map((r) => Map<String, dynamic>.from(r)).toList();
  }

  Future<void> updateOutboxAttempt(String clientMsgId, int attempts) async {
    await (await db).update('outbox', {'attempts': attempts}, where: 'client_msg_id = ?', whereArgs: [clientMsgId]);
  }

  Future<void> removeOutbox(String clientMsgId) async {
    await (await db).delete('outbox', where: 'client_msg_id = ?', whereArgs: [clientMsgId]);
  }

  Future<void> addNotification(AppNotification n) async {
    await (await db).insert(
      'notifications',
      {'id': n.id, 'data': jsonEncode(n.toJson()), 'created_at': n.createdAt},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<List<AppNotification>> loadNotifications() async {
    final rows = await (await db).query('notifications', orderBy: 'created_at DESC', limit: 100);
    final list = <AppNotification>[];
    for (final r in rows) {
      try {
        list.add(AppNotification.fromJson(jsonDecode(r['data'] as String) as Map<String, dynamic>));
      } catch (_) {}
    }
    return list;
  }

  Future<void> clearNotifications() async {
    await (await db).delete('notifications');
  }

  Future<void> clearUserData() async {
    final d = await db;
    await d.delete('conversations');
    await d.delete('messages');
    await d.delete('outbox');
    await d.delete('notifications');
  }
}
