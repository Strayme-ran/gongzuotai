import 'dart:convert';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:pointycastle/export.dart';

/// 本地加密工具：PBKDF2-HMAC-SHA256 派生密钥 + AES-256-GCM 认证加密。
class CryptoService {
  CryptoService._();

  static const int _iterations = 120000;
  static const int keyLength = 32;

  static Uint8List randomBytes(int length) {
    final random = Random.secure();
    return Uint8List.fromList(
      List<int>.generate(length, (_) => random.nextInt(256)),
    );
  }

  static Uint8List deriveKeySync(String password, Uint8List salt) {
    final derivator = PBKDF2KeyDerivator(HMac(SHA256Digest(), 64))
      ..init(Pbkdf2Parameters(salt, _iterations, keyLength));
    return derivator.process(Uint8List.fromList(utf8.encode(password)));
  }

  static Future<Uint8List> deriveKey(String password, Uint8List salt) {
    // 派生在独立 isolate 执行，避免阻塞 UI。
    final saltCopy = Uint8List.fromList(salt);
    return Isolate.run(() => deriveKeySync(password, saltCopy));
  }

  static String newSalt() => base64Encode(randomBytes(16));

  /// PIN 仅保存加盐哈希，不保存明文。
  static Future<String> hashPin(String pin, String saltBase64) async {
    final key = await deriveKey(pin, base64Decode(saltBase64));
    return base64Encode(key);
  }

  static bool constantTimeEquals(String a, String b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
    }
    return diff == 0;
  }

  static Uint8List encryptGcm(Uint8List key, Uint8List nonce, Uint8List plain) {
    final cipher = GCMBlockCipher(AESEngine())
      ..init(true, AEADParameters(KeyParameter(key), 128, nonce, Uint8List(0)));
    return cipher.process(plain);
  }

  static Uint8List decryptGcm(
    Uint8List key,
    Uint8List nonce,
    Uint8List cipherText,
  ) {
    final cipher = GCMBlockCipher(
      AESEngine(),
    )..init(false, AEADParameters(KeyParameter(key), 128, nonce, Uint8List(0)));
    return cipher.process(cipherText);
  }
}
