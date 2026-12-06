import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:pointycastle/api.dart';
import 'package:pointycastle/asymmetric/api.dart' as pcapi;
import 'package:pointycastle/asymmetric/oaep.dart';
import 'package:pointycastle/asymmetric/rsa.dart';
import 'package:pointycastle/block/aes.dart';
import 'package:pointycastle/block/modes/cbc.dart';

/// 酷狗登录/风控加密，对齐安卓 `net/KugouCrypto.kt`。
/// AES-CBC/PKCS7 + 裸 RSA(NoPadding) + RSA-OAEP-SHA256 + MD5。
class KugouCrypto {
  /// 标准版 RSA 公钥（SPKI base64，无 PEM 头尾）。
  static const String publicPem =
      'MIGfMA0GCSqGSIb3DQEBAQUAA4GNADCBiQKBgQDIAG7QOELSYoIJvTFJhMpe1s/gbjDJX51HBNnEl5HXqTW6lQ7LC8jr9fWZTwusknp+sVGzwd40MwP6U5yDE27M/X1+UR4tvOGOqp94TJtQ1EPnWGWXngpeIW5GxoQGao1rmYWAu6oi1z9XkChrsUdC6DJE5E221wf/4WLFxwAtRQIDAQAB';

  /// 概念版（lite）RSA 公钥，等级/会话兑换用。
  static const String litePublicPem =
      'MIGfMA0GCSqGSIb3DQEBAQUAA4GNADCBiQKBgQDECi0Np2UR87scwrvTr72L6oO01rBbbBPriSDFPxr3Z5syug0O24QyQO8bg27+0+4kBzTBTBOZ/WWU0WryL1JSXRTXLgFVxtzIY41Pe7lPOgsfTCn5kZcvKhYKJesKnnJDNr5/abvTGf+rHG3YRwsCHcQ08/q6ifSioBszvb3QiwIDAQAB';

  /// 风控 RSA-2048 公钥（SPKI DER 的 hex，OAEP-SHA256）。
  static const String riskSpkiHex =
      '30820122300d06092a864886f70d01010105000382010f003082010a0282010100a16dbe625a3c00b78f4904cfd31045945984387bc10fdb52facec30657ca12edd1cf3bd94da5f526d61b5f8f80554aa3e80473f0833e08a072a8616f6c737f5bae17c4d23eabbcf7e9a8c22f75532765b91bd302262b5cea819b8ab7b83507e1684ab49c2fa1c41590bc26c815f940d88b6b2d46d253bcf56c703f6be8e5426e0e5af63e20a9d3af23894cfb93d7234e5636c9f3004b2b2d83810afda4fa963e6110b46a51e4833d57c29aa3a3da49d29839619b5f78b6f91cc82a1bd9531c6d2707556ea3e50cf956f61e3fc4805ce7a2e0bebe1a225f2716dc1b8f85095544c5b86aecd2d63d1ffb57bd9db675408ab86c56fe05bb645fa05f3eaf1ed61aad0203010001';

  /// 风控 AES 固定 IV，ASCII "kugousecurity123"。
  static Uint8List get riskIv => Uint8List.fromList(utf8.encode('kugousecurity123'));

  /// 最近一次加密/解析失败原因，供真机诊断。
  static String lastError = '';

  // MARK: - 基础工具

  static String md5Hex(String s) => crypto.md5.convert(utf8.encode(s)).toString();

  static String randomKey([int len = 16]) {
    const chars = 'abcdefghijklmnopqrstuvwxyz0123456789';
    final r = Random.secure();
    return List.generate(len, (_) => chars[r.nextInt(chars.length)]).join();
  }

  static Uint8List hexToBytes(String hex) {
    final out = Uint8List(hex.length ~/ 2);
    for (var i = 0; i < out.length; i++) {
      out[i] = int.parse(hex.substring(i * 2, i * 2 + 2), radix: 16);
    }
    return out;
  }

  static String bytesToHex(Uint8List b, {bool upper = false}) {
    final sb = StringBuffer();
    for (final x in b) {
      final h = x.toRadixString(16).padLeft(2, '0');
      sb.write(upper ? h.toUpperCase() : h);
    }
    return sb.toString();
  }

  static String hexToBase64(String hex) {
    if (hex.isEmpty) return '';
    return base64Encode(hexToBytes(hex));
  }

  // MARK: - AES-CBC/PKCS7

  /// key = md5(tempKey) 的 32 位 hex 串按 UTF-8 作 32 字节密钥；iv = 末 16 字符。AES-256-CBC，hex 输出。
  static String? aesEncrypt(String text, String tempKey) {
    final keyHex = md5Hex(tempKey);
    final key = Uint8List.fromList(utf8.encode(keyHex));
    final iv = Uint8List.fromList(utf8.encode(keyHex.substring(keyHex.length - 16)));
    final out = _cbcEncrypt(key, iv, Uint8List.fromList(utf8.encode(text)));
    return out == null ? null : bytesToHex(out);
  }

  /// AES 解密 hex 密文，返回明文（secu_params 用）。
  static String? aesDecrypt(String hex, String tempKey) {
    final keyHex = md5Hex(tempKey);
    final key = Uint8List.fromList(utf8.encode(keyHex));
    final iv = Uint8List.fromList(utf8.encode(keyHex.substring(keyHex.length - 16)));
    final out = _cbcDecrypt(key, iv, hexToBytes(hex));
    return out == null ? null : utf8.decode(out, allowMalformed: true);
  }

  /// 固定 key/iv 的 AES-CBC/PKCS7，hex 输出。
  static String? aesEncryptFixed(String text, String key, String iv) =>
      _aesFixed(text, key, iv, base64Out: false);

  /// 固定 key/iv 的 AES-CBC/PKCS7，base64 输出。
  static String? aesEncryptBase64(String text, String key, String iv) =>
      _aesFixed(text, key, iv, base64Out: true);

  static String? _aesFixed(String text, String key, String iv,
      {required bool base64Out}) {
    final k = Uint8List.fromList(utf8.encode(key));
    final v = Uint8List.fromList(utf8.encode(iv));
    final out = _cbcEncrypt(k, v, Uint8List.fromList(utf8.encode(text)));
    if (out == null) return null;
    return base64Out ? base64Encode(out) : bytesToHex(out);
  }

  /// AES-128-CBC/PKCS7，原始 16 字节 key + 固定 iv，hex 输出（风控 edt 用）。
  static String? aesCbcRaw(Uint8List key, Uint8List iv, String text) {
    final out = _cbcEncrypt(key, iv, Uint8List.fromList(utf8.encode(text)));
    return out == null ? null : bytesToHex(out);
  }

  static Uint8List? _cbcEncrypt(Uint8List key, Uint8List iv, Uint8List data) {
    try {
      final cipher = CBCBlockCipher(AESEngine());
      cipher.init(true, ParametersWithIV(KeyParameter(key), iv));
      final padded = _pkcs7Pad(data, cipher.blockSize);
      final out = Uint8List(padded.length);
      var offset = 0;
      while (offset < padded.length) {
        cipher.processBlock(padded, offset, out, offset);
        offset += cipher.blockSize;
      }
      return out;
    } catch (e) {
      lastError = 'aesCbc: $e';
      return null;
    }
  }

  static Uint8List? _cbcDecrypt(Uint8List key, Uint8List iv, Uint8List data) {
    try {
      final cipher = CBCBlockCipher(AESEngine());
      cipher.init(false, ParametersWithIV(KeyParameter(key), iv));
      final out = Uint8List(data.length);
      var offset = 0;
      while (offset < data.length) {
        cipher.processBlock(data, offset, out, offset);
        offset += cipher.blockSize;
      }
      return _pkcs7Unpad(out);
    } catch (_) {
      return null;
    }
  }

  static Uint8List _pkcs7Pad(Uint8List data, int blockSize) {
    final pad = blockSize - (data.length % blockSize);
    final out = Uint8List(data.length + pad);
    out.setRange(0, data.length, data);
    for (var i = data.length; i < out.length; i++) {
      out[i] = pad;
    }
    return out;
  }

  static Uint8List _pkcs7Unpad(Uint8List data) {
    if (data.isEmpty) return data;
    final pad = data.last;
    if (pad < 1 || pad > data.length) return data;
    return Uint8List.fromList(data.sublist(0, data.length - pad));
  }

  // MARK: - RSA

  /// 裸 RSA（NoPadding）公钥加密，明文在前、末尾补零，返回大写 hex。
  static String? rsaEncryptRaw(String text, {String pem = publicPem}) {
    try {
      final der = base64Decode(pem.replaceAll('\n', ''));
      final pub = _spkiToPublicKey(der);
      if (pub == null) return null;
      final blockSize = pub.modulus!.bitLength ~/ 8;
      var msg = Uint8List.fromList(utf8.encode(text));
      if (msg.length < blockSize) {
        final padded = Uint8List(blockSize);
        padded.setRange(0, msg.length, msg);
        msg = padded;
      }
      final cipher = RSAEngine();
      cipher.init(true, PublicKeyParameter<pcapi.RSAPublicKey>(pub));
      final out = cipher.process(msg);
      return bytesToHex(out, upper: true);
    } catch (e) {
      lastError = 'rsa: $e';
      return null;
    }
  }

  /// RSA-OAEP-SHA256 加密原始字节（风控 sid：加密随机 AES key），返回 hex。
  static String? rsaOaepEncrypt(Uint8List plain, String spkiHex) {
    try {
      final der = hexToBytes(spkiHex);
      final pub = _spkiToPublicKey(der);
      if (pub == null) {
        lastError = 'oaep: spki parse null ($lastError)';
        return null;
      }
      final oaep = OAEPEncoding.withSHA256(RSAEngine());
      oaep.init(true, PublicKeyParameter<pcapi.RSAPublicKey>(pub));
      final out = oaep.process(plain);
      return bytesToHex(out);
    } catch (e) {
      lastError = 'oaep: $e';
      return null;
    }
  }

  // MARK: - SPKI DER 解析（提取 RSA modulus / exponent）

  static pcapi.RSAPublicKey? _spkiToPublicKey(Uint8List der) {
    try {
      final outer = _Tlv.parse(der, 0);
      if (outer == null) return null;
      // outer.value 是外层 SEQUENCE 的内容切片，后续偏移必须相对该切片归零。
      var p = 0;
      // AlgorithmIdentifier SEQUENCE（跳过）
      final alg = _Tlv.parse(outer.value, p);
      if (alg == null) return null;
      p = alg.next;
      final bitStr = _Tlv.parse(outer.value, p);
      if (bitStr == null) return null;
      // BIT STRING 首字节为未用位数
      final inner = bitStr.value.sublist(1);
      final rsaKey = _Tlv.parse(inner, 0);
      if (rsaKey == null) return null;
      // rsaKey.value 是内层切片，偏移同样相对该切片归零。
      var q = 0;
      final modTlv = _Tlv.parse(rsaKey.value, q);
      if (modTlv == null) return null;
      q = modTlv.next;
      final expTlv = _Tlv.parse(rsaKey.value, q);
      if (expTlv == null) return null;
      return pcapi.RSAPublicKey(
        _intFromBytes(modTlv.value),
        _intFromBytes(expTlv.value),
      );
    } catch (e) {
      lastError = 'spki: $e';
      return null;
    }
  }

  static BigInt _intFromBytes(Uint8List b) {
    if (b.isEmpty) return BigInt.zero;
    final hex = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
    return BigInt.parse(hex, radix: 16);
  }
}

class _Tlv {
  final int tag;
  final Uint8List value;
  final int next;
  _Tlv(this.tag, this.value, this.next);

  static _Tlv? parse(Uint8List d, int off) {
    if (off >= d.length) return null;
    var i = off + 1;
    var len = d[i];
    i++;
    if (len & 0x80 == 0x80) {
      final n = len & 0x7f;
      len = 0;
      for (var k = 0; k < n; k++) {
        len = len * 256 + d[i];
        i++;
      }
    }
    final value = Uint8List.fromList(d.sublist(i, i + len));
    return _Tlv(d[off], value, i + len);
  }
}
