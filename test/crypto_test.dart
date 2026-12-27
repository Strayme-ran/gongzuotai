import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:gongzuotai/services/crypto_service.dart';

void main() {
  test('PBKDF2 加盐哈希可复现，不同盐得到不同结果', () async {
    final saltA = base64Encode(CryptoService.randomBytes(16));
    final saltB = base64Encode(CryptoService.randomBytes(16));

    final hashA1 = await CryptoService.hashPin('123456', saltA);
    final hashA2 = await CryptoService.hashPin('123456', saltA);
    final hashB = await CryptoService.hashPin('123456', saltB);
    final other = await CryptoService.hashPin('123457', saltA);

    expect(hashA1, hashA2);
    expect(hashA1, isNot(hashB));
    expect(hashA1, isNot(other));
    expect(CryptoService.constantTimeEquals(hashA1, hashA2), isTrue);
    expect(CryptoService.constantTimeEquals(hashA1, other), isFalse);
  });

  test('AES-256-GCM 加密后可解密，密码错误则失败', () async {
    final salt = CryptoService.randomBytes(16);
    final nonce = CryptoService.randomBytes(12);
    final plain = Uint8List.fromList(utf8.encode('本地任务数据 backup payload'));

    final key = await CryptoService.deriveKey('correct-horse', salt);
    final cipher = CryptoService.encryptGcm(key, nonce, plain);
    expect(cipher.length, greaterThan(plain.length));

    final decrypted = CryptoService.decryptGcm(key, nonce, cipher);
    expect(utf8.decode(decrypted), '本地任务数据 backup payload');

    final wrongKey = await CryptoService.deriveKey('wrong-password', salt);
    expect(
      () => CryptoService.decryptGcm(wrongKey, nonce, cipher),
      throwsA(anything),
    );
  });
}
