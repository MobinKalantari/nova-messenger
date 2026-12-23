import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:crypto/crypto.dart' as nova_crypto;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'core.dart';
import 'data.dart';
import 'models.dart';
import 'security.dart';

final WsClient appWs = WsClient();
const FlutterSecureStorage secureStore = FlutterSecureStorage();

String guessMime(String fileName) {
  final ext = fileName.split('.').last.toLowerCase();
  const map = {
    'jpg': 'image/jpeg',
    'jpeg': 'image/jpeg',
    'png': 'image/png',
    'gif': 'image/gif',
    'webp': 'image/webp',
    'heic': 'image/heic',
    'mp4': 'video/mp4',
    'webm': 'video/webm',
    'mov': 'video/quicktime',
    'mkv': 'video/x-matroska',
    'mp3': 'audio/mpeg',
    'ogg': 'audio/ogg',
    'm4a': 'audio/mp4',
    'wav': 'audio/wav',
    'aac': 'audio/aac',
    'pdf': 'application/pdf',
    'zip': 'application/zip',
    'txt': 'text/plain',
    'doc': 'application/msword',
    'docx': 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
    'xls': 'application/vnd.ms-excel',
    'xlsx': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    'ppt': 'application/vnd.ms-powerpoint',
    'pptx': 'application/vnd.openxmlformats-officedocument.presentationml.presentation',
  };
  return map[ext] ?? 'application/octet-stream';
}

String kindForMime(String mime) {
  if (mime.startsWith('image/')) return 'image';
  if (mime.startsWith('video/')) return 'video';
  if (mime.startsWith('audio/')) return 'audio';
  return 'file';
}

// ---------------------------------------------------------------------------
// Settings
// ---------------------------------------------------------------------------

class AppSettings {
  final bool fa;
  final bool dark;
  final bool systemTheme;
  final double fontScale;
  final String serverUrl;
  final bool notificationPreview;

  const AppSettings({
    this.fa = true,
    this.dark = true,
    this.systemTheme = false,
    this.fontScale = 1.0,
    this.serverUrl = '',
    this.notificationPreview = true,
  });

  NovaStrings get s => NovaStrings(fa);

  AppSettings copyWith({
    bool? fa,
    bool? dark,
    bool? systemTheme,
    double? fontScale,
    String? serverUrl,
    bool? notificationPreview,
  }) =>
      AppSettings(
        fa: fa ?? this.fa,
        dark: dark ?? this.dark,
        systemTheme: systemTheme ?? this.systemTheme,
        fontScale: fontScale ?? this.fontScale,
        serverUrl: serverUrl ?? this.serverUrl,
        notificationPreview: notificationPreview ?? this.notificationPreview,
      );

  Map<String, dynamic> toJson() => {
        'fa': fa,
        'dark': dark,
        'systemTheme': systemTheme,
        'fontScale': fontScale,
        'serverUrl': serverUrl,
        'notificationPreview': notificationPreview,
      };

  factory AppSettings.fromJson(Map<String, dynamic> j) => AppSettings(
        fa: j['fa'] != false,
        dark: j['dark'] != false,
        systemTheme: j['systemTheme'] == true,
        fontScale: (j['fontScale'] as num?)?.toDouble() ?? 1.0,
        serverUrl: (j['serverUrl'] ?? '') as String,
        notificationPreview: j['notificationPreview'] != false,
      );
}

class SettingsController extends Notifier<AppSettings> {
  @override
  AppSettings build() {
    unawaited(_load());
    return const AppSettings();
  }

  Future<void> _load() async {
    try {
      final raw = await LocalDb.instance.getValue('settings');
      if (raw != null) {
        final loaded = AppSettings.fromJson(jsonDecode(raw) as Map<String, dynamic>);
        state = loaded;
        // A build-time URL (NOVA_SERVER_URL) always wins over a saved override,
        // so an old cached address can never break the connection.
        if (ApiClient.envServerUrl.isEmpty && loaded.serverUrl.isNotEmpty) {
          ApiClient.instance.baseUrl = loaded.serverUrl;
        } else if (loaded.serverUrl.isNotEmpty) {
          state = loaded.copyWith(serverUrl: '');
          unawaited(LocalDb.instance.setValue('settings', jsonEncode(state.toJson())));
        }
      }
    } catch (_) {}
  }

  Future<void> update(AppSettings Function(AppSettings) fn) async {
    state = fn(state);
    await LocalDb.instance.setValue('settings', jsonEncode(state.toJson()));
    if (ApiClient.envServerUrl.isEmpty && state.serverUrl.isNotEmpty) {
      ApiClient.instance.baseUrl = state.serverUrl;
    }
    if (ApiClient.instance.accessToken != null) {
      unawaited(_syncToServer());
    }
  }

  Future<void> _syncToServer() async {
    try {
      await ApiClient.instance.request('PATCH', '/me/settings', body: {
        'theme': state.systemTheme ? 'system' : (state.dark ? 'dark' : 'light'),
        'language': state.fa ? 'fa' : 'en',
        'fontScale': state.fontScale,
        'notificationPreview': state.notificationPreview,
      });
    } catch (_) {}
  }

  void applyServerSettings(Map<String, dynamic>? settings) {
    if (settings == null) return;
    final theme = settings['theme'];
    final language = settings['language'];
    final fs = (settings['fontScale'] as num?)?.toDouble();
    update((s) => s.copyWith(
          systemTheme: theme == 'system' ? true : (theme == 'dark' || theme == 'light' ? false : s.systemTheme),
          dark: theme == 'dark' ? true : (theme == 'light' ? false : s.dark),
          fa: language == 'fa' ? true : (language == 'en' ? false : s.fa),
          fontScale: fs,
          notificationPreview: settings['notificationPreview'] is bool ? settings['notificationPreview'] as bool : s.notificationPreview,
        ));
  }
}

final settingsProvider = NotifierProvider<SettingsController, AppSettings>(SettingsController.new);

// ---------------------------------------------------------------------------
// Auth
// ---------------------------------------------------------------------------

class AuthState {
  final bool initialized;
  final bool busy;
  final bool signedIn;
  final bool offline;
  final bool needsVerification;
  final String? pendingEmail;
  final User? user;

  const AuthState({
    this.initialized = false,
    this.busy = false,
    this.signedIn = false,
    this.offline = false,
    this.needsVerification = false,
    this.pendingEmail,
    this.user,
  });

  AuthState copyWith({
    bool? initialized,
    bool? busy,
    bool? signedIn,
    bool? offline,
    bool? needsVerification,
    String? pendingEmail,
    User? user,
  }) =>
      AuthState(
        initialized: initialized ?? this.initialized,
        busy: busy ?? this.busy,
        signedIn: signedIn ?? this.signedIn,
        offline: offline ?? this.offline,
        needsVerification: needsVerification ?? this.needsVerification,
        pendingEmail: pendingEmail ?? this.pendingEmail,
        user: user ?? this.user,
      );
}

class AuthController extends Notifier<AuthState> {
  bool _bootstrapped = false;

  @override
  AuthState build() {
    if (!_bootstrapped) {
      _bootstrapped = true;
      unawaited(_bootstrap());
    }
    return const AuthState();
  }

  ApiClient get _api => ApiClient.instance;

  Future<void> _bootstrap() async {
    final local = LocalDb.instance;
    // The server address is fixed at build time (NOVA_SERVER_URL) for production builds.
    _api.baseUrl = ApiClient.defaultServerUrl;
    _api.onSessionExpired = _handleSessionExpired;
    _api.onTokensChanged = (access, refresh) async {
      await secureStore.write(key: 'nova_access', value: access);
      if (refresh != null) await secureStore.write(key: 'nova_refresh', value: refresh);
    };
    final access = await secureStore.read(key: 'nova_access');
    final refresh = await secureStore.read(key: 'nova_refresh');
    if (access == null || refresh == null) {
      state = const AuthState(initialized: true);
      return;
    }
    _api.setTokens(access, refresh);
    try {
      final res = await _api.request('GET', '/me');
      final user = User.fromJson(res['user'] as Map<String, dynamic>);
      _api.userId = user.id;
      _api.deviceId = res['deviceId'] as String?;
      await local.setValue('current_user', jsonEncode(user.toJson()));
      ref.read(settingsProvider.notifier).applyServerSettings(res['settings'] as Map<String, dynamic>?);
      await _setupCrypto();
      state = AuthState(initialized: true, signedIn: true, user: user);
      unawaited(ref.read(chatProvider.notifier).onSignedIn());
    } on ApiException catch (e) {
      if (e.isNetwork) {
        final cachedRaw = await local.getValue('current_user');
        if (cachedRaw != null) {
          final user = User.fromJson(jsonDecode(cachedRaw) as Map<String, dynamic>);
          _api.userId = user.id;
          state = AuthState(initialized: true, signedIn: true, offline: true, user: user);
          unawaited(ref.read(chatProvider.notifier).onSignedIn());
        } else {
          _api.setTokens(null, null);
          state = const AuthState(initialized: true);
        }
      } else {
        _api.setTokens(null, null);
        state = const AuthState(initialized: true);
      }
    } catch (_) {
      _api.setTokens(null, null);
      state = const AuthState(initialized: true);
    }
  }

  Future<void> _setupCrypto() async {
    try {
      await CryptoService.instance.init();
      final deviceId = _api.deviceId;
      if (deviceId != null) {
        await _api.request('PUT', '/me/devices/$deviceId/keys', body: CryptoService.instance.publicKeyBundle());
      }
    } catch (_) {
      // Key upload is retried on next sign-in. Local chats still work offline.
    }
  }

  Future<void> _handleSessionExpired() async {
    await _clearSession();
  }

  Future<void> _clearSession() async {
    appWs.disconnect();
    await secureStore.delete(key: 'nova_access');
    await secureStore.delete(key: 'nova_refresh');
    _api.setTokens(null, null);
    _api.userId = null;
    _api.deviceId = null;
    await LocalDb.instance.setValue('current_user', '');
    ref.read(chatProvider.notifier).reset();
    ref.read(callProvider.notifier).reset();
    state = const AuthState(initialized: true);
  }

  Future<void> _finishLogin(Map<String, dynamic> data) async {
    final user = User.fromJson(data['user'] as Map<String, dynamic>);
    _api.setTokens(data['accessToken'] as String, data['refreshToken'] as String);
    _api.userId = user.id;
    _api.deviceId = data['deviceId'] as String?;
    if (data['deviceId'] != null) {
      await LocalDb.instance.setValue('device_id', data['deviceId'] as String);
    }
    await secureStore.write(key: 'nova_access', value: _api.accessToken!);
    await secureStore.write(key: 'nova_refresh', value: _api.refreshToken!);
    await LocalDb.instance.setValue('current_user', jsonEncode(user.toJson()));
    ref.read(settingsProvider.notifier).applyServerSettings(data['settings'] as Map<String, dynamic>?);
    await _setupCrypto();
    state = AuthState(initialized: true, signedIn: true, user: user);
    appWs.updateToken(_api.accessToken!);
    unawaited(ref.read(chatProvider.notifier).onSignedIn());
  }

  Future<void> login(String login, String password) async {
    state = state.copyWith(busy: true);
    try {
      final data = await _api.request('POST', '/auth/login', auth: false, body: {
        'login': login,
        'password': password,
        'device': {'name': _deviceName(), 'platform': Platform.operatingSystem},
      });
      await _finishLogin(data);
    } finally {
      state = state.copyWith(busy: false);
    }
  }

  Future<String?> register(String email, String username, String password, String displayName) async {
    state = state.copyWith(busy: true);
    try {
      final data = await _api.request('POST', '/auth/register', auth: false, body: {
        'email': email,
        'username': username,
        'password': password,
        'displayName': displayName,
      });
      if (data['verificationRequired'] == false) {
        // Email delivery is not configured on this server, so the account is verified immediately.
        await login(email, password);
        state = state.copyWith(needsVerification: false);
        return null;
      }
      state = state.copyWith(needsVerification: true, pendingEmail: email);
      final devCode = data['devCode'] as String?;
      if (devCode != null) {
        await LocalDb.instance.setValue('last_dev_code', devCode);
      }
      return devCode;
    } finally {
      state = state.copyWith(busy: false);
    }
  }

  Future<void> verifyEmail(String email, String code) async {
    state = state.copyWith(busy: true);
    try {
      await _api.request('POST', '/auth/verify-email', auth: false, body: {'email': email, 'code': code});
      state = state.copyWith(needsVerification: false);
    } finally {
      state = state.copyWith(busy: false);
    }
  }

  Future<String?> resendCode(String email, String purpose) async {
    final data = await _api.request('POST', '/auth/resend-code', auth: false, body: {'email': email, 'purpose': purpose});
    return data['devCode'] as String?;
  }

  void clearVerificationPending() {
    state = state.copyWith(needsVerification: false);
  }

  Future<String?> forgotPassword(String email) async {
    final data = await _api.request('POST', '/auth/forgot-password', auth: false, body: {'email': email});
    return data['devCode'] as String?;
  }

  Future<void> resetPassword(String email, String code, String newPassword) async {
    await _api.request('POST', '/auth/reset-password', auth: false, body: {
      'email': email,
      'code': code,
      'newPassword': newPassword,
    });
  }

  Future<void> logout() async {
    try {
      await _api.request('POST', '/auth/logout');
    } catch (_) {}
    await LocalDb.instance.clearUserData();
    await _clearSession();
  }

  Future<void> updateProfile({String? displayName, String? bio, String? username}) async {
    final data = await _api.request('PATCH', '/me', body: {
      if (displayName != null) 'displayName': displayName,
      if (bio != null) 'bio': bio,
      if (username != null) 'username': username,
    });
    final user = User.fromJson(data['user'] as Map<String, dynamic>);
    await LocalDb.instance.setValue('current_user', jsonEncode(user.toJson()));
    state = state.copyWith(user: user);
  }

  Future<void> updateStatus(String customStatus, String customStatusEmoji) async {
    final data = await _api.request('PATCH', '/me/status', body: {
      'customStatus': customStatus,
      'customStatusEmoji': customStatusEmoji,
    });
    final user = User.fromJson(data['user'] as Map<String, dynamic>);
    await LocalDb.instance.setValue('current_user', jsonEncode(user.toJson()));
    state = state.copyWith(user: user);
  }

  Future<void> changePassword(String currentPassword, String newPassword) async {
    await _api.request('POST', '/me/password', body: {
      'currentPassword': currentPassword,
      'newPassword': newPassword,
    });
  }

  Future<void> deleteAccount(String password) async {
    await _api.request('DELETE', '/me', body: {'password': password});
    await LocalDb.instance.clearUserData();
    await _clearSession();
  }

  Future<void> setServerUrl(String url) async {
    if (ApiClient.envServerUrl.isNotEmpty) return; // fixed at build time
    final normalized = url.trim().replaceAll(RegExp(r'/+$'), '');
    if (normalized.isEmpty) return;
    ApiClient.instance.baseUrl = normalized;
    await LocalDb.instance.setValue('server_url', normalized);
    await ref.read(settingsProvider.notifier).update((s) => s.copyWith(serverUrl: normalized));
  }

  String _deviceName() {
    try {
      return Platform.isAndroid ? 'Android device' : (Platform.isWindows ? 'Windows PC' : 'Desktop');
    } catch (_) {
      return 'Device';
    }
  }
}

final authProvider = NotifierProvider<AuthController, AuthState>(AuthController.new);

// ---------------------------------------------------------------------------
// Calls (WebRTC)
// ---------------------------------------------------------------------------

class CallMedia {
  static final RTCVideoRenderer localRenderer = RTCVideoRenderer();
  static final RTCVideoRenderer remoteRenderer = RTCVideoRenderer();
  static bool _initialized = false;

  static Future<void> ensureInit() async {
    if (_initialized) return;
    await localRenderer.initialize();
    await remoteRenderer.initialize();
    _initialized = true;
  }
}

class CallViewState {
  final String? callId;
  final String? peerId;
  final String? peerName;
  final String type;
  final bool outgoing;
  final String status; // idle | ringing | incoming | connecting | reconnecting | connected | ended
  final bool muted;
  final bool cameraOff;
  final int? startedAt;
  final String? error;

  const CallViewState({
    this.callId,
    this.peerId,
    this.peerName,
    this.type = 'audio',
    this.outgoing = false,
    this.status = 'idle',
    this.muted = false,
    this.cameraOff = false,
    this.startedAt,
    this.error,
  });

  bool get active => status != 'idle';

  CallViewState copyWith({
    String? callId,
    String? peerId,
    String? peerName,
    String? type,
    bool? outgoing,
    String? status,
    bool? muted,
    bool? cameraOff,
    int? startedAt,
    String? error,
    bool clearError = false,
  }) =>
      CallViewState(
        callId: callId ?? this.callId,
        peerId: peerId ?? this.peerId,
        peerName: peerName ?? this.peerName,
        type: type ?? this.type,
        outgoing: outgoing ?? this.outgoing,
        status: status ?? this.status,
        muted: muted ?? this.muted,
        cameraOff: cameraOff ?? this.cameraOff,
        startedAt: startedAt ?? this.startedAt,
        error: clearError ? null : (error ?? this.error),
      );
}

class CallController extends Notifier<CallViewState> {
  RTCPeerConnection? _pc;
  MediaStream? _localStream;
  String? _pendingOffer;
  final List<Map<String, dynamic>> _pendingCandidates = [];
  Timer? _ringTimer;
  Timer? _clearTimer;
  bool _switchingCamera = false;

  ApiClient get _api => ApiClient.instance;

  @override
  CallViewState build() => const CallViewState();

  void reset() {
    _ringTimer?.cancel();
    _clearTimer?.cancel();
    unawaited(_cleanup());
    state = const CallViewState();
  }

  void _sendSignal(Map<String, dynamic> data) {
    final callId = state.callId;
    final peerId = state.peerId;
    if (callId == null || peerId == null) return;
    appWs.send({'type': 'call.signal', 'callId': callId, 'toUserId': peerId, 'data': data});
  }

  Future<Map<String, dynamic>> _iceConfiguration() async {
    try {
      final res = await _api.request('GET', '/rtc/config');
      final servers = (res['iceServers'] as List?) ?? const [];
      return {'iceServers': servers, 'sdpSemantics': 'unified-plan'};
    } catch (_) {
      return {
        'iceServers': [
          {'urls': 'stun:stun.l.google.com:19302'},
        ],
        'sdpSemantics': 'unified-plan'
      };
    }
  }

  String _mediaError(Object error) {
    final text = error.toString().toLowerCase();
    if (text.contains('permission') || text.contains('notallowed') || text.contains('denied')) {
      return 'Camera or microphone permission was denied. Allow access in system settings and try again.';
    }
    if (text.contains('notfound') || text.contains('not found') || text.contains('devices')) {
      return 'No camera or microphone was found on this device.';
    }
    return 'Could not access camera or microphone.';
  }

  void _showEnded(String message) {
    _ringTimer?.cancel();
    _clearTimer?.cancel();
    unawaited(_cleanup());
    state = CallViewState(
      peerName: state.peerName,
      type: state.type,
      outgoing: state.outgoing,
      status: 'ended',
      error: message,
    );
    _clearTimer = Timer(const Duration(milliseconds: 2600), () {
      if (state.status == 'ended') state = const CallViewState();
    });
  }

  Future<void> _preparePeerConnection() async {
    await CallMedia.ensureInit();
    final pc = await createPeerConnection(await _iceConfiguration(), {'mandatory': {}, 'optional': []});
    _pc = pc;
    pc.onIceCandidate = (candidate) {
      if (candidate.candidate == null) return;
      _sendSignal({
        'kind': 'candidate',
        'candidate': candidate.candidate,
        'sdpMid': candidate.sdpMid,
        'sdpMLineIndex': candidate.sdpMLineIndex,
      });
    };
    pc.onTrack = (event) {
      if (event.streams.isNotEmpty) {
        CallMedia.remoteRenderer.srcObject = event.streams.first;
        _ringTimer?.cancel();
        state = state.copyWith(
          status: 'connected',
          startedAt: state.startedAt ?? DateTime.now().millisecondsSinceEpoch,
          clearError: true,
        );
      }
    };
    pc.onConnectionState = (connectionState) {
      if (!state.active || state.status == 'ended') return;
      if (connectionState == RTCPeerConnectionState.RTCPeerConnectionStateConnected) {
        _ringTimer?.cancel();
        state = state.copyWith(
          status: 'connected',
          startedAt: state.startedAt ?? DateTime.now().millisecondsSinceEpoch,
          clearError: true,
        );
      } else if (connectionState == RTCPeerConnectionState.RTCPeerConnectionStateDisconnected) {
        state = state.copyWith(status: 'reconnecting', error: 'Connection is unstable. Reconnecting...');
        unawaited(_restartIce());
      } else if (connectionState == RTCPeerConnectionState.RTCPeerConnectionStateFailed) {
        state = state.copyWith(status: 'reconnecting', error: 'Connection lost. Reconnecting...');
        unawaited(_restartIce());
      }
    };
    final isVideo = state.type == 'video';
    final stream = await navigator.mediaDevices.getUserMedia({
      'audio': true,
      'video': isVideo ? {'facingMode': 'user'} : false,
    });
    _localStream = stream;
    CallMedia.localRenderer.srcObject = stream;
    for (final track in stream.getTracks()) {
      await pc.addTrack(track, stream);
    }
  }

  Future<void> _restartIce() async {
    try {
      final pc = _pc;
      if (pc == null || !state.active) return;
      final offer = await pc.createOffer({
        'iceRestart': true,
        'offerToReceiveAudio': true,
        'offerToReceiveVideo': state.type == 'video',
      });
      await pc.setLocalDescription(offer);
      _sendSignal({'kind': 'offer', 'sdp': offer.sdp, 'sdpType': offer.type});
    } catch (_) {}
  }

  Future<void> startCall(User peer, String type) async {
    if (state.active) return;
    _clearTimer?.cancel();
    state = CallViewState(
      peerId: peer.id,
      peerName: peer.displayName.isNotEmpty ? peer.displayName : peer.username,
      type: type,
      outgoing: true,
      status: 'ringing',
    );
    try {
      final res = await _api.request('POST', '/calls', body: {'calleeId': peer.id, 'type': type});
      final call = res['call'] as Map<String, dynamic>;
      state = state.copyWith(callId: call['id'] as String);
      await _preparePeerConnection();
      final offer = await _pc!.createOffer({
        'offerToReceiveAudio': true,
        'offerToReceiveVideo': type == 'video',
      });
      await _pc!.setLocalDescription(offer);
      _sendSignal({'kind': 'offer', 'sdp': offer.sdp, 'sdpType': offer.type});
      _ringTimer?.cancel();
      _ringTimer = Timer(const Duration(seconds: 45), () {
        if (state.status == 'ringing' && state.outgoing) {
          final id = state.callId;
          if (id != null) {
            unawaited(_api.request('POST', '/calls/$id/cancel').then((_) {}, onError: (_) {}));
          }
          _showEnded('No answer');
        }
      });
    } on ApiException catch (e) {
      if (state.callId != null && e.code != 'CALL_IN_PROGRESS') {
        final id = state.callId;
        unawaited(_api.request('POST', '/calls/$id/cancel').then((_) {}, onError: (_) {}));
      }
      _showEnded(e.code == 'CALL_IN_PROGRESS' ? 'One of the users is already in another call.' : e.message);
    } catch (e) {
      final id = state.callId;
      if (id != null) {
        unawaited(_api.request('POST', '/calls/$id/cancel').then((_) {}, onError: (_) {}));
      }
      _showEnded(_mediaError(e));
    }
  }

  void onIncoming(Map<String, dynamic> call, Map<String, dynamic> caller) {
    if (state.active && state.status != 'ended') return;
    _ringTimer?.cancel();
    _clearTimer?.cancel();
    state = CallViewState(
      callId: call['id'] as String?,
      peerId: caller['id'] as String?,
      peerName: (caller['displayName'] ?? caller['username'] ?? 'NOVA user') as String,
      type: (call['type'] ?? 'audio') as String,
      outgoing: false,
      status: 'incoming',
    );
  }

  Future<void> accept() async {
    final callId = state.callId;
    if (callId == null || state.status != 'incoming') return;
    try {
      await _api.request('POST', '/calls/$callId/accept');
      state = state.copyWith(status: 'connecting');
      await _preparePeerConnection();
      if (_pendingOffer != null) {
        await _applyOffer(_pendingOffer!);
      }
    } on ApiException catch (e) {
      _showEnded(e.message);
    } catch (e) {
      final id = state.callId;
      if (id != null) {
        unawaited(_api.request('POST', '/calls/$id/end').then((_) {}, onError: (_) {}));
      }
      _showEnded(_mediaError(e));
    }
  }

  Future<void> _applyOffer(String offerJson) async {
    final offer = jsonDecode(offerJson) as Map<String, dynamic>;
    final pc = _pc;
    if (pc == null) return;
    await pc.setRemoteDescription(RTCSessionDescription(offer['sdp'] as String, (offer['sdpType'] ?? 'offer') as String));
    await _flushCandidates();
    final answer = await pc.createAnswer();
    await pc.setLocalDescription(answer);
    _sendSignal({'kind': 'answer', 'sdp': answer.sdp, 'sdpType': answer.type});
    _pendingOffer = null;
  }

  Future<void> _flushCandidates() async {
    final pc = _pc;
    if (pc == null) return;
    final queued = List<Map<String, dynamic>>.from(_pendingCandidates);
    _pendingCandidates.clear();
    for (final c in queued) {
      try {
        await pc.addCandidate(RTCIceCandidate(
          c['candidate'] as String?,
          c['sdpMid'] as String?,
          (c['sdpMLineIndex'] as num?)?.toInt(),
        ));
      } catch (_) {}
    }
  }

  Future<void> handleSignal(Map<String, dynamic> data) async {
    if (!state.active || state.status == 'ended') return;
    final kind = data['kind'];
    final pc = _pc;
    if (kind == 'offer') {
      if (state.status == 'incoming') {
        _pendingOffer = jsonEncode({'sdp': data['sdp'], 'sdpType': data['sdpType']});
      } else if (pc != null) {
        try {
          await _applyOffer(jsonEncode({'sdp': data['sdp'], 'sdpType': data['sdpType']}));
        } catch (_) {}
      }
    } else if (kind == 'answer') {
      if (pc == null) return;
      try {
        await pc.setRemoteDescription(RTCSessionDescription(data['sdp'] as String, (data['sdpType'] ?? 'answer') as String));
        await _flushCandidates();
        _ringTimer?.cancel();
        state = state.copyWith(status: state.status == 'connected' ? 'connected' : 'connecting');
      } catch (_) {}
    } else if (kind == 'candidate') {
      final candidate = {
        'candidate': data['candidate'],
        'sdpMid': data['sdpMid'],
        'sdpMLineIndex': data['sdpMLineIndex'],
      };
      if (pc == null || state.status == 'incoming') {
        _pendingCandidates.add(candidate);
        return;
      }
      try {
        await pc.addCandidate(RTCIceCandidate(
          candidate['candidate'] as String?,
          candidate['sdpMid'] as String?,
          (candidate['sdpMLineIndex'] as num?)?.toInt(),
        ));
      } catch (_) {
        _pendingCandidates.add(candidate);
      }
    }
  }

  Future<void> decline() async {
    final callId = state.callId;
    if (callId != null) {
      try {
        await _api.request('POST', '/calls/$callId/decline');
      } catch (_) {}
    }
    reset();
  }

  Future<void> endCall() async {
    final callId = state.callId;
    if (callId != null && state.status != 'ended') {
      try {
        if (state.status == 'incoming') {
          await _api.request('POST', '/calls/$callId/decline');
        } else if (state.outgoing && state.status == 'ringing') {
          await _api.request('POST', '/calls/$callId/cancel');
        } else {
          await _api.request('POST', '/calls/$callId/end');
        }
      } catch (_) {}
    }
    reset();
  }

  void onRemoteEnded(Map<String, dynamic> call, {String? reason}) {
    if (call['id'] != state.callId) return;
    if (state.status == 'ended') return;
    final message = switch (reason) {
      'declined' => 'Call declined',
      'canceled' => 'Call canceled',
      'missed' => 'Missed call',
      _ => '',
    };
    if (message.isEmpty) {
      reset();
    } else {
      _showEnded(message);
    }
  }

  Future<void> onReconnected() async {
    final callId = state.callId;
    if (callId == null || !state.active) return;
    try {
      final res = await _api.request('GET', '/calls/$callId');
      final call = res['call'] as Map<String, dynamic>;
      final status = (call['status'] ?? '') as String;
      if (status == 'declined' || status == 'canceled' || status == 'missed' || status == 'ended') {
        onRemoteEnded(call, reason: status);
        return;
      }
      if (status == 'accepted' && state.outgoing && state.status == 'ringing') {
        state = state.copyWith(status: 'connecting');
      }
      if (_pc != null && (state.status == 'connected' || state.status == 'reconnecting')) {
        await _restartIce();
      }
    } catch (_) {}
  }

  void toggleMute() {
    final stream = _localStream;
    if (stream == null) return;
    final muted = !state.muted;
    for (final track in stream.getAudioTracks()) {
      track.enabled = !muted;
    }
    state = state.copyWith(muted: muted);
  }

  void toggleCamera() {
    final stream = _localStream;
    if (stream == null) return;
    final off = !state.cameraOff;
    for (final track in stream.getVideoTracks()) {
      track.enabled = !off;
    }
    state = state.copyWith(cameraOff: off);
  }

  Future<void> switchCamera() async {
    final stream = _localStream;
    if (stream == null || _switchingCamera) return;
    final tracks = stream.getVideoTracks();
    if (tracks.isEmpty) return;
    _switchingCamera = true;
    try {
      await Helper.switchCamera(tracks.first);
    } catch (_) {}
    _switchingCamera = false;
  }

  Future<void> _cleanup() async {
    try {
      await _localStream?.dispose();
    } catch (_) {}
    _localStream = null;
    try {
      await _pc?.close();
    } catch (_) {}
    _pc = null;
    _pendingOffer = null;
    _pendingCandidates.clear();
    try {
      CallMedia.localRenderer.srcObject = null;
      CallMedia.remoteRenderer.srcObject = null;
    } catch (_) {}
  }
}

final callProvider = NotifierProvider<CallController, CallViewState>(CallController.new);

// ---------------------------------------------------------------------------
// Chat
// ---------------------------------------------------------------------------

class ChatState {
  bool loading = true;
  bool connected = false;
  bool uploading = false;
  List<Conversation> conversations = [];
  Map<String, List<Message>> messages = {};
  Set<String> typing = {};
  Map<String, Uint8List> mediaCache = {};
  List<AppNotification> notifications = [];
  List<CallRecord> calls = [];
  List<StoryGroup> storyGroups = [];
  List<ChatFolder> folders = [];
  List<StickerPack> stickerPacks = [];
  List<GifItem> gifs = [];
  String? activeConversationId;

  ChatState clone() => ChatState()
    ..loading = loading
    ..connected = connected
    ..uploading = uploading
    ..conversations = conversations
    ..messages = messages
    ..typing = typing
    ..mediaCache = mediaCache
    ..notifications = notifications
    ..calls = calls
    ..storyGroups = storyGroups
    ..folders = folders
    ..stickerPacks = stickerPacks
    ..gifs = gifs
    ..activeConversationId = activeConversationId;

  Conversation? conversationById(String id) {
    for (final c in conversations) {
      if (c.id == id) return c;
    }
    return null;
  }
}

class ChatController extends Notifier<ChatState> {
  final Map<String, List<Map<String, dynamic>>> _keyCache = {};
  final Map<String, int> _keyCacheTime = {};
  Timer? _typingTimer;

  ApiClient get _api => ApiClient.instance;
  LocalDb get _local => LocalDb.instance;

  @override
  ChatState build() => ChatState();

  void _touch() {
    state = state.clone();
  }

  void reset() {
    _typingTimer?.cancel();
    _keyCache.clear();
    state = ChatState();
    _touch();
  }

  Future<void> onSignedIn() async {
    state.loading = true;
    _touch();
    await _loadCached();
    appWs.onEvent = _onWsEvent;
    appWs.onConnectionChanged = (connected) {
      state.connected = connected;
      _touch();
    };
    appWs.onReconnected = () {
      unawaited(flushOutbox());
      unawaited(refreshConversations());
      unawaited(refreshCalls());
      unawaited(refreshStories());
      unawaited(refreshFolders());
      unawaited(ref.read(callProvider.notifier).onReconnected());
    };
    final token = _api.accessToken;
    if (token != null) {
      appWs.connect(_api.wsEndpoint, token);
    }
    await refreshConversations();
    await flushOutbox();
    await refreshCalls();
    unawaited(refreshStories());
    unawaited(refreshFolders());
    unawaited(refreshStickers());
    unawaited(refreshGifs());
    state.loading = false;
    _touch();
  }

  Future<void> _loadCached() async {
    try {
      final convs = await _local.loadConversations();
      state.conversations = convs;
      for (final c in convs) {
        final cached = await _local.loadMessages(c.id);
        if (cached.isNotEmpty) state.messages[c.id] = cached;
      }
      state.notifications = await _local.loadNotifications();
    } catch (_) {}
    _touch();
  }

  Future<void> refreshConversations() async {
    try {
      final res = await _api.request('GET', '/conversations?archived=all');
      final list = ((res['conversations'] as List?) ?? [])
          .map((c) => Conversation.fromJson(c as Map<String, dynamic>))
          .toList();
      // Preserve locally cached last message plaintext when available.
      final byId = {for (final c in state.conversations) c.id: c};
      for (final c in list) {
        final cached = byId[c.id];
        if (cached != null && c.lastMessage != null && c.lastMessage!.encrypted && c.lastMessage!.plaintext == null) {
          final cachedMsg = (state.messages[c.id] ?? []).where((m) => m.id == c.lastMessage!.id).toList();
          if (cachedMsg.isNotEmpty) {
            c.lastMessage = cachedMsg.first;
          }
        }
        await _local.saveConversation(c);
      }
      state.conversations = list;
      _touch();
    } catch (_) {}
  }

  Future<void> refreshCalls() async {
    try {
      final res = await _api.request('GET', '/calls/history');
      state.calls = ((res['calls'] as List?) ?? []).map((c) => CallRecord.fromJson(c as Map<String, dynamic>)).toList();
      _touch();
    } catch (_) {}
  }

  Future<List<Message>> _decorateAll(List<Message> messages) async {
    final out = <Message>[];
    for (final m in messages) {
      out.add(await _decorateServerMessage(m));
    }
    return out;
  }

  Future<Message> _decorateServerMessage(Message m) async {
    if (m.isDeleted) return m;
    if (m.encrypted) {
      final clear = await CryptoService.instance.decryptEnvelope(m.body);
      if (clear == null) return m.copyWith(plaintext: '', decryptFailed: true);
      try {
        final parsed = jsonDecode(clear);
        if (parsed is Map<String, dynamic> && parsed['t'] != null) {
          return m.copyWith(plaintext: (parsed['text'] ?? '') as String, payload: Map<String, dynamic>.from(parsed));
        }
      } catch (_) {}
      return m.copyWith(plaintext: clear);
    }
    if (m.type == 'text') {
      return m.copyWith(plaintext: m.body);
    }
    if (m.type == 'location') {
      final payload = <String, dynamic>{'t': 'location', 'lat': m.location?['lat'], 'lng': m.location?['lng'], 'text': m.body};
      return m.copyWith(plaintext: m.body, payload: payload);
    }
    if (m.type == 'contact') {
      final payload = <String, dynamic>{'t': 'contact', 'name': m.contactCard?['name'], 'userId': m.contactCard?['userId']};
      return m.copyWith(plaintext: m.body, payload: payload);
    }
    if (m.type == 'poll') {
      final poll = m.poll ?? const <String, dynamic>{};
      final q = (poll['question'] ?? m.body).toString();
      final payload = <String, dynamic>{
        't': 'poll',
        'text': q,
        'question': q,
        'options': ((poll['options'] as List?) ?? const []).map((e) => e.toString()).toList(),
        'counts': ((poll['counts'] as List?) ?? const []).map((e) => (e as num).toInt()).toList(),
        'totalVotes': ((poll['totalVotes'] as num?) ?? 0).toInt(),
        'myVotes': ((poll['myVotes'] as List?) ?? const []).map((e) => (e as num).toInt()).toList(),
        'multiple': poll['multiple'] == true,
        'anonymous': poll['anonymous'] == true,
      };
      return m.copyWith(plaintext: q, payload: payload);
    }
    if (m.type == 'sticker' && !m.body.startsWith('{')) {
      return m.copyWith(plaintext: '', payload: <String, dynamic>{'t': 'sticker', 'text': '', 'emoji': m.body});
    }
    if (m.body.startsWith('{')) {
      try {
        final parsed = jsonDecode(m.body);
        if (parsed is Map<String, dynamic> && parsed['t'] != null) {
          return m.copyWith(plaintext: (parsed['text'] ?? '') as String, payload: Map<String, dynamic>.from(parsed));
        }
      } catch (_) {}
    }
    return m.copyWith(plaintext: m.body);
  }

  Future<void> loadConversationMessages(String conversationId, {bool refresh = true}) async {
    final cached = await _local.loadMessages(conversationId);
    state.messages[conversationId] = cached;
    _touch();
    if (!refresh) return;
    try {
      final res = await _api.request('GET', '/conversations/$conversationId/messages?limit=100');
      final incoming = ((res['messages'] as List?) ?? [])
          .map((m) => Message.fromJson(m as Map<String, dynamic>))
          .toList();
      final decorated = await _decorateAll(incoming);
      final existing = state.messages[conversationId] ?? [];
      final pendingLocal = existing.where((m) => m.id.startsWith('local_')).toList();
      final merged = [...decorated, ...pendingLocal.where((lm) => !decorated.any((d) => d.clientMsgId != null && d.clientMsgId == lm.clientMsgId))]
        ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
      state.messages[conversationId] = merged;
      await _local.saveMessages(merged.where((m) => !m.id.startsWith('local_')).toList());
      final conv = state.conversationById(conversationId);
      if (conv != null && decorated.isNotEmpty) {
        final last = decorated.last;
        conv.lastMessage = last;
        await _local.saveConversation(conv);
      }
      _touch();
      if (incoming.isNotEmpty) {
        final ids = incoming.where((m) => m.senderId != _api.userId).map((m) => m.id).toList();
        if (ids.isNotEmpty) appWs.send({'type': 'delivered', 'messageIds': ids});
      }
    } catch (_) {}
  }

  void setActiveConversation(String? conversationId) {
    state.activeConversationId = conversationId;
    _touch();
    if (conversationId != null) {
      unawaited(markRead(conversationId));
    }
  }

  Future<void> markRead(String conversationId) async {
    final conv = state.conversationById(conversationId);
    if (conv == null) return;
    if (conv.unreadCount != 0) {
      conv.unreadCount = 0;
      await _local.saveConversation(conv);
      _touch();
    }
    final list = state.messages[conversationId];
    Message? last;
    if (list != null && list.isNotEmpty) {
      for (final m in list.reversed) {
        if (!m.id.startsWith('local_')) {
          last = m;
          break;
        }
      }
    }
    try {
      await _api.request('POST', '/conversations/$conversationId/read', body: {if (last != null) 'messageId': last.id});
    } catch (_) {}
  }

  // ---- WebSocket events ----

  void _onWsEvent(Map<String, dynamic> event) {
    final type = event['type'] as String?;
    switch (type) {
      case 'message.new':
        unawaited(_handleIncomingMessage(event));
        break;
      case 'message.updated':
        unawaited(_handleMessageUpdated(event));
        break;
      case 'message.deleted':
        unawaited(_handleMessageDeleted(event));
        break;
      case 'message.reaction':
        unawaited(_handleReaction(event));
        break;
      case 'receipt.updated':
        unawaited(_handleReceipt(event));
        break;
      case 'typing':
        _handleTyping(event);
        break;
      case 'presence.updated':
        _handlePresence(event);
        break;
      case 'conversation.new':
        unawaited(_handleConversationNew(event));
        break;
      case 'conversation.updated':
        unawaited(refreshConversations());
        break;
      case 'conversation.removed':
      case 'conversation.member_left':
        unawaited(_handleConversationRemoved(event));
        break;
      case 'call.incoming':
        ref.read(callProvider.notifier).onIncoming(
              event['call'] as Map<String, dynamic>,
              (event['caller'] as Map<String, dynamic>?) ?? const {},
            );
        break;
      case 'call.accepted':
        break;
      case 'call.ended':
        final call = event['call'];
        if (call is Map<String, dynamic>) {
          ref.read(callProvider.notifier).onRemoteEnded(call, reason: event['reason'] as String?);
        }
        break;
      case 'call.signal':
        final data = event['data'];
        if (data is Map<String, dynamic>) unawaited(ref.read(callProvider.notifier).handleSignal(data));
        break;
      case 'poll.updated':
        final messageId = event['messageId'] as String?;
        final convId = event['conversationId'] as String?;
        final poll = event['poll'];
        if (messageId != null && convId != null && poll is Map<String, dynamic>) {
          _applyPoll(convId, messageId, poll, keepMyVotes: true);
        }
        break;
      case 'stories.updated':
        unawaited(refreshStories());
        break;
      default:
        break;
    }
  }

  Future<void> _handleIncomingMessage(Map<String, dynamic> event) async {
    final raw = event['message'];
    if (raw is! Map<String, dynamic>) return;
    // Envelope from WS has conversation-specific receipts/myReactions empty; refresh from DB-free JSON.
    final message = await _decorateServerMessage(Message.fromJson(raw));
    final convId = message.conversationId;
    final isMine = message.senderId == _api.userId;

    final list = state.messages[convId] ?? [];
    bool isNew = true;
    // Replace local optimistic message with the server copy when it matches clientMsgId.
    if (message.clientMsgId != null) {
      final idx = list.indexWhere((m) => m.id.startsWith('local_') && m.clientMsgId == message.clientMsgId);
      if (idx >= 0) {
        list[idx] = message.copyWith(localStatus: 'sent');
        isNew = false;
      }
    }
    final existingIdx = list.indexWhere((m) => m.id == message.id);
    if (existingIdx >= 0) {
      list[existingIdx] = message;
      isNew = false;
    } else if (isNew) {
      list.add(message);
      list.sort((a, b) => a.createdAt.compareTo(b.createdAt));
    }
    state.messages[convId] = list;
    if (!message.id.startsWith('local_')) await _local.saveMessage(message);

    var conv = state.conversationById(convId);
    if (conv == null) {
      await refreshConversations();
      conv = state.conversationById(convId);
    } else {
      if (conv.lastMessage == null || message.createdAt >= conv.lastMessage!.createdAt) {
        conv.lastMessage = message;
      }
      if (!isMine && state.activeConversationId != convId) {
        conv.unreadCount = conv.unreadCount + 1;
        await _addNotification(message, conv);
      }
      await _local.saveConversation(conv);
    }
    _touch();
    if (!isMine && !message.id.startsWith('local_')) {
      appWs.send({'type': 'delivered', 'messageIds': [message.id]});
      if (state.activeConversationId == convId) {
        unawaited(markRead(convId));
      }
    }
  }

  Future<void> _addNotification(Message message, Conversation conv) async {
    if (conv.mutedUntil != null && conv.mutedUntil! > DateTime.now().millisecondsSinceEpoch) return;
    if (Platform.isAndroid && state.activeConversationId == conv.id) return;
    final settings = ref.read(settingsProvider);
    final body = _previewOf(message);
    final n = AppNotification(
      id: 'ntf_${message.id}',
      kind: conv.isChannel ? 'channel' : (conv.isGroup ? 'group' : 'message'),
      title: conv.title,
      body: settings.notificationPreview ? body : (settings.fa ? 'پیام جدید' : 'New message'),
      conversationId: conv.id,
      createdAt: message.createdAt,
    );
    state.notifications = [n, ...state.notifications].take(100).toList();
    await _local.addNotification(n);
  }

  String _previewOf(Message m) {
    if (m.isDeleted) return '';
    if (m.decryptFailed) return '🔒';
    final kind = (m.payload?['t'] ?? m.type) as String;
    if (m.payload != null && kind != 'text') {
      return switch (kind) {
        'image' => '📷',
        'video' => '🎬',
        'audio' => '🎤',
        'file' => '📎',
        'location' => '📍',
        'contact' => '👤',
        'gif' => 'GIF',
        'sticker' => (m.payload?['emoji'] ?? '🎨').toString(),
        'poll' => '📊',
        _ => m.plaintext ?? '',
      };
    }
    return m.plaintext ?? '';
  }

  Future<void> _handleMessageUpdated(Map<String, dynamic> event) async {
    final raw = event['message'];
    if (raw is! Map<String, dynamic>) return;
    final updated = await _decorateServerMessage(Message.fromJson(raw));
    final convId = updated.conversationId;
    final list = state.messages[convId];
    if (list != null) {
      final idx = list.indexWhere((m) => m.id == updated.id);
      if (idx >= 0) {
        list[idx] = updated;
        _touch();
      }
    }
    await _local.saveMessage(updated);
    final conv = state.conversationById(convId);
    if (conv != null && conv.lastMessage?.id == updated.id) {
      conv.lastMessage = updated;
      await _local.saveConversation(conv);
      _touch();
    }
  }

  Future<void> _handleMessageDeleted(Map<String, dynamic> event) async {
    final messageId = event['messageId'] as String?;
    final scope = (event['scope'] ?? 'all') as String;
    if (messageId == null) return;
    for (final convId in state.messages.keys.toList()) {
      final list = state.messages[convId]!;
      final idx = list.indexWhere((m) => m.id == messageId);
      if (idx < 0) continue;
      if (scope == 'me') {
        list.removeAt(idx);
        await _local.deleteMessage(messageId);
      } else {
        final old = list[idx];
        list[idx] = Message(
          id: old.id,
          conversationId: old.conversationId,
          senderId: old.senderId,
          clientMsgId: old.clientMsgId,
          type: old.type,
          body: '',
          encrypted: old.encrypted,
          replyToId: old.replyToId,
          createdAt: old.createdAt,
          deletedAt: old.deletedAt ?? DateTime.now().millisecondsSinceEpoch,
          localStatus: old.localStatus,
        );
        await _local.saveMessage(list[idx]);
      }
      _touch();
      break;
    }
  }

  Future<void> _handleReaction(Map<String, dynamic> event) async {
    final messageId = event['messageId'] as String?;
    final convId = event['conversationId'] as String?;
    if (messageId == null || convId == null) return;
    final list = state.messages[convId];
    if (list == null) return;
    final idx = list.indexWhere((m) => m.id == messageId);
    if (idx < 0) return;
    final old = list[idx];
    final reactions = ((event['reactions'] as List?) ?? [])
        .map((r) => Reaction((r as Map)['emoji'] as String, (r['count'] as num).toInt()))
        .toList();
    final myReactions = List<String>.from(old.myReactions);
    if (event['userId'] == _api.userId) {
      final emoji = event['emoji'] as String?;
      if (emoji != null) {
        if (event['added'] == true) {
          if (!myReactions.contains(emoji)) myReactions.add(emoji);
        } else {
          myReactions.remove(emoji);
        }
      }
    }
    list[idx] = old.copyWith(reactions: reactions, myReactions: myReactions);
    await _local.saveMessage(list[idx]);
    _touch();
  }

  Future<void> _handleReceipt(Map<String, dynamic> event) async {
    final messageId = event['messageId'] as String?;
    final userId = event['userId'] as String?;
    final status = event['status'] as String?;
    if (messageId == null || userId == null || status == null) return;
    for (final list in state.messages.values) {
      final idx = list.indexWhere((m) => m.id == messageId);
      if (idx < 0) continue;
      final old = list[idx];
      final receipts = List<MessageReceipt>.from(old.receipts);
      final rIdx = receipts.indexWhere((r) => r.userId == userId);
      if (rIdx >= 0) {
        if (!(receipts[rIdx].status == 'read' && status == 'delivered')) {
          receipts[rIdx] = MessageReceipt(userId, status);
        }
      } else {
        receipts.add(MessageReceipt(userId, status));
      }
      String localStatus = old.localStatus;
      if (old.senderId == _api.userId) {
        final peers = receipts.where((r) => r.userId != _api.userId).toList();
        if (peers.any((r) => r.status == 'read')) {
          localStatus = 'read';
        } else if (peers.isNotEmpty) {
          localStatus = 'delivered';
        }
      }
      list[idx] = old.copyWith(receipts: receipts, localStatus: localStatus);
      await _local.saveMessage(list[idx]);
      _touch();
      break;
    }
  }

  void _handleTyping(Map<String, dynamic> event) {
    final convId = event['conversationId'] as String?;
    final userId = event['userId'] as String?;
    if (convId == null || userId == null) return;
    final key = '$convId:$userId';
    if (event['isTyping'] == true) {
      state.typing.add(key);
    } else {
      state.typing.remove(key);
    }
    _touch();
    if (event['isTyping'] == true) {
      Future.delayed(const Duration(seconds: 6), () {
        if (state.typing.remove(key)) _touch();
      });
    }
  }

  void _handlePresence(Map<String, dynamic> event) {
    final userId = event['userId'] as String?;
    final online = event['online'] == true;
    final lastSeenAt = (event['lastSeenAt'] as num?)?.toInt();
    if (userId == null) return;
    var changed = false;
    for (var i = 0; i < state.conversations.length; i++) {
      final c = state.conversations[i];
      if (c.peer?.id == userId) {
        state.conversations[i] = c.copyWith(peer: c.peer!.copyWith(online: online, lastSeenAt: lastSeenAt));
        unawaited(_local.saveConversation(state.conversations[i]));
        changed = true;
      }
    }
    if (changed) _touch();
  }

  Future<void> _handleConversationNew(Map<String, dynamic> event) async {
    final raw = event['conversation'];
    if (raw is! Map<String, dynamic>) return;
    final conv = Conversation.fromJson(raw);
    _upsertConversation(conv);
    await _local.saveConversation(conv);
    _touch();
  }

  Future<void> _handleConversationRemoved(Map<String, dynamic> event) async {
    final convId = event['conversationId'] as String?;
    if (convId == null) return;
    if (event['type'] == 'conversation.member_left' && event['userId'] != _api.userId) {
      await refreshConversations();
      return;
    }
    state.conversations.removeWhere((c) => c.id == convId);
    state.messages.remove(convId);
    await _local.deleteConversation(convId);
    _touch();
  }

  void _upsertConversation(Conversation conv) {
    final idx = state.conversations.indexWhere((c) => c.id == conv.id);
    if (idx >= 0) {
      state.conversations[idx] = conv;
    } else {
      state.conversations.add(conv);
    }
    state.conversations.sort((a, b) {
      if (a.pinned != b.pinned) return a.pinned ? -1 : 1;
      final ta = a.lastMessage?.createdAt ?? a.createdAt;
      final tb = b.lastMessage?.createdAt ?? b.createdAt;
      return tb.compareTo(ta);
    });
  }

  // ---- Sending ----

  Future<List<Map<String, dynamic>>> _devicesForEncryption(String peerId) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final cached = _keyCache[peerId];
    final cachedAt = _keyCacheTime[peerId] ?? 0;
    if (cached != null && now - cachedAt < 60000) return cached;
    final devices = <Map<String, dynamic>>[];
    try {
      final res = await _api.request('GET', '/users/$peerId/keys');
      for (final d in (res['devices'] as List?) ?? const []) {
        devices.add(Map<String, dynamic>.from(d as Map));
      }
    } catch (_) {}
    if (_api.userId != null) {
      try {
        final own = await _api.request('GET', '/users/${_api.userId}/keys');
        for (final d in (own['devices'] as List?) ?? const []) {
          devices.add(Map<String, dynamic>.from(d as Map));
        }
      } catch (_) {}
    }
    _keyCache[peerId] = devices;
    _keyCacheTime[peerId] = now;
    return devices;
  }

  Conversation? _findConversationForUser(String userId) {
    for (final c in state.conversations) {
      if (c.isPrivate && c.peer?.id == userId) return c;
    }
    return null;
  }

  Future<void> sendText(String conversationId, String text, {String? replyToId}) async {
    await _sendPayload(conversationId, {'t': 'text', 'text': text}, replyToId: replyToId);
  }

  Future<void> sendLocation(String conversationId, double lat, double lng) async {
    await _sendPayload(conversationId, {'t': 'location', 'text': '', 'lat': lat, 'lng': lng});
  }

  Future<void> sendContact(String conversationId, String name, {String? userId}) async {
    await _sendPayload(conversationId, {'t': 'contact', 'text': '', 'name': name, if (userId != null) 'userId': userId});
  }

  Future<void> sendPoll(String conversationId, String question, List<String> options, {bool multiple = false}) async {
    await _sendPayload(conversationId, {
      't': 'poll',
      'text': question,
      'question': question,
      'options': options,
      'multiple': multiple,
      'anonymous': false,
    });
  }

  Future<void> votePoll(Message message, int optionIndex) async {
    try {
      final res = await _api.request('POST', '/messages/${message.id}/poll/votes', body: {'optionIndex': optionIndex});
      final poll = res['poll'] as Map<String, dynamic>;
      _applyPoll(message.conversationId, message.id, poll);
    } catch (_) {}
  }

  void _applyPoll(String conversationId, String messageId, Map<String, dynamic> poll, {bool keepMyVotes = false}) {
    final list = state.messages[conversationId];
    if (list == null) return;
    final idx = list.indexWhere((m) => m.id == messageId);
    if (idx < 0) return;
    final old = list[idx];
    final options = ((poll['options'] as List?) ?? const []).map((e) => e.toString()).toList();
    final counts = ((poll['counts'] as List?) ?? const []).map((e) => (e as num).toInt()).toList();
    final incomingVotes = ((poll['myVotes'] as List?) ?? const []).map((e) => (e as num).toInt()).toList();
    final existingVotes = ((old.payload?['myVotes'] as List?) ?? const []).map((e) => (e as num).toInt()).toList();
    final question = (poll['question'] ?? old.plaintext ?? '').toString();
    final payload = <String, dynamic>{
      't': 'poll',
      'text': question,
      'question': question,
      'options': options,
      'counts': counts,
      'totalVotes': ((poll['totalVotes'] as num?) ?? 0).toInt(),
      'myVotes': keepMyVotes ? existingVotes : incomingVotes,
      'multiple': poll['multiple'] == true,
      'anonymous': poll['anonymous'] == true,
    };
    list[idx] = old.copyWith(payload: payload, plaintext: question);
    unawaited(_local.saveMessage(list[idx]));
    _touch();
  }

  Future<void> sendFile(
    String conversationId, {
    required Uint8List bytes,
    required String fileName,
    required String mime,
    String? caption,
    String? kindOverride,
    Map<String, dynamic>? extra,
  }) async {
    state.uploading = true;
    _touch();
    try {
      final blob = await CryptoService.instance.encryptBytes(bytes);
      final uploaded = await _api.uploadFile(
        conversationId: conversationId,
        bytes: blob.cipherBytes,
        fileName: fileName,
        mime: mime,
        encrypted: true,
      );
      final attachment = uploaded['attachment'] as Map<String, dynamic>;
      final kind = kindOverride ?? kindForMime(mime);
      await _sendPayload(conversationId, {
        't': kind,
        'text': caption ?? '',
        ...?extra,
        'a': {
          'id': attachment['id'],
          'fileName': fileName,
          'mime': mime,
          'size': attachment['size'],
          'key': blob.keyBase64,
          'nonce': blob.nonceBase64,
        },
      });
    } finally {
      state.uploading = false;
      _touch();
    }
  }

  Future<void> sendVoice(String conversationId, Uint8List bytes, int durationMs) async {
    final ts = DateTime.now().millisecondsSinceEpoch;
    await sendFile(
      conversationId,
      bytes: bytes,
      fileName: 'voice_$ts.m4a',
      mime: 'audio/mp4',
      kindOverride: 'audio',
      extra: {'voice': true, 'dur': durationMs},
    );
  }

  /// Forwards a message by loading its clear content and sending it again through the normal
  /// send path. This re-encrypts for the target chat and copies media into a new attachment.
  Future<void> forwardMessage(Message message, List<String> conversationIds) async {
    if (message.isDeleted) throw ApiException(400, 'MESSAGE_DELETED', 'This message was deleted');
    if (conversationIds.isEmpty) return;
    final text = message.plaintext ?? '';
    final payload = message.payload;
    final a = payload?['a'] as Map<String, dynamic>?;
    Uint8List? bytes;
    if (a != null) {
      bytes = await loadMedia(message);
      if (bytes == null) {
        throw ApiException(0, 'MEDIA_UNAVAILABLE', 'The media could not be loaded, so it cannot be forwarded');
      }
    }
    for (final targetId in conversationIds.toSet()) {
      final target = state.conversationById(targetId);
      if (target == null) continue;
      if (bytes != null && a != null) {
        await sendFile(
          targetId,
          bytes: bytes,
          fileName: (a['fileName'] ?? 'file') as String,
          mime: (a['mime'] ?? 'application/octet-stream') as String,
          caption: text,
        );
      } else if (payload?['t'] == 'location') {
        final p = payload!;
        await sendLocation(targetId, (p['lat'] as num).toDouble(), (p['lng'] as num).toDouble());
      } else if (payload?['t'] == 'contact') {
        final p = payload!;
        await sendContact(targetId, (p['name'] ?? '') as String, userId: p['userId'] as String?);
      } else if (text.isNotEmpty) {
        await sendText(targetId, text);
      }
    }
  }

  Future<void> _sendPayload(String conversationId, Map<String, dynamic> payload, {String? replyToId}) async {
    final conv = state.conversationById(conversationId);
    if (conv == null) return;
    final clientMsgId = randomClientId();
    final kind = payload['t'] as String;
    final text = (payload['text'] ?? '') as String;
    final payloadJson = jsonEncode(payload);
    Map<String, dynamic>? requestBody;
    bool encrypted = false;

    if (conv.isPrivate && conv.peer != null && kind != 'poll') {
      final devices = await _devicesForEncryption(conv.peer!.id);
      final envelope = await CryptoService.instance.encryptForDevices(payloadJson, devices);
      if (envelope != null) {
        requestBody = {
          'clientMsgId': clientMsgId,
          'type': 'text',
          'encrypted': true,
          'body': envelope,
          if (replyToId != null) 'replyToId': replyToId,
        };
        encrypted = true;
      }
    }

    requestBody ??= () {
      final base = <String, dynamic>{'clientMsgId': clientMsgId};
      if (replyToId != null) base['replyToId'] = replyToId;
      switch (kind) {
        case 'text':
          base.addAll({'type': 'text', 'body': text, 'encrypted': false});
          break;
        case 'location':
          base.addAll({
            'type': 'location',
            'body': text,
            'location': {'lat': payload['lat'], 'lng': payload['lng']},
            'encrypted': false,
          });
          break;
        case 'contact':
          base.addAll({
            'type': 'contact',
            'body': '',
            'contactCard': {'name': payload['name'], if (payload['userId'] != null) 'userId': payload['userId']},
            'encrypted': false,
          });
          break;
        case 'poll':
          base.addAll({
            'type': 'poll',
            'body': text,
            'poll': {
              'question': payload['question'] ?? text,
              'options': payload['options'] ?? const [],
              'multiple': payload['multiple'] == true,
              'anonymous': payload['anonymous'] == true,
            },
            'encrypted': false,
          });
          break;
        case 'sticker':
          final stickerAtt = payload['a'] as Map<String, dynamic>?;
          if (stickerAtt != null) {
            base.addAll({'type': 'sticker', 'body': payloadJson, 'attachmentId': stickerAtt['id'], 'encrypted': false});
          } else {
            base.addAll({'type': 'sticker', 'body': (payload['emoji'] ?? '') as String, 'encrypted': false});
          }
          break;
        default:
          final a = payload['a'] as Map<String, dynamic>;
          base.addAll({
            'type': kind,
            'body': payloadJson,
            'attachmentId': a['id'],
            'encrypted': false,
          });
      }
      return base;
    }();

    final now = DateTime.now().millisecondsSinceEpoch;
    final serverType = (requestBody['type'] ?? 'text') as String;
    final localMessage = Message(
      id: 'local_$clientMsgId',
      conversationId: conversationId,
      senderId: _api.userId ?? '',
      clientMsgId: clientMsgId,
      type: serverType == 'text' ? (kind == 'text' ? 'text' : kind) : serverType,
      body: (requestBody['body'] ?? '') as String,
      encrypted: encrypted,
      replyToId: replyToId,
      attachmentId: requestBody['attachmentId'] as String?,
      location: requestBody['location'] as Map<String, dynamic>?,
      contactCard: requestBody['contactCard'] as Map<String, dynamic>?,
      createdAt: now,
      localStatus: 'sending',
      plaintext: kind == 'contact' ? (payload['name'] ?? '') as String : text,
      payload: Map<String, dynamic>.from(payload),
    );

    final list = state.messages[conversationId] ?? [];
    list.add(localMessage);
    state.messages[conversationId] = list;
    conv.lastMessage = localMessage;
    await _local.saveMessage(localMessage);
    await _local.enqueueOutbox(clientMsgId, conversationId, requestBody, localMessage);
    await _local.saveConversation(conv);
    _touch();

    await _attemptSend(conversationId, clientMsgId, localMessage, requestBody, 0);
  }

  Future<void> _attemptSend(
    String conversationId,
    String clientMsgId,
    Message localMessage,
    Map<String, dynamic> requestBody,
    int attempts,
  ) async {
    try {
      final res = await _api.request('POST', '/conversations/$conversationId/messages', body: requestBody);
      final raw = res['message'] as Map<String, dynamic>;
      final serverMessage = await _decorateServerMessage(Message.fromJson(raw));
      // Keep the local structured payload when the server returns only the envelope.
      final finalMessage = serverMessage.copyWith(
        plaintext: serverMessage.plaintext ?? localMessage.plaintext,
        payload: serverMessage.payload ?? localMessage.payload,
        localStatus: 'sent',
      );
      _replaceLocal(conversationId, clientMsgId, finalMessage);
      await _local.saveMessage(finalMessage);
      await _local.removeOutbox(clientMsgId);
      final conv = state.conversationById(conversationId);
      if (conv != null && conv.lastMessage?.clientMsgId == clientMsgId) {
        conv.lastMessage = finalMessage;
        await _local.saveConversation(conv);
      }
      _touch();
    } on ApiException catch (e) {
      if (e.isNetwork) {
        _updateLocalStatus(conversationId, clientMsgId, 'pending');
      } else {
        _updateLocalStatus(conversationId, clientMsgId, 'failed');
        await _local.updateOutboxLocal(
          clientMsgId,
          localMessage.copyWith(localStatus: 'failed'),
        );
      }
    }
  }

  void _replaceLocal(String conversationId, String clientMsgId, Message replacement) {
    final list = state.messages[conversationId];
    if (list == null) return;
    final idx = list.indexWhere((m) => m.id.startsWith('local_') && m.clientMsgId == clientMsgId);
    if (idx >= 0) {
      list[idx] = replacement;
    } else {
      list.add(replacement);
      list.sort((a, b) => a.createdAt.compareTo(b.createdAt));
    }
  }

  void _updateLocalStatus(String conversationId, String clientMsgId, String status) {
    final list = state.messages[conversationId];
    if (list == null) return;
    final idx = list.indexWhere((m) => m.id.startsWith('local_') && m.clientMsgId == clientMsgId);
    if (idx >= 0) {
      list[idx] = list[idx].copyWith(localStatus: status);
      unawaited(_local.saveMessage(list[idx]));
      final conv = state.conversationById(conversationId);
      if (conv != null && conv.lastMessage?.clientMsgId == clientMsgId) {
        conv.lastMessage = list[idx];
        unawaited(_local.saveConversation(conv));
      }
      _touch();
    }
  }

  Future<void> flushOutbox() async {
    try {
      final rows = await _local.loadOutbox();
      for (final row in rows) {
        final clientMsgId = row['client_msg_id'] as String;
        final conversationId = row['conversation_id'] as String;
        final requestBody = jsonDecode(row['payload'] as String) as Map<String, dynamic>;
        final attempts = (row['attempts'] as num?)?.toInt() ?? 0;
        final localMessage = Message.fromJson(jsonDecode(row['local_message'] as String) as Map<String, dynamic>);
        final list = state.messages[conversationId];
        if (list != null) {
          final idx = list.indexWhere((m) => m.id.startsWith('local_') && m.clientMsgId == clientMsgId);
          if (idx >= 0 && list[idx].localStatus == 'failed') continue;
        }
        try {
          await _attemptSend(conversationId, clientMsgId, localMessage, requestBody, attempts + 1);
        } on ApiException catch (e) {
          if (e.isNetwork) break;
        }
        await _local.updateOutboxAttempt(clientMsgId, attempts + 1);
      }
    } catch (_) {}
  }

  Future<void> retryMessage(Message message) async {
    if (message.clientMsgId == null) return;
    final rows = await _local.loadOutbox();
    for (final row in rows) {
      if (row['client_msg_id'] == message.clientMsgId) {
        final requestBody = jsonDecode(row['payload'] as String) as Map<String, dynamic>;
        final localMessage = Message.fromJson(jsonDecode(row['local_message'] as String) as Map<String, dynamic>);
        _updateLocalStatus(message.conversationId, message.clientMsgId!, 'sending');
        await _attemptSend(message.conversationId, message.clientMsgId!, localMessage, requestBody, 1);
        return;
      }
    }
  }

  // ---- Message actions ----

  Future<void> editMessage(Message message, String newText) async {
    Map<String, dynamic> body;
    final conv = state.conversationById(message.conversationId);
    if (conv != null && conv.isPrivate && conv.peer != null && message.encrypted) {
      final payload = Map<String, dynamic>.from(message.payload ?? {'t': 'text'});
      payload['text'] = newText;
      final devices = await _devicesForEncryption(conv.peer!.id);
      final envelope = await CryptoService.instance.encryptForDevices(jsonEncode(payload), devices);
      if (envelope == null) throw ApiException(0, 'ENCRYPTION_FAILED', 'Cannot encrypt the edited message');
      body = {'text': envelope};
    } else {
      body = {'text': newText};
    }
    final res = await _api.request('PATCH', '/messages/${message.id}', body: body);
    final updated = await _decorateServerMessage(Message.fromJson(res['message'] as Map<String, dynamic>));
    final finalMessage = updated.copyWith(plaintext: newText, payload: message.payload == null ? null : {...message.payload!, 'text': newText});
    final list = state.messages[message.conversationId];
    if (list != null) {
      final idx = list.indexWhere((m) => m.id == message.id);
      if (idx >= 0) list[idx] = finalMessage;
    }
    await _local.saveMessage(finalMessage);
    _touch();
  }

  Future<void> deleteMessage(Message message, {required bool forEveryone}) async {
    await _api.request('DELETE', '/messages/${message.id}?scope=${forEveryone ? 'all' : 'me'}');
    final list = state.messages[message.conversationId];
    if (list == null) return;
    final idx = list.indexWhere((m) => m.id == message.id);
    if (idx < 0) return;
    if (forEveryone) {
      final old = list[idx];
      list[idx] = Message(
        id: old.id,
        conversationId: old.conversationId,
        senderId: old.senderId,
        clientMsgId: old.clientMsgId,
        type: old.type,
        createdAt: old.createdAt,
        deletedAt: DateTime.now().millisecondsSinceEpoch,
        localStatus: old.localStatus,
      );
      await _local.saveMessage(list[idx]);
    } else {
      list.removeAt(idx);
      await _local.deleteMessage(message.id);
    }
    _touch();
  }

  Future<void> toggleReaction(Message message, String emoji) async {
    try {
      await _api.request('POST', '/messages/${message.id}/reactions', body: {'emoji': emoji});
    } catch (_) {}
  }

  Future<void> togglePin(Message message) async {
    try {
      await _api.request('POST', '/messages/${message.id}/pin', body: {'pin': !message.pinned});
    } catch (_) {}
  }

  Future<void> clearHistory(String conversationId) async {
    await _api.request('POST', '/conversations/$conversationId/clear');
    state.messages[conversationId] = [];
    await _local.clearMessages(conversationId);
    final conv = state.conversationById(conversationId);
    if (conv != null) {
      conv.lastMessage = null;
      conv.unreadCount = 0;
      await _local.saveConversation(conv);
    }
    _touch();
  }

  Future<void> updateConversationPrefs(String conversationId, {bool? pinned, bool? archived, int? mutedUntil, bool clearMute = false}) async {
    final body = <String, dynamic>{
      if (pinned != null) 'pinned': pinned,
      if (archived != null) 'archived': archived,
      if (mutedUntil != null) 'mutedUntil': mutedUntil,
      if (clearMute) 'mutedUntil': null,
    };
    final res = await _api.request('PATCH', '/conversations/$conversationId', body: body);
    final updated = Conversation.fromJson(res['conversation'] as Map<String, dynamic>);
    final old = state.conversationById(conversationId);
    final merged = updated.copyWith(lastMessage: updated.lastMessage ?? old?.lastMessage);
    _upsertConversation(merged);
    await _local.saveConversation(merged);
    _touch();
  }

  Future<Conversation> startPrivateChat(String userId) async {
    final existing = _findConversationForUser(userId);
    if (existing != null) return existing;
    final res = await _api.request('POST', '/conversations/private', body: {'userId': userId});
    final conv = Conversation.fromJson(res['conversation'] as Map<String, dynamic>);
    _upsertConversation(conv);
    await _local.saveConversation(conv);
    _touch();
    return conv;
  }

  Future<Conversation> startSelfChat() async {
    for (final c in state.conversations) {
      if (c.isSelf) return c;
    }
    final res = await _api.request('POST', '/conversations/self');
    final conv = Conversation.fromJson(res['conversation'] as Map<String, dynamic>);
    _upsertConversation(conv);
    await _local.saveConversation(conv);
    _touch();
    return conv;
  }

  Future<Conversation> createGroup(String title, List<String> memberIds) async {
    final res = await _api.request('POST', '/groups', body: {'title': title, 'memberIds': memberIds});
    final conv = Conversation.fromJson(res['conversation'] as Map<String, dynamic>);
    _upsertConversation(conv);
    await _local.saveConversation(conv);
    _touch();
    return conv;
  }

  Future<Conversation> createChannel(String title, {String? username, String? description, bool isPublic = true}) async {
    final res = await _api.request('POST', '/channels', body: {
      'title': title,
      'username': username,
      'description': description ?? '',
      'isPublic': isPublic,
    });
    final channel = res['channel'] as Map<String, dynamic>;
    final info = Conversation.fromJson({
      'id': channel['id'],
      'type': 'channel',
      'title': channel['title'],
      'description': channel['description'],
      'username': channel['username'],
      'isPublic': channel['isPublic'],
      'ownerId': channel['ownerId'],
      'memberCount': channel['subscriberCount'],
      'myRole': channel['myRole'],
      'canPost': channel['canPost'],
      'canMedia': channel['canPost'],
      'createdAt': channel['createdAt'],
    });
    _upsertConversation(info);
    await _local.saveConversation(info);
    _touch();
    return info;
  }

  Future<void> joinChannelByUsername(String username) async {
    final res = await _api.request('GET', '/channels/username/$username');
    final channel = res['channel'] as Map<String, dynamic>;
    final sub = await _api.request('POST', '/channels/${channel['id']}/subscribe');
    final conv = Conversation.fromJson(sub['conversation'] as Map<String, dynamic>);
    _upsertConversation(conv);
    await _local.saveConversation(conv);
    _touch();
  }

  Future<String> startChannelJoin(String channelId) async {
    final existing = state.conversationById(channelId);
    if (existing != null) return existing.id;
    final res = await _api.request('POST', '/channels/$channelId/subscribe');
    final conv = Conversation.fromJson(res['conversation'] as Map<String, dynamic>);
    _upsertConversation(conv);
    await _local.saveConversation(conv);
    _touch();
    return conv.id;
  }

  void sendTyping(String conversationId, bool isTyping) {
    appWs.send({'type': 'typing', 'conversationId': conversationId, 'isTyping': isTyping});
  }

  Future<void> markAllNotificationsRead() async {
    if (state.notifications.isEmpty) return;
    final updated = state.notifications
        .map((n) => AppNotification(
              id: n.id,
              kind: n.kind,
              title: n.title,
              body: n.body,
              conversationId: n.conversationId,
              createdAt: n.createdAt,
              read: true,
            ))
        .toList();
    state.notifications = updated;
    for (final n in updated) {
      await _local.addNotification(n);
    }
    _touch();
  }

  Future<void> clearNotifications() async {
    state.notifications = [];
    await _local.clearNotifications();
    _touch();
  }

  void onComposerChanged(String conversationId, bool hasText) {
    sendTyping(conversationId, hasText);
    _typingTimer?.cancel();
    if (hasText) {
      _typingTimer = Timer(const Duration(seconds: 4), () => sendTyping(conversationId, false));
    }
  }

  // ---- Stories ----

  Future<void> refreshStories() async {
    try {
      final res = await _api.request('GET', '/stories');
      state.storyGroups = ((res['groups'] as List?) ?? [])
          .map((g) => StoryGroup.fromJson(g as Map<String, dynamic>))
          .toList();
      _touch();
    } catch (_) {}
  }

  Future<void> postTextStory(String content, String background) async {
    await _api.request('POST', '/stories', body: {'type': 'text', 'content': content, 'background': background});
    await refreshStories();
  }

  Future<void> postImageStory(Uint8List bytes, String fileName, String mime, {String caption = ''}) async {
    final self = await startSelfChat();
    final blob = await CryptoService.instance.encryptBytes(bytes);
    final uploaded = await _api.uploadFile(
      conversationId: self.id,
      bytes: blob.cipherBytes,
      fileName: fileName,
      mime: mime,
      encrypted: true,
    );
    final attachment = uploaded['attachment'] as Map<String, dynamic>;
    final content = jsonEncode({'k': blob.keyBase64, 'n': blob.nonceBase64, 'c': caption});
    await _api.request('POST', '/stories', body: {'type': 'image', 'attachmentId': attachment['id'], 'content': content});
    await refreshStories();
  }

  Future<void> viewStory(String storyId) async {
    try {
      await _api.request('POST', '/stories/$storyId/view');
    } catch (_) {}
  }

  Future<void> deleteStory(String storyId) async {
    await _api.request('DELETE', '/stories/$storyId');
    await refreshStories();
  }

  // ---- Chat folders ----

  Future<void> refreshFolders() async {
    try {
      final res = await _api.request('GET', '/folders');
      state.folders = ((res['folders'] as List?) ?? []).map((f) => ChatFolder.fromJson(f as Map<String, dynamic>)).toList();
      _touch();
    } catch (_) {}
  }

  Future<ChatFolder> createFolder(String name, {List<String> conversationIds = const []}) async {
    final res = await _api.request('POST', '/folders', body: {'name': name, 'conversationIds': conversationIds});
    final folder = ChatFolder.fromJson(res['folder'] as Map<String, dynamic>);
    state.folders = [...state.folders, folder];
    _touch();
    return folder;
  }

  void _replaceFolder(ChatFolder folder) {
    final idx = state.folders.indexWhere((f) => f.id == folder.id);
    if (idx >= 0) {
      state.folders[idx] = folder;
    } else {
      state.folders.add(folder);
    }
    _touch();
  }

  Future<void> renameFolder(String folderId, String name) async {
    final res = await _api.request('PATCH', '/folders/$folderId', body: {'name': name});
    _replaceFolder(ChatFolder.fromJson(res['folder'] as Map<String, dynamic>));
  }

  Future<void> deleteFolder(String folderId) async {
    await _api.request('DELETE', '/folders/$folderId');
    state.folders = state.folders.where((f) => f.id != folderId).toList();
    _touch();
  }

  Future<void> addConversationToFolder(String folderId, String conversationId) async {
    final res = await _api.request('POST', '/folders/$folderId/chats', body: {'conversationId': conversationId});
    _replaceFolder(ChatFolder.fromJson(res['folder'] as Map<String, dynamic>));
  }

  Future<void> removeConversationFromFolder(String folderId, String conversationId) async {
    final res = await _api.request('DELETE', '/folders/$folderId/chats/$conversationId');
    _replaceFolder(ChatFolder.fromJson(res['folder'] as Map<String, dynamic>));
  }

  // ---- Stickers ----

  Future<void> refreshStickers() async {
    try {
      final res = await _api.request('GET', '/sticker-packs');
      state.stickerPacks = ((res['packs'] as List?) ?? []).map((p) => StickerPack.fromJson(p as Map<String, dynamic>)).toList();
      _touch();
    } catch (_) {}
  }

  Future<StickerPack> createStickerPack(String name) async {
    final res = await _api.request('POST', '/sticker-packs', body: {'name': name});
    final pack = StickerPack.fromJson(res['pack'] as Map<String, dynamic>);
    state.stickerPacks = [...state.stickerPacks, pack];
    _touch();
    return pack;
  }

  Future<void> addEmojiSticker(String packId, String emoji) async {
    await _api.request('POST', '/sticker-packs/$packId/stickers', body: {'emoji': emoji});
    await refreshStickers();
  }

  Future<void> addImageSticker(String packId, Uint8List bytes, String fileName, String mime) async {
    final self = await startSelfChat();
    final uploaded = await _api.uploadFile(conversationId: self.id, bytes: bytes, fileName: fileName, mime: mime, encrypted: false);
    final attachment = uploaded['attachment'] as Map<String, dynamic>;
    await _api.request('POST', '/sticker-packs/$packId/stickers', body: {'attachmentId': attachment['id']});
    await refreshStickers();
  }

  Future<void> deleteSticker(String stickerId) async {
    await _api.request('DELETE', '/stickers/$stickerId');
    await refreshStickers();
  }

  Future<void> deleteStickerPack(String packId) async {
    await _api.request('DELETE', '/sticker-packs/$packId');
    await refreshStickers();
  }

  Future<void> sendSticker(String conversationId, StickerItem sticker) async {
    if (sticker.emoji.isNotEmpty) {
      await _sendPayload(conversationId, {'t': 'sticker', 'text': '', 'emoji': sticker.emoji});
      return;
    }
    final attachmentId = sticker.attachmentId;
    if (attachmentId == null) return;
    final bytes = await _api.downloadFile(attachmentId);
    await sendFile(conversationId, bytes: bytes, fileName: 'sticker.png', mime: 'image/png', kindOverride: 'sticker');
  }

  // ---- GIFs ----

  Future<void> refreshGifs() async {
    try {
      final res = await _api.request('GET', '/me/gifs');
      state.gifs = ((res['gifs'] as List?) ?? []).map((g) => GifItem.fromJson(g as Map<String, dynamic>)).toList();
      _touch();
    } catch (_) {}
  }

  Future<void> addGif(Uint8List bytes, String fileName, {String title = ''}) async {
    final self = await startSelfChat();
    final uploaded = await _api.uploadFile(conversationId: self.id, bytes: bytes, fileName: fileName, mime: 'image/gif', encrypted: false);
    final attachment = uploaded['attachment'] as Map<String, dynamic>;
    await _api.request('POST', '/me/gifs', body: {'attachmentId': attachment['id'], 'title': title});
    await refreshGifs();
  }

  Future<void> deleteGif(String gifId) async {
    await _api.request('DELETE', '/me/gifs/$gifId');
    await refreshGifs();
  }

  Future<void> sendGif(String conversationId, GifItem gif) async {
    final bytes = await _api.downloadFile(gif.attachmentId);
    final name = gif.title.isEmpty ? 'nova.gif' : '${gif.title.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_')}.gif';
    await sendFile(conversationId, bytes: bytes, fileName: name, mime: 'image/gif', kindOverride: 'gif');
  }

  Future<Uint8List?> loadMedia(Message message) async {
    final payload = message.payload;
    final a = payload?['a'] as Map<String, dynamic>?;
    final attachmentId = (a?['id'] ?? message.attachmentId) as String?;
    if (attachmentId == null) return null;
    if (state.mediaCache.containsKey(attachmentId)) return state.mediaCache[attachmentId];
    try {
      final raw = await _api.downloadFile(attachmentId);
      Uint8List? clear;
      final key = a?['key'] as String?;
      final nonce = a?['nonce'] as String?;
      if (key != null && nonce != null) {
        clear = await CryptoService.instance.decryptBytes(raw, key, nonce);
      }
      clear ??= raw;
      state.mediaCache[attachmentId] = clear;
      _touch();
      return clear;
    } catch (_) {
      return null;
    }
  }

  Future<String?> saveMediaToDisk(Message message) async {
    final bytes = await loadMedia(message);
    if (bytes == null) return null;
    final a = message.payload?['a'] as Map<String, dynamic>?;
    final fileName = (a?['fileName'] ?? 'nova_file') as String;
    try {
      Directory? dir;
      if (Platform.isAndroid) {
        dir = await getExternalStorageDirectory();
      } else {
        dir = await getDownloadsDirectory() ?? await getApplicationDocumentsDirectory();
      }
      if (dir == null) return null;
      final safeName = fileName.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
      final fileDir = Directory(p.join(dir.path, 'NOVA'));
      await fileDir.create(recursive: true);
      final file = File(p.join(fileDir.path, safeName));
      await file.writeAsBytes(bytes);
      return file.path;
    } catch (_) {
      return null;
    }
  }
}

// ---------------------------------------------------------------------------
// App lock (PIN)
// ---------------------------------------------------------------------------

class AppLockState {
  final bool ready;
  final bool enabled;
  final bool locked;
  const AppLockState({this.ready = false, this.enabled = false, this.locked = false});
  AppLockState copyWith({bool? ready, bool? enabled, bool? locked}) => AppLockState(
        ready: ready ?? this.ready,
        enabled: enabled ?? this.enabled,
        locked: locked ?? this.locked,
      );
}

class AppLockController extends Notifier<AppLockState> {
  @override
  AppLockState build() {
    unawaited(_load());
    return const AppLockState();
  }

  static String _hash(String pin, String salt) => nova_crypto.sha256.convert(utf8.encode('nova-lock:$salt:$pin')).toString();

  Future<void> _load() async {
    final hash = await secureStore.read(key: 'nova_lock_hash');
    final salt = await secureStore.read(key: 'nova_lock_salt');
    final enabled = hash != null && salt != null;
    state = AppLockState(ready: true, enabled: enabled, locked: enabled);
  }

  Future<void> setPin(String pin) async {
    final salt = randomClientId();
    await secureStore.write(key: 'nova_lock_salt', value: salt);
    await secureStore.write(key: 'nova_lock_hash', value: _hash(pin, salt));
    state = state.copyWith(ready: true, enabled: true, locked: false);
  }

  Future<bool> disable(String pin) async {
    final hash = await secureStore.read(key: 'nova_lock_hash');
    final salt = await secureStore.read(key: 'nova_lock_salt');
    if (hash == null || salt == null) return true;
    if (_hash(pin, salt) != hash) return false;
    await secureStore.delete(key: 'nova_lock_hash');
    await secureStore.delete(key: 'nova_lock_salt');
    state = state.copyWith(ready: true, enabled: false, locked: false);
    return true;
  }

  Future<bool> verify(String pin) async {
    final hash = await secureStore.read(key: 'nova_lock_hash');
    final salt = await secureStore.read(key: 'nova_lock_salt');
    if (hash == null || salt == null) return true;
    return _hash(pin, salt) == hash;
  }

  Future<bool> unlock(String pin) async {
    if (await verify(pin)) {
      state = state.copyWith(locked: false);
      return true;
    }
    return false;
  }

  void lock() {
    if (state.enabled) state = state.copyWith(locked: true);
  }
}

final appLockProvider = NotifierProvider<AppLockController, AppLockState>(AppLockController.new);

final chatProvider = NotifierProvider<ChatController, ChatState>(ChatController.new);
