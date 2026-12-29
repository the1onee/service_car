import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:barrr/data/collections.dart';

/// سيارة من كتالوج الأدمن، أو مكتوبة يدوياً (بلا معرّفات).
class CarOption {
  CarOption({
    required this.id,
    required this.brandId,
    required this.brandAr,
    required this.nameAr,
    this.vehicleTypeId = '',
    this.origin = '',
    String brandEn = '',
    String nameEn = '',
  }) : _search = normalizeCarText('$brandAr $nameAr $brandEn $nameEn');

  /// سيارة غير موجودة في القائمة.
  factory CarOption.manual({required String make, required String model}) =>
      CarOption(id: '', brandId: '', brandAr: make, nameAr: model);

  final String id;
  final String brandId;
  final String brandAr;
  final String nameAr;
  final String vehicleTypeId;

  /// منشأ الشركة: japanese / american / …
  final String origin;
  final String _search;

  bool get isManual => id.isEmpty;

  String get label => '$brandAr $nameAr'.trim();

  /// منشأ الشركة من الحقل أو من جدول الشركات المعروفة.
  String get resolvedOrigin =>
      origin.isNotEmpty ? origin : (brandOriginById[brandId] ?? '');
}

/// يوحّد أشكال الحروف العربية حتى لا يفشل البحث بسبب همزة أو تاء مربوطة.
String normalizeCarText(String raw) => raw
    .trim()
    .toLowerCase()
    .replaceAll(RegExp('[أإآ]'), 'ا')
    .replaceAll('ة', 'ه')
    .replaceAll('ى', 'ي');

/// [brandIds] شركات الاختصاص؛ إن وُجدت تُقدَّم على المنشأ.
/// [origin] يُستخدم عندما تكون الشركات فارغة (اختصاص أمريكي بلا brandIds بعد).
List<CarOption> filterCars(
  List<CarOption> cars, {
  List<String> brandIds = const [],
  String origin = '',
  String query = '',
}) {
  final words =
      normalizeCarText(query).split(RegExp(r'\s+')).where((w) => w.isNotEmpty);
  return [
    for (final car in cars)
      if (_carMatchesSpecialty(car, brandIds: brandIds, origin: origin) &&
          words.every(car._search.contains))
        car,
  ];
}

const brandOriginById = {
  'toyota': 'japanese',
  'nissan': 'japanese',
  'mitsubishi': 'japanese',
  'honda': 'japanese',
  'mazda': 'japanese',
  'lexus': 'japanese',
  'hyundai': 'korean',
  'kia': 'korean',
  'chevrolet': 'american',
  'ford': 'american',
  'dodge': 'american',
  'jeep': 'american',
  'gmc': 'american',
  'mercedes': 'european',
  'bmw': 'european',
  'volkswagen': 'european',
  'peugeot': 'european',
  'saipa': 'iranian',
  'ikco': 'iranian',
  'chery': 'chinese',
  'mg': 'chinese',
  'geely': 'chinese',
  'changan': 'chinese',
  'byd': 'chinese',
};

bool _carMatchesSpecialty(
  CarOption car, {
  required List<String> brandIds,
  required String origin,
}) {
  if (brandIds.isNotEmpty) return brandIds.contains(car.brandId);
  if (origin.isNotEmpty) return car.resolvedOrigin == origin;
  return true;
}

/// آخر سيارة اختارها العميل — تُملأ في الطلب التالي ويمكن تغييرها.
class SavedCustomerCar {
  const SavedCustomerCar({
    required this.brandId,
    required this.modelId,
    required this.brandAr,
    required this.nameAr,
    this.year = '',
    this.vehicleTypeId = '',
    this.specialtyId = '',
    this.origin = '',
  });

  factory SavedCustomerCar.fromCar(
    CarOption car, {
    String year = '',
    String vehicleTypeId = '',
    String specialtyId = '',
  }) {
    return SavedCustomerCar(
      brandId: car.brandId,
      modelId: car.id,
      brandAr: car.brandAr,
      nameAr: car.nameAr,
      year: year,
      vehicleTypeId: vehicleTypeId.isNotEmpty ? vehicleTypeId : car.vehicleTypeId,
      specialtyId: specialtyId,
      origin: car.resolvedOrigin,
    );
  }

  static SavedCustomerCar? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final brandAr = (raw['brandAr'] as String?)?.trim() ?? '';
    final nameAr = (raw['nameAr'] as String?)?.trim() ?? '';
    if (brandAr.isEmpty && nameAr.isEmpty) return null;
    return SavedCustomerCar(
      brandId: (raw['brandId'] as String?)?.trim() ?? '',
      modelId: (raw['modelId'] as String?)?.trim() ?? '',
      brandAr: brandAr,
      nameAr: nameAr,
      year: (raw['year'] as String?)?.trim() ?? '',
      vehicleTypeId: (raw['vehicleTypeId'] as String?)?.trim() ?? '',
      specialtyId: (raw['specialtyId'] as String?)?.trim() ?? '',
      origin: (raw['origin'] as String?)?.trim() ?? '',
    );
  }

  final String brandId;
  final String modelId;
  final String brandAr;
  final String nameAr;
  final String year;
  final String vehicleTypeId;
  final String specialtyId;
  final String origin;

  CarOption toCar() => CarOption(
        id: modelId,
        brandId: brandId,
        brandAr: brandAr,
        nameAr: nameAr,
        vehicleTypeId: vehicleTypeId,
        origin: origin,
      );

  Map<String, String> toMap() => {
        'brandId': brandId,
        'modelId': modelId,
        'brandAr': brandAr,
        'nameAr': nameAr,
        'year': year,
        'vehicleTypeId': vehicleTypeId,
        'specialtyId': specialtyId,
        'origin': origin,
      };

  SavedCustomerCar copyWith({String? specialtyId}) => SavedCustomerCar(
        brandId: brandId,
        modelId: modelId,
        brandAr: brandAr,
        nameAr: nameAr,
        year: year,
        vehicleTypeId: vehicleTypeId,
        specialtyId: specialtyId ?? this.specialtyId,
        origin: origin,
      );
}

Future<List<CarOption>>? _session;

/// السيارات المفعّلة، تُحمّل مرة واحدة في الجلسة.
/// التحميل الفاشل أو الفارغ لا يُحفظ حتى تنجح المحاولة التالية.
Future<List<CarOption>> loadCars() {
  final running = _session;
  if (running != null) return running;
  final request = _fetchCars();
  _session = request;
  request.then(
    (cars) {
      if (cars.isEmpty) _session = null;
    },
    onError: (_) {
      _session = null;
    },
  );
  return request;
}

Future<List<CarOption>> _fetchCars() async {
  final db = FirebaseFirestore.instance;
  final [brandSnap, modelSnap] = await Future.wait([
    db.collection(Cols.carBrands).get(),
    db.collection(Cols.carModels).get(),
  ]);

  String text(Map<String, dynamic> data, String key) {
    final value = data[key];
    return value is String ? value.trim() : '';
  }

  final brands = {
    for (final d in brandSnap.docs)
      if (d.data()['active'] != false) d.id: d.data(),
  };
  final cars = <CarOption>[];
  for (final d in modelSnap.docs) {
    final data = d.data();
    final brandId = text(data, 'brandId');
    final brand = brands[brandId];
    final name = text(data, 'nameAr');
    if (data['active'] == false || brand == null || name.isEmpty) continue;
    cars.add(
      CarOption(
        id: d.id,
        brandId: brandId,
        brandAr: text(brand, 'nameAr'),
        brandEn: text(brand, 'nameEn'),
        nameAr: name,
        nameEn: text(data, 'nameEn'),
        vehicleTypeId: text(data, 'vehicleTypeId'),
        origin: text(brand, 'origin').isNotEmpty
            ? text(brand, 'origin')
            : (brandOriginById[brandId] ?? ''),
      ),
    );
  }
  cars.sort((a, b) => a.label.compareTo(b.label));
  return cars;
}
