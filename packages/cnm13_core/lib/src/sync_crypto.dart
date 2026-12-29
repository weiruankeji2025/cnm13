import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

/// 账号同步零知识加密（v0.7.0）：纯 Dart 实现 SHA-256 / HMAC /
/// PBKDF2-HMAC-SHA256 / AES-256-GCM，零第三方依赖。
///
/// 设计（见 workspace/cnm13-account/DESIGN.md）：
/// - 随机主密钥 MK 加密同步数据；密码经 PBKDF2(600k) 派生 KEK 包裹 MK；
/// - auth_key 与加密钥分离派生，只用于向服务器证明身份；
/// - 恢复码独立包裹一份 MK，忘密码可重置；同步口令永不上传；
/// - 服务器只存密文与 wrapped MK，拖库也解不开节点。
/// 正确性由标准测试向量锁定（test/sync_test.dart：SHA-256 FIPS 180-4、
/// PBKDF2 RFC 7914、AES-GCM NIST 向量）。

const int kPbkdf2Iterations = 600000;
const String kSyncAad = 'cnm13-sync-v1';

final Random _secureRandom = Random.secure();

Uint8List secureRandomBytes(int n) =>
    Uint8List.fromList(List.generate(n, (_) => _secureRandom.nextInt(256)));

String b64(List<int> bytes) => base64Encode(bytes);
Uint8List unb64(String s) => base64Decode(s);

/* ---------------- SHA-256 (FIPS 180-4) ---------------- */

const List<int> _shaK = [
  0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1,
  0x923f82a4, 0xab1c5ed5, 0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3,
  0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174, 0xe49b69c1, 0xefbe4786,
  0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
  0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147,
  0x06ca6351, 0x14292967, 0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13,
  0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85, 0xa2bfe8a1, 0xa81a664b,
  0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
  0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a,
  0x5b9cca4f, 0x682e6ff3, 0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208,
  0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
];

int _rotr(int x, int n) => ((x >> n) | (x << (32 - n))) & 0xffffffff;

Uint8List sha256(List<int> data) {
  final h = <int>[
    0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
    0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19,
  ];
  final bitLen = data.length * 8;
  final padded = BytesBuilder()
    ..add(data)
    ..addByte(0x80);
  while (padded.length % 64 != 56) {
    padded.addByte(0);
  }
  final lenBytes = ByteData(8)..setUint64(0, bitLen);
  padded.add(lenBytes.buffer.asUint8List());
  final msg = padded.toBytes();
  final w = List<int>.filled(64, 0);
  for (var block = 0; block < msg.length; block += 64) {
    for (var i = 0; i < 16; i++) {
      final o = block + i * 4;
      w[i] = (msg[o] << 24) | (msg[o + 1] << 16) | (msg[o + 2] << 8) | msg[o + 3];
    }
    for (var i = 16; i < 64; i++) {
      final s0 = _rotr(w[i - 15], 7) ^ _rotr(w[i - 15], 18) ^ (w[i - 15] >> 3);
      final s1 = _rotr(w[i - 2], 17) ^ _rotr(w[i - 2], 19) ^ (w[i - 2] >> 10);
      w[i] = (w[i - 16] + s0 + w[i - 7] + s1) & 0xffffffff;
    }
    var a = h[0], b = h[1], c = h[2], d = h[3];
    var e = h[4], f = h[5], g = h[6], hh = h[7];
    for (var i = 0; i < 64; i++) {
      final s1 = _rotr(e, 6) ^ _rotr(e, 11) ^ _rotr(e, 25);
      final ch = (e & f) ^ ((~e & 0xffffffff) & g);
      final t1 = (hh + s1 + ch + _shaK[i] + w[i]) & 0xffffffff;
      final s0 = _rotr(a, 2) ^ _rotr(a, 13) ^ _rotr(a, 22);
      final maj = (a & b) ^ (a & c) ^ (b & c);
      final t2 = (s0 + maj) & 0xffffffff;
      hh = g; g = f; f = e;
      e = (d + t1) & 0xffffffff;
      d = c; c = b; b = a;
      a = (t1 + t2) & 0xffffffff;
    }
    h[0] = (h[0] + a) & 0xffffffff;
    h[1] = (h[1] + b) & 0xffffffff;
    h[2] = (h[2] + c) & 0xffffffff;
    h[3] = (h[3] + d) & 0xffffffff;
    h[4] = (h[4] + e) & 0xffffffff;
    h[5] = (h[5] + f) & 0xffffffff;
    h[6] = (h[6] + g) & 0xffffffff;
    h[7] = (h[7] + hh) & 0xffffffff;
  }
  final out = ByteData(32);
  for (var i = 0; i < 8; i++) {
    out.setUint32(i * 4, h[i]);
  }
  return out.buffer.asUint8List();
}

Uint8List hmacSha256(List<int> key, List<int> data) {
  var k = key.length > 64 ? sha256(key) : Uint8List.fromList(key);
  final ipad = Uint8List(64);
  final opad = Uint8List(64);
  for (var i = 0; i < 64; i++) {
    final kb = i < k.length ? k[i] : 0;
    ipad[i] = kb ^ 0x36;
    opad[i] = kb ^ 0x5c;
  }
  return sha256([...opad, ...sha256([...ipad, ...data])]);
}

/// PBKDF2-HMAC-SHA256。600k 次在纯 Dart 下约 1-3 秒（视设备），
/// UI 调用方应在 isolate/异步中执行并给进度提示。
Uint8List pbkdf2Sha256(
  List<int> password,
  List<int> salt, {
  int iterations = kPbkdf2Iterations,
  int keyLength = 32,
}) {
  final out = BytesBuilder();
  var blockIndex = 1;
  while (out.length < keyLength) {
    var u = hmacSha256(password, [
      ...salt,
      (blockIndex >> 24) & 0xff,
      (blockIndex >> 16) & 0xff,
      (blockIndex >> 8) & 0xff,
      blockIndex & 0xff,
    ]);
    final t = Uint8List.fromList(u);
    for (var i = 1; i < iterations; i++) {
      u = hmacSha256(password, u);
      for (var j = 0; j < t.length; j++) {
        t[j] ^= u[j];
      }
    }
    out.add(t);
    blockIndex++;
  }
  return Uint8List.fromList(out.toBytes().sublist(0, keyLength));
}

/* ---------------- AES-256 (FIPS 197) 加密方向 ---------------- */

const List<int> _sbox = [
  0x63,0x7c,0x77,0x7b,0xf2,0x6b,0x6f,0xc5,0x30,0x01,0x67,0x2b,0xfe,0xd7,0xab,0x76,
  0xca,0x82,0xc9,0x7d,0xfa,0x59,0x47,0xf0,0xad,0xd4,0xa2,0xaf,0x9c,0xa4,0x72,0xc0,
  0xb7,0xfd,0x93,0x26,0x36,0x3f,0xf7,0xcc,0x34,0xa5,0xe5,0xf1,0x71,0xd8,0x31,0x15,
  0x04,0xc7,0x23,0xc3,0x18,0x96,0x05,0x9a,0x07,0x12,0x80,0xe2,0xeb,0x27,0xb2,0x75,
  0x09,0x83,0x2c,0x1a,0x1b,0x6e,0x5a,0xa0,0x52,0x3b,0xd6,0xb3,0x29,0xe3,0x2f,0x84,
  0x53,0xd1,0x00,0xed,0x20,0xfc,0xb1,0x5b,0x6a,0xcb,0xbe,0x39,0x4a,0x4c,0x58,0xcf,
  0xd0,0xef,0xaa,0xfb,0x43,0x4d,0x33,0x85,0x45,0xf9,0x02,0x7f,0x50,0x3c,0x9f,0xa8,
  0x51,0xa3,0x40,0x8f,0x92,0x9d,0x38,0xf5,0xbc,0xb6,0xda,0x21,0x10,0xff,0xf3,0xd2,
  0xcd,0x0c,0x13,0xec,0x5f,0x97,0x44,0x17,0xc4,0xa7,0x7e,0x3d,0x64,0x5d,0x19,0x73,
  0x60,0x81,0x4f,0xdc,0x22,0x2a,0x90,0x88,0x46,0xee,0xb8,0x14,0xde,0x5e,0x0b,0xdb,
  0xe0,0x32,0x3a,0x0a,0x49,0x06,0x24,0x5c,0xc2,0xd3,0xac,0x62,0x91,0x95,0xe4,0x79,
  0xe7,0xc8,0x37,0x6d,0x8d,0xd5,0x4e,0xa9,0x6c,0x56,0xf4,0xea,0x65,0x7a,0xae,0x08,
  0xba,0x78,0x25,0x2e,0x1c,0xa6,0xb4,0xc6,0xe8,0xdd,0x74,0x1f,0x4b,0xbd,0x8b,0x8a,
  0x70,0x3e,0xb5,0x66,0x48,0x03,0xf6,0x0e,0x61,0x35,0x57,0xb9,0x86,0xc1,0x1d,0x9e,
  0xe1,0xf8,0x98,0x11,0x69,0xd9,0x8e,0x94,0x9b,0x1e,0x87,0xe9,0xce,0x55,0x28,0xdf,
  0x8c,0xa1,0x89,0x0d,0xbf,0xe6,0x42,0x68,0x41,0x99,0x2d,0x0f,0xb0,0x54,0xbb,0x16,
];

int _xtime(int x) => ((x << 1) ^ ((x & 0x80) != 0 ? 0x1b : 0)) & 0xff;

class _Aes256 {
  _Aes256(List<int> key) : _roundKeys = _expand(key);
  final List<Uint8List> _roundKeys;

  static List<Uint8List> _expand(List<int> key) {
    // Nk=8, Nr=14, 共 60 个字。
    final w = List<Uint8List>.generate(60, (_) => Uint8List(4));
    for (var i = 0; i < 8; i++) {
      w[i].setRange(0, 4, key.sublist(i * 4, i * 4 + 4));
    }
    var rcon = 1;
    for (var i = 8; i < 60; i++) {
      var temp = Uint8List.fromList(w[i - 1]);
      if (i % 8 == 0) {
        temp = Uint8List.fromList([
          _sbox[temp[1]] ^ rcon,
          _sbox[temp[2]],
          _sbox[temp[3]],
          _sbox[temp[0]],
        ]);
        rcon = _xtime(rcon);
      } else if (i % 8 == 4) {
        temp = Uint8List.fromList([for (final b in temp) _sbox[b]]);
      }
      for (var j = 0; j < 4; j++) {
        w[i][j] = w[i - 8][j] ^ temp[j];
      }
    }
    return List.generate(15, (r) {
      final rk = Uint8List(16);
      for (var c = 0; c < 4; c++) {
        rk.setRange(c * 4, c * 4 + 4, w[r * 4 + c]);
      }
      return rk;
    });
  }

  Uint8List encryptBlock(List<int> input) {
    final s = Uint8List.fromList(input); // 列优先：s[col*4+row]
    void addRoundKey(int r) {
      for (var i = 0; i < 16; i++) {
        s[i] ^= _roundKeys[r][i];
      }
    }

    addRoundKey(0);
    for (var round = 1; round <= 14; round++) {
      for (var i = 0; i < 16; i++) {
        s[i] = _sbox[s[i]];
      }
      // ShiftRows
      final t = Uint8List.fromList(s);
      for (var row = 0; row < 4; row++) {
        for (var col = 0; col < 4; col++) {
          s[col * 4 + row] = t[((col + row) % 4) * 4 + row];
        }
      }
      if (round < 14) {
        // MixColumns
        for (var col = 0; col < 4; col++) {
          final o = col * 4;
          final a0 = s[o], a1 = s[o + 1], a2 = s[o + 2], a3 = s[o + 3];
          s[o] = _xtime(a0) ^ (_xtime(a1) ^ a1) ^ a2 ^ a3;
          s[o + 1] = a0 ^ _xtime(a1) ^ (_xtime(a2) ^ a2) ^ a3;
          s[o + 2] = a0 ^ a1 ^ _xtime(a2) ^ (_xtime(a3) ^ a3);
          s[o + 3] = (_xtime(a0) ^ a0) ^ a1 ^ a2 ^ _xtime(a3);
        }
      }
      addRoundKey(round);
    }
    return s;
  }
}

/* ---------------- AES-256-GCM (NIST SP 800-38D) ---------------- */

Uint8List _ghashMul(Uint8List x, Uint8List y) {
  // GF(2^128)，约化多项式 x^128 + x^7 + x^2 + x + 1（GCM 位序）。
  final z = Uint8List(16);
  final v = Uint8List.fromList(y);
  for (var i = 0; i < 16; i++) {
    for (var bit = 7; bit >= 0; bit--) {
      if ((x[i] >> bit) & 1 == 1) {
        for (var j = 0; j < 16; j++) {
          z[j] ^= v[j];
        }
      }
      final lsb = v[15] & 1;
      for (var j = 15; j > 0; j--) {
        v[j] = (v[j] >> 1) | ((v[j - 1] & 1) << 7);
      }
      v[0] >>= 1;
      if (lsb == 1) v[0] ^= 0xe1;
    }
  }
  return z;
}

Uint8List _ghash(Uint8List h, List<int> aad, List<int> ciphertext) {
  var y = Uint8List(16);
  void absorb(List<int> data) {
    for (var off = 0; off < data.length; off += 16) {
      final block = Uint8List(16);
      final end = min(off + 16, data.length);
      block.setRange(0, end - off, data.sublist(off, end));
      for (var i = 0; i < 16; i++) {
        block[i] ^= y[i];
      }
      y = _ghashMul(block, h);
    }
  }

  absorb(aad);
  absorb(ciphertext);
  final lenBlock = ByteData(16)
    ..setUint64(0, aad.length * 8)
    ..setUint64(8, ciphertext.length * 8);
  final lb = lenBlock.buffer.asUint8List();
  for (var i = 0; i < 16; i++) {
    lb[i] ^= y[i];
  }
  return _ghashMul(lb, h);
}

Uint8List _gcmCrypt(_Aes256 aes, Uint8List j0, List<int> data) {
  final out = Uint8List(data.length);
  final counter = Uint8List.fromList(j0);
  for (var off = 0; off < data.length; off += 16) {
    // inc32
    final bd = ByteData.sublistView(counter);
    bd.setUint32(12, (bd.getUint32(12) + 1) & 0xffffffff);
    final keyStream = aes.encryptBlock(counter);
    final end = min(off + 16, data.length);
    for (var i = off; i < end; i++) {
      out[i] = data[i] ^ keyStream[i - off];
    }
  }
  return out;
}

class GcmResult {
  GcmResult(this.ciphertext, this.tag);
  final Uint8List ciphertext;
  final Uint8List tag;
}

/// AES-256-GCM 加密，IV 必须 12 字节随机且同钥不重用。
GcmResult aes256GcmEncrypt(
  List<int> key,
  List<int> iv,
  List<int> plaintext, {
  List<int> aad = const [],
}) {
  assert(key.length == 32 && iv.length == 12);
  final aes = _Aes256(key);
  final h = aes.encryptBlock(Uint8List(16));
  final j0 = Uint8List(16)
    ..setRange(0, 12, iv)
    ..[15] = 1;
  final ct = _gcmCrypt(aes, j0, plaintext);
  final s = _ghash(h, aad, ct);
  final ej0 = aes.encryptBlock(j0);
  final tag = Uint8List(16);
  for (var i = 0; i < 16; i++) {
    tag[i] = s[i] ^ ej0[i];
  }
  return GcmResult(ct, tag);
}

/// 解密并验 tag；tag 不符（密文被篡改/口令错误）抛 FormatException。
Uint8List aes256GcmDecrypt(
  List<int> key,
  List<int> iv,
  List<int> ciphertext,
  List<int> tag, {
  List<int> aad = const [],
}) {
  assert(key.length == 32 && iv.length == 12 && tag.length == 16);
  final aes = _Aes256(key);
  final h = aes.encryptBlock(Uint8List(16));
  final j0 = Uint8List(16)
    ..setRange(0, 12, iv)
    ..[15] = 1;
  final s = _ghash(h, aad, ciphertext);
  final ej0 = aes.encryptBlock(j0);
  var diff = 0;
  for (var i = 0; i < 16; i++) {
    diff |= (s[i] ^ ej0[i]) ^ tag[i]; // 常量时间比较
  }
  if (diff != 0) {
    throw const FormatException('密文校验失败：数据被篡改或口令不正确');
  }
  return _gcmCrypt(aes, j0, ciphertext);
}

/* ---------------- 同步信封 / 密钥包裹 / 恢复码 ---------------- */

/// 用 MK 加密同步明文，产出信封 JSON 字符串（上传服务器的 ciphertext）。
String encryptSyncBlob(Uint8List masterKey, String plaintextJson) {
  final iv = secureRandomBytes(12);
  final r = aes256GcmEncrypt(masterKey, iv, utf8.encode(plaintextJson),
      aad: utf8.encode(kSyncAad));
  return jsonEncode({
    'v': 1,
    'iv': b64(iv),
    'ciphertext': b64(r.ciphertext),
    'tag': b64(r.tag),
  });
}

String decryptSyncBlob(Uint8List masterKey, String envelopeJson) {
  final j = jsonDecode(envelopeJson) as Map<String, dynamic>;
  if (j['v'] != 1) throw const FormatException('不支持的同步数据版本');
  final pt = aes256GcmDecrypt(
    masterKey,
    unb64(j['iv'] as String),
    unb64(j['ciphertext'] as String),
    unb64(j['tag'] as String),
    aad: utf8.encode(kSyncAad),
  );
  return utf8.decode(pt);
}

/// 密码派生：同一密码+salt 派生 64 字节，前半 KEK 包裹 MK，
/// 后半经 SHA-256 成 auth_key 交服务器验身份，两者互不可推。
class DerivedKeys {
  DerivedKeys(this.kek, this.authKeyB64);
  final Uint8List kek;
  final String authKeyB64;
}

DerivedKeys deriveKeys(String password, List<int> salt,
    {int iterations = kPbkdf2Iterations}) {
  final dk = pbkdf2Sha256(utf8.encode(password), salt,
      iterations: iterations, keyLength: 64);
  return DerivedKeys(
    Uint8List.fromList(dk.sublist(0, 32)),
    b64(sha256(dk.sublist(32, 64))),
  );
}

/// 用 KEK 包裹 MK → base64(iv|ct|tag)。
String wrapMasterKey(Uint8List kek, Uint8List masterKey) {
  final iv = secureRandomBytes(12);
  final r = aes256GcmEncrypt(kek, iv, masterKey,
      aad: utf8.encode('$kSyncAad-wrap'));
  return b64([...iv, ...r.ciphertext, ...r.tag]);
}

Uint8List unwrapMasterKey(Uint8List kek, String wrappedB64) {
  final raw = unb64(wrappedB64);
  if (raw.length != 12 + 32 + 16) {
    throw const FormatException('包裹密钥格式不正确');
  }
  return aes256GcmDecrypt(
    kek,
    raw.sublist(0, 12),
    raw.sublist(12, 44),
    raw.sublist(44, 60),
    aad: utf8.encode('$kSyncAad-wrap'),
  );
}

/// 恢复码：32 字节随机 → Crockford Base32 分组（8 组×? ），
/// 形如 XXXX-XXXX-... 共 52 字符含校验位，离线保存。
const String _b32Alphabet = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';

String generateRecoveryCode() {
  final raw = secureRandomBytes(32);
  final withCheck = [...raw, sha256(raw)[0]];
  final sb = StringBuffer();
  var buffer = 0, bits = 0, count = 0;
  for (final byte in withCheck) {
    buffer = (buffer << 8) | byte;
    bits += 8;
    while (bits >= 5) {
      bits -= 5;
      sb.write(_b32Alphabet[(buffer >> bits) & 31]);
      if (++count % 4 == 0) sb.write('-');
    }
  }
  if (bits > 0) {
    sb.write(_b32Alphabet[(buffer << (5 - bits)) & 31]);
    count++;
  }
  var s = sb.toString();
  if (s.endsWith('-')) s = s.substring(0, s.length - 1);
  return s;
}

/// 解析恢复码 → 32 字节种子；格式/校验位不对抛 FormatException。
Uint8List parseRecoveryCode(String code) {
  final clean = code.toUpperCase().replaceAll(RegExp(r'[\s-]'), '');
  final out = <int>[];
  var buffer = 0, bits = 0;
  for (final ch in clean.split('')) {
    final v = _b32Alphabet.indexOf(ch);
    if (v < 0) throw const FormatException('恢复码含有无效字符');
    buffer = (buffer << 5) | v;
    bits += 5;
    if (bits >= 8) {
      bits -= 8;
      out.add((buffer >> bits) & 0xff);
    }
  }
  if (out.length != 33) throw const FormatException('恢复码长度不正确');
  final seed = out.sublist(0, 32);
  if (sha256(seed)[0] != out[32]) {
    throw const FormatException('恢复码校验位不正确，请检查抄写');
  }
  return Uint8List.fromList(seed);
}

/// 恢复码派生 KEK 与 recovery_auth_key（与密码派生同构，salt 固定用途标签）。
DerivedKeys deriveRecoveryKeys(Uint8List seed) {
  final dk = pbkdf2Sha256(seed, utf8.encode('$kSyncAad-recovery'),
      iterations: kPbkdf2Iterations, keyLength: 64);
  return DerivedKeys(
    Uint8List.fromList(dk.sublist(0, 32)),
    b64(sha256(dk.sublist(32, 64))),
  );
}
