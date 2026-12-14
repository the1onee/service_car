import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'package:barrr/core/constants.dart';

enum LocationOutcome {
  ok,
  servicesDisabled,
  denied,
  deniedForever,
  insecureContext,
  error,
}

class LocationResult {
  const LocationResult({
    required this.latLng,
    required this.outcome,
    this.detail = '',
    this.capturedAt,
  });

  final LatLng latLng;
  final LocationOutcome outcome;
  final String detail;
  final DateTime? capturedAt;
}

class LocationService {
  static String messageFor(LocationOutcome outcome) {
    return switch (outcome) {
      LocationOutcome.ok => '',
      LocationOutcome.servicesDisabled =>
        'فعّل خدمة الموقع من إعدادات الجهاز ثم أعد المحاولة',
      LocationOutcome.denied => 'اسمح للتطبيق بالوصول إلى موقعك',
      LocationOutcome.deniedForever =>
        'صلاحية الموقع مرفوضة — افتح إعدادات المتصفح/التطبيق واسمح بالموقع',
      LocationOutcome.insecureContext =>
        'المتصفح يمنع الموقع على هذا الرابط. افتح التطبيق عبر https أو localhost',
      LocationOutcome.error =>
        'تعذّر تحديد موقعك الحالي. تأكد من تفعيل GPS واسمح بالموقع ثم أعد المحاولة',
    };
  }

  /// على الويب: الموقع يعمل فقط في سياق آمن (https أو localhost).
  bool get isSecureContext {
    if (!kIsWeb) return true;
    try {
      // ignore: avoid_web_libraries_in_flutter
      return _webIsSecureContext();
    } catch (_) {
      return true;
    }
  }

  bool _webIsSecureContext() {
    // تُقيَّم فقط على الويب عبر Uri.base.
    final host = Uri.base.host.toLowerCase();
    final scheme = Uri.base.scheme.toLowerCase();
    if (scheme == 'https') return true;
    if (host == 'localhost' || host == '127.0.0.1' || host == '::1') {
      return true;
    }
    // file:// أو http://IP محلي → المتصفح يحظر Geolocation.
    return false;
  }

  Future<LocationOutcome> checkPermissionOutcome() async {
    if (kIsWeb && !isSecureContext) {
      return LocationOutcome.insecureContext;
    }
    try {
      final enabled = await Geolocator.isLocationServiceEnabled();
      if (!enabled) return LocationOutcome.servicesDisabled;
    } catch (_) {
      // على الويب قد يفشل الفحص؛ نتابع.
    }
    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }
    if (permission == LocationPermission.deniedForever) {
      return LocationOutcome.deniedForever;
    }
    if (permission == LocationPermission.always ||
        permission == LocationPermission.whileInUse) {
      return LocationOutcome.ok;
    }
    return LocationOutcome.denied;
  }

  Future<bool> ensurePermission() async {
    return (await checkPermissionOutcome()) == LocationOutcome.ok;
  }

  Future<void> openAppSettings() async {
    try {
      await Geolocator.openAppSettings();
    } catch (_) {}
  }

  Future<void> openLocationSettings() async {
    try {
      await Geolocator.openLocationSettings();
    } catch (_) {}
  }

  Future<LatLng> currentOrDefault({LatLng? fallback}) async {
    final result = await currentWithStatus(fallback: fallback);
    return result.latLng;
  }

  Future<LocationResult> currentWithStatus({LatLng? fallback}) =>
      _currentWithStatus(fallback: fallback, requireFresh: false);

  /// Technician fixes must be captured after the request, never read from cache.
  Future<LocationResult> currentFreshWithStatus({LatLng? fallback}) =>
      _currentWithStatus(fallback: fallback, requireFresh: true);

  Future<LocationResult> _currentWithStatus({
    required LatLng? fallback,
    required bool requireFresh,
  }) async {
    final requestedAt = DateTime.now();
    final def = fallback ??
        const LatLng(AppConstants.defaultLat, AppConstants.defaultLng);
    try {
      if (kIsWeb && !isSecureContext) {
        return LocationResult(
          latLng: def,
          outcome: LocationOutcome.insecureContext,
        );
      }

      final outcome = await checkPermissionOutcome().timeout(
        const Duration(seconds: 20),
        onTimeout: () => LocationOutcome.error,
      );
      if (outcome != LocationOutcome.ok) {
        return LocationResult(latLng: def, outcome: outcome);
      }

      final position = requireFresh
          ? await _readFreshPosition(requestedAt)
          : await _readPosition();
      if (position == null) {
        return LocationResult(latLng: def, outcome: LocationOutcome.error);
      }
      return LocationResult(
        latLng: LatLng(position.latitude, position.longitude),
        outcome: LocationOutcome.ok,
        capturedAt: position.timestamp,
      );
    } on PermissionDeniedException {
      return LocationResult(latLng: def, outcome: LocationOutcome.denied);
    } on LocationServiceDisabledException {
      return LocationResult(
        latLng: def,
        outcome: LocationOutcome.servicesDisabled,
      );
    } catch (e) {
      final text = e.toString().toLowerCase();
      if (text.contains('denied')) {
        return LocationResult(latLng: def, outcome: LocationOutcome.denied);
      }
      return LocationResult(
        latLng: def,
        outcome: LocationOutcome.error,
        detail: e.toString(),
      );
    }
  }

  LocationSettings _settings({
    required LocationAccuracy accuracy,
    Duration? timeLimit,
    Duration maximumAge = Duration.zero,
    int distanceFilter = 0,
  }) {
    if (kIsWeb) {
      return WebSettings(
        accuracy: accuracy,
        timeLimit: timeLimit,
        maximumAge: maximumAge,
        distanceFilter: distanceFilter,
      );
    }
    return LocationSettings(
      accuracy: accuracy,
      timeLimit: timeLimit,
      distanceFilter: distanceFilter,
    );
  }

  static bool isFreshFix(
    Position position, {
    required DateTime requestedAt,
    required DateTime now,
  }) =>
      !position.timestamp.isBefore(requestedAt) &&
      !position.timestamp.isAfter(now) &&
      position.latitude.isFinite &&
      position.latitude.abs() <= 90 &&
      position.longitude.isFinite &&
      position.longitude.abs() <= 180;

  Future<Position?> _readFreshPosition(DateTime requestedAt) async {
    for (final accuracy in [
      kIsWeb ? LocationAccuracy.medium : LocationAccuracy.high,
      LocationAccuracy.low,
    ]) {
      try {
        final position = await Geolocator.getCurrentPosition(
          locationSettings: _settings(
            accuracy: accuracy,
            timeLimit: Duration(seconds: kIsWeb ? 20 : 12),
          ),
        );
        if (isFreshFix(position,
            requestedAt: requestedAt, now: DateTime.now())) {
          return position;
        }
      } on PermissionDeniedException {
        rethrow;
      } on LocationServiceDisabledException {
        rethrow;
      } catch (_) {
        // A lower-accuracy current fix is still useful; cached fixes are not.
      }
    }
    return null;
  }

  Future<Position?> _readPosition() async {
    // آخر موقع معروف غير مدعوم على الويب.
    if (!kIsWeb) {
      try {
        final last = await Geolocator.getLastKnownPosition();
        if (last != null) {
          final age = DateTime.now().difference(last.timestamp);
          if (age <= const Duration(minutes: 2)) return last;
        }
      } catch (_) {}
    }

    // على الويب: اسمح بذاكرة مؤقتة قصيرة — أسرع وأكثر نجاحاً على الكمبيوتر/الموبايل.
    try {
      return await Geolocator.getCurrentPosition(
        locationSettings: _settings(
          accuracy: kIsWeb ? LocationAccuracy.low : LocationAccuracy.high,
          timeLimit: Duration(seconds: kIsWeb ? 25 : 12),
          maximumAge: kIsWeb ? const Duration(minutes: 2) : Duration.zero,
        ),
      );
    } catch (_) {}

    try {
      return await Geolocator.getCurrentPosition(
        locationSettings: _settings(
          accuracy: LocationAccuracy.lowest,
          timeLimit: const Duration(seconds: 20),
          maximumAge: const Duration(minutes: 5),
        ),
      );
    } catch (_) {}

    if (!kIsWeb) {
      try {
        return await Geolocator.getLastKnownPosition();
      } catch (_) {
        return null;
      }
    }
    return null;
  }

  /// بث موقع ميداني مُرشَّح بالمسافة لتقليل الأحداث وكتابات Firestore.
  Stream<Position> track() {
    return _track(kIsWeb ? const Duration(seconds: 30) : Duration.zero);
  }

  Stream<Position> trackFresh() {
    final requestedAt = DateTime.now();
    return _track(Duration.zero).where(
      (position) =>
          isFreshFix(position, requestedAt: requestedAt, now: DateTime.now()),
    );
  }

  Stream<Position> _track(Duration maximumAge) => Geolocator.getPositionStream(
        locationSettings: _settings(
          accuracy: kIsWeb ? LocationAccuracy.medium : LocationAccuracy.high,
          distanceFilter: 80,
          maximumAge: maximumAge,
        ),
      );
}
