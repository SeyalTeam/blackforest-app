import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Drop-in safe wrapper around [FlutterSecureStorage] that catches Android
/// keystore decryption errors (`BAD_DECRYPT` / `BadPaddingException`), clears
/// corrupted cipher storage once, and returns `null` so callers can fall back
/// cleanly to [SharedPreferences] without crashing.
class SafeSecureStorage {
  const SafeSecureStorage();

  static const FlutterSecureStorage _raw = FlutterSecureStorage();
  static bool _didResetCorruptedStorage = false;

  static bool _isDecryptFailure(Object error) {
    final msg = error.toString();
    return msg.contains('BAD_DECRYPT') ||
        msg.contains('BadPaddingException') ||
        msg.contains('AEADBadTagException') ||
        msg.contains('SignatureException') ||
        msg.contains('InvalidKeyException');
  }

  static Future<void> _recoverFromDecryptFailure(String key) async {
    try {
      await _raw.delete(key: key);
    } catch (_) {}
    if (!_didResetCorruptedStorage) {
      _didResetCorruptedStorage = true;
      try {
        await _raw.deleteAll();
      } catch (_) {}
    }
  }

  Future<String?> read({required String key}) async {
    try {
      return await _raw.read(key: key);
    } catch (e) {
      debugPrint('SafeSecureStorage.read($key) error: $e');
      if (_isDecryptFailure(e)) {
        await _recoverFromDecryptFailure(key);
      }
      return null;
    }
  }

  Future<void> write({required String key, required String? value}) async {
    try {
      await _raw.write(key: key, value: value);
    } catch (e) {
      debugPrint('SafeSecureStorage.write($key) error: $e');
      if (_isDecryptFailure(e)) {
        await _recoverFromDecryptFailure(key);
        try {
          await _raw.write(key: key, value: value);
        } catch (_) {}
      }
    }
  }

  Future<void> delete({required String key}) async {
    try {
      await _raw.delete(key: key);
    } catch (_) {}
  }

  Future<void> deleteAll() async {
    try {
      await _raw.deleteAll();
    } catch (_) {}
  }
}
