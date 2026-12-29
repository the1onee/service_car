import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:barrr/core/app_scope.dart';
import 'package:barrr/core/app_snackbar.dart';
import 'package:barrr/core/app_sound.dart';
import 'package:barrr/core/app_svg_icons.dart';
import 'package:barrr/core/constants.dart';
import 'package:barrr/core/strings.dart';
import 'package:barrr/core/theme.dart';
import 'package:barrr/features/customer/parts_job_details.dart';
import 'package:barrr/features/customer/tow_job_details.dart';
import 'package:barrr/features/customer/wash_job_details.dart';
import 'package:barrr/features/oil_workshop/oil_job_details.dart';
import 'package:barrr/features/shared/field_ui.dart';
import 'package:barrr/features/technician/tech_job_details.dart';
import 'package:barrr/models/job.dart';
import 'package:barrr/models/job_offer.dart';
import 'package:barrr/services/fcm_service.dart';
import 'package:barrr/services/job_repository.dart';

typedef _OfferRequest = ({
  String jobId,
  String? offerId,
  bool fromTap,
  bool fromNotification,
});

/// Resolves push and Firestore arrivals through the same provider UI entry.
class ProviderOfferFocus with WidgetsBindingObserver {
  ProviderOfferFocus({
    required this.context,
    required this.providerId,
    required this.fcm,
    required this.jobs,
    required this.canOpen,
    required this.onOpen,
    this.onInteractionEnded,
  }) {
    WidgetsBinding.instance.addObserver(this);
    fcm.requestFocus.addListener(_readRequest);
    _readRequest();
  }

  final BuildContext context;
  final String providerId;
  final FcmService fcm;
  final JobRepository jobs;
  final bool Function() canOpen;
  final void Function(JobOffer offer, bool fromTap) onOpen;
  final VoidCallback? onInteractionEnded;
  final _startedAt = DateTime.now();
  final _seen = <String>{};
  final _presented = <String>{};
  final _offers = <String, JobOffer>{};
  final _dismissed = <String>{};
  final _interactions = <String, JobOffer>{};
  JobOffer? _outsideFeed;
  ({String id, int revision})? focus;
  var _focusRevision = 0;
  _OfferRequest? _pending;
  JobOffer? _fetched;
  Timer? _noIdTimer;
  var _generation = 0;
  var _lookupStarted = false;
  var _lookupDone = false;
  var _lookupFailed = false;
  var _unavailable = false;
  var _deferredNotified = false;
  var _recheckWhenReady = false;
  var _scheduled = false;
  var _disposed = false;

  bool get _inForeground {
    final state = WidgetsBinding.instance.lifecycleState;
    return state == null || state == AppLifecycleState.resumed;
  }

  bool isAvailable(JobOffer offer) =>
      offer.technicianId == providerId &&
      offer.status == OfferStatus.pending &&
      offer.expiresAt.isAfter(DateTime.now());

  void markPresented(String id) => _presented.add(id);

  bool get isInteracting => _interactions.isNotEmpty;

  List<JobOffer> get visibleOffers => {
        ..._offers,
        if (_outsideFeed case final offer?) offer.id: offer,
        ..._interactions,
      }.values.where((offer) {
        return !_dismissed.contains(offer.id) &&
            (_interactions.containsKey(offer.id) || isAvailable(offer));
      }).toList();

  void dismiss(String id) {
    _dismissed.add(id);
    markPresented(id);
    if (_outsideFeed?.id == id) _outsideFeed = null;
  }

  void setInteracting(String id, bool interacting) {
    if (_disposed) return;
    if (interacting) {
      final offer = _offers[id] ?? _outsideFeed;
      if (offer != null && offer.id == id) _interactions[id] = offer;
      markPresented(id);
    } else if (_interactions.remove(id) != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!_disposed && context.mounted) onInteractionEnded?.call();
      });
      WidgetsBinding.instance.ensureVisualUpdate();
      retry();
    }
  }

  void updateOffers(List<JobOffer> offers) {
    _offers
      ..clear()
      ..addEntries(offers.where(isAvailable).map((o) => MapEntry(o.id, o)));
    if (offers.any((offer) => offer.id == _outsideFeed?.id)) _outsideFeed = null;
    JobOffer? arrival;
    for (final offer in offers) {
      final isNew = _seen.add(offer.id);
      final createdAt = offer.createdAt;
      // Only treat offers created since mounting as arrivals; a late server
      // snapshot may populate an empty initial cache with old offers.
      if (!isNew ||
          !_inForeground ||
          !isAvailable(offer) ||
          createdAt == null ||
          createdAt.isBefore(_startedAt) ||
          createdAt.isAfter(DateTime.now())) {
        continue;
      }
      if (arrival == null || createdAt.isAfter(arrival.createdAt!)) {
        arrival = offer;
      }
    }
    if (arrival != null &&
        _pending == null &&
        defaultTargetPlatform != TargetPlatform.android) {
      _setRequest((
        jobId: arrival.jobId,
        offerId: arrival.id,
        fromTap: false,
        fromNotification: false,
      ));
    }
    retry();
  }

  void _readRequest() {
    final value = fcm.requestFocus.value;
    if (value == null || value.type != 'offer') return;
    fcm.requestFocus.value = null;
    if (value.jobId.isEmpty ||
        (!value.fromTap &&
            (value.offerId == null || _pending?.fromTap == true))) {
      return;
    }
    _setRequest((
      jobId: value.jobId,
      offerId: value.offerId,
      fromTap: value.fromTap,
      fromNotification: true,
    ));
  }

  void _setRequest(_OfferRequest request) {
    if (request == _pending ||
        (!request.fromTap && _presented.contains(request.offerId))) {
      return;
    }
    _noIdTimer?.cancel();
    _generation++;
    _pending = request;
    _fetched = null;
    _lookupStarted = false;
    _lookupDone = false;
    _lookupFailed = false;
    _unavailable = false;
    _deferredNotified = false;
    _recheckWhenReady = false;
    if (request.offerId == null) {
      _noIdTimer = Timer(const Duration(seconds: 5), () {
        _unavailable = true;
        retry();
      });
    }
    retry();
  }

  void retry() {
    if (_disposed || _scheduled || _pending == null) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (!_disposed && context.mounted) _resolve();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) retry();
  }

  void _resolve() {
    final request = _pending;
    if (request == null || !_inForeground) return;
    final id = request.offerId;
    // A delayed notification can still match an old cached pending document.
    // New arrivals observed in the live feed can use the streamed offer.
    if (request.fromNotification && id != null && !_lookupDone) {
      _startLookup(id);
      return;
    }
    final matching = id == null
        ? _offers.values.where((o) => o.jobId == request.jobId).toList()
        : null;
    final offer = id == null
        ? (matching!.length == 1 ? matching.single : null)
        : request.fromNotification
            ? _fetched
            : _offers[id] ?? _fetched;
    if (offer != null &&
        (id == null || offer.id == id) &&
        offer.jobId == request.jobId &&
        isAvailable(offer)) {
      if (!request.fromTap && _presented.contains(offer.id)) {
        _clear();
        return;
      }
      if (isInteracting || !canOpen()) {
        _recheckWhenReady = _lookupDone;
        if (request.fromTap && !_deferredNotified) {
          _deferredNotified = true;
          AppSnackBar.showInfo(
            context,
            'الطلب بانتظارك. سيظهر عندما تنهي الإجراء الحالي إذا بقي متاحاً.',
          );
        }
        return;
      }
      if (_recheckWhenReady && id != null) {
        _recheckWhenReady = false;
        _lookupDone = false;
        _lookupStarted = false;
        _startLookup(id);
        return;
      }
      final route = ModalRoute.of(context);
      if (route != null && !route.isCurrent) {
        if (!request.fromTap) return;
        Navigator.of(context).popUntil((candidate) => candidate == route);
      }
      _clear();
      markPresented(offer.id);
      _dismissed.remove(offer.id);
      if (!_offers.containsKey(offer.id)) _outsideFeed = offer;
      focus = (id: offer.id, revision: ++_focusRevision);
      onOpen(offer, request.fromTap);
    } else if (_unavailable || _lookupFailed || offer != null) {
      _clear();
      if (request.fromTap) {
        AppSnackBar.showInfo(
          context,
          _lookupFailed
              ? 'تعذّر تحميل الطلب الآن. تحقق من اتصالك وحاول مجدداً.'
              : 'لم يعد هذا الطلب متاحاً لك؛ ربما انتهت مهلته أو أُسند إلى مزوّد آخر.',
        );
      }
    } else if (id != null) {
      _startLookup(id);
    }
  }

  void _startLookup(String id) {
    if (_lookupStarted) return;
    _lookupStarted = true;
    unawaited(_lookup(_generation, id));
  }

  Future<void> _lookup(int generation, String id) async {
    JobOffer? offer;
    var failed = false;
    try {
      offer = await jobs.getPendingOfferById(id).timeout(
        const Duration(seconds: 8),
      );
    } catch (_) {
      failed = true;
    }
    if (_disposed || _pending == null || generation != _generation) return;
    _fetched = offer;
    _lookupDone = true;
    _lookupFailed = failed;
    _unavailable = offer == null;
    retry();
  }

  void _clear() {
    _noIdTimer?.cancel();
    _pending = null;
  }

  void dispose() {
    _disposed = true;
    _clear();
    fcm.requestFocus.removeListener(_readRequest);
    WidgetsBinding.instance.removeObserver(this);
  }
}

/// طابور عروض واردة لمزوّد الخدمة (فني / ورشة زيوت / …).
///
/// التمرير الأفقي عبر [PageView] فقط؛ الإبعاد المؤقت بزر صريح لتجنب
/// تضارب الإيماءات مع [Dismissible].
class OfferOverlay extends StatefulWidget {
  const OfferOverlay({
    super.key,
    required this.offers,
    required this.providerName,
    required this.onSoftDismiss,
    required this.onConsumed,
    this.onInteractionChanged,
    this.focus,
  });

  final List<JobOffer> offers;
  final String providerName;
  final ({String id, int revision})? focus;
  final void Function(String id, bool interacting)? onInteractionChanged;

  /// إبعاد مؤقت (زر صريح) بدون رفض نهائي.
  final ValueChanged<String> onSoftDismiss;

  /// بعد تقديم سعر / رفض / فقدان العرض.
  final ValueChanged<String> onConsumed;

  @override
  State<OfferOverlay> createState() => _OfferOverlayState();
}

class _OfferOverlayState extends State<OfferOverlay> {
  late final PageController _page;
  var _currentPage = 0;

  @override
  void initState() {
    super.initState();
    _currentPage = _indexOf(widget.focus?.id, widget.offers) ?? 0;
    _page = PageController(initialPage: _currentPage);
  }

  int? _indexOf(String? id, List<JobOffer> offers) {
    if (id == null) return null;
    final index = offers.indexWhere((offer) => offer.id == id);
    return index < 0 ? null : index;
  }

  @override
  void dispose() {
    _page.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant OfferOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.offers.isEmpty) {
      _currentPage = 0;
      return;
    }

    final previous = oldWidget.offers.isEmpty
        ? null
        : oldWidget.offers[
                _currentPage.clamp(0, oldWidget.offers.length - 1)]
            .id;
    final requested = widget.focus != oldWidget.focus ? widget.focus?.id : null;
    final id = requested ?? previous;
    final target = _indexOf(id, widget.offers) ??
        _currentPage.clamp(0, widget.offers.length - 1);
    if (target == _currentPage) return;
    _currentPage = target;
    final focus = widget.focus;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_page.hasClients || widget.focus != focus) return;
      if (widget.offers.isEmpty) return;
      final index = _indexOf(id, widget.offers) ??
          target.clamp(0, widget.offers.length - 1);
      _page.jumpToPage(index);
    });
  }

  void _goTo(int index) {
    if (index < 0 || index >= widget.offers.length) return;
    _page.animateToPage(
      index,
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
    );
  }

  String _headerLabel(List<JobOffer> offers) {
    final allOil = offers.every((o) => o.hasOilDetails);
    if (offers.length == 1) {
      return allOil ? 'طلب زيت وارد' : 'طلب وارد';
    }
    return allOil
        ? 'طلبات زيت — مرّر أو استخدم الأسهم'
        : 'طلبات واردة — مرّر أو استخدم الأسهم';
  }

  @override
  Widget build(BuildContext context) {
    final offers = widget.offers;
    if (offers.isEmpty) return const SizedBox.shrink();

    final page = _currentPage.clamp(0, offers.length - 1);
    final multi = offers.length > 1;

    return Material(
      color: Colors.black54,
      child: SafeArea(
        child: Column(
          children: [
            const SizedBox(height: 8),
            Text(
              _headerLabel(offers),
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w700,
                fontSize: 13,
              ),
            ),
            if (multi)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  'طلب ${page + 1} من ${offers.length}',
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.9),
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            Expanded(
              child: Stack(
                alignment: Alignment.center,
                children: [
                  PageView.builder(
                    controller: _page,
                    physics: const BouncingScrollPhysics(),
                    itemCount: offers.length,
                    findChildIndexCallback: (key) =>
                        key is ValueKey<String>
                            ? _indexOf(key.value, offers)
                            : null,
                    onPageChanged: (i) => setState(() => _currentPage = i),
                    itemBuilder: (context, i) {
                      final offer = offers[i];
                      return _OfferCard(
                        key: ValueKey(offer.id),
                        offer: offer,
                        index: i,
                        total: offers.length,
                        providerName: widget.providerName,
                        onSoftDismiss: () => widget.onSoftDismiss(offer.id),
                        onConsumed: () => widget.onConsumed(offer.id),
                        onInteractionChanged: (active) =>
                            widget.onInteractionChanged?.call(offer.id, active),
                      );
                    },
                  ),
                  if (multi) ...[
                    PositionedDirectional(
                      start: 4,
                      child: _NavArrow(
                        icon: Icons.chevron_left_rounded,
                        enabled: page > 0,
                        onTap: () => _goTo(page - 1),
                        tooltip: 'الطلب السابق',
                      ),
                    ),
                    PositionedDirectional(
                      end: 4,
                      child: _NavArrow(
                        icon: Icons.chevron_right_rounded,
                        enabled: page < offers.length - 1,
                        onTap: () => _goTo(page + 1),
                        tooltip: 'الطلب التالي',
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (multi)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                child: _PageDots(
                  count: offers.length,
                  index: page,
                  onDotTap: _goTo,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _NavArrow extends StatelessWidget {
  const _NavArrow({
    required this.icon,
    required this.enabled,
    required this.onTap,
    required this.tooltip,
  });

  final IconData icon;
  final bool enabled;
  final VoidCallback onTap;
  final String tooltip;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.black.withValues(alpha: enabled ? 0.45 : 0.2),
      shape: const CircleBorder(),
      clipBehavior: Clip.antiAlias,
      child: IconButton(
        tooltip: tooltip,
        onPressed: enabled ? onTap : null,
        icon: Icon(icon, color: Colors.white.withValues(alpha: enabled ? 1 : 0.35)),
        visualDensity: VisualDensity.compact,
      ),
    );
  }
}

class _PageDots extends StatelessWidget {
  const _PageDots({
    required this.count,
    required this.index,
    required this.onDotTap,
  });

  final int count;
  final int index;
  final ValueChanged<int> onDotTap;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: List.generate(count, (i) {
        final active = i == index;
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 3),
          child: GestureDetector(
            onTap: () => onDotTap(i),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              width: active ? 18 : 8,
              height: 8,
              decoration: BoxDecoration(
                color: active
                    ? Colors.white
                    : Colors.white.withValues(alpha: 0.4),
                borderRadius: BorderRadius.circular(8),
              ),
            ),
          ),
        );
      }),
    );
  }
}

class _OfferCard extends StatefulWidget {
  const _OfferCard({
    super.key,
    required this.offer,
    required this.index,
    required this.total,
    required this.providerName,
    required this.onSoftDismiss,
    required this.onConsumed,
    required this.onInteractionChanged,
  });

  final JobOffer offer;
  final int index;
  final int total;
  final String providerName;
  final VoidCallback onSoftDismiss;
  final VoidCallback onConsumed;
  final ValueChanged<bool> onInteractionChanged;

  @override
  State<_OfferCard> createState() => _OfferCardState();
}

class _OfferCardState extends State<_OfferCard> {
  late int _left;
  Timer? _timer;
  void Function()? _stopLostWatch;
  var _watching = false;
  final _price = TextEditingController();
  final _priceFocus = FocusNode();
  bool _busy = false;
  bool _lost = false;
  String? _error;
  late final bool _openEnded;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_watching) return;
    _watching = true;
    _stopLostWatch = AppScope.of(context).jobs.watchLostOffer(
      jobId: widget.offer.jobId,
      offerId: widget.offer.id,
      technicianId: widget.offer.technicianId,
      onLost: () {
        if (!mounted) return;
        _lost = true;
        if (!_busy) widget.onConsumed();
      },
    );
  }

  @override
  void initState() {
    super.initState();
    _priceFocus.addListener(_reportInteraction);
    _price.addListener(_reportInteraction);
    _openEnded = widget.offer.isOpenEnded;
    _left = widget.offer.remainingSeconds();
    if (_openEnded) return;
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      final n = widget.offer.remainingSeconds();
      if (n <= 0) _timer?.cancel();
      if (mounted) setState(() => _left = n);
    });
  }

  @override
  void dispose() {
    _stopLostWatch?.call();
    _timer?.cancel();
    _priceFocus.dispose();
    _price.dispose();
    widget.onInteractionChanged(false);
    super.dispose();
  }

  void _reportInteraction() => widget.onInteractionChanged(
        _busy || _priceFocus.hasFocus || _price.text.trim().isNotEmpty,
      );

  Future<void> _accept() async {
    if (_lost || !widget.offer.expiresAt.isAfter(DateTime.now())) {
      widget.onConsumed();
      return;
    }
    final parsed = double.tryParse(_price.text.replaceAll(',', '').trim());
    final amountError = AppConstants.serviceAmountError(parsed);
    if (amountError != null || parsed == null) {
      setState(() => _error = amountError ?? 'أدخل مبلغاً صحيحاً');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    _reportInteraction();
    try {
      final ok = await AppScope.of(context).dispatch.acceptOffer(
            offerId: widget.offer.id,
            technicianId: widget.offer.technicianId,
            technicianName: widget.providerName,
            initialPrice: parsed,
          );
      if (!mounted) return;
      if (!ok) {
        AppSnackBar.showInfo(context, 'فاتك الطلب أو انتهت المهلة.');
      } else {
        AppSnackBar.showSuccess(context, 'تم إرسال عرضك للعميل');
        AppSoundService.playOfferPenguin();
      }
      widget.onConsumed();
    } catch (_) {
      if (!mounted) return;
      if (_lost) widget.onConsumed();
      setState(() {
        _busy = false;
        _error = 'تعذر إرسال العرض. حاول مجدداً.';
      });
      _reportInteraction();
    }
  }

  Future<void> _reject() async {
    setState(() => _busy = true);
    _reportInteraction();
    try {
      await AppScope.of(context).jobs.rejectOffer(widget.offer.id);
      if (mounted) widget.onConsumed();
    } catch (_) {
      if (!mounted) return;
      if (_lost) widget.onConsumed();
      setState(() {
        _busy = false;
        _error = 'تعذّر الاعتذار عن الطلب. حاول مجدداً.';
      });
      _reportInteraction();
    }
  }

  @override
  Widget build(BuildContext context) {
    final offer = widget.offer;
    return StreamBuilder<Job?>(
      stream: AppScope.of(context).jobs.watchJob(offer.jobId),
      builder: (context, jobSnap) {
        final job = jobSnap.data;
        final kind = _classifyOffer(job, offer);
        final tow = kind == _OfferKind.tow;
        final wash = kind == _OfferKind.wash;
        final oil = kind == _OfferKind.oil;
        final parts = kind == _OfferKind.parts;
        final paint = kind == _OfferKind.paint;
        return LayoutBuilder(
      builder: (context, constraints) {
        final available = constraints.maxHeight.isFinite
            ? constraints.maxHeight
            : MediaQuery.sizeOf(context).height * 0.72;
        final cardHeight = (available - 16).clamp(0.0, available);
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Align(
            alignment: Alignment.center,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: 420,
                maxHeight: cardHeight,
              ),
              child: Card(
                margin: EdgeInsets.zero,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(20),
                ),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(18, 18, 18, 16),
                  child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      AppSvgIcons.offerIcon(
                        isWorkshop: oil || parts || paint,
                        size: 28,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: oil
                            ? Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text(
                                    'طلب تبديل زيت جديد',
                                    style: TextStyle(
                                      fontSize: 18,
                                      fontWeight: FontWeight.w800,
                                      color: AppColors.amberDeep,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    offer.oilDisplayTitle,
                                    style: const TextStyle(
                                      color: AppColors.amberDeep,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ],
                              )
                            : Text(
                                _offerHeadline(kind, job, offer),
                                style: const TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                      ),
                      if (widget.total > 1)
                        Padding(
                          padding: const EdgeInsetsDirectional.only(end: 4),
                          child: StatusPill(
                            label: '${widget.index + 1}/${widget.total}',
                            color: AppColors.inkSoft,
                            background: AppColors.recessed,
                          ),
                        ),
                      if (!_openEnded)
                        CircleAvatar(
                          radius: 24,
                          backgroundColor: AppColors.amberTint,
                          child: Text(
                            '$_left',
                            style: const TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w800,
                              color: AppColors.amberDeep,
                            ),
                          ),
                        )
                      else
                        const StatusPill(
                          label: 'بدون مهلة',
                          color: AppColors.emeraldDeep,
                          background: AppColors.emeraldTint,
                        ),
                      const SizedBox(width: 4),
                      IconButton(
                        tooltip: 'إبعاد مؤقت',
                        onPressed: _busy ? null : widget.onSoftDismiss,
                        icon: const Icon(Icons.close_rounded),
                        visualDensity: VisualDensity.compact,
                        style: IconButton.styleFrom(
                          foregroundColor: AppColors.inkSoft,
                          backgroundColor: AppColors.recessed,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  if (tow)
                    TowJobDetailsCard(
                      pickupLabel: offer.pickupLabel.isNotEmpty
                          ? offer.pickupLabel
                          : (job?.pickupLabel ?? ''),
                      dropoffLabel: offer.dropoffLabel.trim().isNotEmpty
                          ? offer.dropoffLabel
                          : (job?.dropoffLabel ?? ''),
                      pickupLocation:
                          offer.pickupLocation ?? offer.approxLocation,
                      dropoffLocation:
                          offer.dropoffLocation ?? job?.dropoffLocation,
                      vehicleTypeTitle:
                          offer.vehicleTypeTitle ?? job?.vehicleTypeTitle,
                      landmark: offer.landmark.isNotEmpty
                          ? offer.landmark
                          : (job?.landmark ?? ''),
                      partNote: offer.partNote.isNotEmpty
                          ? offer.partNote
                          : (job?.partNote ?? ''),
                      distanceKm: offer.distanceKm,
                      compact: true,
                      showExactCoords: false,
                    )
                  else if (wash)
                    WashJobDetailsCard.fromOffer(offer, compact: true)
                  else if (oil)
                    OilJobDetailsCard.fromOffer(offer, compact: true)
                  else if (parts)
                    PartsJobDetailsCard.fromOffer(offer, compact: true)
                  else
                    TechJobDetailsCard.fromOffer(offer, compact: true),
                  const SizedBox(height: 10),
                  Text(
                    _openEnded
                        ? 'أرسل سعرك متى جاهز. الموقع والهاتف يظهران بعد قبول العميل.'
                        : 'الموقع تقريبي ورقم الهاتف مخفي حتى يقبل العميل.',
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppColors.inkSoft,
                      height: 1.4,
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _price,
                    focusNode: _priceFocus,
                    keyboardType: TextInputType.number,
                    inputFormatters: const [IqdThousandsFormatter()],
                    decoration: const InputDecoration(
                      labelText: AppStrings.initialPrice,
                      hintText: '5,000',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(
                        _error!,
                        style: const TextStyle(color: AppColors.danger),
                      ),
                    ),
                  const SizedBox(height: 14),
                  FilledButton(
                    onPressed: _busy ? null : _accept,
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(0, 48),
                      backgroundColor:
                          oil ? AppColors.amberDeep : AppColors.slate,
                    ),
                    child: Text(
                      _busy
                          ? 'جارٍ الإرسال…'
                          : (oil ? 'إرسال العرض' : 'تقديم عرض السعر'),
                    ),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton(
                    onPressed: _busy ? null : _reject,
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 44),
                      foregroundColor: oil ? AppColors.danger : null,
                      side: oil
                          ? const BorderSide(color: AppColors.danger)
                          : null,
                    ),
                    child: const Text(AppStrings.reject),
                  ),
                ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
      },
    );
  }
}

enum _OfferKind { tow, wash, oil, parts, paint, tech }

_OfferKind? _kindFromIds(String serviceId, String providerKind) {
  if (serviceId == 'towing') return _OfferKind.tow;
  if (serviceId == 'wash') return _OfferKind.wash;
  if (serviceId == 'oil' || providerKind == 'oilWorkshop') return _OfferKind.oil;
  if (serviceId == 'parts' || providerKind == 'workshop') return _OfferKind.parts;
  if (serviceId == 'paint' ||
      providerKind == 'paintShop' ||
      providerKind == 'paint_shop') {
    return _OfferKind.paint;
  }
  return null;
}

_OfferKind _classifyOffer(Job? job, JobOffer offer) {
  final fromOffer = _kindFromIds(offer.serviceId, offer.providerKind);
  if (fromOffer != null) return fromOffer;
  final fromJob = _kindFromIds(job?.serviceId ?? '', job?.providerKind ?? '');
  if (fromJob != null) return fromJob;
  if (offer.hasTowDetails || job?.isTowOrder == true) return _OfferKind.tow;
  if (offer.hasWashDetails || job?.isWashOrder == true) return _OfferKind.wash;
  if (offer.hasOilDetails || job?.isOilOrder == true) return _OfferKind.oil;
  if (offer.isPartsOrder || job?.isPartsOrder == true) return _OfferKind.parts;
  if (offer.isPaintOrder || job?.isPaintOrder == true) return _OfferKind.paint;
  return _OfferKind.tech;
}

String _offerHeadline(_OfferKind kind, Job? job, JobOffer offer) {
  switch (kind) {
    case _OfferKind.tow:
      return 'طلب سطحة';
    case _OfferKind.wash:
      return 'طلب غسيل';
    case _OfferKind.parts:
      return 'طلب قطعة';
    case _OfferKind.paint:
      return 'طلب دهان';
    case _OfferKind.oil:
      return 'طلب تبديل زيت جديد';
    case _OfferKind.tech:
      final title = (job?.serviceTitle ?? offer.serviceTitle)?.trim() ?? '';
      return title.isEmpty ? 'طلب خدمة جديد' : title;
  }
}
