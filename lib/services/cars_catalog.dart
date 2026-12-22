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
  final String _search;

  bool get isManual => id.isEmpty;

  String get label => '$brandAr $nameAr'.trim();
}

/// يوحّد أشكال الحروف العربية حتى لا يفشل البحث بسبب همزة أو تاء مربوطة.
String normalizeCarText(String raw) => raw
    .trim()
    .toLowerCase()
    .replaceAll(RegExp('[أإآ]'), 'ا')
    .replaceAll('ة', 'ه')
    .replaceAll('ى', 'ي');

/// [brandIds] شركات الاختصاص؛ فارغة = كل السيارات.
List<CarOption> filterCars(
  List<CarOption> cars, {
  List<String> brandIds = const [],
  String query = '',
}) {
  final words =
      normalizeCarText(query).split(RegExp(r'\s+')).where((w) => w.isNotEmpty);
  return [
    for (final car in cars)
      if ((brandIds.isEmpty || brandIds.contains(car.brandId)) &&
          words.every(car._search.contains))
        car,
  ];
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
      ),
    );
  }
  cars.sort((a, b) => a.label.compareTo(b.label));
  return cars;
}
