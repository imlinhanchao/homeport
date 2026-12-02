import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'package:pointycastle/export.dart';

/// Pure-Dart AES-256-GCM cipher with PBKDF2-HMAC-SHA256 key wrapping for local vault storage.
class VaultCipher {
  static const String _cipherPrefix = 'v1:';
  static const int _ivLength = 12;
  static const int _macBits = 128;
  static const int _keyLength = 32;
  static const int _defaultIterations = 100000;

  static final Uint8List _appWrapKeyBase = Uint8List.fromList(
    utf8.encode('homeport-local-vault-wrap-v1-key'),
  );

  Uint8List? _dek;
  String? _installSaltB64;
  String? _wrappedDekPlain;
  String? _kekSaltB64;
  String? _wrappedDekMaster;
  int _kdfIterations = _defaultIterations;

  bool get isMasterPasswordEnabled =>
      _wrappedDekMaster != null && _wrappedDekMaster!.isNotEmpty;

  bool get isUnlocked => _dek != null;

  bool get isLocked => isMasterPasswordEnabled && _dek == null;

  static Uint8List randomBytes(int length) {
    final rng = Random.secure();
    final out = Uint8List(length);
    for (var i = 0; i < length; i++) {
      out[i] = rng.nextInt(256);
    }
    return out;
  }

  /// Derives a 32-byte Key Encryption Key (KEK) from a password and salt via PBKDF2-HMAC-SHA256.
  static Uint8List deriveKek(
    String password,
    Uint8List salt, {
    int iterations = _defaultIterations,
  }) {
    final derivator = PBKDF2KeyDerivator(HMac(SHA256Digest(), 64))
      ..init(Pbkdf2Parameters(salt, iterations, _keyLength));
    return derivator.process(Uint8List.fromList(utf8.encode(password)));
  }

  static Uint8List _deriveDeviceWrapKey(Uint8List installSalt) {
    final digest = SHA256Digest();
    final input = Uint8List(_appWrapKeyBase.length + installSalt.length);
    input.setAll(0, _appWrapKeyBase);
    input.setAll(_appWrapKeyBase.length, installSalt);
    return digest.process(input);
  }

  static String encryptWithKey(Uint8List key, String plaintext) {
    if (plaintext.isEmpty) return '';
    final iv = randomBytes(_ivLength);
    final cipher = GCMBlockCipher(AESEngine())
      ..init(
        true,
        AEADParameters(KeyParameter(key), _macBits, iv, Uint8List(0)),
      );
    final plainBytes = Uint8List.fromList(utf8.encode(plaintext));
    final cipherBytes = cipher.process(plainBytes);
    final combined = Uint8List(iv.length + cipherBytes.length);
    combined.setAll(0, iv);
    combined.setAll(iv.length, cipherBytes);
    return '$_cipherPrefix${base64Encode(combined)}';
  }

  static String decryptWithKey(Uint8List key, String ciphertext) {
    if (ciphertext.isEmpty) return '';
    if (!ciphertext.startsWith(_cipherPrefix)) {
      throw const FormatException('Unsupported ciphertext format');
    }
    final raw = base64Decode(ciphertext.substring(_cipherPrefix.length));
    if (raw.length <= _ivLength + (_macBits ~/ 8)) {
      throw const FormatException('Ciphertext too short');
    }
    final iv = raw.sublist(0, _ivLength);
    final payload = raw.sublist(_ivLength);
    final cipher = GCMBlockCipher(AESEngine())
      ..init(
        false,
        AEADParameters(KeyParameter(key), _macBits, iv, Uint8List(0)),
      );
    final plainBytes = cipher.process(payload);
    return utf8.decode(plainBytes);
  }

  /// Initializes cipher metadata from persisted JSON, generating a fresh DEK on first run.
  void loadFromJson(Map<String, dynamic>? json) {
    if (json == null || json.isEmpty) {
      _initFresh();
      return;
    }
    _installSaltB64 = json['install_salt'] as String?;
    _wrappedDekPlain = json['wrapped_dek_plain'] as String?;
    _kekSaltB64 = json['kek_salt'] as String?;
    _wrappedDekMaster = json['wrapped_dek_master'] as String?;
    _kdfIterations = (json['kdf_iterations'] as num?)?.toInt() ?? _defaultIterations;

    if (isMasterPasswordEnabled) {
      _dek = null;
      return;
    }

    if (_installSaltB64 != null &&
        _installSaltB64!.isNotEmpty &&
        _wrappedDekPlain != null &&
        _wrappedDekPlain!.isNotEmpty) {
      try {
        final installSalt = base64Decode(_installSaltB64!);
        final wrapKey = _deriveDeviceWrapKey(installSalt);
        final dekB64 = decryptWithKey(wrapKey, _wrappedDekPlain!);
        final decoded = base64Decode(dekB64);
        if (decoded.length == _keyLength) {
          _dek = decoded;
          return;
        }
      } catch (_) {
        // Fall through to fresh initialization if corrupted
      }
    }
    _initFresh();
  }

  void _initFresh() {
    final dek = randomBytes(_keyLength);
    final installSalt = randomBytes(16);
    final wrapKey = _deriveDeviceWrapKey(installSalt);
    _dek = dek;
    _installSaltB64 = base64Encode(installSalt);
    _wrappedDekPlain = encryptWithKey(wrapKey, base64Encode(dek));
    _kekSaltB64 = null;
    _wrappedDekMaster = null;
    _kdfIterations = _defaultIterations;
  }

  Map<String, dynamic> toJson() => {
        if (_installSaltB64 != null) 'install_salt': _installSaltB64,
        if (_wrappedDekPlain != null) 'wrapped_dek_plain': _wrappedDekPlain,
        if (_kekSaltB64 != null) 'kek_salt': _kekSaltB64,
        if (_wrappedDekMaster != null) 'wrapped_dek_master': _wrappedDekMaster,
        'kdf_iterations': _kdfIterations,
      };

  String encryptString(String plaintext) {
    if (plaintext.isEmpty) return '';
    final key = _dek;
    if (key == null) {
      throw StateError('Vault is locked');
    }
    return encryptWithKey(key, plaintext);
  }

  String decryptString(String ciphertext) {
    if (ciphertext.isEmpty) return '';
    final key = _dek;
    if (key == null) {
      throw StateError('Vault is locked');
    }
    return decryptWithKey(key, ciphertext);
  }

  String encryptJson(Map<String, dynamic> data) => encryptString(jsonEncode(data));

  Map<String, dynamic> decryptJson(String ciphertext) {
    if (ciphertext.isEmpty) return {};
    final raw = decryptString(ciphertext);
    if (raw.isEmpty) return {};
    final decoded = jsonDecode(raw);
    if (decoded is Map<String, dynamic>) return decoded;
    return {};
  }

  /// Wraps the current DEK with a user-supplied master password and clears plain device wrapping.
  void enableMasterPassword(String password, {int? iterations}) {
    final dek = _dek ?? randomBytes(_keyLength);
    _dek = dek;
    final salt = randomBytes(16);
    final iters = iterations ?? _defaultIterations;
    final kek = deriveKek(password, salt, iterations: iters);
    _kekSaltB64 = base64Encode(salt);
    _kdfIterations = iters;
    _wrappedDekMaster = encryptWithKey(kek, base64Encode(dek));
    _wrappedDekPlain = null;
  }

  /// Attempts to unlock the DEK with the master password; returns true on success.
  bool unlockWithPassword(String password) {
    if (!isMasterPasswordEnabled) return true;
    if (_kekSaltB64 == null || _wrappedDekMaster == null) return false;
    try {
      final salt = base64Decode(_kekSaltB64!);
      final kek = deriveKek(password, salt, iterations: _kdfIterations);
      final dekB64 = decryptWithKey(kek, _wrappedDekMaster!);
      final decoded = base64Decode(dekB64);
      if (decoded.length != _keyLength) return false;
      _dek = decoded;
      return true;
    } catch (_) {
      return false;
    }
  }

  bool changeMasterPassword(String oldPassword, String newPassword) {
    if (!unlockWithPassword(oldPassword)) return false;
    enableMasterPassword(newPassword, iterations: _kdfIterations);
    return true;
  }

  bool disableMasterPassword(String password) {
    if (!unlockWithPassword(password)) return false;
    final dek = _dek;
    if (dek == null) return false;
    final installSalt = (_installSaltB64 != null && _installSaltB64!.isNotEmpty)
        ? base64Decode(_installSaltB64!)
        : randomBytes(16);
    _installSaltB64 = base64Encode(installSalt);
    final wrapKey = _deriveDeviceWrapKey(installSalt);
    _wrappedDekPlain = encryptWithKey(wrapKey, base64Encode(dek));
    _kekSaltB64 = null;
    _wrappedDekMaster = null;
    return true;
  }

  void lock() {
    if (isMasterPasswordEnabled) {
      _dek = null;
    }
  }
}
