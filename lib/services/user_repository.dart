import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:barrr/legal/role_terms.dart';
import 'package:barrr/core/constants.dart';
import 'package:barrr/core/phone.dart';
import 'package:barrr/data/collections.dart';
import 'package:barrr/data/service_catalog.dart';
import 'package:barrr/models/app_user.dart';
import 'package:barrr/models/service_item.dart';
import 'package:barrr/models/oil_type.dart';
import 'package:barrr/models/vehicle_type.dart';
import 'package:barrr/models/wallet_entry.dart';
import 'package:barrr/models/wallet_top_up.dart';
import 'package:barrr/services/cars_catalog.dart';

enum OnlineBlock { none, pending, rejected, lowBalance, locationRequired }

class OnlineResult {
  const OnlineResult.ok()
      : block = OnlineBlock.none,
        balance = 0,
        minBalance = 0;

  const OnlineResult.blocked(
    this.block, {
    this.balance = 0,
    this.minBalance = 0,
  });

  final OnlineBlock block;
  final double balance;
  final double minBalance;

  bool get ok => block == OnlineBlock.none;
}

class UserRepository {
  UserRepository({
    FirebaseFirestore? db,
    Stream<AppUser?> Function(String uid)? watchOverride,
  })  : _injected = db,
        _watchOverride = watchOverride;

  final FirebaseFirestore? _injected;
  final Stream<AppUser?> Function(String uid)? _watchOverride;
  FirebaseFirestore get _db => _injected ?? FirebaseFirestore.instance;
  final _userStreams = <String, Stream<AppUser?>>{};
  final _loginTouched = <String>{};
  final _walletStreams = <String, Stream<List<WalletEntry>>>{};
  final _topUpStreams = <String, Stream<List<WalletTopUp>>>{};

  DocumentReference<Map<String, dynamic>> _userRef(String uid) =>
      _db.collection(Cols.users).doc(uid);

  Stream<AppUser?> watch(String uid) {
    final override = _watchOverride;
    if (override != null) return override(uid);
    return _userStreams.putIfAbsent(
      uid,
      () => _userRef(uid).snapshots().where((d) {
        // لقطة الكاش الفارغة تصل قبل السيرفر وتُظهر «لا توجد بيانات» بالخطأ.
        return d.exists || !d.metadata.isFromCache;
      }).map((d) {
        final user = d.exists ? AppUser.fromDoc(d) : null;
        if (user != null) saveCachedProfile(user);
        return user;
      }),
    );
  }

  /// يُسقط بث الملف المخزّن ليُعاد الاشتراك بعد خطأ.
  void resetWatch(String uid) => _userStreams.remove(uid);

  /// يسجّل آخر دخول مرة واحدة في كل جلسة حتى يظهر في لوحة التحكم.
  Future<void> touchLastLogin(String uid) async {
    if (uid.isEmpty || _loginTouched.contains(uid)) return;
    _loginTouched.add(uid);
    try {
      await _userRef(uid).update({'lastLoginAt': FieldValue.serverTimestamp()});
    } catch (_) {
      _loginTouched.remove(uid);
    }
  }

  Future<AppUser?> get(String uid) async {
    final d = await _userRef(uid).get();
    return d.exists ? AppUser.fromDoc(d) : null;
  }

  Stream<List<AppUser>> watchTechnicians() {
    return _db
        .collection(Cols.users)
        .where('role', isEqualTo: 'technician')
        .limit(100)
        .snapshots()
        .map((s) => s.docs.map(AppUser.fromDoc).toList());
  }

  /// التوكن في مجموعة منفصلة لا يقرأها إلا صاحبها والسيرفر.
  Future<void> updateFcm(
    String uid,
    String token, {
    bool androidOverlay = false,
    String? liveActivityToken,
  }) async {
    final ref = _db.collection(Cols.userTokens).doc(uid);
    try {
      await ref.set({
        'token': token,
        'updatedAt': FieldValue.serverTimestamp(),
        if (androidOverlay) 'androidOverlay': true,
        if (liveActivityToken != null) 'liveActivityToken': liveActivityToken,
      });
    } on FirebaseException catch (error) {
      if (error.code != 'permission-denied' ||
          (!androidOverlay && liveActivityToken == null)) {
        rethrow;
      }
      await ref.set({
        'token': token,
        'updatedAt': FieldValue.serverTimestamp(),
      });
    }
  }

  /// عند تسجيل الخروج: إيقاف الاستقبال ومسح توكن الدفع.
  Future<void> clearPushSession(String uid) async {
    await _userRef(uid).set({'isOnline': false}, SetOptions(merge: true));
    await _db.collection(Cols.userTokens).doc(uid).delete();
  }

  Future<OnlineResult> setOnline(String uid, bool online) async {
    final user = await get(uid);
    if (!online) {
      await _userRef(uid).set({'isOnline': false}, SetOptions(merge: true));
      return const OnlineResult.ok();
    }
    if (user == null ||
        (!user.isTechnician &&
            !user.isWorkshop &&
            !user.isOilWorkshop &&
            !user.isPaintShop)) {
      return const OnlineResult.blocked(OnlineBlock.pending);
    }
    if (user.verificationStatus == VerificationStatus.rejected &&
        !user.verified) {
      return const OnlineResult.blocked(OnlineBlock.rejected);
    }
    if (!user.isApproved) {
      return const OnlineResult.blocked(OnlineBlock.pending);
    }
    if (user.isTechnician || user.isOilWorkshop) {
      final settings = await _db.collection(Cols.appSettings).doc('main').get();
      final min = (settings.data()?['minWalletBalance'] as num?)?.toDouble() ??
          AppConstants.minWalletBalance;
      if (user.walletBalance < min) {
        return OnlineResult.blocked(
          OnlineBlock.lowBalance,
          balance: user.walletBalance,
          minBalance: min,
        );
      }
    }
    if (user.isTechnician && !user.hasSavedLiveGeo) {
      return const OnlineResult.blocked(OnlineBlock.locationRequired);
    }
    final patch = <String, dynamic>{'isOnline': true};
    if (user.isWorkshop) {
      if (user.serviceIds.isEmpty) {
        patch['serviceIds'] = const ['parts'];
      }
    } else if (user.isOilWorkshop) {
      if (user.serviceIds.isEmpty) {
        patch['serviceIds'] = const ['oil'];
      }
      if (user.vehicleTypeIds.isEmpty) {
        patch['vehicleTypeIds'] = seedVehicleTypes.map((t) => t.id).toList();
      }
    } else if (user.isPaintShop) {
      if (user.serviceIds.isEmpty) {
        patch['serviceIds'] = seedServices
            .where((s) => s.id == 'paint' || s.category == 'paint')
            .map((s) => s.id)
            .toList();
        if ((patch['serviceIds'] as List).isEmpty) {
          patch['serviceIds'] = const ['paint'];
        }
      }
    } else {
      final fieldIds = await _activeFieldServiceIds();
      if (user.serviceIds.isEmpty) {
        patch['serviceIds'] = fieldIds.isNotEmpty
            ? fieldIds
            : seedServices
                .where(
                    (s) => s.id != 'oil' && s.id != 'parts' && s.id != 'paint')
                .map((s) => s.id)
                .toList();
      } else if (fieldIds.isNotEmpty &&
          user.serviceIds.every((id) => !fieldIds.contains(id))) {
        // ترقية من معرفات قديمة (technician/battery…) إلى كتالوج الأدمن الحالي.
        patch['serviceIds'] = fieldIds;
      }
      if (user.vehicleTypeIds.isEmpty) {
        patch['vehicleTypeIds'] = seedVehicleTypes.map((t) => t.id).toList();
      }
    }
    await _userRef(uid).set(patch, SetOptions(merge: true));
    return const OnlineResult.ok();
  }

  /// Unordered location update for the oil-workshop flow.
  Future<void> setGeo(String uid, GeoPoint geo) {
    return _userRef(uid).set({
      'geo': geo,
      'geoUpdatedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
  }

  Future<void> setTechnicianGeo(
    String uid,
    GeoPoint geo, {
    required DateTime capturedAt,
  }) async {
    final ref = _userRef(uid);
    await _db.runTransaction((tx) async {
      final doc = await tx.get(ref);
      if (!doc.exists) return;
      final user = AppUser.fromDoc(doc);
      // Re-read on retries: an older fix can finish after a newer write, even
      // from another device. Compare capture times, not commit times.
      if (!user.isTechnician || !user.isNewerGeoFix(capturedAt)) return;
      tx.update(ref, {
        'geo': geo,
        'geoCapturedAt': Timestamp.fromDate(capturedAt),
        'geoUpdatedAt': FieldValue.serverTimestamp(),
      });
    });
  }

  Future<void> setAddressAndGeo(String uid, {required String address, required GeoPoint geo}) {
    return _userRef(uid).set({
      'address': address,
      'geo': geo,
      'geoUpdatedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
  }

  /// يحفظ آخر سيارة للعميل — كتابة صغيرة لا تؤخر الطلب.
  Future<void> setSavedCar(String uid, SavedCustomerCar car) {
    return _userRef(uid).set({
      'savedCar': car.toMap(),
    }, SetOptions(merge: true));
  }

  Future<void> acceptTerms(String uid, {required UserRole role}) {
    return _userRef(uid).set({
      'termsAcceptedVersion': RoleTerms.versionFor(role),
      'termsAcceptedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
  }

  Future<void> updateProfile(
    String uid, {
    String? name,
    String? photoUrl,
  }) {
    final patch = <String, dynamic>{};
    if (name != null) {
      final trimmed = name.trim();
      if (trimmed.isNotEmpty) patch['name'] = trimmed;
    }
    if (photoUrl != null) {
      patch['photoUrl'] = photoUrl.trim();
    }
    if (patch.isEmpty) return Future.value();
    return _userRef(uid).set(patch, SetOptions(merge: true));
  }

  /// يحفظ رقم هاتف عراقي بعد التسجيل (Google/بريد بلا رقم).
  /// يستخدم [Cols.phoneRegistry] لأن استعلام users بالهاتف ممنوع بقواعد القراءة.
  Future<void> updatePhone(String uid, String rawPhone) async {
    final e164 = normalizeIraqiPhone(rawPhone);
    if (!looksLikeIraqiMobile(e164)) {
      throw const FormatException('رقم الهاتف غير صالح. مثال: 07701234567');
    }
    final phoneKey = e164.replaceAll('+', '');
    final regRef = _db.collection(Cols.phoneRegistry).doc(phoneKey);
    final userRef = _userRef(uid);

    await _db.runTransaction((tx) async {
      final userSnap = await tx.get(userRef);
      final previous = (userSnap.data()?['phone'] as String?)?.trim() ?? '';
      final prevKey = previous.isEmpty
          ? ''
          : normalizeIraqiPhone(previous).replaceAll('+', '');
      final oldRef = prevKey.isNotEmpty && prevKey != phoneKey
          ? _db.collection(Cols.phoneRegistry).doc(prevKey)
          : null;

      final regSnap = await tx.get(regRef);
      final oldSnap = oldRef == null ? null : await tx.get(oldRef);

      if (regSnap.exists) {
        final owner = regSnap.data()?['uid'] as String? ?? '';
        if (owner.isNotEmpty && owner != uid) {
          throw FirebaseAuthException(
            code: 'phone-already-registered',
            message: 'هذا الرقم مستخدم لحساب آخر.',
          );
        }
      }

      if (!regSnap.exists) {
        tx.set(regRef, {
          'uid': uid,
          'phone': e164,
          'updatedAt': FieldValue.serverTimestamp(),
        });
      } else {
        tx.set(
          regRef,
          {
            'uid': uid,
            'phone': e164,
            'updatedAt': FieldValue.serverTimestamp(),
          },
          SetOptions(merge: true),
        );
      }

      if (oldRef != null &&
          oldSnap != null &&
          oldSnap.exists &&
          (oldSnap.data()?['uid'] as String? ?? '') == uid) {
        tx.delete(oldRef);
      }

      tx.set(userRef, {'phone': e164}, SetOptions(merge: true));
    });
  }

  Future<void> setServiceIds(String uid, List<String> ids) {
    return _userRef(uid).set({'serviceIds': ids}, SetOptions(merge: true));
  }

  Future<void> setVehicleTypeIds(String uid, List<String> ids) {
    return _userRef(uid).set({'vehicleTypeIds': ids}, SetOptions(merge: true));
  }

  Stream<List<WalletEntry>> watchWalletEntries(String uid) {
    return _walletStreams.putIfAbsent(uid, () => _db
        .collection(Cols.walletEntries)
        .where('userId', isEqualTo: uid)
        .orderBy('createdAt', descending: true)
        .limit(40)
        .snapshots()
        .map((s) => s.docs.map(WalletEntry.fromDoc).toList()));
  }

  Stream<List<WalletTopUp>> watchWalletTopUps(String uid) {
    return _topUpStreams.putIfAbsent(uid, () => _db
        .collection(Cols.walletTopUps)
        .where('technicianId', isEqualTo: uid)
        .limit(30)
        .snapshots()
        .map((s) {
      final list = s.docs.map(WalletTopUp.fromDoc).toList();
      list.sort((a, b) {
        final at = a.createdAt?.millisecondsSinceEpoch ?? 0;
        final bt = b.createdAt?.millisecondsSinceEpoch ?? 0;
        return bt.compareTo(at);
      });
      return list.take(20).toList();
    }));
  }

  Future<String> createWalletTopUp({
    required String technicianId,
    required double amount,
    required String transferPhone,
    String receiptUrl = '',
    String transferNote = '',
  }) async {
    if (amount <= 0) {
      throw ArgumentError('المبلغ يجب أن يكون أكبر من صفر.');
    }
    final phone = transferPhone.trim();
    if (phone.isEmpty) {
      throw ArgumentError('رقم الهاتف الذي حوّلتَ منه مطلوب.');
    }
    final ref = await _db.collection(Cols.walletTopUps).add({
      'technicianId': technicianId,
      'amount': amount,
      'receiptUrl': receiptUrl.trim(),
      'transferPhone': phone,
      'transferNote': transferNote.trim(),
      'status': 'pending',
      'rejectReason': '',
      'walletEntryId': '',
      'reviewedBy': '',
      'createdAt': FieldValue.serverTimestamp(),
      'reviewedAt': null,
    });
    return ref.id;
  }

  String walletHint(AppUser user, {required double minBalance}) {
    final min = minBalance.toStringAsFixed(0);
    final bal = user.walletBalance.toStringAsFixed(0);
    return 'رصيد المحفظة $bal د.ع — الحد الأدنى لاستقبال الطلبات $min د.ع';
  }

  Future<void> setVerification({
    required String uid,
    required bool approved,
  }) {
    return _userRef(uid).set({
      'verified': approved,
      'verificationStatus':
          approved ? VerificationStatus.approved.name : VerificationStatus.rejected.name,
      if (!approved) 'isOnline': false,
    }, SetOptions(merge: true));
  }

  /// يجهّز serviceIds/vehicleTypes للمزوّد المعتمد. النشاط يبقى بيد المزوّد.
  Future<void> ensureProviderReady(String uid) async {
    final user = await get(uid);
    if (user == null) return;
    if (!user.isTechnician &&
        !user.isWorkshop &&
        !user.isOilWorkshop &&
        !user.isPaintShop) {
      return;
    }
    if (!user.isApproved) return;
    final patch = <String, dynamic>{};
    if (user.isWorkshop) {
      if (user.serviceIds.isEmpty) patch['serviceIds'] = const ['parts'];
    } else if (user.isOilWorkshop) {
      if (user.serviceIds.isEmpty) patch['serviceIds'] = const ['oil'];
      if (user.vehicleTypeIds.isEmpty) {
        patch['vehicleTypeIds'] = seedVehicleTypes.map((t) => t.id).toList();
      }
    } else if (user.isPaintShop) {
      if (user.serviceIds.isEmpty) {
        patch['serviceIds'] = seedServices
            .where((s) => s.id == 'paint' || s.category == 'paint')
            .map((s) => s.id)
            .toList();
        if ((patch['serviceIds'] as List).isEmpty) {
          patch['serviceIds'] = const ['paint'];
        }
      }
    } else {
      final fieldIds = await _activeFieldServiceIds();
      if (user.serviceIds.isEmpty) {
        patch['serviceIds'] = fieldIds.isNotEmpty
            ? fieldIds
            : seedServices
                .where((s) => s.id != 'oil' && s.id != 'parts' && s.id != 'paint')
                .map((s) => s.id)
                .toList();
      } else if (fieldIds.isNotEmpty &&
          user.serviceIds.every((id) => !fieldIds.contains(id))) {
        patch['serviceIds'] = fieldIds;
      }
      if (user.vehicleTypeIds.isEmpty) {
        patch['vehicleTypeIds'] = seedVehicleTypes.map((t) => t.id).toList();
      }
    }
    if (patch.isEmpty) return;
    await _userRef(uid).set(patch, SetOptions(merge: true));
  }

  /// خدمات ميدانية نشطة من كتالوج Firestore (ليست زيوت/قطع/دهان).
  Future<List<String>> _activeFieldServiceIds() async {
    try {
      final snap = await _db
          .collection(Cols.services)
          .where('active', isEqualTo: true)
          .limit(100)
          .get();
      final ids = <String>[];
      for (final doc in snap.docs) {
        final data = doc.data();
        final kind = (data['providerKind'] as String? ?? '').trim();
        final id = doc.id;
        if (id == 'oil' || id == 'parts' || id == 'paint') continue;
        if (kind == 'parts_shop' ||
            kind == 'oilWorkshop' ||
            kind == 'paint_shop' ||
            kind == 'paintShop') {
          continue;
        }
        ids.add(id);
      }
      return ids;
    } catch (_) {
      return const [];
    }
  }

  /// ستريم جديد في كل استدعاء — الستريمات بعد `.map` أحادية الاستماع
  /// ولا تُعاد إعادة استخدامها بأمان بعد إلغاء الاشتراك (تبديل التبويبات).
  Stream<List<ServiceItem>> watchServices() {
    return _db
        .collection(Cols.services)
        .where('active', isEqualTo: true)
        .limit(100)
        .snapshots()
        .map((s) {
      if (s.docs.isEmpty) return seedServices.where((e) => e.active).toList();
      final list =
          s.docs.map((d) => ServiceItem.fromMap(d.id, d.data())).toList();
      list.sort((a, b) {
        final byOrder = a.sortOrder.compareTo(b.sortOrder);
        if (byOrder != 0) return byOrder;
        return a.titleAr.compareTo(b.titleAr);
      });
      return list;
    });
  }

  Stream<List<VehicleType>> watchVehicleTypes() {
    return _db
        .collection(Cols.vehicleTypes)
        .where('active', isEqualTo: true)
        .limit(100)
        .snapshots()
        .map((s) {
      if (s.docs.isEmpty) {
        return seedVehicleTypes.where((e) => e.active).toList();
      }
      final list =
          s.docs.map((d) => VehicleType.fromMap(d.id, d.data())).toList();
      list.sort((a, b) {
        final byOrder = a.sortOrder.compareTo(b.sortOrder);
        if (byOrder != 0) return byOrder;
        return a.nameAr.compareTo(b.nameAr);
      });
      return list.isEmpty ? seedVehicleTypes : list;
    });
  }

  Stream<List<OilType>> watchOilTypes() {
    return _db
        .collection(Cols.oilTypes)
        .where('active', isEqualTo: true)
        .limit(100)
        .snapshots()
        .map((s) {
      final list =
          s.docs.map((d) => OilType.fromMap(d.id, d.data())).toList();
      list.sort((a, b) {
        final byOrder = a.sortOrder.compareTo(b.sortOrder);
        if (byOrder != 0) return byOrder;
        return a.nameAr.compareTo(b.nameAr);
      });
      return list;
    });
  }
}

const _cachedProfileKey = 'cached_app_user_v1';

Future<void> saveCachedProfile(AppUser user) async {
  final prefs = await SharedPreferences.getInstance();
  final map = user.toMap();
  map['id'] = user.id;
  final geo = user.geo;
  map['geo'] = geo == null
      ? null
      : <String, double>{'lat': geo.latitude, 'lng': geo.longitude};
  map['geoUpdatedAt'] = user.geoUpdatedAt?.millisecondsSinceEpoch;
  map['geoCapturedAt'] = user.geoCapturedAt?.millisecondsSinceEpoch;
  await prefs.setString(_cachedProfileKey, jsonEncode(map));
}

Future<AppUser?> readCachedProfile() async {
  final prefs = await SharedPreferences.getInstance();
  final raw = prefs.getString(_cachedProfileKey);
  if (raw == null || raw.isEmpty) return null;
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! Map) return null;
    return AppUser.fromCache(Map<String, dynamic>.from(decoded));
  } catch (_) {
    return null;
  }
}

Future<void> clearCachedProfile() async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.remove(_cachedProfileKey);
}
