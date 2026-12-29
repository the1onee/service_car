import 'package:flutter_test/flutter_test.dart';
import 'package:barrr/core/constants.dart';
import 'package:barrr/services/dispatch_filter.dart';

// ─── helpers ────────────────────────────────────────────────────────────────

DispatchCandidate _candidate({
  String id = 'c1',
  bool online = true,
  double km = 5.0,
  String name = 'فني',
  double rating = 5.0,
  bool verified = true,
  double wallet = 20000,
  List<String> serviceIds = const [],
  List<String> vehicleTypeIds = const [],
  bool isWorkshop = false,
  String oilWorkshopTier = '',
  String specialtyId = '',
  List<String> specialtyIds = const [],
  String specialtyAr = '',
  int? yearFrom,
  int? yearTo,
  List<String> carBrandIds = const [],
  List<String> carModelIds = const [],
}) =>
    DispatchCandidate(
      carBrandIds: carBrandIds,
      carModelIds: carModelIds,
      id: id,
      online: online,
      km: km,
      name: name,
      rating: rating,
      verified: verified,
      wallet: wallet,
      serviceIds: serviceIds,
      vehicleTypeIds: vehicleTypeIds,
      isWorkshop: isWorkshop,
      oilWorkshopTier: oilWorkshopTier,
      specialtyId: specialtyId,
      specialtyIds: specialtyIds,
      specialtyAr: specialtyAr,
      yearFrom: yearFrom,
      yearTo: yearTo,
    );

DispatchFilter _filter({
  bool isPartsOrder = false,
  bool isOilOrder = false,
  bool isPaintOrder = false,
  bool isEmergency = false,
  String serviceId = 'svc1',
  String? vehicleTypeId,
  String specialtyId = '',
  double minWallet = 10000,
  Set<String> usedProviderIds = const {},
  String carYear = '',
  String carBrandId = '',
  String carModelId = '',
}) =>
    DispatchFilter(
      carBrandId: carBrandId,
      carModelId: carModelId,
      isPartsOrder: isPartsOrder,
      isOilOrder: isOilOrder,
      isPaintOrder: isPaintOrder,
      isEmergency: isEmergency,
      serviceId: serviceId,
      vehicleTypeId: vehicleTypeId,
      specialtyId: specialtyId,
      minWallet: minWallet,
      usedProviderIds: usedProviderIds,
      carYear: carYear,
    );

// ─── tests ──────────────────────────────────────────────────────────────────

void main() {
  group('filterAndRankCandidates', () {
    test('returns empty list when no candidates provided', () {
      final result = filterAndRankCandidates(
        all: [],
        filter: _filter(),
      );
      expect(result, isEmpty);
    });

    test('excludes missing or infinite distance', () {
      final result = filterAndRankCandidates(
        all: [_candidate(km: double.infinity)],
        filter: _filter(),
      );
      expect(result, isEmpty);
    });

    test('excludes unverified candidates', () {
      final result = filterAndRankCandidates(
        all: [_candidate(verified: false)],
        filter: _filter(),
      );
      expect(result, isEmpty);
    });

    test('excludes offline candidates', () {
      final result = filterAndRankCandidates(
        all: [_candidate(online: false)],
        filter: _filter(),
      );
      expect(result, isEmpty);
    });

    test('excludes candidates with low wallet (non-parts, non-workshop)', () {
      final result = filterAndRankCandidates(
        all: [_candidate(wallet: 500, isWorkshop: false)],
        filter: _filter(minWallet: 10000),
      );
      expect(result, isEmpty);
    });

    test('includes workshops even with low wallet for non-parts orders', () {
      // الورش (isWorkshop) لا تُفلتر بالرصيد في الطلبات غير قطع الغيار
      final result = filterAndRankCandidates(
        all: [_candidate(wallet: 0, isWorkshop: true)],
        filter: _filter(minWallet: 10000, isPartsOrder: false),
      );
      expect(result, hasLength(1));
    });

    test('parts orders skip wallet check entirely', () {
      final result = filterAndRankCandidates(
        all: [
          _candidate(wallet: 0, isWorkshop: false, yearFrom: 2000, yearTo: 2027),
        ],
        filter: _filter(isPartsOrder: true, carYear: '2020'),
      );
      expect(result, hasLength(1));
    });

    test('excludes already-used provider IDs', () {
      final result = filterAndRankCandidates(
        all: [_candidate(id: 'used1')],
        filter: _filter(usedProviderIds: {'used1'}),
      );
      expect(result, isEmpty);
    });

    test('filters by serviceId when candidate has serviceIds', () {
      final result = filterAndRankCandidates(
        all: [
          _candidate(id: 'match', serviceIds: ['svc1', 'svc2']),
          _candidate(id: 'no_match', serviceIds: ['svc3']),
        ],
        filter: _filter(serviceId: 'svc1'),
      );
      expect(result.map((c) => c.id), ['match']);
    });

    test('candidates with empty serviceIds pass service filter', () {
      final result = filterAndRankCandidates(
        all: [_candidate(serviceIds: [])],
        filter: _filter(serviceId: 'anything'),
      );
      expect(result, hasLength(1));
    });

    test('parts-order workshops skip service filter', () {
      final result = filterAndRankCandidates(
        all: [
          _candidate(
            isWorkshop: true,
            serviceIds: ['other'],
            yearFrom: 2000,
            yearTo: 2027,
          ),
        ],
        filter: _filter(isPartsOrder: true, serviceId: 'svc1', carYear: '2015'),
      );
      expect(result, hasLength(1));
    });

    test('excludes candidates beyond maxMatchKm', () {
      final farAway = _candidate(km: AppConstants.maxMatchKm + 1);
      final result = filterAndRankCandidates(
        all: [farAway],
        filter: _filter(),
      );
      expect(result, isEmpty);
    });

    test('parts orders use maxPartsMatchKm instead', () {
      final midRange = _candidate(
        km: AppConstants.maxMatchKm + 10, // > 25 but < 120
        yearFrom: 2000,
        yearTo: 2027,
      );
      final result = filterAndRankCandidates(
        all: [midRange],
        filter: _filter(isPartsOrder: true, carYear: '2018'),
      );
      expect(result, hasLength(1));
    });

    test('excludes candidates beyond maxPartsMatchKm for parts', () {
      final tooFar = _candidate(
        km: AppConstants.maxPartsMatchKm + 1,
        yearFrom: 2000,
        yearTo: 2027,
      );
      final result = filterAndRankCandidates(
        all: [tooFar],
        filter: _filter(isPartsOrder: true, carYear: '2018'),
      );
      expect(result, isEmpty);
    });

    test('filters by vehicleTypeId for non-workshop candidates', () {
      final result = filterAndRankCandidates(
        all: [
          _candidate(id: 'ok', vehicleTypeIds: ['sedan', 'suv']),
          _candidate(id: 'no', vehicleTypeIds: ['truck']),
        ],
        filter: _filter(vehicleTypeId: 'sedan'),
      );
      expect(result.map((c) => c.id), ['ok']);
    });

    test('workshops skip vehicleType filter', () {
      final result = filterAndRankCandidates(
        all: [_candidate(isWorkshop: true, vehicleTypeIds: ['truck'])],
        filter: _filter(vehicleTypeId: 'sedan'),
      );
      expect(result, hasLength(1));
    });

    test('specialty filter for parts orders', () {
      final result = filterAndRankCandidates(
        all: [
          _candidate(
            id: 'match',
            specialtyIds: ['sp1'],
            yearFrom: 2000,
            yearTo: 2027,
          ),
          _candidate(
            id: 'no',
            specialtyIds: ['sp2'],
            yearFrom: 2000,
            yearTo: 2027,
          ),
        ],
        filter: _filter(
          isPartsOrder: true,
          specialtyId: 'sp1',
          carYear: '2021',
        ),
      );
      expect(result.map((c) => c.id), ['match']);
    });

    test('specialty filter skipped when specialtyId is empty', () {
      final result = filterAndRankCandidates(
        all: [
          _candidate(
            id: 'a',
            specialtyIds: ['sp1'],
            yearFrom: 2000,
            yearTo: 2027,
          ),
          _candidate(
            id: 'b',
            specialtyIds: ['sp2'],
            yearFrom: 2000,
            yearTo: 2027,
          ),
        ],
        filter: _filter(isPartsOrder: true, specialtyId: '', carYear: '2021'),
      );
      expect(result, hasLength(2));
    });

    test('parts year range filter', () {
      final result = filterAndRankCandidates(
        all: [
          _candidate(id: 'modern', yearFrom: 2020, yearTo: 2027),
          _candidate(id: 'old', yearFrom: 1990, yearTo: 2019),
          _candidate(id: 'missing'),
        ],
        filter: _filter(isPartsOrder: true, carYear: '2023'),
      );
      expect(result.map((c) => c.id), ['modern']);
    });

    test('american parts workshop with ford-only coverage skips chevrolet', () {
      final all = [
        _candidate(
          id: 'fordOnly',
          isWorkshop: true,
          specialtyIds: ['parts_american'],
          carBrandIds: ['ford'],
          yearFrom: 2000,
          yearTo: 2027,
        ),
        _candidate(
          id: 'allAmerican',
          isWorkshop: true,
          specialtyIds: ['parts_american'],
          yearFrom: 2000,
          yearTo: 2027,
        ),
      ];
      final chevy = filterAndRankCandidates(
        all: all,
        filter: _filter(
          isPartsOrder: true,
          specialtyId: 'parts_american',
          carYear: '2022',
          carBrandId: 'chevrolet',
          carModelId: 'chevrolet_tahoe',
        ),
      );
      expect(chevy.map((c) => c.id), ['allAmerican']);

      final ford = filterAndRankCandidates(
        all: all,
        filter: _filter(
          isPartsOrder: true,
          specialtyId: 'parts_american',
          carYear: '2022',
          carBrandId: 'ford',
          carModelId: 'ford_f150',
        ),
      );
      expect(ford.map((c) => c.id), ['fordOnly', 'allAmerican']);
    });

    test('car coverage filter', () {
      final all = [
        _candidate(id: 'brand', carBrandIds: ['toyota']),
        _candidate(id: 'model', carModelIds: ['toyota_corolla']),
        _candidate(id: 'otherModel', carModelIds: ['toyota_camry']),
        _candidate(id: 'otherBrand', carBrandIds: ['kia']),
        _candidate(id: 'unset'),
      ];
      final matched = filterAndRankCandidates(
        all: all,
        filter: _filter(carBrandId: 'toyota', carModelId: 'toyota_corolla'),
      );
      expect(matched.map((c) => c.id), ['brand', 'model', 'unset']);

      // نسخة قديمة أو «سيارتي غير موجودة»: لا معرّف سيارة على الطلب.
      final withoutCar = filterAndRankCandidates(all: all, filter: _filter());
      expect(withoutCar, hasLength(all.length));
    });

    test('results sorted by distance ascending', () {
      final result = filterAndRankCandidates(
        all: [
          _candidate(id: 'far', km: 20),
          _candidate(id: 'close', km: 2),
          _candidate(id: 'mid', km: 10),
        ],
        filter: _filter(),
      );
      expect(result.map((c) => c.id), ['close', 'mid', 'far']);
    });

    test('maxResults caps the output list', () {
      final many = List.generate(
        100,
        (i) => _candidate(id: 'c$i', km: i.toDouble()),
      );
      final result = filterAndRankCandidates(
        all: many,
        filter: _filter(),
        maxResults: 5,
      );
      expect(result, hasLength(5));
      expect(result.first.id, 'c0');
      expect(result.last.id, 'c4');
    });

    test('defaults to maxCandidatesPerDispatch when maxResults not set', () {
      // Keep all candidates inside maxMatchKm so distance filter does not shrink the list.
      final many = List.generate(
        100,
        (i) => _candidate(id: 'c$i', km: i * 0.1),
      );
      final result = filterAndRankCandidates(
        all: many,
        filter: _filter(),
      );
      expect(result, hasLength(AppConstants.maxCandidatesPerDispatch));
    });

    test('complex scenario: multiple filters combine correctly', () {
      final candidates = [
        // يمر كل الفلاتر
        _candidate(
          id: 'perfect',
          verified: true,
          wallet: 15000,
          km: 3,
          serviceIds: ['svc1'],
          vehicleTypeIds: ['sedan'],
        ),
        // غير معتمد
        _candidate(id: 'unverified', verified: false, km: 1),
        // رصيد منخفض
        _candidate(id: 'poor', wallet: 500, km: 2),
        // بعيد جداً
        _candidate(id: 'far', km: 999),
        // خدمة خاطئة
        _candidate(id: 'wrong_svc', serviceIds: ['svc99'], km: 4),
        // نوع مركبة خاطئ
        _candidate(id: 'wrong_vehicle', vehicleTypeIds: ['truck'], km: 5),
        // مستخدم سابقاً
        _candidate(id: 'used', km: 1),
      ];
      final result = filterAndRankCandidates(
        all: candidates,
        filter: _filter(
          serviceId: 'svc1',
          vehicleTypeId: 'sedan',
          usedProviderIds: {'used'},
          minWallet: 10000,
        ),
      );
      expect(result.map((c) => c.id), ['perfect']);
    });

    test('parts specialty and car match a workshop and skip the rest', () {
      final match = _candidate(
        id: 'match',
        isWorkshop: true,
        specialtyIds: ['parts_japanese'],
        carBrandIds: ['toyota'],
        yearFrom: 2015,
        yearTo: 2027,
      );
      final wrongSpecialty = _candidate(
        id: 'korean',
        isWorkshop: true,
        specialtyIds: ['parts_korean'],
        yearFrom: 2015,
        yearTo: 2027,
      );
      final offline = _candidate(
        id: 'offline',
        isWorkshop: true,
        online: false,
        specialtyIds: ['parts_japanese'],
        yearFrom: 2015,
        yearTo: 2027,
      );
      final f = _filter(
        isPartsOrder: true,
        specialtyId: 'parts_japanese',
        carYear: '2020',
        carBrandId: 'toyota',
        carModelId: 'toyota_corolla',
      );
      expect(
        filterAndRankCandidates(
          all: [match, wrongSpecialty, offline],
          filter: f,
        ).map((c) => c.id),
        ['match'],
      );
      expect(dominantSkipReason([wrongSpecialty], f), 'specialty');
      expect(dominantSkipReason([offline], f), 'offline');
      expect(
        dominantSkipReason([
          _candidate(
            id: 'oldYears',
            isWorkshop: true,
            specialtyIds: ['parts_japanese'],
            yearFrom: 1990,
            yearTo: 2010,
          ),
        ], f),
        'year',
      );
      expect(
        dominantSkipReason([
          _candidate(
            id: 'chevyOnly',
            isWorkshop: true,
            specialtyIds: ['parts_japanese'],
            carBrandIds: ['chevrolet'],
            yearFrom: 2015,
            yearTo: 2027,
          ),
        ], f),
        'coverage',
      );
    });
  });
}
