import 'dart:convert';
import 'package:crypto/crypto.dart';

import 'base32.dart';
import 'license_secret.dart';

/// Result of a license-key verification attempt.
class Kme8Result {
  final bool ok;

  /// On success: the expiry date as "YYYY-MM-DD".
  /// On failure: a human-readable message (Bangla, matching kme.py's own
  /// messages so support conversations stay consistent across desktop
  /// and mobile).
  final String message;

  const Kme8Result(this.ok, this.message);
}

typedef Kme8LicenseVerifier = Kme8Result Function(String rawKey, String machineId);

/// Dart port of kme.py's kme_verify_key_kme8() (line ~1387 of
/// kme_pos_2026_FINAL_v7_68.py) -- same payload format, same base32
/// encoding, same HMAC-SHA256-truncated-to-16-hex-uppercase scheme,
/// same regex. The ONE deliberate difference (per the mobile-app scope
/// agreed with the client): `machineId` here is the phone's Android ID,
/// not the desktop's Windows machine id -- IMEI cannot be read by an
/// ordinary app on Android 10+ or on iOS at all, so Android ID is the
/// closest per-device equivalent. Nothing else about the verification
/// scheme was changed.
///
/// NOT replicated here (same scope note as kme_keygen.py's own
/// docstring for the desktop tool): the obfuscated anti-tamper
/// guard-file / grace-period bookkeeping that `_kme_db_guard()` and
/// `_kmeg_guard_read()/_kmeg_guard_write()` do on desktop. That is a
/// separate hardening layer, not core verification -- see the Phase A
/// README for why it's out of scope for this phase.
final RegExp _kme8KeyRe = RegExp(r'^KME8-[A-Z2-7]{32,72}-[0-9A-F]{16}$');

Kme8Result verifyKme8Key(
  String rawKey,
  String machineId, {
  String? secret,
  DateTime? now,
}) {
  final activeSecret = secret ?? kKme8LicenseSecret;
  if (activeSecret.isEmpty) {
    return const Kme8Result(
      false,
      'এই বিল্ডে লাইসেন্স সিস্টেম ঠিকভাবে কনফিগার করা হয়নি (secret missing) — ডেভেলপারকে জানান।',
    );
  }
  if (machineId.trim().isEmpty) {
    return const Kme8Result(
      false,
      'Device ID পাওয়া যায়নি। Android ID দিয়ে ডেভেলপারের কাছ থেকে License Key নিন।',
    );
  }

  final k = rawKey.replaceAll(RegExp(r'\s+'), '').toUpperCase();
  if (!_kme8KeyRe.hasMatch(k)) {
    return const Kme8Result(false, 'লাইসেন্স কী ফরম্যাট সঠিক নয় (KME8-… প্রত্যাশিত)।');
  }

  final partsOfKey = k.split('-');
  if (partsOfKey.length != 3) {
    return const Kme8Result(false, 'লাইসেন্স কী ফরম্যাট সঠিক নয় (KME8-… প্রত্যাশিত)।');
  }
  final body = partsOfKey[1];
  final sig = partsOfKey[2];

  String payload;
  List<String> parts;
  try {
    final decoded = Base32.decode(body);
    payload = utf8.decode(decoded);
    parts = payload.split('|');
  } catch (_) {
    return const Kme8Result(false, 'লাইসেন্স কী পড়া যায়নি — কপি-পেস্টে ভুল আছে কিনা দেখুন।');
  }
  if (parts.length != 4) {
    return const Kme8Result(false, 'লাইসেন্স কী-এর গঠন ঠিক নয়।');
  }
  final kmid = parts[1];
  final expiry = parts[2];

  final hmacDigest = Hmac(sha256, utf8.encode(activeSecret)).convert(utf8.encode(payload));
  final expect = hmacDigest.toString().substring(0, 16).toUpperCase();
  if (expect != sig) {
    return const Kme8Result(false, 'ভুল লাইসেন্স কী — স্বাক্ষর মিলেনি।');
  }

  if (kmid != machineId.trim().toUpperCase()) {
    return const Kme8Result(
      false,
      'ভুল বা অন্য ফোনের License Key! এই ডিভাইস আইডির জন্য সঠিক Key দিন।',
    );
  }

  DateTime expDate;
  try {
    final segs = expiry.split('-').map(int.parse).toList();
    if (segs.length != 3) throw const FormatException();
    expDate = DateTime(segs[0], segs[1], segs[2]);
    // DateTime normalizes invalid dates (for example February 31); a
    // license payload must contain a real calendar date instead.
    if (expDate.year != segs[0] || expDate.month != segs[1] || expDate.day != segs[2]) {
      throw const FormatException();
    }
  } catch (_) {
    return const Kme8Result(false, 'লাইসেন্স কী-এর মেয়াদের তারিখ ঠিক নয়।');
  }

  final today = now ?? DateTime.now();
  final todayDateOnly = DateTime(today.year, today.month, today.day);
  if (expDate.isBefore(todayDateOnly)) {
    return Kme8Result(
      false,
      'লাইসেন্সের মেয়াদ শেষ ($expiry)।\n'
      'সফটওয়্যার এখন ব্যবহার করা যাবে না। নতুন License Key দিয়ে Renew করুন।\n'
      'চালিয়ে যেতে ডেভেলপারের কাছ থেকে নতুন License Key নিন।',
    );
  }

  return Kme8Result(true, expiry);
}
