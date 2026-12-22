import 'package:barrr/features/customer/customer_request_shared.dart';
import 'package:barrr/models/vehicle_type.dart';
import 'package:barrr/services/cars_catalog.dart';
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
    ),
    CarOption(
      id: 'toyota_camry',
      brandId: 'toyota',
      brandAr: 'تويوتا',
      nameAr: 'كامري',
    ),
    CarOption(
      id: 'hyundai_elantra',
      brandId: 'hyundai',
      brandAr: 'هيونداي',
      nameAr: 'إلنترا',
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
    expect(ids('').length, 3);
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
}
