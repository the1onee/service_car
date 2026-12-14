import 'package:barrr/data/collections.dart';
import 'package:barrr/models/app_user.dart';
import 'package:barrr/services/location_service.dart';
import 'package:barrr/services/user_repository.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _uid = 'technician';
const _saved = GeoPoint(30, 47);
const _replacement = GeoPoint(31, 48);

void main() {
  final capture = DateTime.utc(2025, 1, 1, 0, 0, 10);
  final older = capture.subtract(const Duration(seconds: 1));

  test('a provider fix must have been captured during the current request', () {
    Position position(DateTime at, {double lat = 30}) => Position(
          longitude: 47,
          latitude: lat,
          timestamp: at,
          accuracy: 10,
          altitude: 0,
          altitudeAccuracy: 0,
          heading: 0,
          headingAccuracy: 0,
          speed: 0,
          speedAccuracy: 0,
        );

    final now = capture.add(const Duration(seconds: 1));
    bool accepts(Position fix) =>
        LocationService.isFreshFix(fix, requestedAt: capture, now: now);
    expect(accepts(position(older)), isFalse);
    expect(accepts(position(capture)), isTrue);
    expect(accepts(position(now.add(const Duration(seconds: 1)))), isFalse);
    expect(accepts(position(capture, lat: double.nan)), isFalse);
  });

  test('legacy points still work indefinitely and can be upgraded', () async {
    SharedPreferences.setMockInitialValues({});
    final db = _technicianDb(geo: _saved);
    final repository = UserRepository(db: db);
    final initial = (await repository.get(_uid))!;
    expect(initial.hasSavedLiveGeo, isTrue);
    expect(initial.savedGeoOrder, isNull);

    await repository.setTechnicianGeo(_uid, _replacement, capturedAt: capture);
    await repository.setTechnicianGeo(_uid, _saved, capturedAt: older);
    await repository.setTechnicianGeo(_uid, _saved, capturedAt: capture);
    expect(db.writes, hasLength(1));
    final updated = (await repository.get(_uid))!;
    expect(updated.geo, _replacement);
    expect(updated.geoCapturedAt!.isAtSameMomentAs(capture), isTrue);

    await saveCachedProfile(updated);
    final cached = (await readCachedProfile())!;
    expect(cached.geo, _replacement);
    expect(cached.savedGeoOrder!.isAtSameMomentAs(capture), isTrue);
  });

  test('transaction retry never replaces a concurrently confirmed newer point',
      () async {
    final db = _technicianDb(geo: _saved, updatedAt: older);
    final repository = UserRepository(db: db);
    final newest = capture.add(const Duration(seconds: 1));
    db.onTransactionRetry = () {
      db.docs['${Cols.users}/$_uid']!.addAll({
        'geo': _replacement,
        'geoCapturedAt': Timestamp.fromDate(newest),
      });
    };

    await repository.setTechnicianGeo(_uid, _saved, capturedAt: capture);

    expect(db.writes, isEmpty);
    expect((await repository.get(_uid))!.geo, _replacement);
  });

  test('going online uses an old saved pin without changing the GPS record',
      () async {
    final db = _technicianDb(geo: _saved, updatedAt: older);
    final repository = UserRepository(db: db);
    expect((await repository.setOnline(_uid, true)).ok, isTrue);
    final online = (await repository.get(_uid))!;
    expect(online.isOnline, isTrue);
    expect(online.geo, _saved);
    expect(online.savedGeoOrder!.isAtSameMomentAs(older), isTrue);
    expect(db.writes.single.keys, ['isOnline']);
  });

  test('going online without a saved pin does not write online status',
      () async {
    final db = _technicianDb();
    final repository = UserRepository(db: db);
    expect(
      (await repository.setOnline(_uid, true)).block,
      OnlineBlock.locationRequired,
    );
    expect(db.writes, isEmpty);
  });
}

_Store _technicianDb({GeoPoint? geo, DateTime? updatedAt}) => _Store({
      '${Cols.users}/$_uid': {
        'role': UserRole.technician.name,
        'verificationStatus': VerificationStatus.approved.name,
        'serviceIds': ['technician'],
        'vehicleTypeIds': ['sedan'],
        if (geo != null) 'geo': geo,
        if (updatedAt != null) 'geoUpdatedAt': Timestamp.fromDate(updatedAt),
      },
      '${Cols.appSettings}/main': {'minWalletBalance': 0},
    });

class _Store extends Fake implements FirebaseFirestore {
  _Store(this.docs);

  final Map<String, Map<String, dynamic>> docs;
  final writes = <Map<String, dynamic>>[];
  void Function()? onTransactionRetry;

  @override
  CollectionReference<Map<String, dynamic>> collection(String collectionPath) =>
      _Collection(this, collectionPath);

  @override
  Future<T> runTransaction<T>(
    TransactionHandler<T> transactionHandler, {
    Duration timeout = const Duration(seconds: 30),
    int maxAttempts = 5,
  }) async {
    var transaction = _Transaction();
    var result = await transactionHandler(transaction);
    final retry = onTransactionRetry;
    if (retry != null) {
      retry();
      transaction = _Transaction();
      result = await transactionHandler(transaction);
    }
    for (final (ref, patch) in transaction.updates) {
      await ref.set(patch);
    }
    return result;
  }
}

// The fake only exercises the SDK surface used by the repository.
// ignore: subtype_of_sealed_class
class _Collection extends Fake
    implements CollectionReference<Map<String, dynamic>> {
  _Collection(this.store, this.path);

  final _Store store;
  @override
  final String path;

  @override
  DocumentReference<Map<String, dynamic>> doc([String? path]) =>
      _Document(store, '${this.path}/$path');
}

// ignore: subtype_of_sealed_class
class _Document extends Fake
    implements DocumentReference<Map<String, dynamic>> {
  _Document(this.store, this.path);

  final _Store store;
  @override
  final String path;

  @override
  Future<DocumentSnapshot<Map<String, dynamic>>> get(
          [GetOptions? options]) async =>
      _Snapshot(path.split('/').last, store.docs[path]);

  @override
  Future<void> set(Map<String, dynamic> data, [SetOptions? options]) async {
    store.writes.add(data);
    store.docs[path]!.addAll(data);
  }
}

// ignore: subtype_of_sealed_class
class _Snapshot extends Fake implements DocumentSnapshot<Map<String, dynamic>> {
  _Snapshot(this.id, this._data);

  @override
  final String id;
  final Map<String, dynamic>? _data;

  @override
  bool get exists => _data != null;

  @override
  Map<String, dynamic>? data() => _data;
}

class _Transaction extends Fake implements Transaction {
  final updates = <(_Document, Map<String, dynamic>)>[];

  @override
  Future<DocumentSnapshot<T>> get<T extends Object?>(
    DocumentReference<T> documentReference,
  ) =>
      documentReference.get();

  @override
  Transaction update(
    DocumentReference documentReference,
    Map<String, dynamic> data,
  ) {
    updates.add((documentReference as _Document, data));
    return this;
  }
}
