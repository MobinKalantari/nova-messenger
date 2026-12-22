import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class EncryptedBlob {
  final String keyBase64;
  final String nonceBase64;
  final Uint8List cipherBytes;
  const EncryptedBlob({required this.keyBase64, required this.nonceBase64, required this.cipherBytes});
}

/// Device-local end-to-end encryption helpers.
///
/// Private messages use an ephemeral X25519 ECDH handshake with each recipient
/// device, HKDF-SHA256 key derivation, and AES-256-GCM. Private keys are created
/// on the device and kept in the platform secure store (Android Keystore-backed
/// storage / Windows Credential Manager). Only public keys are uploaded.
///
/// This is a simple E2EE scheme (no double ratchet, no forward secrecy yet).
/// See SECURITY.md for the exact scope and limits.
class CryptoService {
  CryptoService._();
  static final CryptoService instance = CryptoService._();

  final FlutterSecureStorage _storage = const FlutterSecureStorage();
  final X25519 _x25519 = X25519();
  final Ed25519 _ed25519 = Ed25519();
  final AesGcm _aes = AesGcm.with256bits();

  SimpleKeyPair? _identityKeyPair;
  SimpleKeyPair? _prekeyPair;
  SimpleKeyPair? _signingKeyPair;
  List<int>? _identityPublic;
  List<int>? _prekeyPublic;
  List<int>? _prekeySignature;
  List<int>? _signingPublicBytes;
  bool _ready = false;

  bool get isReady => _ready;
  String get devicePublicBundleJson => jsonEncode({'x': base64Encode(_identityPublic!), 'e': base64Encode(_signingPublicBytes!)});

  Future<void> init() async {
    if (_ready) return;
    var xSeed = await _storage.read(key: 'nova_e2ee_x25519');
    var eSeed = await _storage.read(key: 'nova_e2ee_ed25519');
    var pSeed = await _storage.read(key: 'nova_e2ee_prekey');
    if (xSeed == null || eSeed == null || pSeed == null) {
      final xPair = await _x25519.newKeyPair();
      final ePair = await _ed25519.newKeyPair();
      final pPair = await _x25519.newKeyPair();
      xSeed = base64Encode(await xPair.extractPrivateKeyBytes());
      eSeed = base64Encode(await ePair.extractPrivateKeyBytes());
      pSeed = base64Encode(await pPair.extractPrivateKeyBytes());
      await _storage.write(key: 'nova_e2ee_x25519', value: xSeed);
      await _storage.write(key: 'nova_e2ee_ed25519', value: eSeed);
      await _storage.write(key: 'nova_e2ee_prekey', value: pSeed);
    }
    _identityKeyPair = await _x25519.newKeyPairFromSeed(base64Decode(xSeed));
    _signingKeyPair = await _ed25519.newKeyPairFromSeed(base64Decode(eSeed));
    _prekeyPair = await _x25519.newKeyPairFromSeed(base64Decode(pSeed));
    _identityPublic = (await _identityKeyPair!.extractPublicKey()).bytes;
    _signingPublicBytes = (await _signingKeyPair!.extractPublicKey()).bytes;
    _prekeyPublic = (await _prekeyPair!.extractPublicKey()).bytes;
    final sig = await _ed25519.sign(_prekeyPublic!, keyPair: _signingKeyPair!);
    _prekeySignature = sig.bytes;
    _ready = true;
  }

  Map<String, dynamic> publicKeyBundle() => {
        'identityKey': devicePublicBundleJson,
        'signedPrekey': base64Encode(_prekeyPublic!),
        'prekeySignature': base64Encode(_prekeySignature!),
        'oneTimeKeys': <String>[],
      };

  Future<String?> _deriveKey(SimpleKeyPair myKeyPair, List<int> remotePublicBytes, List<int> saltMaterial) async {
    try {
      final shared = await _x25519.sharedSecretKey(
        keyPair: myKeyPair,
        remotePublicKey: SimplePublicKey(remotePublicBytes, type: KeyPairType.x25519),
      );
      final hkdf = Hkdf(hmac: Hmac.sha256(), outputLength: 32);
      final key = await hkdf.deriveKey(
        secretKey: shared,
        nonce: saltMaterial,
        info: utf8.encode('nova-e2ee-v1'),
      );
      return base64Encode(await key.extractBytes());
    } catch (_) {
      return null;
    }
  }

  /// Encrypts [plaintext] for a set of recipient device key bundles.
  /// Each bundle needs `deviceId` and `identityKey` (JSON string with x25519 key).
  Future<String?> encryptForDevices(String plaintext, List<Map<String, dynamic>> devices) async {
    if (!_ready || devices.isEmpty) return null;
    final entries = <Map<String, dynamic>>[];
    for (final device in devices) {
      try {
        final idRaw = device['identityKey'];
        if (idRaw is! String) continue;
        final idMap = jsonDecode(idRaw) as Map<String, dynamic>;
        final remotePub = base64Decode(idMap['x'] as String);
        final ephemeral = await _x25519.newKeyPair();
        final ephemeralPub = (await ephemeral.extractPublicKey()).bytes;
        // The sender derives the key with the recipient's public key. On the
        // receiving side the recipient uses its identity key pair and epk.
        final keyB64 = await _deriveKey(ephemeral, remotePub, [...ephemeralPub, ...remotePub]);
        if (keyB64 == null) continue;
        final key = SecretKey(base64Decode(keyB64));
        final nonce = _aes.newNonce();
        final box = await _aes.encrypt(utf8.encode(plaintext), secretKey: key, nonce: nonce);
        entries.add({
          'deviceId': device['deviceId'],
          'epk': base64Encode(ephemeralPub),
          'n': base64Encode(nonce),
          'c': base64Encode(box.cipherText),
          'm': base64Encode(box.mac.bytes),
        });
      } catch (_) {
        continue;
      }
    }
    if (entries.isEmpty) return null;
    return jsonEncode({'v': 1, 'alg': 'x25519-aes256gcm', 'entries': entries});
  }

  /// Tries to decrypt an envelope produced by [encryptForDevices].
  Future<String?> decryptEnvelope(String envelopeJson) async {
    if (!_ready) return null;
    try {
      final env = jsonDecode(envelopeJson) as Map<String, dynamic>;
      final entries = env['entries'];
      if (entries is! List) return null;
      for (final raw in entries) {
        try {
          final entry = raw as Map<String, dynamic>;
          final epk = base64Decode(entry['epk'] as String);
          final nonce = base64Decode(entry['n'] as String);
          final cipherText = base64Decode(entry['c'] as String);
          final macBytes = base64Decode(entry['m'] as String);
          // Receiver side: salt is (epk || recipient public key), same as sender.
          final keyB64 = await _deriveKey(_identityKeyPair!, epk, [...epk, ..._identityPublic!]);
          if (keyB64 == null) continue;
          try {
            final box = SecretBox(cipherText, nonce: nonce, mac: Mac(macBytes));
            final clear = await _aes.decrypt(box, secretKey: SecretKey(base64Decode(keyB64)));
            return utf8.decode(clear);
          } catch (_) {
            continue;
          }
        } catch (_) {
          continue;
        }
      }
    } catch (_) {}
    return null;
  }

  Future<EncryptedBlob> encryptBytes(Uint8List data) async {
    final key = await _aes.newSecretKey();
    final keyBytes = await key.extractBytes();
    final nonce = _aes.newNonce();
    final box = await _aes.encrypt(data, secretKey: key, nonce: nonce);
    return EncryptedBlob(
      keyBase64: base64Encode(keyBytes),
      nonceBase64: base64Encode(nonce),
      cipherBytes: Uint8List.fromList([...box.cipherText, ...box.mac.bytes]),
    );
  }

  Future<Uint8List?> decryptBytes(Uint8List cipher, String keyBase64, String nonceBase64) async {
    try {
      if (cipher.length < 17) return null;
      final cipherText = cipher.sublist(0, cipher.length - 16);
      final mac = cipher.sublist(cipher.length - 16);
      final box = SecretBox(cipherText, nonce: base64Decode(nonceBase64), mac: Mac(mac));
      final clear = await _aes.decrypt(box, secretKey: SecretKey(base64Decode(keyBase64)));
      return Uint8List.fromList(clear);
    } catch (_) {
      return null;
    }
  }
}

String randomClientId() {
  final rnd = Random.secure();
  final t = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
  final r = List.generate(10, (_) => rnd.nextInt(36).toRadixString(36)).join();
  return 'c$t$r';
}
