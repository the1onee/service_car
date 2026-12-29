import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:barrr/core/constants.dart';
import 'package:barrr/models/job.dart';

/// مهلة العرض من وقت السيرفر، لا من ساعة الهاتف.
/// إذا كانت ساعة الجهاز متأخرة يُحفظ expiresAt قبل createdAt فيختفي الطلب.
DateTime resolveOfferExpiry({
  DateTime? createdAt,
  DateTime? expiresAt,
  int? windowSeconds,
}) {
  if (createdAt != null && windowSeconds != null && windowSeconds > 0) {
    return createdAt.add(Duration(seconds: windowSeconds));
  }
  if (expiresAt == null) {
    return DateTime.now().add(const Duration(days: 365));
  }
  if (createdAt != null && !expiresAt.isAfter(createdAt)) {
    final seconds = (windowSeconds != null && windowSeconds > 0)
        ? windowSeconds
        : AppConstants.quoteWindowSeconds;
    return createdAt.add(Duration(seconds: seconds));
  }
  return expiresAt;
}

enum OfferStatus { pending, submitted, accepted, expired, rejected }

class JobOffer {
  const JobOffer({
    required this.id,
    required this.jobId,
    required this.technicianId,
    required this.status,
    required this.expiresAt,
    this.serviceId = '',
    this.providerKind = '',
    this.serviceTitle,
    this.vehicleTypeTitle,
    this.approxLocation,
    this.initialPrice,
    this.technicianName,
    this.ratingAvg = 5,
    this.distanceKm,
    this.verified = false,
    this.partName = '',
    this.carMake = '',
    this.carModel = '',
    this.partCondition = '',
    this.warrantyDays = 0,
    this.warrantyNote = '',
    this.deliveryType = '',
    this.vendorNote = '',
    this.oilWorkshopTier = '',
    this.specialtyAr = '',
    this.partImageUrl = '',
    this.partNote = '',
    this.carYear = '',
    this.oilTypeId = '',
    this.oilTypeName = '',
    this.cylinders = 0,
    this.liters = 0,
    this.includeOilFilter = false,
    this.landmark = '',
    this.washPackageId = '',
    this.washPackageName = '',
    this.pickupLabel = '',
    this.pickupLocation,
    this.dropoffLocation,
    this.dropoffLabel = '',
    this.createdAt,
  });

  final String id;
  final String jobId;
  final String technicianId;
  final OfferStatus status;
  final DateTime expiresAt;
  /// وقت إنشاء العرض — لإخفاء الطلبات الأقدم من يوم في لوحة الورشة.
  final DateTime? createdAt;
  final String serviceId;
  final String providerKind;
  final String? serviceTitle;
  final String? vehicleTypeTitle;
  final GeoPoint? approxLocation;
  final double? initialPrice;
  final String? technicianName;
  final double ratingAvg;
  final double? distanceKm;
  final bool verified;
  final String partName;
  final String carMake;
  final String carModel;
  final String partCondition;
  final int warrantyDays;
  final String warrantyNote;
  final String deliveryType;
  final String vendorNote;
  /// agency | trusted — لورش الزيوت.
  final String oilWorkshopTier;
  final String specialtyAr;
  final String partImageUrl;
  final String partNote;
  final String carYear;
  final String oilTypeId;
  final String oilTypeName;
  final int cylinders;
  final double liters;
  final bool includeOilFilter;
  final String landmark;
  final String washPackageId;
  final String washPackageName;
  final String pickupLabel;
  /// نقطة التحميل الدقيقة (سطحة) — للخريطة قبل قبول العميل.
  final GeoPoint? pickupLocation;
  final GeoPoint? dropoffLocation;
  final String dropoffLabel;

  bool get isAgencyOilWorkshop => oilWorkshopTier == 'agency';
  bool get isTrustedOilWorkshop => oilWorkshopTier == 'trusted';

  /// عروض بلا مهلة قصيرة (قطع / زيوت) — لا تُغلق بعد دقائق.
  bool get isOpenEnded =>
      expiresAt.difference(DateTime.now()).inHours >= 12;

  bool get hasOilDetails =>
      oilTypeName.isNotEmpty ||
      oilTypeId.isNotEmpty ||
      cylinders > 0 ||
      liters > 0;

  bool get hasWashDetails =>
      washPackageName.isNotEmpty ||
      washPackageId.isNotEmpty;

  bool get hasTowDetails =>
      dropoffLabel.isNotEmpty ||
      dropoffLocation != null ||
      pickupLabel.isNotEmpty ||
      partName.contains('سطحة');

  bool get isPartsOrder =>
      serviceId == 'parts' || providerKind == 'workshop';

  bool get isOilOrder =>
      serviceId == 'oil' || providerKind == 'oilWorkshop';

  bool get isWashOrder => serviceId == 'wash';

  bool get isTowOrder => serviceId == 'towing';

  bool get isPaintOrder =>
      serviceId == 'paint' ||
      providerKind == 'paintShop' ||
      providerKind == 'paint_shop';

  String get washDisplayTitle => Job.washServiceTitle;

  String get washPackageLabel {
    final pkg = washPackageName.trim();
    if (pkg.isNotEmpty) return pkg;
    final part = partName.trim();
    if (part.isNotEmpty) return part;
    return '';
  }

  String get oilDisplayTitle {
    if (oilTypeName.trim().isNotEmpty) return oilTypeName.trim();
    if (partName.trim().isNotEmpty) return partName.trim();
    return serviceTitle ?? 'تبديل زيت';
  }

  String get carSummary {
    final parts = <String>[
      if (carMake.trim().isNotEmpty) carMake.trim(),
      if (carModel.trim().isNotEmpty) carModel.trim(),
      if (carYear.trim().isNotEmpty) carYear.trim(),
    ];
    return parts.join(' ');
  }

  int remainingSeconds() {
    final s = expiresAt.difference(DateTime.now()).inSeconds;
    return s < 0 ? 0 : s;
  }

  factory JobOffer.fromDoc(DocumentSnapshot<Map<String, dynamic>> doc) {
    final d = doc.data() ?? {};
    final raw = d['status'] as String? ?? 'pending';
    return JobOffer(
      id: doc.id,
      jobId: d['jobId'] as String? ?? '',
      technicianId: d['technicianId'] as String? ?? '',
      status: OfferStatus.values.firstWhere(
        (e) => e.name == raw,
        orElse: () => OfferStatus.pending,
      ),
      expiresAt: resolveOfferExpiry(
        createdAt: (d['createdAt'] as Timestamp?)?.toDate(),
        expiresAt: (d['expiresAt'] as Timestamp?)?.toDate(),
        windowSeconds: (d['windowSeconds'] as num?)?.toInt(),
      ),
      serviceId: d['serviceId'] as String? ?? '',
      providerKind: d['providerKind'] as String? ?? '',
      serviceTitle: d['serviceTitle'] as String?,
      vehicleTypeTitle: d['vehicleTypeTitle'] as String?,
      approxLocation: d['approxLocation'] as GeoPoint?,
      initialPrice: (d['initialPrice'] as num?)?.toDouble(),
      technicianName: d['technicianName'] as String?,
      ratingAvg: (d['ratingAvg'] as num?)?.toDouble() ?? 5,
      distanceKm: (d['distanceKm'] as num?)?.toDouble(),
      verified: d['verified'] == true,
      partName: d['partName'] as String? ?? '',
      carMake: d['carMake'] as String? ?? '',
      carModel: d['carModel'] as String? ?? '',
      partCondition: d['partCondition'] as String? ?? '',
      warrantyDays: (d['warrantyDays'] as num?)?.toInt() ?? 0,
      warrantyNote: d['warrantyNote'] as String? ?? '',
      deliveryType: d['deliveryType'] as String? ?? '',
      vendorNote: d['vendorNote'] as String? ?? '',
      oilWorkshopTier: d['oilWorkshopTier'] as String? ?? '',
      specialtyAr: d['specialtyAr'] as String? ?? '',
      partImageUrl: d['partImageUrl'] as String? ?? '',
      partNote: d['partNote'] as String? ?? '',
      carYear: d['carYear'] as String? ?? '',
      oilTypeId: d['oilTypeId'] as String? ?? '',
      oilTypeName: d['oilTypeName'] as String? ?? '',
      cylinders: (d['cylinders'] as num?)?.toInt() ?? 0,
      liters: (d['liters'] as num?)?.toDouble() ?? 0,
      includeOilFilter: d['includeOilFilter'] == true,
      landmark: d['landmark'] as String? ?? '',
      washPackageId: d['washPackageId'] as String? ?? '',
      washPackageName: d['washPackageName'] as String? ?? '',
      pickupLabel: d['pickupLabel'] as String? ?? '',
      pickupLocation: d['pickupLocation'] as GeoPoint?,
      dropoffLocation: d['dropoffLocation'] as GeoPoint?,
      dropoffLabel: d['dropoffLabel'] as String? ?? '',
      createdAt: (d['createdAt'] as Timestamp?)?.toDate(),
    );
  }
}
