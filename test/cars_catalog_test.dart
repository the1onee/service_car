import 'package:barrr/features/customer/customer_request_shared.dart';
import 'package:barrr/models/vehicle_type.dart';
import 'package:barrr/services/cars_catalog.dart';
import 'package:barrr/services/specialties_catalog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final cars = [
    CarOption(
      id: 'toyota_corolla',
      brandId: 'toyota',
      brandAr: 'تويوتا',
      brandEn: 'Toyota',
      nameAr: 'كورولا',
      nameEn: 'Corolla',
      origin: 'japanese',
    ),
    CarOption(
      id: 'toyota_camry',
      brandId: 'toyota',
      brandAr: 'تويوتا',
      nameAr: 'كامري',
      origin: 'japanese',
    ),
    CarOption(
      id: 'hyundai_elantra',
      brandId: 'hyundai',
      brandAr: 'هيونداي',
      nameAr: 'إلنترا',
      origin: 'korean',
    ),
    CarOption(
      id: 'chevrolet_tahoe',
      brandId: 'chevrolet',
      brandAr: 'شفروليه',
      nameAr: 'تاهو',
      origin: 'american',
    ),
  ];
  List<String> ids(String query, [List<String> brandIds = const []]) => [
        for (final c in filterCars(cars, query: query, brandIds: brandIds)) c.id,
      ];

  test('البحث باسم الشركة أو السيارة أو كليهما', () {
    expect(ids('تويوتا'), ['toyota_corolla', 'toyota_camry']);
    expect(ids('كورولا'), ['toyota_corolla']);
    expect(ids('كورولا تويوتا'), ['toyota_corolla']);
    expect(ids('COROLLA'), ['toyota_corolla']);
    expect(ids('النترا'), ['hyundai_elantra']);
  });

  test('الاختصاص يحصر السيارات بشركاته والفارغ يعرض الكل', () {
    expect(ids('', ['hyundai']), ['hyundai_elantra']);
    expect(ids('كورولا', ['hyundai']), isEmpty);
    expect(ids('').length, 4);
  });

  test('اختصاص ياباني يظهر تويوتا ولا يظهر شفروليه', () {
    expect(ids('', ['toyota']), ['toyota_corolla', 'toyota_camry']);
    expect(ids('', ['toyota']).contains('chevrolet_tahoe'), isFalse);
  });

  test('اختصاص أمريكي بلا شركات يظهر شفروليه فقط من المنشأ', () {
    expect(
      [
        for (final c in filterCars(cars, origin: 'american')) c.id,
      ],
      ['chevrolet_tahoe'],
    );
    expect(
      [
        for (final c in filterCars(cars, origin: 'japanese')) c.id,
      ],
      ['toyota_corolla', 'toyota_camry'],
    );
  });

  test('منشأ الاختصاص من الاسم حتى لو المعرّف خاطئ', () {
    expect(
      specialtyOriginOf('parts_electric', 'قطع غيار السيارات الأمريكية'),
      'american',
    );
    expect(specialtyOriginOf('part_koran', 'قطع غيار السيارات الكورية'), 'korean');
    expect(specialtyOriginOf('german_parts', 'قطع غيار ألمانية'), 'european');
    expect(specialtyOriginOf('spec_x', 'قطع غيار السيارات الصينية'), 'chinese');
    expect(specialtyOriginOf('old_car', 'سيارات قديمة'), '');
  });

  test('شركة بلا حقل منشأ تُفلتر من معرّفها', () {
    final noOrigin = [
      CarOption(
        id: 'chevrolet_tahoe',
        brandId: 'chevrolet',
        brandAr: 'شفروليه',
        nameAr: 'تاهو',
      ),
      CarOption(
        id: 'toyota_corolla',
        brandId: 'toyota',
        brandAr: 'تويوتا',
        nameAr: 'كورولا',
      ),
    ];
    expect(
      [
        for (final c in filterCars(noOrigin, origin: 'american')) c.id,
      ],
      ['chevrolet_tahoe'],
    );
  });

  test('حفظ السيارة يعيدها كما هي', () {
    final saved = SavedCustomerCar.fromCar(
      cars.first,
      year: '2020',
      specialtyId: 'parts_japanese',
    );
    expect(saved.toCar().id, 'toyota_corolla');
    expect(saved.year, '2020');
    expect(SavedCustomerCar.tryParse(saved.toMap())?.modelId, 'toyota_corolla');
  });

  const sedan = VehicleType(id: 'sedan', nameAr: 'صالون');
  const bus = VehicleType(id: 'bus', nameAr: 'باص');

  test('نوع المركبة من السيارة أولاً ثم من اختيار العميل', () {
    final known = CarOption(
      id: 'c',
      brandId: 'b',
      brandAr: 'ب',
      nameAr: 'س',
      vehicleTypeId: 'sedan',
    );
    final manual = CarOption.manual(make: 'ب', model: 'س');
    expect(resolveVehicleType(known, bus, const [sedan, bus]), sedan);
    expect(resolveVehicleType(manual, bus, const [sedan, bus]), bus);
    expect(resolveVehicleType(manual, null, const [sedan, bus]), isNull);
  });

  testWidgets('سيارة مكتوبة يدوياً تُظهر نوع المركبة بلا اختيار مسبق',
      (tester) async {
    CarOption? car;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => Column(
              children: [
                CarPickerField(
                  value: car,
                  loader: () async => const [],
                  onChanged: (c) => setState(() => car = c),
                ),
                RequestVehicleTypeField(
                  car: car,
                  types: const [sedan, bus],
                  value: null,
                  onChanged: (_) {},
                ),
              ],
            ),
          ),
        ),
      ),
    );
    expect(find.byType(FilterChip), findsNothing);

    await tester.tap(find.byType(CarPickerField));
    await tester.pumpAndSettle();
    await tester.tap(find.text('سيارتي غير موجودة'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'تويوتا كورولا');
    await tester.pump();
    await tester.tap(find.text('اعتماد السيارة'));
    await tester.pumpAndSettle();

    expect(car?.isManual, isTrue);
    expect(car?.brandAr, 'تويوتا');
    expect(find.text('تويوتا كورولا'), findsOneWidget);
    final chips = tester.widgetList<FilterChip>(find.byType(FilterChip));
    expect(chips.length, 2);
    expect(chips.any((c) => c.selected), isFalse);
  });

  testWidgets('يميز CarPickerField بين فراغ القائمة وفشل التحميل',
      (tester) async {
    Future<void> openWith(Future<List<CarOption>> Function() loader) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CarPickerField(
              value: null,
              loader: loader,
              onChanged: (_) {},
            ),
          ),
        ),
      );
      await tester.tap(find.byType(CarPickerField));
      await tester.pumpAndSettle();
    }

    await openWith(() async => const []);
    expect(find.textContaining('لا توجد سيارات في القائمة حالياً'), findsOneWidget);
    expect(find.text('تحديث القائمة'), findsOneWidget);
    expect(find.text('تعذر تحميل السيارات. إعادة المحاولة'), findsNothing);

    Navigator.of(tester.element(find.byType(CarPickerField))).pop();
    await tester.pumpAndSettle();

    await openWith(() => Future<List<CarOption>>.error(Exception('offline')));
    expect(find.text('تعذر تحميل السيارات. إعادة المحاولة'), findsOneWidget);
    expect(find.textContaining('لا توجد سيارات في القائمة حالياً'), findsNothing);
  });

  testWidgets('طلب القطع: اختصاص ثم سيارة بلا شركة، والياباني يخفي شفروليه',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              const RequestFormLabel('الاختصاص'),
              const RequestFormLabel('السيارة'),
              CarPickerField(
                value: null,
                brandIds: const ['toyota'],
                loader: () async => cars,
                onChanged: (_) {},
              ),
            ],
          ),
        ),
      ),
    );
    expect(find.text('الشركة'), findsNothing);
    expect(find.text('الاختصاص'), findsOneWidget);
    expect(find.text('السيارة'), findsOneWidget);

    await tester.tap(find.byType(CarPickerField));
    await tester.pumpAndSettle();
    expect(find.text('تويوتا كورولا'), findsOneWidget);
    expect(find.textContaining('شفروليه'), findsNothing);
  });
}
