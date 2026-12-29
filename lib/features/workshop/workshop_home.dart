import 'dart:async';

import 'package:flutter/material.dart';
import 'package:barrr/core/app_scope.dart';
import 'package:barrr/core/app_snackbar.dart';
import 'package:barrr/core/cloudinary_config.dart';
import 'package:barrr/core/constants.dart';
import 'package:barrr/core/theme.dart';
import 'package:barrr/core/user_error.dart';
import 'package:barrr/features/shared/account_shared.dart';
import 'package:barrr/features/shared/provider_account_view.dart';
import 'package:barrr/features/shared/provider_wallet_page.dart';
import 'package:barrr/features/jobs/orders_screen.dart';
import 'package:barrr/features/notifications/notifications_screen.dart';
import 'package:barrr/features/shared/app_network_or_data_image.dart';
import 'package:barrr/features/shared/field_ui.dart';
import 'package:barrr/features/technician/offer_overlay.dart';
import 'package:barrr/features/warranty/provider_warranty_claims_screen.dart';
import 'package:barrr/features/workshop/workshop_quote_sheet.dart';
import 'package:barrr/models/app_settings.dart';
import 'package:barrr/models/app_user.dart';
import 'package:barrr/models/job.dart';
import 'package:barrr/models/job_offer.dart';
import 'package:barrr/models/warranty_claim.dart';
import 'package:barrr/services/cloudinary_upload.dart';
import 'package:barrr/services/fcm_service.dart';
import 'package:barrr/services/warranty_claims_repository.dart';

part 'workshop_account.part.dart';

/// لوحة الورشة: استقبال طلبات القطع وتقديم عروض الأسعار.
class WorkshopHome extends StatefulWidget {
  const WorkshopHome({super.key, required this.profile});

  final AppUser profile;

  @override
  State<WorkshopHome> createState() => _WorkshopHomeState();
}

enum _BoardFilter { incoming, waiting, accepted }

class _WorkshopHomeState extends State<WorkshopHome> {
  JobOffer? _quoting;
  var _booted = false;
  var _tab = 0;
  var _filter = _BoardFilter.incoming;
  VoidCallback? _fcmFocusListener;
  FcmService? _fcm;
  ProviderOfferFocus? _offerFocus;
  var _boardAction = false;
  AppUser? _liveProfile;
  double? _minWalletBalance;
  List<JobOffer> _pendingOffers = const [];
  List<JobOffer> _submittedOffers = const [];
  StreamSubscription? _offersSub;
  StreamSubscription? _submittedSub;
  StreamSubscription? _acceptedJobsSub;
  StreamSubscription<AppUser?>? _profileSub;
  StreamSubscription<AppSettings>? _settingsSub;
  Stream<AppUser?>? _userStream;
  Stream<List<Job>>? _recentJobsStream;
  final _boardScroll = ScrollController();
  final _knownAcceptedIds = <String>{};
  final _attentionJobIds = <String>{};
  List<Job> _liveAcceptedJobs = const [];
  var _activationPrompted = false;

  static bool _withinOneDay(DateTime? at) {
    if (at == null) return true;
    return DateTime.now().difference(at) < const Duration(days: 1);
  }

  static bool _isAcceptedBoardStatus(JobStatus s) =>
      s == JobStatus.quoted ||
      s == JobStatus.enRoute ||
      s == JobStatus.arrived ||
      s == JobStatus.inProgress ||
      s == JobStatus.finalQuote ||
      s == JobStatus.providerQueued;

  static bool _needsWorkshopAction(JobStatus s) =>
      s == JobStatus.quoted ||
      s == JobStatus.enRoute ||
      s == JobStatus.arrived ||
      s == JobStatus.providerQueued;

  List<JobOffer> get _freshPending => _pendingOffers.where((offer) {
    return _withinOneDay(offer.createdAt) &&
        offer.expiresAt.isAfter(DateTime.now());
  }).toList();

  List<JobOffer> get _freshSubmitted =>
      _submittedOffers.where((o) => _withinOneDay(o.createdAt)).toList();

  List<Job> get _actionAcceptedJobs {
    final list = _liveAcceptedJobs
        .where((j) => _needsWorkshopAction(j.status))
        .toList();
    list.sort((a, b) {
      final aHot = _attentionJobIds.contains(a.id) ? 0 : 1;
      final bHot = _attentionJobIds.contains(b.id) ? 0 : 1;
      if (aHot != bHot) return aHot - bHot;
      return b.createdAt.compareTo(a.createdAt);
    });
    return list;
  }

  void _scrollBoardToTop() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_boardScroll.hasClients) return;
      _boardScroll.animateTo(
        0,
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeOutCubic,
      );
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    ModalRoute.isCurrentOf(context);
    _offerFocus?.retry();
    final scope = AppScope.of(context);
    _userStream ??= scope.users.watch(widget.profile.id);
    if (_booted) return;
    _booted = true;
    final focus = _offerFocus = ProviderOfferFocus(
      context: context,
      providerId: widget.profile.id,
      fcm: scope.fcm,
      jobs: scope.jobs,
      canOpen: () =>
          _quoting == null && !_boardAction && _minWalletBalance != null,
      onOpen: _showFocusedOffer,
    );
    _profileSub = _userStream!.listen(
      (profile) => _liveProfile = profile,
      onError: (_) {},
    );
    void setWalletMinimum(double minimum) {
      if (!mounted) return;
      setState(() => _minWalletBalance = minimum);
      focus.retry();
    }

    _settingsSub = scope.settings.watchSettings().listen(
      (settings) => setWalletMinimum(settings.minWalletBalance),
      onError: (_) => setWalletMinimum(AppConstants.minWalletBalance),
    );
    _fcm = scope.fcm;
    _fcmFocusListener = () {
      final id = scope.fcm.focusJobId.value;
      if (id == null || id.isEmpty || !mounted) return;
      final acceptedFocus = _knownAcceptedIds.contains(id);
      setState(() {
        _tab = 0;
        _filter =
            acceptedFocus ? _BoardFilter.accepted : _BoardFilter.incoming;
        if (acceptedFocus) _attentionJobIds.add(id);
      });
      if (acceptedFocus) _scrollBoardToTop();
      scope.fcm.focusJobId.value = null;
    };
    scope.fcm.focusJobId.addListener(_fcmFocusListener!);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _fcmFocusListener?.call();
      unawaited(_maybePromptActivation());
    });
    unawaited(scope.users.ensureProviderReady(widget.profile.id));
    unawaited(scope.jobs.redispatchWaitingJobs(providerRole: 'workshop'));
    _offersSub = scope.jobs.watchPendingOffers(widget.profile.id).listen(
      (offers) {
        if (!mounted) return;
        setState(() => _pendingOffers = offers);
        focus.updateOffers(
          offers.where((offer) => _withinOneDay(offer.createdAt)).toList(),
        );
      },
      onError: (_) {
        if (!mounted) return;
        setState(() => _pendingOffers = const []);
      },
    );
    _submittedSub = scope.jobs.watchSubmittedOffers(widget.profile.id).listen(
      (offers) {
        if (!mounted) return;
        setState(() => _submittedOffers = offers);
      },
      onError: (_) {
        if (!mounted) return;
        setState(() => _submittedOffers = const []);
      },
    );
    _acceptedJobsSub =
        scope.jobs.watchRecentForTechnician(widget.profile.id).listen(
      (jobs) {
        if (!mounted) return;
        final accepted = jobs
            .where(
              (j) =>
                  j.technicianId == widget.profile.id &&
                  _withinOneDay(j.createdAt) &&
                  _isAcceptedBoardStatus(j.status),
            )
            .toList();
        final acceptedIds = accepted.map((j) => j.id).toSet();
        _attentionJobIds.removeWhere((id) => !acceptedIds.contains(id));
        _knownAcceptedIds
          ..clear()
          ..addAll(acceptedIds);
        setState(() => _liveAcceptedJobs = accepted);
      },
      onError: (_) {},
    );
  }

  Stream<List<Job>> _ensureRecentJobs() {
    return _recentJobsStream ??=
        AppScope.of(context).jobs.watchRecentForTechnician(widget.profile.id);
  }

  Future<void> _maybePromptActivation() async {
    if (_activationPrompted || !mounted) return;
    _activationPrompted = true;
    await promptProviderActivationIfNeeded(
      context: context,
      user: _liveProfile ?? widget.profile,
    );
  }

  void _onTab(int i) {
    if (i == _tab) return;
    setState(() {
      if (i != _tab) _recentJobsStream = null;
      _tab = i;
    });
  }

  @override
  void dispose() {
    _offerFocus?.dispose();
    _offersSub?.cancel();
    _submittedSub?.cancel();
    _acceptedJobsSub?.cancel();
    _profileSub?.cancel();
    _settingsSub?.cancel();
    _boardScroll.dispose();
    if (_fcmFocusListener != null) {
      _fcm?.focusJobId.removeListener(_fcmFocusListener!);
    }
    super.dispose();
  }

  Future<void> _runBoardAction(Future<void> Function() action) async {
    if (_boardAction) return;
    _boardAction = true;
    try {
      await action();
    } finally {
      _boardAction = false;
      _offerFocus?.retry();
    }
  }

  Future<void> _markShipped(Job job) => _runBoardAction(() => _ship(job));

  Future<void> _ship(Job job) async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const ListTile(
              title: Text(
                'إرسال القطعة',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
              subtitle: Text('الصورة اختيارية'),
            ),
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: const Text('إرسال مع صورة'),
              onTap: () => Navigator.pop(ctx, 'with_photo'),
            ),
            ListTile(
              leading: const Icon(Icons.send_outlined),
              title: const Text('إرسال بدون صورة'),
              onTap: () => Navigator.pop(ctx, 'without'),
            ),
          ],
        ),
      ),
    );
    if (choice == null || !mounted) return;

    try {
      var url = '';
      if (choice == 'with_photo') {
        url = await CloudinaryUpload().pickAndUpload(
          folder: CloudinaryConfig.folderParts,
          tags: const ['parts_shipped'],
          imageQuality: 55,
          maxWidth: 1280,
        );
        if (!mounted) return;
      }
      await AppScope.of(context).jobs.markPartsShipped(
            job.id,
            shippedPartImageUrl: url,
          );
      if (!mounted) return;
      setState(() => _attentionJobIds.remove(job.id));
      AppSnackBar.showSuccess(context, 'تم إرسال القطعة — العميل يراها في الطريق.');
    } catch (e) {
      if (!mounted) return;
      if (e.toString().contains('cancelled')) return;
      AppSnackBar.showError(
        context,
        userFacingError(e, prefix: 'تعذّر إرسال القطعة.'),
      );
    }
  }

  Future<void> _cancelJob(Job job) => _runBoardAction(() => _cancel(job));

  Future<void> _cancel(Job job) async {
    final controller = TextEditingController();
    final reason = await showDialog<String>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('إلغاء الطلب'),
          content: TextField(
            controller: controller,
            decoration: const InputDecoration(
              labelText: 'سبب الإلغاء (اختياري)',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('تراجع'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, controller.text.trim()),
              child: const Text('تأكيد الإلغاء'),
            ),
          ],
        );
      },
    ).whenComplete(controller.dispose);
    if (reason == null || !mounted) return;
    try {
      await AppScope.of(context).jobs.workshopCancelJob(
            job.id,
            reason: reason,
          );
      if (!mounted) return;
      AppSnackBar.showInfo(context, 'تم إلغاء الطلب.');
    } catch (e) {
      if (!mounted) return;
      AppSnackBar.showError(
        context,
        userFacingError(e, prefix: 'تعذر إلغاء الطلب.'),
      );
    }
  }

  void _showFocusedOffer(JobOffer offer, bool fromTap) {
    final profile = _liveProfile ?? widget.profile;
    final locked = profile.isWalletLocked(_minWalletBalance);
    if (locked && !fromTap) return;
    _openQuote(offer, locked: locked);
  }

  void _openQuote(JobOffer offer, {required bool locked}) {
    if (_quoting != null || _boardAction) return;
    if (!_withinOneDay(offer.createdAt) ||
        _offerFocus?.isAvailable(offer) != true) {
      AppSnackBar.showInfo(context, 'لم يعد هذا الطلب متاحاً لك.');
      return;
    }
    if (locked) {
      AppSnackBar.showError(
        context,
        'الحساب مقفل — اشحن الرصيد المطلوب أولاً.',
      );
      _onTab(2);
      return;
    }
    _offerFocus?.markPresented(offer.id);
    setState(() {
      _tab = 0;
      _filter = _BoardFilter.incoming;
      _quoting = offer;
    });
  }

  void _closeQuote(String id) {
    if (!mounted || _quoting?.id != id) return;
    setState(() => _quoting = null);
    _offerFocus?.retry();
  }

  @override
  Widget build(BuildContext context) {
    final me = widget.profile;
    final quote = _quoting;
    final userStream = _userStream;
    if (userStream == null) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }

    return PopScope(
      canPop: _tab == 0 && _quoting == null,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (quote != null) {
          _closeQuote(quote.id);
          return;
        }
        if (_tab != 0) _onTab(0);
      },
      child: Stack(
        children: [
          FieldShell(
            tab: _tab,
            onTab: _onTab,
            items: const [
              FieldNavItem(icon: Icons.home_rounded, label: 'الرئيسية'),
              FieldNavItem(icon: Icons.receipt_long_outlined, label: 'الطلبات'),
              FieldNavItem(
                icon: Icons.account_balance_wallet_outlined,
                label: 'المحفظة',
              ),
              FieldNavItem(icon: Icons.person_outline_rounded, label: 'الملف'),
            ],
            body: switch (_tab) {
              1 => StreamBuilder<AppUser?>(
                  stream: userStream,
                  builder: (context, snap) {
                    final profile = snap.data ?? me;
                    final pending = _freshPending;
                    return Column(
                      children: [
                        if (pending.isNotEmpty)
                          Material(
                            color: const Color(0xFFFFF4D6),
                            child: InkWell(
                              onTap: () => setState(() {
                                _tab = 0;
                                _filter = _BoardFilter.incoming;
                              }),
                              child: Padding(
                                padding:
                                    const EdgeInsets.fromLTRB(16, 12, 16, 12),
                                child: Row(
                                  children: [
                                    const Icon(
                                        Icons.notification_important_outlined),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        pending.length == 1
                                            ? 'طلب جديد بانتظار عرضك'
                                            : '${pending.length} طلبات جديدة بانتظار عرضك',
                                        style: const TextStyle(
                                            fontWeight: FontWeight.w700),
                                      ),
                                    ),
                                    const Icon(Icons.chevron_left),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        Expanded(
                          child: OrdersScreen(
                            stream: _ensureRecentJobs(),
                            profile: profile,
                          ),
                        ),
                      ],
                    );
                  },
                ),
              2 => StreamBuilder<AppUser?>(
                  stream: userStream,
                  builder: (context, snap) {
                    return ProviderWalletPage(
                      me: snap.data ?? me,
                      kind: ProviderWalletKind.workshop,
                      city: (snap.data ?? me).address.isEmpty ? 'البصرة' : null,
                      onAccount: () => _onTab(3),
                    );
                  },
                ),
              3 => StreamBuilder<AppUser?>(
                  stream: userStream,
                  builder: (context, snap) {
                    return _AccountPage(
                      me: snap.data ?? me,
                      jobs: _ensureRecentJobs(),
                      onOpenOrders: () => _onTab(1),
                      onOpenWallet: () => _onTab(2),
                    );
                  },
                ),
              _ => StreamBuilder<AppUser?>(
                  stream: userStream,
                  builder: (context, snap) {
                    return _buildBoard(
                      snap.data ?? me,
                      _minWalletBalance ?? AppConstants.minWalletBalance,
                    );
                  },
                ),
            },
          ),
          if (quote != null)
            WorkshopQuoteSheet(
              key: ValueKey(quote.id),
              offer: quote,
              workshopName: (_liveProfile ?? me).name,
              onDone: () => _closeQuote(quote.id),
            ),
        ],
      ),
    );
  }

  Widget _buildBoard(AppUser profile, double minBalance) {
    final locked = profile.isWalletLocked(minBalance);
    final required = profile.requiredTopUp(minBalance);
    final firstName = () {
      final parts = profile.name.trim().split(RegExp(r'\s+'));
      return parts.isEmpty || parts.first.isEmpty ? 'بك' : parts.first;
    }();
    final specialty = profile.specialtyAr.isEmpty
        ? 'ورشة قطع غيار'
        : profile.specialtyAr;
    final pending = _freshPending;
    final waiting = _freshSubmitted;

    return ColoredBox(
      color: AppColors.canvas,
      child: Column(
        children: [
          Material(
            color: AppColors.canvas.withValues(alpha: 0.92),
            child: SafeArea(
              bottom: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                child: Row(
                  children: [
                    const FieldMark(size: 32),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                            const Text(
                              'ورشة قطع غيار',
                              style: TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 16,
                              ),
                            ),
                            Text(
                              specialty,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 11,
                                color: Color(0xFF45464D),
                              ),
                            ),
                          ],
                        ),
                      ),
                      ProviderActiveSwitch(user: profile),
                      NotificationsBellButton(uid: profile.id),
                      const SizedBox(width: 4),
                      InkWell(
                        onTap: () => _onTab(3),
                        borderRadius: BorderRadius.circular(999),
                        child: Container(
                          width: 32,
                          height: 32,
                          decoration: const BoxDecoration(
                            color: Colors.black,
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            Icons.person,
                            size: 18,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          Expanded(
            child: ListView(
              controller: _boardScroll,
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
              children: [
                Text.rich(
                  TextSpan(
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                      color: AppColors.ink,
                    ),
                    children: [
                      const TextSpan(text: 'أهلاً، '),
                      TextSpan(text: firstName),
                    ],
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'طلبات تخصصك خلال آخر 24 ساعة',
                  style: const TextStyle(
                    fontSize: 13,
                    color: AppColors.inkSoft,
                  ),
                ),
                if (locked) ...[
                  const SizedBox(height: 12),
                  _LockBanner(
                    requiredAmount: required,
                    onPay: () => _onTab(2),
                  ),
                ],
                StreamBuilder<List<WarrantyClaim>>(
                  stream: WarrantyClaimsRepository()
                      .watchOpenForProvider(profile.id),
                  builder: (context, claimsSnap) {
                    final open = claimsSnap.data ?? const <WarrantyClaim>[];
                    if (open.isEmpty) return const SizedBox.shrink();
                    return Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Material(
                        color: const Color(0xFFFFF4D6),
                        borderRadius: BorderRadius.circular(14),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(14),
                          onTap: () {
                            Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                builder: (_) => ProviderWarrantyClaimsScreen(
                                  profile: profile,
                                ),
                              ),
                            );
                          },
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                            child: Row(
                              children: [
                                const Icon(Icons.verified_user_outlined),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    open.length == 1
                                        ? 'مطالبة ضمان بانتظار ردك خلال 24 ساعة'
                                        : '${open.length} مطالبات ضمان بانتظار ردك',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                                const Icon(Icons.chevron_left),
                              ],
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
                if (_actionAcceptedJobs.isNotEmpty) ...[
                  const SizedBox(height: 14),
                  _CustomerAcceptedBanner(
                    count: _actionAcceptedJobs.length,
                    hasFresh: _attentionJobIds.isNotEmpty,
                  ),
                  const SizedBox(height: 10),
                  for (final job in _actionAcceptedJobs)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: _AcceptedJobCard(
                        job: job,
                        highlight: _attentionJobIds.contains(job.id),
                        onShip: () => _markShipped(job),
                        onCancel: () => _cancelJob(job),
                      ),
                    ),
                ],
                const SizedBox(height: 14),
                _SegmentBar(
                  filter: _filter,
                  incomingCount: pending.length,
                  waitingCount: waiting.length,
                  acceptedCount: _liveAcceptedJobs.length,
                  onChanged: (f) => setState(() => _filter = f),
                ),
                const SizedBox(height: 12),
                if (_filter == _BoardFilter.incoming) ...[
                  if (pending.isEmpty)
                    _EmptyBox(
                      profile.isOnline
                          ? 'لا توجد طلبات جديدة حالياً.'
                          : 'غير نشطة — فعّل الاستقبال لاستلام الطلبات',
                    )
                  else
                    for (final offer in pending)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: _IncomingOfferCard(
                          offer: offer,
                          onOpen: () =>
                              _openQuote(offer, locked: locked),
                        ),
                      ),
                ] else if (_filter == _BoardFilter.waiting) ...[
                  if (waiting.isEmpty)
                    const _EmptyBox('لا توجد عروض بانتظار قبول العميل.')
                  else
                    for (final offer in waiting)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: _WaitingOfferCard(offer: offer),
                      ),
                ] else ...[
                  Builder(
                    builder: (context) {
                      final accepted = _liveAcceptedJobs;
                      for (final j in accepted) {
                        if (j.status == JobStatus.quoted &&
                            j.technicianId != null) {
                          AppScope.of(context)
                              .jobs
                              .promotePartsQuotedToEnRoute(j.id);
                        }
                      }
                      final rest = accepted
                          .where((j) => !_needsWorkshopAction(j.status))
                          .toList();
                      if (accepted.isEmpty) {
                        return const _EmptyBox('لا توجد طلبات قيد التنفيذ.');
                      }
                      if (rest.isEmpty) {
                        return const SizedBox.shrink();
                      }
                      return Column(
                        children: [
                          for (final job in rest)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 10),
                              child: _AcceptedJobCard(
                                job: job,
                                highlight: false,
                                onShip: () => _markShipped(job),
                                onCancel: () => _cancelJob(job),
                              ),
                            ),
                        ],
                      );
                    },
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _LockBanner extends StatelessWidget {
  const _LockBanner({
    required this.requiredAmount,
    required this.onPay,
  });

  final double requiredAmount;
  final VoidCallback onPay;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.dangerTint,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.danger.withValues(alpha: 0.25)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'الحساب مقفل',
            style: TextStyle(
              fontWeight: FontWeight.w800,
              color: AppColors.danger,
              fontSize: 14,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            requiredAmount > 0
                ? 'اشحن ${formatIqd(requiredAmount)} لاستئناف استقبال الطلبات.'
                : 'اشحن رصيد المحفظة لاستئناف استقبال الطلبات.',
            style: const TextStyle(fontSize: 12.5, color: Color(0xFF45464D)),
          ),
          const SizedBox(height: 10),
          SizedBox(
            height: 42,
            child: FilledButton(
              onPressed: onPay,
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.slate,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              child: Text(
                requiredAmount > 0
                    ? 'الرصيد المطلوب · ${formatIqd(requiredAmount)}'
                    : 'شحن الرصيد',
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _CustomerAcceptedBanner extends StatelessWidget {
  const _CustomerAcceptedBanner({
    required this.count,
    required this.hasFresh,
  });

  final int count;
  final bool hasFresh;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: AppColors.emeraldTint,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: AppColors.emeraldDeep.withValues(alpha: 0.28),
        ),
      ),
      child: Row(
        children: [
          Icon(
            hasFresh ? Icons.notifications_active_rounded : Icons.task_alt_rounded,
            color: AppColors.emeraldDeep,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              hasFresh
                  ? (count == 1
                      ? 'العميل قبل عرضك — نفّذ الطلب الآن'
                      : 'العميل قبل $count عروض — نفّذها الآن')
                  : (count == 1
                      ? 'طلب بانتظار تجهيزك وإرساله'
                      : '$count طلبات بانتظار التجهيز والإرسال'),
              style: const TextStyle(
                fontWeight: FontWeight.w800,
                fontSize: 13.5,
                color: AppColors.emeraldDeep,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SegmentBar extends StatelessWidget {
  const _SegmentBar({
    required this.filter,
    required this.incomingCount,
    required this.waitingCount,
    required this.acceptedCount,
    required this.onChanged,
  });

  final _BoardFilter filter;
  final int incomingCount;
  final int waitingCount;
  final int acceptedCount;
  final ValueChanged<_BoardFilter> onChanged;

  @override
  Widget build(BuildContext context) {
    Widget chip(_BoardFilter f, String label, {int count = 0}) {
      final on = filter == f;
      return Expanded(
        child: InkWell(
          onTap: () => onChanged(f),
          borderRadius: BorderRadius.circular(10),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
            decoration: BoxDecoration(
              color: on ? Colors.white : Colors.transparent,
              borderRadius: BorderRadius.circular(10),
              boxShadow: on
                  ? [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.04),
                        blurRadius: 6,
                        offset: const Offset(0, 2),
                      ),
                    ]
                  : null,
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: on ? FontWeight.w700 : FontWeight.w500,
                      color: on ? AppColors.ink : AppColors.inkSoft,
                    ),
                  ),
                ),
                if (count > 0) ...[
                  const SizedBox(width: 4),
                  Text(
                    '$count',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: on ? AppColors.amberDeep : AppColors.inkSoft,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: const Color(0xFFEEF2F7),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          chip(_BoardFilter.incoming, 'جديدة', count: incomingCount),
          chip(_BoardFilter.waiting, 'انتظار', count: waitingCount),
          chip(_BoardFilter.accepted, 'تنفيذ', count: acceptedCount),
        ],
      ),
    );
  }
}

class _IncomingOfferCard extends StatelessWidget {
  const _IncomingOfferCard({required this.offer, required this.onOpen});

  final JobOffer offer;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final title = offer.partName.isNotEmpty
        ? offer.partName
        : (offer.serviceTitle ?? 'طلب قطع غيار');
    final car = [
      if (offer.carMake.isNotEmpty) offer.carMake,
      if (offer.carModel.isNotEmpty) offer.carModel,
    ].join(' ');
    final meta = [
      if (car.isNotEmpty) car,
      if (offer.distanceKm != null)
        '${offer.distanceKm!.toStringAsFixed(1)} كم',
      if (offer.specialtyAr.isNotEmpty) offer.specialtyAr,
    ].join(' · ');

    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(14),
      elevation: 0,
      child: InkWell(
        onTap: onOpen,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.04),
                blurRadius: 8,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 15,
                ),
              ),
              if (meta.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  meta,
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppColors.inkSoft,
                  ),
                ),
              ],
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                height: 44,
                child: FilledButton(
                  onPressed: onOpen,
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.slate,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  child: const Text(
                    'تقديم عرض سعر',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _WaitingOfferCard extends StatelessWidget {
  const _WaitingOfferCard({required this.offer});

  final JobOffer offer;

  @override
  Widget build(BuildContext context) {
    final title = offer.partName.isNotEmpty
        ? offer.partName
        : (offer.serviceTitle ?? 'طلب قطع غيار');
    final car = [
      if (offer.carMake.isNotEmpty) offer.carMake,
      if (offer.carModel.isNotEmpty) offer.carModel,
    ].join(' ');
    final conditionLabel = switch (offer.partCondition) {
      'oem' => 'أصلي وكالة',
      'aftermarket' => 'تجاري',
      'used' => 'مستعمل مفحوص',
      _ => offer.partCondition,
    };
    final details = [
      if (car.isNotEmpty) car,
      if (conditionLabel.isNotEmpty) conditionLabel,
    ].join(' · ');

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.04),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 15,
                  ),
                ),
              ),
              const Text(
                'بانتظار القبول',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: AppColors.amberDeep,
                ),
              ),
            ],
          ),
          if (offer.initialPrice != null) ...[
            const SizedBox(height: 6),
            Text(
              formatIqd(offer.initialPrice!),
              style: const TextStyle(
                fontWeight: FontWeight.w800,
                fontSize: 16,
              ),
            ),
          ],
          if (details.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              details,
              style: const TextStyle(fontSize: 12, color: AppColors.inkSoft),
            ),
          ],
        ],
      ),
    );
  }
}

class _AcceptedJobCard extends StatelessWidget {
  const _AcceptedJobCard({
    required this.job,
    required this.onShip,
    required this.onCancel,
    this.highlight = false,
  });

  final Job job;
  final VoidCallback onShip;
  final VoidCallback onCancel;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    final title =
        job.partName.isEmpty ? (job.serviceTitle ?? 'قطع غيار') : job.partName;
    final car = [
      if (job.carMake.isNotEmpty) job.carMake,
      if (job.carModel.isNotEmpty) job.carModel,
      if (job.carYear.isNotEmpty) job.carYear,
    ].join(' ');
    final meta = [
      if (car.isNotEmpty) car,
      if (job.initialPrice != null) formatIqd(job.initialPrice!),
    ].join(' · ');

    final waitingReceive = job.status == JobStatus.inProgress ||
        job.status == JobStatus.finalQuote;
    final canShip = job.status == JobStatus.quoted ||
        job.status == JobStatus.enRoute ||
        job.status == JobStatus.arrived ||
        job.status == JobStatus.providerQueued;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: highlight ? AppColors.emeraldTint : Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: highlight
              ? AppColors.emeraldDeep.withValues(alpha: 0.45)
              : Colors.transparent,
          width: highlight ? 1.6 : 0,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: highlight ? 0.07 : 0.04),
            blurRadius: highlight ? 12 : 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (highlight) ...[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: AppColors.emeraldDeep,
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Text(
                'الزبون قبل عرضك',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
            const SizedBox(height: 10),
          ],
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 15,
                  ),
                ),
              ),
              Text(
                highlight ? 'نفّذ الآن' : _statusAr(job.status),
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: highlight ? AppColors.emeraldDeep : AppColors.inkSoft,
                ),
              ),
            ],
          ),
          if (meta.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              meta,
              style: const TextStyle(fontSize: 12, color: AppColors.inkSoft),
            ),
          ],
          if (job.locationRevealed) ...[
            const SizedBox(height: 10),
            CustomerContactBlock(job: job),
          ],
          const SizedBox(height: 8),
          DeliveryAddressBlock(job: job),
          if (job.partImageUrl.isNotEmpty) ...[
            const SizedBox(height: 8),
            const Text(
              'مرجع الزبون',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: AppColors.inkSoft,
              ),
            ),
            const SizedBox(height: 4),
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: SizedBox(
                height: 120,
                width: double.infinity,
                child: AppNetworkOrDataImage(source: job.partImageUrl),
              ),
            ),
          ],
          if (job.shippedPartImageUrl.isNotEmpty) ...[
            const SizedBox(height: 8),
            const Text(
              'صورة الشحن',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: AppColors.inkSoft,
              ),
            ),
            const SizedBox(height: 4),
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: SizedBox(
                height: 120,
                width: double.infinity,
                child: AppNetworkOrDataImage(source: job.shippedPartImageUrl),
              ),
            ),
          ],
          if (canShip) ...[
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              height: 44,
              child: FilledButton(
                onPressed: onShip,
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.slate,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                child: const Text('إرسال القطعة'),
              ),
            ),
          ],
          if (waitingReceive) ...[
            const SizedBox(height: 12),
            Text(
              'أُرسلت — بانتظار تأكيد استلام العميل',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: AppColors.emeraldDeep,
              ),
            ),
          ],
          if (job.technicianCanWithdraw) ...[
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton(
                onPressed: onCancel,
                child: const Text('إلغاء الطلب'),
              ),
            ),
          ],
        ],
      ),
    );
  }

  String _statusAr(JobStatus s) => switch (s) {
        JobStatus.quoted => 'بانتظار التجهيز',
        JobStatus.enRoute => 'جاري التجهيز',
        JobStatus.arrived => 'جاهز للإرسال',
        JobStatus.providerQueued => 'بانتظار دورك',
        JobStatus.inProgress => 'أُرسل — بانتظار استلام العميل',
        JobStatus.finalQuote => 'أُرسل — بانتظار الاستلام',
        JobStatus.completed => 'تم الاستلام',
        _ => s.name,
      };
}

class _EmptyBox extends StatelessWidget {
  const _EmptyBox(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 22),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.03),
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: const TextStyle(color: AppColors.inkSoft, fontSize: 13),
      ),
    );
  }
}
