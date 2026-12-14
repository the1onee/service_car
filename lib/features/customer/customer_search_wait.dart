import 'dart:async';

import 'package:flutter/material.dart';
import 'package:barrr/core/theme.dart';
import 'package:barrr/models/job.dart';

bool isSearchingForOffers(JobStatus status) =>
    status == JobStatus.dispatching || status == JobStatus.offerPending;

String providerSearchTitle(Job job) {
  if (job.isPartsOrder) return 'نبحث عن ورش القطع المناسبة';
  if (job.isWashOrder) return 'نبحث عن أقرب مغسل';
  if (job.isTowOrder) return 'نبحث عن أقرب سطحة';
  if (job.isOilOrder) return 'نبحث عن أقرب ورشة زيوت';
  if (job.isTechnicianJob || job.isEmergency) return 'نبحث عن أقرب فني';
  return 'نبحث عن أقرب مزوّد';
}

const noOffersYet = 'لم يصل عرض بعد. يمكنك إلغاء الطلب وإعادة المحاولة.';

class CustomerSearchDeadline extends StatefulWidget {
  const CustomerSearchDeadline({
    super.key,
    required this.job,
    required this.builder,
  });

  final Job job;
  final Widget Function(BuildContext, bool overDeadline) builder;

  @override
  State<CustomerSearchDeadline> createState() => _CustomerSearchDeadlineState();
}

class _CustomerSearchDeadlineState extends State<CustomerSearchDeadline> {
  Timer? _timer;
  bool _overDeadline = false;

  @override
  void initState() {
    super.initState();
    _schedule();
  }

  @override
  void didUpdateWidget(covariant CustomerSearchDeadline oldWidget) {
    super.didUpdateWidget(oldWidget);
    final old = oldWidget.job;
    final job = widget.job;
    if (old.id != job.id ||
        old.createdAt != job.createdAt ||
        isSearchingForOffers(old.status) != isSearchingForOffers(job.status)) {
      _schedule();
    }
  }

  void _schedule() {
    _timer?.cancel();
    _timer = null;
    _overDeadline = false;
    if (!isSearchingForOffers(widget.job.status)) return;
    final deadline = widget.job.createdAt.add(const Duration(minutes: 3));
    final remaining = deadline.difference(DateTime.now());
    if (remaining <= Duration.zero) {
      _overDeadline = true;
      return;
    }
    _timer = Timer(remaining, () => setState(() => _overDeadline = true));
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _overDeadline);
}

class WaitingOffersHint extends StatelessWidget {
  const WaitingOffersHint({
    super.key,
    required this.job,
    this.showProgress = false,
    this.showTitle = true,
  });

  final Job job;
  final bool showProgress;
  final bool showTitle;

  @override
  Widget build(BuildContext context) {
    if (!isSearchingForOffers(job.status)) {
      return const Text('لا توجد عروض متاحة.');
    }
    return CustomerSearchDeadline(
      job: job,
      builder: (context, late) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!late && showProgress) ...[
            const LinearProgressIndicator(minHeight: 3),
            const SizedBox(height: 12),
          ],
          if (!late && showTitle) ...[
            Text(
              providerSearchTitle(job),
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 4),
          ],
          Text(
            late
                ? (job.isEmergency
                    ? 'لم يقبل مزوّد طلبك بعد. يمكنك إلغاء الطلب وإعادة المحاولة.'
                    : noOffersYet)
                : (job.isEmergency
                    ? 'بانتظار القبول'
                    : 'سيظهر العرض هنا فور وصوله. يمكنك الإلغاء إن غيّرت رأيك.'),
            style: const TextStyle(color: AppColors.inkSoft, fontSize: 13),
          ),
        ],
      ),
    );
  }
}
