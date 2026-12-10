import 'package:flutter/material.dart';
import 'package:barrr/core/theme.dart';
import 'package:barrr/features/shared/app_network_or_data_image.dart';
import 'package:barrr/features/shared/field_ui.dart';
import 'package:barrr/models/job.dart';
import 'package:barrr/models/job_offer.dart';

/// بطاقة تفاصيل طلب قطع الغيار — للعميل والورشة وتفاصيل الطلب.
class PartsJobDetailsCard extends StatelessWidget {
  const PartsJobDetailsCard({
    super.key,
    required this.partName,
    this.carSummary = '',
    this.specialtyAr = '',
    this.partCondition = '',
    this.partNote = '',
    this.partImageUrl = '',
    this.deliveryAddress = '',
    this.deliveryType = '',
    this.vendorNote = '',
    this.customerPhone = '',
    this.compact = false,
    this.showPhone = false,
  });

  factory PartsJobDetailsCard.fromJob(
    Job job, {
    bool compact = false,
    bool showPhone = false,
  }) {
    return PartsJobDetailsCard(
      partName: job.partName.isNotEmpty
          ? job.partName
          : (job.serviceTitle ?? 'قطع غيار'),
      carSummary: job.carSummary,
      specialtyAr: job.specialtyAr,
      partCondition: job.partCondition,
      partNote: job.partNote,
      partImageUrl: job.partImageUrl,
      deliveryAddress: job.deliveryAddress,
      vendorNote: job.vendorNote,
      customerPhone: job.customerPhone,
      compact: compact,
      showPhone: showPhone,
    );
  }

  factory PartsJobDetailsCard.fromOffer(
    JobOffer offer, {
    bool compact = false,
  }) {
    return PartsJobDetailsCard(
      partName: offer.partName.isNotEmpty
          ? offer.partName
          : (offer.serviceTitle ?? 'قطع غيار'),
      carSummary: [
        if (offer.carMake.isNotEmpty) offer.carMake,
        if (offer.carModel.isNotEmpty) offer.carModel,
      ].join(' '),
      specialtyAr: offer.specialtyAr,
      partCondition: offer.partCondition,
      partNote: offer.partNote,
      partImageUrl: offer.partImageUrl,
      deliveryType: offer.deliveryType,
      vendorNote: offer.vendorNote,
      compact: compact,
    );
  }

  final String partName;
  final String carSummary;
  final String specialtyAr;
  final String partCondition;
  final String partNote;
  final String partImageUrl;
  final String deliveryAddress;
  final String deliveryType;
  final String vendorNote;
  final String customerPhone;
  final bool compact;
  final bool showPhone;

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[];
    void addRow(String label, String value) {
      if (value.trim().isEmpty) return;
      rows.add(_PartsDetailRow(label: label, value: value));
    }

    addRow('القطعة', partName);
    addRow('السيارة', carSummary);
    addRow('الاختصاص', specialtyAr);
    if (partCondition.trim().isNotEmpty) {
      addRow('الحالة المطلوبة', partConditionLabel(partCondition));
    }
    addRow(
      'التوصيل',
      deliveryType == 'delivery'
          ? 'توصيل للزبون'
          : deliveryType == 'pickup'
              ? 'استلام من الورشة'
              : deliveryType,
    );
    addRow('عنوان التوصيل', deliveryAddress);
    addRow('ملاحظة', partNote);
    addRow('ملاحظة الورشة', vendorNote);
    if (showPhone) addRow('هاتف العميل', customerPhone);

    if (rows.isEmpty && partImageUrl.trim().isEmpty) {
      return const SizedBox.shrink();
    }

    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!compact) ...[
          const Text(
            'تفاصيل القطعة',
            style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
          ),
          const SizedBox(height: 8),
        ],
        for (var i = 0; i < rows.length; i++) ...[
          rows[i],
          if (i < rows.length - 1) const SizedBox(height: 6),
        ],
        if (partImageUrl.trim().isNotEmpty) ...[
          if (rows.isNotEmpty) const SizedBox(height: 10),
          const Text(
            'صورة المرجع',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: AppColors.inkSoft,
            ),
          ),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: SizedBox(
              height: compact ? 120 : 160,
              width: double.infinity,
              child: AppNetworkOrDataImage(source: partImageUrl),
            ),
          ),
        ],
      ],
    );

    if (compact) return body;
    return FieldCard(child: body);
  }
}

class _PartsDetailRow extends StatelessWidget {
  const _PartsDetailRow({required this.label, required this.value});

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
