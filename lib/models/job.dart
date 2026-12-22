import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:barrr/data/service_catalog.dart';
import 'package:barrr/models/job_offer.dart';
import 'package:barrr/models/warranty.dart';

enum JobStatus {
  dispatching,
  offerPending,
  comparing,
  quoted,
  /// العميل قبل المزوّد، والمزوّد مشغول بطلب آخر ولم يبدأ هذا الطلب بعد.
  providerQueued,
  cancelled,
  noTechnician,
  enRoute,
  arrived,
  finalQuote,
  inProgress,
  completed,
  rated,
}

enum MatchingMode { emergency, quotes }

/// تسمية حالة قطعة الغيار التي يختارها العميل.
String partConditionLabel(String code) {
  return switch (code) {
    'oem' => 'أصلي وكالة',
    'aftermarket' => 'تجاري',
    'used' => 'مستعمل تفصيخ',
    _ => code,
  };
}

JobStatus jobStatusFrom(String? raw) {
  return JobStatus.values.firstWhere(
    (s) => s.name == raw,
    orElse: () => JobStatus.dispatching,
  );
}

MatchingMode matchingModeFrom(String? raw, [String? serviceId]) {
  if (raw == MatchingMode.emergency.name) return MatchingMode.emergency;
  if (raw == MatchingMode.quotes.name) return MatchingMode.quotes;
  return isEmergencyService(serviceId ?? '')
      ? MatchingMode.emergency
      : MatchingMode.quotes;
}

class Job {
  const Job({
    required this.id,
    required this.customerId,
    required this.serviceId,
    required this.status,
    required this.approxLocation,
    required this.createdAt,
    this.matchingMode = MatchingMode.quotes,
    this.technicianId,
    this.technicianName,
    this.serviceTitle,
    this.vehicleTypeId,
    this.vehicleTypeTitle,
    this.exactLocation,
    this.initialPrice,
    this.finalPrice,
    this.receivedAmount,
    this.commissionAmount,
    this.commissionRate,
    this.warranty = const Warranty(enabled: false),
    this.ratings = const JobRatings(),
    this.dispatchRound = 1,
    this.expiresAt,
    this.exactLat,
    this.exactLng,
    this.cancelledBy = '',
    this.cancelReason = '',
    this.useWallet = false,
    this.walletReserve = 0,
    this.walletApplied,
    this.changeAmount,
    this.partName = '',
    this.partCondition = '',
    this.partNote = '',
    this.partImageUrl = '',
    this.shippedPartImageUrl = '',
    this.carMake = '',
    this.carModel = '',
    this.carYear = '',
    this.carBrandId = '',
    this.carModelId = '',
    this.customerPhone = '',
    this.deliveryAddress = '',
    this.providerKind = '',
    this.specialtyId = '',
    this.specialtyAr = '',
    this.vendorNote = '',
    this.oilTypeId = '',
    this.oilTypeName = '',
    this.cylinders = 0,
    this.liters = 0,
    this.includeOilFilter = false,
    this.landmark = '',
    this.washPackageId = '',
    this.washPackageName = '',
    this.pickupLabel = '',
    this.dropoffLocation,
    this.dropoffLabel = '',
  });

  final String id;
  final String customerId;
  final String? technicianId;
  final String? technicianName;
  final String serviceId;
  final String? serviceTitle;
  final String? vehicleTypeId;
  final String? vehicleTypeTitle;
  final JobStatus status;
  final MatchingMode matchingMode;
  final GeoPoint approxLocation;
  final GeoPoint? exactLocation;
  final double? exactLat;
  final double? exactLng;
  final double? initialPrice;
  final double? finalPrice;
  final double? receivedAmount;
  final double? commissionAmount;
  /// لقطة نسبة العمولة وقت إنشاء الطلب (كسر، مثل 0.10).
  final double? commissionRate;
  final Warranty warranty;
  final JobRatings ratings;
  final int dispatchRound;
  final DateTime? expiresAt;
  final DateTime createdAt;
  final String cancelledBy;
  final String cancelReason;
  final bool useWallet;
  final double walletReserve;
  final double? walletApplied;
  final double? changeAmount;
  /// طلب قطع غيار.
  final String partName;
  /// oem | aftermarket | used — يختارها العميل عند طلب القطعة.
  final String partCondition;
  final String partNote;
  final String partImageUrl;
  /// صورة القطعة التي تشحنها الورشة بعد القبول (ليست صورة مرجع الزبون).
  final String shippedPartImageUrl;
  final String carMake;
  final String carModel;
  final String carYear;
  /// معرّفا الشركة والسيارة من الكتالوج — فارغان إذا كُتبت السيارة يدوياً.
  final String carBrandId;
  final String carModelId;
  final String customerPhone;
  /// عنوان التوصيل، يُنسخ إلى الطلب بعد قبول العرض حتى لا يظهر للورش قبل التعيين.
  final String deliveryAddress;
  /// workshop | oilWorkshop | paintShop | technician — لمن يُوزَّع الطلب.
  final String providerKind;
  /// اختصاص السيارة/الورشة من كتالوج workshopSpecialties.
  final String specialtyId;
  final String specialtyAr;
  /// ملاحظة الورشة للعميل، تُنسخ من العرض عند التعيين.
  final String vendorNote;
  /// حقول طلب الزيت المنظمة (مع الإبقاء على partName/partNote للتوافق).
  final String oilTypeId;
  final String oilTypeName;
  final int cylinders;
  final double liters;
  final bool includeOilFilter;
  final String landmark;
  final String washPackageId;
  final String washPackageName;
  final String pickupLabel;
  final GeoPoint? dropoffLocation;
  final String dropoffLabel;

  bool get isPartsOrder =>
      serviceId == 'parts' || providerKind == 'workshop';

  bool get isOilOrder =>
      serviceId == 'oil' || providerKind == 'oilWorkshop';

  bool get isWashOrder => serviceId == 'wash';

  bool get isTowOrder => serviceId == 'towing';

  String get oilDisplayTitle {
    if (oilTypeName.trim().isNotEmpty) return oilTypeName.trim();
    if (partName.trim().isNotEmpty) return partName.trim();
    return serviceTitle ?? 'تبديل زيت';
  }

  /// عنوان الخدمة المعروض دائماً — لا يتغيّر باسم الباقة.
  static const washServiceTitle = 'غسيل سيارات';

  String get washDisplayTitle => washServiceTitle;

  /// اسم باقة الغسيل فقط (خارجي / كامل / تلميع…).
  String get washPackageLabel {
    final pkg = washPackageName.trim();
    if (pkg.isNotEmpty) return pkg;
    final part = partName.trim();
    if (part.isNotEmpty) return part;
    return '';
  }

  String get carSummary {
    final parts = <String>[
      if (carMake.trim().isNotEmpty) carMake.trim(),
      if (carModel.trim().isNotEmpty) carModel.trim(),
      if (carYear.trim().isNotEmpty) carYear.trim(),
    ];
    return parts.join(' ');
  }

  bool get isPaintOrder =>
      serviceId == 'paint' ||
      providerKind == 'paintShop' ||
      providerKind == 'paint_shop';

  /// طلب فني ميداني (ليس قطع / زيوت / دهان).
  bool get isTechnicianJob =>
      !isPartsOrder && !isOilOrder && !isPaintOrder;

  /// طابور المزوّد المشغول. ورش قطع الغيار تبقى على مسارها المباشر.
  bool get usesProviderQueue => !isPartsOrder;

  /// عروض بلا نافذة زمنية. الطوارئ (فتح سيارة / وقود) أول قبول يفوز؛ السطحة عروض يختارها العميل.
  bool get isOpenEndedDispatch =>
      !isEmergency && (isPartsOrder || isOilOrder || isTechnicianJob);

  bool get isEmergency => matchingMode == MatchingMode.emergency;

  bool get customerCanCancel {
    // بعد انطلاق الطلب في الطريق لا يُلغى من العميل.
    const open = {
      JobStatus.dispatching,
      JobStatus.offerPending,
      JobStatus.comparing,
      JobStatus.quoted,
      JobStatus.providerQueued,
      JobStatus.noTechnician,
    };
    return open.contains(status);
  }

  bool get technicianCanWithdraw {
    const open = {
      JobStatus.quoted,
      JobStatus.providerQueued,
      JobStatus.enRoute,
      JobStatus.arrived,
      JobStatus.finalQuote,
    };
    return open.contains(status);
  }

  double get billAmount {
    final finalPrice = this.finalPrice;
    if (finalPrice != null && finalPrice > 0) return finalPrice;
    final initial = initialPrice;
    if (initial != null && initial > 0) return initial;
    return 0;
  }

  double get cashDue {
    final reserve = useWallet ? walletReserve : 0;
    final due = billAmount - reserve;
    return due < 0 ? 0 : due;
  }

  bool get locationRevealed {
    const revealed = {
      JobStatus.providerQueued,
      JobStatus.enRoute,
      JobStatus.arrived,
      JobStatus.finalQuote,
      JobStatus.inProgress,
      JobStatus.completed,
      JobStatus.rated,
    };
    return revealed.contains(status);
  }

  GeoPoint get displayLocation {
    if (locationRevealed && exactLocation != null) return exactLocation!;
    return approxLocation;
  }

  Map<String, dynamic> toCreateMap() => {
        'customerId': customerId,
        'technicianId': null,
        'technicianName': null,
        'serviceId': serviceId,
        'serviceTitle': serviceTitle,
        'vehicleTypeId': vehicleTypeId,
        'vehicleTypeTitle': vehicleTypeTitle,
        'status': status.name,
        'matchingMode': matchingMode.name,
        'approxLocation': approxLocation,
        'exactLocation': exactLocation,
        'initialPrice': initialPrice,
        'finalPrice': finalPrice,
        'receivedAmount': receivedAmount,
        'commissionAmount': commissionAmount,
        'commissionRate': commissionRate,
        'warranty': warranty.toMap(),
        'ratings': ratings.toMap(),
        'dispatchRound': dispatchRound,
        'expiresAt': expiresAt,
        'useWallet': useWallet,
        'walletReserve': walletReserve,
        'partName': partName,
        'partCondition': partCondition,
        'partNote': partNote,
        'partImageUrl': partImageUrl,
        'carMake': carMake,
        'carModel': carModel,
        'carYear': carYear,
        if (carBrandId.isNotEmpty) 'carBrandId': carBrandId,
        if (carModelId.isNotEmpty) 'carModelId': carModelId,
        'customerPhone': customerPhone,
        'providerKind': providerKind,
        'specialtyId': specialtyId,
        'specialtyAr': specialtyAr,
        if (oilTypeId.isNotEmpty) 'oilTypeId': oilTypeId,
        if (oilTypeName.isNotEmpty) 'oilTypeName': oilTypeName,
        if (cylinders > 0) 'cylinders': cylinders,
        if (liters > 0) 'liters': liters,
        if (isOilOrder) 'includeOilFilter': includeOilFilter,
        if (landmark.isNotEmpty) 'landmark': landmark,
        if (washPackageId.isNotEmpty) 'washPackageId': washPackageId,
        if (washPackageName.isNotEmpty) 'washPackageName': washPackageName,
        if (pickupLabel.isNotEmpty) 'pickupLabel': pickupLabel,
        if (dropoffLocation != null) 'dropoffLocation': dropoffLocation,
        if (dropoffLabel.isNotEmpty) 'dropoffLabel': dropoffLabel,
        'createdAt': FieldValue.serverTimestamp(),
      };

  factory Job.fromDoc(DocumentSnapshot<Map<String, dynamic>> doc) {
    final d = doc.data() ?? {};
    return Job(
      id: doc.id,
      customerId: d['customerId'] as String? ?? '',
      technicianId: d['technicianId'] as String?,
      technicianName: d['technicianName'] as String?,
      serviceId: d['serviceId'] as String? ?? '',
      serviceTitle: d['serviceTitle'] as String?,
      vehicleTypeId: d['vehicleTypeId'] as String?,
      vehicleTypeTitle: d['vehicleTypeTitle'] as String?,
      status: jobStatusFrom(d['status'] as String?),
      matchingMode: matchingModeFrom(d['matchingMode'] as String?, d['serviceId'] as String?),
      approxLocation: d['approxLocation'] as GeoPoint? ?? const GeoPoint(0, 0),
      exactLocation: d['exactLocation'] as GeoPoint?,
      initialPrice: (d['initialPrice'] as num?)?.toDouble(),
      finalPrice: (d['finalPrice'] as num?)?.toDouble(),
      receivedAmount: (d['receivedAmount'] as num?)?.toDouble(),
      commissionAmount: (d['commissionAmount'] as num?)?.toDouble(),
      commissionRate: (d['commissionRate'] as num?)?.toDouble(),
      warranty: Warranty.fromMap(d['warranty'] as Map<String, dynamic>?),
      ratings: JobRatings.fromMap(d['ratings'] as Map<String, dynamic>?),
      dispatchRound: (d['dispatchRound'] as num?)?.toInt() ?? 1,
      createdAt: (d['createdAt'] as Timestamp?)?.toDate() ?? DateTime.now(),
      expiresAt: () {
        final created = (d['createdAt'] as Timestamp?)?.toDate();
        final stored = (d['expiresAt'] as Timestamp?)?.toDate();
        final window = (d['windowSeconds'] as num?)?.toInt();
        if (stored == null && (window == null || window <= 0)) return null;
        return resolveOfferExpiry(
          createdAt: created,
          expiresAt: stored,
          windowSeconds: window,
        );
      }(),
      cancelledBy: d['cancelledBy'] as String? ?? '',
      cancelReason: d['cancelReason'] as String? ?? '',
      useWallet: d['useWallet'] == true,
      walletReserve: (d['walletReserve'] as num?)?.toDouble() ?? 0,
      walletApplied: (d['walletApplied'] as num?)?.toDouble(),
      changeAmount: (d['changeAmount'] as num?)?.toDouble(),
      partName: d['partName'] as String? ?? '',
      partCondition: d['partCondition'] as String? ?? '',
      partNote: d['partNote'] as String? ?? '',
      partImageUrl: d['partImageUrl'] as String? ?? '',
      shippedPartImageUrl: d['shippedPartImageUrl'] as String? ?? '',
      carMake: d['carMake'] as String? ?? '',
      carModel: d['carModel'] as String? ?? '',
      carYear: d['carYear'] as String? ?? '',
      carBrandId: d['carBrandId'] as String? ?? '',
      carModelId: d['carModelId'] as String? ?? '',
      customerPhone: d['customerPhone'] as String? ?? '',
      deliveryAddress: d['deliveryAddress'] as String? ?? '',
      providerKind: d['providerKind'] as String? ?? '',
      specialtyId: d['specialtyId'] as String? ?? '',
      specialtyAr: d['specialtyAr'] as String? ?? '',
      vendorNote: d['vendorNote'] as String? ?? '',
      oilTypeId: d['oilTypeId'] as String? ?? '',
      oilTypeName: d['oilTypeName'] as String? ?? '',
      cylinders: (d['cylinders'] as num?)?.toInt() ?? 0,
      liters: (d['liters'] as num?)?.toDouble() ?? 0,
      includeOilFilter: d['includeOilFilter'] == true,
      landmark: d['landmark'] as String? ?? '',
      washPackageId: d['washPackageId'] as String? ?? '',
      washPackageName: d['washPackageName'] as String? ?? '',
      pickupLabel: d['pickupLabel'] as String? ?? '',
      dropoffLocation: d['dropoffLocation'] as GeoPoint?,
      dropoffLabel: d['dropoffLabel'] as String? ?? '',
    );
  }
}
