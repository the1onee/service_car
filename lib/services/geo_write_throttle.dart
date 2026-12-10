import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:geolocator/geolocator.dart';
import 'package:barrr/core/constants.dart';

/// يحدّ من كتابات `setGeo` إلى Firestore (وقت + مسافة + نبضة).
class GeoWriteThrottle {
  GeoWriteThrottle({
    this.minInterval = const Duration(seconds: 30),
    this.minDistanceMeters = 40,
    this.heartbeatInterval = AppConstants.geoHeartbeatInterval,
  });

  final Duration minInterval;
  final double minDistanceMeters;
  final Duration heartbeatInterval;

  DateTime? _lastWriteAt;
  GeoPoint? _lastWritten;

  /// أول كتابة، أو تحرك كافٍ، أو نبضة دورية حتى مع الثبات.
  bool shouldWrite(GeoPoint next, {bool force = false}) {
    if (force) {
      _remember(next);
      return true;
    }
    final last = _lastWritten;
    final at = _lastWriteAt;
    if (last == null || at == null) {
      _remember(next);
      return true;
    }
    final elapsed = DateTime.now().difference(at);
    if (elapsed >= heartbeatInterval) {
      _remember(next);
      return true;
    }
    if (elapsed < minInterval) return false;
    final meters = Geolocator.distanceBetween(
      last.latitude,
      last.longitude,
      next.latitude,
      next.longitude,
    );
    if (meters < minDistanceMeters) return false;
    _remember(next);
    return true;
  }

  void _remember(GeoPoint next) {
    _lastWritten = next;
    _lastWriteAt = DateTime.now();
  }

  void reset() {
    _lastWriteAt = null;
    _lastWritten = null;
  }
}
