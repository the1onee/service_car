import 'package:flutter/material.dart';
import 'package:barrr/core/theme.dart';
import 'package:barrr/data/service_catalog.dart';
import 'package:barrr/features/notifications/notifications_screen.dart';
import 'package:barrr/features/jobs/job_present.dart';
import 'package:barrr/features/shared/field_ui.dart';
import 'package:barrr/features/warranty/warranty_form.dart';
import 'package:barrr/models/app_user.dart';
import 'package:barrr/models/job.dart';
import 'package:barrr/models/service_item.dart';

/// الصفحة الرئيسية للعميل — مطابقة لتصميم لوحة الخدمات.
class CustomerLanding extends StatefulWidget {
  const CustomerLanding({
    super.key,
    required this.profile,
    required this.city,
    required this.addressLabel,
    required this.services,
    required this.recentJobs,
    required this.onServiceTap,
    required this.onEmergencyTap,
    required this.onOpenJob,
    required this.onOpenOrders,
    required this.onOpenWarranties,
    required this.onRefresh,
  });

  final AppUser profile;
  final String? city;
  final String addressLabel;
  final Stream<List<ServiceItem>> services;
  final Stream<List<Job>> recentJobs;
  final ValueChanged<ServiceItem> onServiceTap;
  final VoidCallback onEmergencyTap;
  final ValueChanged<Job> onOpenJob;
  final VoidCallback onOpenOrders;
  final VoidCallback onOpenWarranties;
  final Future<void> Function() onRefresh;

  @override
  State<CustomerLanding> createState() => _CustomerLandingState();
}

class _CustomerLandingState extends State<CustomerLanding> {

  final _search = TextEditingController();
  String _query = '';
  List<ServiceItem>? _catalog;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  String get _firstName {
    final parts = widget.profile.name.trim().split(RegExp(r'\s+'));
    return parts.isEmpty || parts.first.isEmpty ? 'بك' : parts.first;
  }

  String get _locationPill {
    if (widget.addressLabel.trim().isNotEmpty) {
      final short = widget.addressLabel.split(RegExp(r'[،,]')).take(2).join('، ');
      return short.length > 28 ? '${short.substring(0, 28)}…' : short;
    }
    return widget.city?.isNotEmpty == true ? widget.city! : 'البصرة';
  }

  /// ترتيب الخدمات الأساسية كما في التصميم.
  List<ServiceItem> _coreServices(List<ServiceItem> all) {
    const order = ['technician', 'parts', 'oil', 'towing', 'wash'];
    final byId = {for (final s in all) s.id: s};
    final out = <ServiceItem>[];
    for (final id in order) {
      final s = byId[id];
      if (s != null) out.add(s);
    }
    return out;
  }

  List<ServiceItem> _filtered(List<ServiceItem> core) {
    final q = _query.trim();
    if (q.isEmpty) return core;
    return core
        .where(
          (s) =>
              s.titleAr.contains(q) ||
              s.descriptionAr.contains(q) ||
              s.category.contains(q),
        )
        .toList();
  }

  IconData _iconFor(String id) => switch (id) {
        'technician' => Icons.build_outlined,
        'parts' => Icons.settings_outlined,
        'oil' => Icons.oil_barrel_outlined,
        'towing' => Icons.rv_hookup,
        'wash' => Icons.shower_outlined,
        'paint' => Icons.format_paint_outlined,
        _ => Icons.handyman_outlined,
      };

  Color _wellFor(String id) => switch (id) {
        'technician' => AppColors.amberTint,
        'parts' => AppColors.azureTint,
        'oil' => AppColors.emeraldTint,
        'towing' => AppColors.petrolTint,
        'wash' => const Color(0xFFE0F7FA),
        _ => const Color(0xFFE5EEFF),
      };

  Color _inkFor(String id) => switch (id) {
        'technician' => AppColors.amberDeep,
        'parts' => AppColors.azure,
        'oil' => AppColors.emeraldDeep,
        'towing' => AppColors.slate,
        'wash' => const Color(0xFF0891B2),
        _ => AppColors.ink,
      };

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            AppColors.azureTint,
            AppColors.canvas,
            AppColors.canvas,
          ],
          stops: [0, 0.32, 1],
        ),
      ),
      child: Column(
        children: [
          Material(
            color: Colors.white.withValues(alpha: 0.86),
            elevation: 0,
            shadowColor: AppColors.slate.withValues(alpha: 0.08),
            child: SafeArea(
              bottom: false,
              child: SizedBox(
                height: 64,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Row(
                    children: [
                      const FieldMark(size: 32),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    widget.profile.name.isEmpty
                                        ? 'حسابي'
                                        : widget.profile.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w700,
                                      fontSize: 16,
                                    ),
                                  ),
                                ),
                                if (widget.city != null &&
                                    widget.city!.isNotEmpty) ...[
                                  const SizedBox(width: 6),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      color: AppColors.azureTint,
                                      borderRadius: BorderRadius.circular(999),
                                    ),
                                    child: Text(
                                      widget.city!,
                                      style: const TextStyle(
                                        fontSize: 11,
                                        color: Color(0xFF45464D),
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ],
                        ),
                      ),
                      NotificationsBellButton(uid: widget.profile.id),
                    ],
                  ),
                ),
              ),
            ),
          ),
          Expanded(
            child: StreamBuilder<List<ServiceItem>>(
              stream: widget.services,
              builder: (context, snap) {
                final loaded = snap.data;
                if (loaded != null && loaded.isNotEmpty) {
                  _catalog = loaded;
                }
                final all = _catalog ?? seedServices;
                final core = _filtered(_coreServices(all));

                return RefreshIndicator(
                  color: AppColors.amberDeep,
                  backgroundColor: Colors.white,
                  displacement: 36,
                  strokeWidth: 2.6,
                  onRefresh: widget.onRefresh,
                  child: ListView(
                  physics: const AlwaysScrollableScrollPhysics(
                    parent: BouncingScrollPhysics(),
                  ),
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text.rich(
                            TextSpan(
                              style: const TextStyle(
                                fontSize: 20,
                                fontWeight: FontWeight.w700,
                                color: AppColors.ink,
                              ),
                              children: [
                                TextSpan(text: 'أهلاً بك، $_firstName '),
                                const TextSpan(
                                  text: '👋',
                                  style: TextStyle(fontSize: 18),
                                ),
                              ],
                            ),
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: AppColors.amberTint,
                            borderRadius: BorderRadius.circular(999),
                            boxShadow: [
                              BoxShadow(
                                color: AppColors.amberDeep.withValues(alpha: 0.12),
                                blurRadius: 10,
                                offset: const Offset(0, 3),
                              ),
                            ],
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(
                                Icons.location_on,
                                size: 16,
                                color: AppColors.amberDeep,
                              ),
                              const SizedBox(width: 4),
                              Text(
                                _locationPill,
                                style: const TextStyle(
                                  fontSize: 11,
                                  color: Color(0xFF45464D),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    StreamBuilder<List<Job>>(
                      stream: widget.recentJobs,
                      builder: (context, jobSnap) {
                        final current = (jobSnap.data ?? const <Job>[])
                            .where(jobShowsOnCustomerHome)
                            .toList();
                        if (current.isEmpty) return const SizedBox.shrink();
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 14),
                          child: _HomeOrdersPager(
                            jobs: current,
                            onOpenJob: widget.onOpenJob,
                          ),
                        );
                      },
                    ),
                    Container(
                      height: 52,
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(18),
                        boxShadow: [
                          BoxShadow(
                            color: AppColors.slate.withValues(alpha: 0.08),
                            blurRadius: 16,
                            offset: const Offset(0, 6),
                          ),
                        ],
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.search, color: Color(0xFF76777D)),
                          const SizedBox(width: 8),
                          Expanded(
                            child: TextField(
                              controller: _search,
                              decoration: const InputDecoration(
                                hintText: 'ابحث عن خدمة أو قطعة غيار...',
                                hintStyle: TextStyle(
                                  color: Color(0xFF76777D),
                                  fontSize: 14,
                                ),
                                border: InputBorder.none,
                                isDense: true,
                              ),
                              onChanged: (v) => setState(() => _query = v),
                            ),
                          ),
                          if (_query.isNotEmpty)
                            IconButton(
                              visualDensity: VisualDensity.compact,
                              onPressed: () {
                                _search.clear();
                                setState(() => _query = '');
                              },
                              icon: const Icon(Icons.close, size: 18),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    // Emergency hero
                    Container(
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          begin: Alignment.topRight,
                          end: Alignment.bottomLeft,
                          colors: [AppColors.slateMid, AppColors.slate],
                        ),
                        borderRadius: BorderRadius.circular(20),
                        boxShadow: [
                          BoxShadow(
                            color: AppColors.amber.withValues(alpha: 0.22),
                            blurRadius: 20,
                            offset: const Offset(0, 8),
                          ),
                        ],
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: Stack(
                        children: [
                          Positioned(
                            top: -40,
                            left: -40,
                            child: Container(
                              width: 120,
                              height: 120,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: AppColors.amber
                                    .withValues(alpha: 0.22),
                              ),
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          const Text(
                                            'تحتاج قطعة غيار؟',
                                            style: TextStyle(
                                              color: Colors.white,
                                              fontWeight: FontWeight.w700,
                                              fontSize: 17,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    Container(
                                      width: 44,
                                      height: 44,
                                      decoration: BoxDecoration(
                                        color: Colors.white
                                            .withValues(alpha: 0.1),
                                        shape: BoxShape.circle,
                                      ),
                                      child: const Icon(
                                        Icons.settings_outlined,
                                        color: AppColors.amber,
                                        size: 26,
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 14),
                                SizedBox(
                                  height: 48,
                                  child: FilledButton(
                                    onPressed: widget.onEmergencyTap,
                                    style: FilledButton.styleFrom(
                                      backgroundColor: AppColors.amber,
                                      foregroundColor: AppColors.ink,
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                    ),
                                    child: const Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      children: [
                                        Icon(Icons.settings_outlined, size: 20),
                                        SizedBox(width: 6),
                                        Text(
                                          'طلب قطع غيار',
                                          style: TextStyle(
                                            fontWeight: FontWeight.w800,
                                            fontSize: 15,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 22),
                    const Text(
                      'الخدمات',
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 18,
                      ),
                    ),
                    const SizedBox(height: 2),
                    const Text(
                      'اختر الخدمة وابدأ طلباً جديداً',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: AppColors.inkSoft,
                      ),
                    ),
                    const SizedBox(height: 10),
                    if (core.isEmpty)
                      const Padding(
                        padding: EdgeInsets.all(24),
                        child: Center(
                          child: Text(
                            'لا توجد خدمات مطابقة للبحث.',
                            style: TextStyle(color: Color(0xFF45464D)),
                          ),
                        ),
                      )
                    else
                      _ServicesGrid(
                        items: core,
                        iconFor: _iconFor,
                        wellFor: _wellFor,
                        inkFor: _inkFor,
                        onTap: widget.onServiceTap,
                      ),
                    const SizedBox(height: 16),
                    StreamBuilder<List<Job>>(
                      stream: widget.recentJobs,
                      builder: (context, jobSnap) {
                        final activeWarranty = (jobSnap.data ?? const <Job>[])
                            .where(
                              (j) =>
                                  j.warranty.enabled &&
                                  warrantyIsActive(j.warranty),
                            )
                            .toList();
                        if (activeWarranty.isEmpty) {
                          return const SizedBox.shrink();
                        }
                        final job = activeWarranty.first;
                        final hoursLeft = () {
                          final start = job.warranty.startsAt ?? job.createdAt;
                          final end =
                              start.add(Duration(days: job.warranty.days));
                          final h = end.difference(DateTime.now()).inHours;
                          return h < 0 ? 0 : h;
                        }();
                        return Material(
                          color: AppColors.petrolTint,
                          borderRadius: BorderRadius.circular(14),
                          child: InkWell(
                            onTap: widget.onOpenWarranties,
                            borderRadius: BorderRadius.circular(14),
                            child: Padding(
                              padding: const EdgeInsets.all(14),
                              child: Row(
                                children: [
                                  Container(
                                    width: 32,
                                    height: 32,
                                    decoration: const BoxDecoration(
                                      color: Color(0xFFD3E4FE),
                                      shape: BoxShape.circle,
                                    ),
                                    child: const Icon(
                                      Icons.verified_user,
                                      size: 18,
                                      color: AppColors.emerald,
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            Flexible(
                                              child: Text(
                                                'ضمان سارٍ: ${job.serviceTitle ?? 'خدمة'}',
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: const TextStyle(
                                                  fontWeight: FontWeight.w700,
                                                  fontSize: 13,
                                                ),
                                              ),
                                            ),
                                            const SizedBox(width: 6),
                                            Container(
                                              width: 6,
                                              height: 6,
                                              decoration: const BoxDecoration(
                                                color: AppColors.emerald,
                                                shape: BoxShape.circle,
                                              ),
                                            ),
                                          ],
                                        ),
                                        Text(
                                          '${job.technicianName ?? 'مزوّد معتمد'} • ينتهي خلال $hoursLeft ساعة',
                                          style: const TextStyle(
                                            fontSize: 12,
                                            color: Color(0xFF45464D),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const Icon(
                                    Icons.arrow_back_ios_new,
                                    size: 16,
                                    color: Color(0xFF45464D),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ],
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _HomeOrdersPager extends StatefulWidget {
  const _HomeOrdersPager({required this.jobs, required this.onOpenJob});

  final List<Job> jobs;
  final ValueChanged<Job> onOpenJob;

  @override
  State<_HomeOrdersPager> createState() => _HomeOrdersPagerState();
}

class _HomeOrdersPagerState extends State<_HomeOrdersPager> {
  var _page = 0;

  @override
  void didUpdateWidget(covariant _HomeOrdersPager oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_page >= widget.jobs.length) {
      _page = widget.jobs.isEmpty ? 0 : widget.jobs.length - 1;
    }
  }

  @override
  Widget build(BuildContext context) {
    final jobs = widget.jobs;
    final safePage = jobs.isEmpty ? 0 : _page.clamp(0, jobs.length - 1);
    return Column(
      children: [
        SizedBox(
          height: 196,
          child: PageView.builder(
            itemCount: jobs.length,
            onPageChanged: (i) => setState(() => _page = i),
            itemBuilder: (context, i) => _AcceptedOrderCard(
              job: jobs[i],
              onOpen: () => widget.onOpenJob(jobs[i]),
            ),
          ),
        ),
        if (jobs.length > 1) ...[
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              for (var i = 0; i < jobs.length; i++)
                Container(
                  width: 7,
                  height: 7,
                  margin: const EdgeInsets.symmetric(horizontal: 3),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: i == safePage ? AppColors.slate : AppColors.outline,
                  ),
                ),
            ],
          ),
        ],
      ],
    );
  }
}

class _AcceptedOrderCard extends StatelessWidget {
  const _AcceptedOrderCard({
    required this.job,
    required this.onOpen,
  });

  final Job job;
  final VoidCallback onOpen;

  String get _title {
    if (job.isTowOrder) {
      final title = job.serviceTitle?.trim() ?? '';
      return title.isEmpty ? 'سطحة' : title;
    }
    if (job.isWashOrder) return job.washDisplayTitle;
    if (job.isOilOrder) return job.oilDisplayTitle;
    final part = job.partName.trim();
    if (part.isNotEmpty) return part;
    final service = job.serviceTitle?.trim() ?? '';
    return service.isEmpty ? 'طلبك' : service;
  }

  String get _status => switch (job.status) {
        JobStatus.dispatching || JobStatus.offerPending => 'بانتظار العروض',
        JobStatus.comparing => 'قارن العروض',
        JobStatus.noTechnician => 'بانتظار توفر خدمة',
        JobStatus.quoted => 'تم قبول العرض',
        JobStatus.providerQueued => 'بانتظار دور المزوّد',
        JobStatus.enRoute => 'في الطريق إليك',
        JobStatus.arrived => 'المزوّد وصل',
        JobStatus.finalQuote => 'بانتظار تأكيدك',
        JobStatus.inProgress => 'قيد التنفيذ',
        _ => 'طلبك جارٍ',
      };

  String get _place {
    final raw = job.deliveryAddress.trim().isNotEmpty
        ? job.deliveryAddress.trim()
        : (job.pickupLabel.trim().isNotEmpty
            ? job.pickupLabel.trim()
            : job.landmark.trim());
    if (raw.isEmpty) return '';
    final short = raw.split(RegExp(r'[،,]')).take(2).join('، ');
    return short.length > 42 ? '${short.substring(0, 42)}…' : short;
  }

  @override
  Widget build(BuildContext context) {
    final place = _place;
    final price = job.billAmount;
    final colors = jobStatusColors(job.status, isParts: job.isPartsOrder);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Material(
          color: Colors.white,
          elevation: 0,
          borderRadius: BorderRadius.circular(20),
          child: InkWell(
            onTap: onOpen,
            borderRadius: BorderRadius.circular(20),
            child: Ink(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: colors.$1.withValues(alpha: 0.55),
                ),
                boxShadow: [
                  BoxShadow(
                    color: colors.$1.withValues(alpha: 0.12),
                    blurRadius: 18,
                    offset: const Offset(0, 8),
                  ),
                ],
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: colors.$2,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            _status,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                              color: colors.$1,
                            ),
                          ),
                        ),
                        const Spacer(),
                        const Icon(
                          Icons.arrow_back_ios_new,
                          size: 15,
                          color: AppColors.inkSoft,
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Text(
                      _title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                        color: AppColors.ink,
                      ),
                    ),
                    if (job.carSummary.trim().isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        job.carSummary.trim(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: AppColors.inkSoft,
                        ),
                      ),
                    ],
                    const SizedBox(height: 4),
                    Text(
                      _status,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: colors.$1,
                      ),
                    ),
                    if (price > 0 || place.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          if (price > 0)
                            Text(
                              formatIqd(price),
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w800,
                                color: AppColors.ink,
                              ),
                            ),
                          if (price > 0 && place.isNotEmpty)
                            const Padding(
                              padding: EdgeInsets.symmetric(horizontal: 8),
                              child: Text(
                                '·',
                                style: TextStyle(color: AppColors.inkSoft),
                              ),
                            ),
                          if (place.isNotEmpty)
                            Expanded(
                              child: Text(
                                place,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  color: AppColors.inkSoft,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _ServicesGrid extends StatelessWidget {
  const _ServicesGrid({
    required this.items,
    required this.iconFor,
    required this.wellFor,
    required this.inkFor,
    required this.onTap,
  });

  final List<ServiceItem> items;
  final IconData Function(String id) iconFor;
  final Color Function(String id) wellFor;
  final Color Function(String id) inkFor;
  final ValueChanged<ServiceItem> onTap;

  @override
  Widget build(BuildContext context) {
    final wash = items.where((s) => s.id == 'wash').toList();
    final grid = items.where((s) => s.id != 'wash').toList();

    return Column(
      children: [
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          padding: EdgeInsets.zero,
          itemCount: grid.length,
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 2,
            mainAxisExtent: 112,
            crossAxisSpacing: 12,
            mainAxisSpacing: 12,
          ),
          itemBuilder: (context, i) {
            final s = grid[i];
            return _ServiceTile(
              title: s.titleAr,
              icon: iconFor(s.id),
              well: wellFor(s.id),
              ink: inkFor(s.id),
              onTap: () => onTap(s),
            );
          },
        ),
        if (wash.isNotEmpty) ...[
          const SizedBox(height: 12),
          for (final s in wash)
            _WashWideTile(
              title: s.titleAr,
              icon: iconFor(s.id),
              well: wellFor(s.id),
              ink: inkFor(s.id),
              onTap: () => onTap(s),
            ),
        ],
      ],
    );
  }
}

class _ServiceTile extends StatelessWidget {
  const _ServiceTile({
    required this.title,
    required this.icon,
    required this.well,
    required this.ink,
    required this.onTap,
  });

  final String title;
  final IconData icon;
  final Color well;
  final Color ink;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      elevation: 0,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Container(
          padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: AppColors.outline),
              boxShadow: [
                BoxShadow(
                  color: ink.withValues(alpha: 0.08),
                  blurRadius: 14,
                  offset: const Offset(0, 6),
                ),
              ],
            ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: well,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(icon, size: 22, color: ink),
                  ),
                ],
              ),
              const Spacer(),
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 14,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _WashWideTile extends StatelessWidget {
  const _WashWideTile({
    required this.title,
    required this.icon,
    required this.well,
    required this.ink,
    required this.onTap,
  });

  final String title;
  final IconData icon;
  final Color well;
  final Color ink;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: well,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: ink.withValues(alpha: 0.16)),
            boxShadow: [
              BoxShadow(
                color: ink.withValues(alpha: 0.12),
                blurRadius: 14,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          child: Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(icon, size: 22, color: ink),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 14,
                  ),
                ),
              ),
              const Icon(Icons.chevron_left, color: AppColors.inkSoft),
            ],
          ),
        ),
      ),
    );
  }
}
