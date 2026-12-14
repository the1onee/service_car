import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:barrr/data/collections.dart';

/// يحفظ توكن الجهاز قبل تسجيل الدخول حتى يستطيع الأدمن مراسلة من نزّل التطبيق فقط.
class InstallTokenStore {
  static const _prefsKey = 'barrr_install_id';

  static Future<void> syncGuest() => sync();

  static Future<void> claim(String uid) => sync(uid: uid);

  static Future<void> sync({String? uid}) async {
    if (kIsWeb || Firebase.apps.isEmpty) return;
    final accountId = uid?.trim();
    try {
      final messaging = FirebaseMessaging.instance;
      final settings = await messaging.requestPermission(
        alert: true,
        badge: true,
        sound: true,
      );
      final allowed =
          settings.authorizationStatus == AuthorizationStatus.authorized ||
          settings.authorizationStatus == AuthorizationStatus.provisional;
      if (!allowed) return;

      final token = await messaging.getToken();
      if (token == null || token.length < 21) return;

      final installId = await _installId();
      await FirebaseFirestore.instance.collection(Cols.installTokens).doc(installId).set(
        {
          'token': token,
          'platform': defaultTargetPlatform.name,
          'updatedAt': FieldValue.serverTimestamp(),
          if (accountId != null && accountId.isNotEmpty) 'claimedUid': accountId,
          if (accountId != null && accountId.isNotEmpty)
            'claimedAt': FieldValue.serverTimestamp(),
        },
        SetOptions(merge: true),
      );
    } catch (e, st) {
      debugPrint('install token sync failed: $e\n$st');
    }
  }

  static Future<String> _installId() async {
    final prefs = await SharedPreferences.getInstance();
    final existing = prefs.getString(_prefsKey)?.trim() ?? '';
    if (existing.length >= 16 && existing.length <= 64) return existing;
    final bytes = List<int>.generate(16, (_) => Random.secure().nextInt(256));
    final id = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    await prefs.setString(_prefsKey, id);
    return id;
  }
}
