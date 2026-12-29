import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:barrr/core/constants.dart';
import 'package:barrr/core/phone.dart';
import 'package:barrr/legal/role_terms.dart';
import 'package:barrr/services/cars_catalog.dart';

enum UserRole { customer, technician, workshop, oilWorkshop, paintShop, admin }

enum VerificationStatus { pending, approved, rejected }

/// تصنيف ورشة الزيوت: وكالة أصلية أو موثوقة.
enum OilWorkshopTier { agency, trusted }

class AppUser {
  const AppUser({
    required this.id,
    required this.role,
    required this.name,
    required this.phone,
    this.address = '',
    this.photoUrl = '',
    this.idCard = '',
    this.ratingAvg = 5,
    this.ratingCount = 0,
    this.isOnline = false,
    this.geo,
    this.geoUpdatedAt,
    this.geoCapturedAt,
    this.serviceIds = const [],
    this.vehicleTypeIds = const [],
    this.specialtyId = '',
    this.specialtyAr = '',
    this.workshopOps = '',
    this.cityId = '',
    this.cityNameAr = '',
    this.oilWorkshopTier,
    this.verified = false,
    this.verificationStatus = VerificationStatus.pending,
    this.walletBalance = 0,
    this.commissionPercent = 0,
    this.yearFrom,
    this.yearTo,
    this.termsAcceptedVersion = '',
    this.savedCar,
  });

  final String id;
  final UserRole role;
  final String name;
  final String phone;
  final String address;

  /// رابط صورة الملف الشخصي (Cloudinary).
  final String photoUrl;

  /// رقم البطاقة الوطنية / هوية — اختياري.
  final String idCard;
  final double ratingAvg;
  final int ratingCount;
  final bool isOnline;
  final GeoPoint? geo;

  /// آخر تحديث GPS/موقع — للفنيين الميدانيين.
  final DateTime? geoUpdatedAt;
  final DateTime? geoCapturedAt;
  final List<String> serviceIds;

  /// أنواع السيارات التي يستطيع الفني العمل عليها (صالون، باص…).
  final List<String> vehicleTypeIds;

  /// معرّف الاختصاص من كتالوج الأدمن.
  final String specialtyId;

  /// اختصاص الورشة (نص معروض).
  final String specialtyAr;

  /// عمليات مهمة تقدّمها الورشة.
  final String workshopOps;

  /// مدينة الورشة (basra, baghdad…).
  final String cityId;
  final String cityNameAr;

  /// وكالة أصلية أو موثوقة — لورش الزيوت فقط.
  final OilWorkshopTier? oilWorkshopTier;
  final bool verified;
  final VerificationStatus verificationStatus;
  final double walletBalance;

  /// نسبة عمولة ورشة القطع (٥ تعني ٥٪). يحدّدها الأدمن عند التسجيل.
  final double commissionPercent;

  /// نطاق سنوات قطع الغيار التي تغطيها ورشة القطع.
  final int? yearFrom;
  final int? yearTo;

  /// آخر نسخة شروط استخدام وافق عليها المستخدم.
  final String termsAcceptedVersion;

  /// آخر سيارة طلب بها العميل — تُعرض في الطلب التالي.
  final SavedCustomerCar? savedCar;

  bool get hasAcceptedCurrentTerms =>
      termsAcceptedVersion.trim() == RoleTerms.versionFor(role);

  /// اسم حقيقي وليس فارغاً ولا رقم هاتف.
  bool get hasRealName {
    final n = name.trim();
    if (n.isEmpty || n == 'مستخدم') return false;
    return !nameLooksLikePhoneNumber(n, phone: phone);
  }

  bool get hasSavedAddress => address.trim().isNotEmpty && geo != null;

  /// فني ميداني (غسيل / سطحة / صيانة…) يعتمد على GPS لا عنوان ثابت.
  bool get usesLiveLocation => isTechnician;

  // Saved technician locations don't expire, including legacy points without a
  // timestamp. Timestamps only decide whether a replacement is newer.
  bool get hasSavedLiveGeo => geo != null;
  bool get hasFreshLiveGeo => hasSavedLiveGeo;
  DateTime? get savedGeoOrder =>
      geo == null ? null : geoCapturedAt ?? geoUpdatedAt;

  bool isNewerGeoFix(DateTime capturedAt) {
    final previous = savedGeoOrder;
    return previous == null || capturedAt.isAfter(previous);
  }

  /// يظهر بعد الدخول مرة واحدة حتى يُكمل الاسم (والعنوان للورش/العميل).
  bool get needsProfileSetup =>
      !hasRealName || (!usesLiveLocation && !hasSavedAddress);

  bool get isTechnician => role == UserRole.technician;
  bool get isWorkshop => role == UserRole.workshop;
  bool get isOilWorkshop => role == UserRole.oilWorkshop;
  bool get isPaintShop => role == UserRole.paintShop;
  bool get isAdmin => role == UserRole.admin;
  bool get isApproved =>
      verificationStatus == VerificationStatus.approved ||
      (verified && verificationStatus != VerificationStatus.rejected);

  bool get canReceiveJobs =>
      (isTechnician || isWorkshop || isOilWorkshop || isPaintShop) &&
      isApproved &&
      // ورش القطع والدهان لا تحتاج رصيداً لاستقبال العروض (مثل فلتر التوزيع).
      (isPaintShop ||
          isWorkshop ||
          walletBalance >= AppConstants.minWalletBalance);

  /// الورشة/الفني مقفل عند نقص الرصيد عن الحد الأدنى (ورش الدهان مستثناة).
  bool isWalletLocked([double? minBalance]) {
    if (isPaintShop) return false;
    final min = minBalance ?? AppConstants.minWalletBalance;
    return walletBalance < min;
  }

  double requiredTopUp([double? minBalance]) {
    final min = minBalance ?? AppConstants.minWalletBalance;
    final need = min - walletBalance;
    return need > 0 ? need : 0;
  }

  String get oilWorkshopTierLabel {
    return switch (oilWorkshopTier) {
      OilWorkshopTier.agency => 'وكالة أصلية',
      OilWorkshopTier.trusted => 'موثوقة',
      null => 'ورشة زيوت',
    };
  }

  Map<String, dynamic> toMap() => {
        'role': role.name,
        'name': name,
        'phone': phone,
        'address': address,
        'photoUrl': photoUrl,
        'idCard': idCard,
        'ratingAvg': ratingAvg,
        'ratingCount': ratingCount,
        'isOnline': isOnline,
        'geo': geo,
        if (geoUpdatedAt != null)
          'geoUpdatedAt': Timestamp.fromDate(geoUpdatedAt!),
        if (geoCapturedAt != null)
          'geoCapturedAt': Timestamp.fromDate(geoCapturedAt!),
        'serviceIds': serviceIds,
        'vehicleTypeIds': vehicleTypeIds,
        'specialtyId': specialtyId,
        'specialtyAr': specialtyAr,
        'workshopOps': workshopOps,
        'cityId': cityId,
        'cityNameAr': cityNameAr,
        if (oilWorkshopTier != null) 'oilWorkshopTier': oilWorkshopTier!.name,
        'verified': verified,
        'verificationStatus': verificationStatus.name,
        'walletBalance': walletBalance,
        'commissionPercent': commissionPercent,
        if (yearFrom != null) 'yearFrom': yearFrom,
        if (yearTo != null) 'yearTo': yearTo,
        if (termsAcceptedVersion.isNotEmpty)
          'termsAcceptedVersion': termsAcceptedVersion,
        if (savedCar != null) 'savedCar': savedCar!.toMap(),
      };

  factory AppUser.fromDoc(DocumentSnapshot<Map<String, dynamic>> doc) {
    return AppUser._fromData(doc.id, doc.data() ?? {});
  }

  factory AppUser.fromCache(Map<String, dynamic> raw) {
    final d = Map<String, dynamic>.from(raw);
    final geoRaw = d['geo'];
    if (geoRaw is Map) {
      final lat = (geoRaw['lat'] as num?)?.toDouble();
      final lng = (geoRaw['lng'] as num?)?.toDouble();
      d['geo'] = (lat != null && lng != null) ? GeoPoint(lat, lng) : null;
    }
    return AppUser._fromData(d['id'] as String? ?? '', d);
  }

  factory AppUser._fromData(String id, Map<String, dynamic> d) {
    final roleRaw = d['role'] as String?;
    final verifiedFlag = d['verified'] == true;
    final tierRaw = d['oilWorkshopTier'] as String?;
    return AppUser(
      id: id,
      role: UserRole.values.firstWhere(
        (r) => r.name == roleRaw,
        orElse: () => UserRole.customer,
      ),
      name: d['name'] as String? ?? '',
      phone: d['phone'] as String? ?? '',
      address: d['address'] as String? ?? '',
      photoUrl: d['photoUrl'] as String? ?? '',
      idCard: d['idCard'] as String? ?? '',
      ratingAvg: (d['ratingAvg'] as num?)?.toDouble() ?? 5,
      ratingCount: (d['ratingCount'] as num?)?.toInt() ?? 0,
      isOnline: d['isOnline'] == true,
      geo: d['geo'] as GeoPoint?,
      geoUpdatedAt: _readDateTime(d['geoUpdatedAt']),
      geoCapturedAt: _readDateTime(d['geoCapturedAt']),
      serviceIds: List<String>.from(d['serviceIds'] as List? ?? const []),
      vehicleTypeIds:
          List<String>.from(d['vehicleTypeIds'] as List? ?? const []),
      specialtyId: d['specialtyId'] as String? ?? '',
      specialtyAr: d['specialtyAr'] as String? ?? '',
      workshopOps: d['workshopOps'] as String? ?? '',
      cityId: d['cityId'] as String? ?? '',
      cityNameAr: d['cityNameAr'] as String? ?? '',
      oilWorkshopTier: () {
        if (tierRaw == null || tierRaw.isEmpty) return null;
        for (final t in OilWorkshopTier.values) {
          if (t.name == tierRaw) return t;
        }
        return null;
      }(),
      verified: verifiedFlag,
      verificationStatus: _statusOf(d['verificationStatus'], verifiedFlag),
      walletBalance: (d['walletBalance'] as num?)?.toDouble() ?? 0,
      commissionPercent: (d['commissionPercent'] as num?)?.toDouble() ?? 0,
      yearFrom: (d['yearFrom'] as num?)?.round(),
      yearTo: (d['yearTo'] as num?)?.round(),
      termsAcceptedVersion: d['termsAcceptedVersion'] as String? ?? '',
      savedCar: SavedCustomerCar.tryParse(d['savedCar']),
    );
  }

  static VerificationStatus _statusOf(Object? raw, bool verified) {
    final name = raw is String ? raw.trim().toLowerCase() : '';
    final status = VerificationStatus.values.firstWhere(
      (v) => v.name == name,
      orElse: () => VerificationStatus.pending,
    );
    if (status == VerificationStatus.pending && verified) {
      return VerificationStatus.approved;
    }
    return status;
  }

  static DateTime? _readDateTime(Object? raw) {
    if (raw is Timestamp) return raw.toDate();
    if (raw is DateTime) return raw;
    if (raw is int) {
      return DateTime.fromMillisecondsSinceEpoch(raw, isUtc: true).toLocal();
    }
    if (raw is Map) {
      final seconds = raw['_seconds'] ?? raw['seconds'];
      if (seconds is num) {
        return DateTime.fromMillisecondsSinceEpoch(
          seconds.round() * 1000,
          isUtc: true,
        ).toLocal();
      }
    }
    return null;
  }

  AppUser copyWith({
    String? name,
    String? phone,
    String? address,
    String? photoUrl,
    bool? isOnline,
    GeoPoint? geo,
    DateTime? geoUpdatedAt,
    DateTime? geoCapturedAt,
    List<String>? serviceIds,
    List<String>? vehicleTypeIds,
    String? specialtyId,
    String? specialtyAr,
    String? workshopOps,
    String? cityId,
    String? cityNameAr,
    OilWorkshopTier? oilWorkshopTier,
    bool? verified,
    VerificationStatus? verificationStatus,
    double? walletBalance,
    String? termsAcceptedVersion,
    SavedCustomerCar? savedCar,
  }) {
    return AppUser(
      id: id,
      role: role,
      name: name ?? this.name,
      phone: phone ?? this.phone,
      address: address ?? this.address,
      photoUrl: photoUrl ?? this.photoUrl,
      idCard: idCard,
      ratingAvg: ratingAvg,
      ratingCount: ratingCount,
      isOnline: isOnline ?? this.isOnline,
      geo: geo ?? this.geo,
      geoUpdatedAt: geoUpdatedAt ?? this.geoUpdatedAt,
      geoCapturedAt: geoCapturedAt ?? this.geoCapturedAt,
      serviceIds: serviceIds ?? this.serviceIds,
      vehicleTypeIds: vehicleTypeIds ?? this.vehicleTypeIds,
      specialtyId: specialtyId ?? this.specialtyId,
      specialtyAr: specialtyAr ?? this.specialtyAr,
      workshopOps: workshopOps ?? this.workshopOps,
      cityId: cityId ?? this.cityId,
      cityNameAr: cityNameAr ?? this.cityNameAr,
      oilWorkshopTier: oilWorkshopTier ?? this.oilWorkshopTier,
      verified: verified ?? this.verified,
      verificationStatus: verificationStatus ?? this.verificationStatus,
      walletBalance: walletBalance ?? this.walletBalance,
      commissionPercent: commissionPercent,
      yearFrom: yearFrom,
      yearTo: yearTo,
      termsAcceptedVersion: termsAcceptedVersion ?? this.termsAcceptedVersion,
      savedCar: savedCar ?? this.savedCar,
    );
  }
}
