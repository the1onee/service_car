import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:barrr/core/theme.dart';
import 'package:barrr/features/shared/field_ui.dart';
import 'package:barrr/features/shared/osm_map.dart';
import 'package:barrr/models/job.dart';
import 'package:barrr/models/job_offer.dart';

List<Polyline> towRoutePolylines(LatLng? from, LatLng? to) {
  if (from == null || to == null) return const [];
  return [
    Polyline(
      points: [from, to],
      color: AppColors.amberDeep.withValues(alpha: 0.35),
      strokeWidth: 8,
      borderStrokeWidth: 0,
    ),
    Polyline(
      points: [from, to],
      color: AppColors.slate,
      strokeWidth: 4,
      borderStrokeWidth: 0,
    ),
  ];
}

enum _TowMapFocus { both, pickup, dropoff }

/// بطاقة تفاصيل طلب السطحة — من / إلى + خريطة نقطتين دقيقتين.
class TowJobDetailsCard extends StatelessWidget {
  const TowJobDetailsCard({
    super.key,
    this.pickupLabel = '',
    this.dropoffLabel = '',
    this.pickupLocation,
    this.dropoffLocation,
    this.vehicleTypeTitle,
    this.landmark = '',
    this.customerPhone = '',
    this.partNote = '',
    this.distanceKm,
    this.compact = false,
    this.showPhone = false,
    this.showExactCoords = false,
  });

  factory TowJobDetailsCard.fromJob(
    Job job, {
    bool compact = false,
    bool showPhone = false,
  }) {
    final revealed = job.locationRevealed;
    // الخريطة دائماً بالإحداثيات الدقيقة للتحميل/التنزيل عند توفرها.
    final pickupExact = job.exactLocation ??
        (revealed ? job.displayLocation : null);
    return TowJobDetailsCard(
      pickupLabel: job.pickupLabel,
      dropoffLabel: job.dropoffLabel,
      pickupLocation: pickupExact ?? job.displayLocation,
      dropoffLocation: job.dropoffLocation,
      vehicleTypeTitle: job.vehicleTypeTitle,
      landmark: job.landmark,
      customerPhone: job.customerPhone,
      partNote: job.partNote,
      compact: compact,
      showPhone: showPhone,
      // العناوين النصية فقط — الإحداثيات تظهر على الخريطة لا كنص.
      showExactCoords: false,
    );
  }

  factory TowJobDetailsCard.fromOffer(
    JobOffer offer, {
    bool compact = false,
  }) {
    return TowJobDetailsCard(
      pickupLabel: offer.pickupLabel,
      dropoffLabel: offer.dropoffLabel,
      pickupLocation: offer.pickupLocation ?? offer.approxLocation,
      dropoffLocation: offer.dropoffLocation,
      vehicleTypeTitle: offer.vehicleTypeTitle,
      landmark: offer.landmark,
      partNote: offer.partNote,
      distanceKm: offer.distanceKm,
      compact: compact,
      // النص منطقة مقربة؛ النقاط على الخريطة دقيقة.
      showExactCoords: false,
    );
  }

  final String pickupLabel;
  final String dropoffLabel;
  final GeoPoint? pickupLocation;
  final GeoPoint? dropoffLocation;
  final String? vehicleTypeTitle;
  final String landmark;
  final String customerPhone;
  final String partNote;
  final double? distanceKm;
  final bool compact;
  final bool showPhone;
  final bool showExactCoords;

  /// عنوان مقرب كمنطقة (بدون إحداثيات دقيقة في النص).
  static String regionLabel(String raw, {required String fallback}) {
    var t = raw.trim();
    if (t.isEmpty) return fallback;
    final paren = t.indexOf('(');
    if (paren > 0) t = t.substring(0, paren).trim();
    if (RegExp(r'^[\d.\s,\-]+$').hasMatch(t)) return fallback;
    return t.isEmpty ? fallback : t;
  }

  String get _fromText {
    final region = regionLabel(pickupLabel, fallback: 'منطقة التحميل');
    if (showExactCoords && pickupLocation != null) {
      return '$region\n${pickupLocation!.latitude.toStringAsFixed(5)}, ${pickupLocation!.longitude.toStringAsFixed(5)}';
    }
    return region;
  }

  String get _toText {
    final region = regionLabel(dropoffLabel, fallback: 'منطقة التنزيل');
    if (showExactCoords && dropoffLocation != null) {
      return '$region\n${dropoffLocation!.latitude.toStringAsFixed(5)}, ${dropoffLocation!.longitude.toStringAsFixed(5)}';
    }
    return region;
  }

  @override
  Widget build(BuildContext context) {
    final hasDropoff = dropoffLocation != null || dropoffLabel.trim().isNotEmpty;
    final hasPickup = pickupLocation != null || pickupLabel.trim().isNotEmpty;
    final map = (pickupLocation != null || dropoffLocation != null)
        ? _TowRouteMap(
            pickup: pickupLocation,
            dropoff: dropoffLocation,
            compact: compact,
          )
        : null;

    if (!hasPickup && !hasDropoff && map == null &&
        (vehicleTypeTitle ?? '').trim().isEmpty &&
        landmark.trim().isEmpty &&
        partNote.trim().isEmpty &&
        distanceKm == null &&
        !(showPhone && customerPhone.trim().isNotEmpty)) {
      return const SizedBox.shrink();
    }

    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!compact) ...[
          const Text(
            'تفاصيل السطحة',
            style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
          ),
          const SizedBox(height: 8),
        ],
        if (map != null) ...[
          map,
          const SizedBox(height: 10),
        ],
        if (hasPickup)
          _TowPlaceRow(
            label: 'من (التحميل)',
            value: _fromText,
            onOpenMaps: pickupLocation == null
                ? null
                : () => openCustomerInMaps(
                      pickupLocation!.latitude,
                      pickupLocation!.longitude,
                    ),
          ),
        if (hasPickup && hasDropoff) const SizedBox(height: 6),
        if (hasDropoff)
          _TowPlaceRow(
            label: 'إلى (التنزيل)',
            value: _toText,
            emphasize: true,
            onOpenMaps: dropoffLocation == null
                ? null
                : () => openCustomerInMaps(
                      dropoffLocation!.latitude,
                      dropoffLocation!.longitude,
                    ),
          ),
        if ((vehicleTypeTitle ?? '').trim().isNotEmpty) ...[
          const SizedBox(height: 6),
          _Row(label: 'نوع المركبة', value: vehicleTypeTitle!.trim()),
        ],
        if (landmark.trim().isNotEmpty) ...[
          const SizedBox(height: 6),
          _Row(label: 'علامة دالة', value: landmark.trim()),
        ],
        if (partNote.trim().isNotEmpty) ...[
          const SizedBox(height: 6),
          _Row(label: 'ملاحظة', value: partNote.trim()),
        ],
        if (distanceKm != null) ...[
          const SizedBox(height: 6),
          _Row(
            label: 'المسافة التقريبية',
            value: '${distanceKm!.toStringAsFixed(1)} كم',
          ),
        ],
        if (showPhone && customerPhone.trim().isNotEmpty) ...[
          const SizedBox(height: 6),
          _Row(label: 'هاتف العميل', value: customerPhone.trim()),
        ],
      ],
    );

    if (compact) return body;
    return FieldCard(child: body);
  }
}

class _TowRouteMap extends StatefulWidget {
  const _TowRouteMap({
    required this.pickup,
    required this.dropoff,
    required this.compact,
  });

  final GeoPoint? pickup;
  final GeoPoint? dropoff;
  final bool compact;

  @override
  State<_TowRouteMap> createState() => _TowRouteMapState();
}

class _TowRouteMapState extends State<_TowRouteMap> {
  var _focus = _TowMapFocus.both;

  LatLng? get _from => widget.pickup == null
      ? null
      : LatLng(widget.pickup!.latitude, widget.pickup!.longitude);

  LatLng? get _to => widget.dropoff == null
      ? null
      : LatLng(widget.dropoff!.latitude, widget.dropoff!.longitude);

  LatLng get _center {
    final from = _from;
    final to = _to;
    switch (_focus) {
      case _TowMapFocus.pickup:
        return from ?? to!;
      case _TowMapFocus.dropoff:
        return to ?? from!;
      case _TowMapFocus.both:
        if (from != null && to != null) {
          return LatLng(
            (from.latitude + to.latitude) / 2,
            (from.longitude + to.longitude) / 2,
          );
        }
        return from ?? to!;
    }
  }

  double get _zoom {
    final from = _from;
    final to = _to;
    if (_focus != _TowMapFocus.both || from == null || to == null) return 15;
    final dLat = (from.latitude - to.latitude).abs();
    final dLng = (from.longitude - to.longitude).abs();
    final span = dLat > dLng ? dLat : dLng;
    if (span < 0.005) return 15;
    if (span < 0.02) return 13;
    if (span < 0.05) return 12;
    if (span < 0.1) return 11;
    return 10;
  }

  void _setFocus(_TowMapFocus next) {
    if (_focus == next) return;
    setState(() => _focus = next);
  }

  @override
  Widget build(BuildContext context) {
    final from = _from;
    final to = _to;
    final markers = <Marker>[
      if (from != null)
        Marker(
          point: from,
          width: 40,
          height: 40,
          child: const Icon(
            Icons.trip_origin,
            color: AppColors.amberDeep,
            size: 32,
          ),
        ),
      if (to != null)
        Marker(
          point: to,
          width: 40,
          height: 40,
          child: const Icon(Icons.flag, color: AppColors.slate, size: 32),
        ),
    ];

    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: SizedBox(
        height: widget.compact ? 160 : 200,
        child: Stack(
          children: [
            OsmMap(
              key: ValueKey(
                '${_center.latitude},${_center.longitude},$_focus,$_zoom',
              ),
              center: _center,
              zoom: _zoom,
              showMyLocation: false,
              interactive: true,
              polylines: towRoutePolylines(from, to),
              markers: markers,
            ),
            Positioned(
              left: 8,
              right: 8,
              bottom: 8,
              child: Row(
                children: [
                  if (from != null)
                    _MapLegend(
                      color: AppColors.amberDeep,
                      label: 'تحميل',
                      selected: _focus == _TowMapFocus.pickup,
                      onTap: () => _setFocus(_TowMapFocus.pickup),
                    ),
                  if (from != null && to != null) const SizedBox(width: 8),
                  if (to != null)
                    _MapLegend(
                      color: AppColors.slate,
                      label: 'تنزيل',
                      selected: _focus == _TowMapFocus.dropoff,
                      onTap: () {
                        _setFocus(_TowMapFocus.dropoff);
                        openCustomerInMaps(to.latitude, to.longitude);
                      },
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MapLegend extends StatelessWidget {
  const _MapLegend({
    required this.color,
    required this.label,
    this.selected = false,
    this.onTap,
  });

  final Color color;
  final String label;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white.withValues(alpha: selected ? 1 : 0.92),
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: selected ? color : Colors.transparent,
              width: 1.4,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.circle, size: 10, color: color),
              const SizedBox(width: 4),
              Text(
                label,
                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TowPlaceRow extends StatelessWidget {
  const _TowPlaceRow({
    required this.label,
    required this.value,
    this.onOpenMaps,
    this.emphasize = false,
  });

  final String label;
  final String value;
  final VoidCallback? onOpenMaps;
  final bool emphasize;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: emphasize ? AppColors.recessed : Colors.transparent,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        onTap: onOpenMaps,
        borderRadius: BorderRadius.circular(10),
        child: Padding(
          padding: emphasize
              ? const EdgeInsets.symmetric(horizontal: 8, vertical: 8)
              : EdgeInsets.zero,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 110,
                child: Text(
                  label,
                  style: const TextStyle(
                    color: AppColors.inkSoft,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Expanded(
                child: Text(
                  value,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: emphasize ? AppColors.slate : const Color(0xFF1E293B),
                  ),
                ),
              ),
              if (onOpenMaps != null)
                Icon(
                  Icons.map_outlined,
                  size: 18,
                  color: emphasize ? AppColors.slate : AppColors.inkSoft,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 110,
          child: Text(
            label,
            style: const TextStyle(
              color: AppColors.inkSoft,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        Expanded(
          child: Text(
            value,
            textDirection: RegExp(r'^\+?\d').hasMatch(value.trim())
                ? TextDirection.ltr
                : TextDirection.rtl,
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: Color(0xFF1E293B),
            ),
          ),
        ),
      ],
    );
  }
}
