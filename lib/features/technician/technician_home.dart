import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:barrr/core/app_scope.dart';
import 'package:barrr/core/app_snackbar.dart';
import 'package:barrr/core/app_sound.dart';
import 'package:barrr/core/constants.dart';
import 'package:barrr/core/strings.dart';
import 'package:barrr/core/theme.dart';
import 'package:barrr/features/shared/account_shared.dart';
import 'package:barrr/features/shared/provider_account_view.dart';
import 'package:barrr/features/shared/provider_wallet_page.dart';
import 'package:barrr/features/jobs/job_present.dart';
import 'package:barrr/features/jobs/orders_screen.dart';
import 'package:barrr/features/notifications/notifications_screen.dart';
import 'package:barrr/features/shared/field_ui.dart';
import 'package:barrr/features/shared/osm_map.dart';
import 'package:barrr/features/technician/offer_overlay.dart';
import 'package:barrr/features/technician/tech_job_panel.dart';
import 'package:barrr/features/warranty/provider_warranty_claims_screen.dart';
import 'package:barrr/models/app_settings.dart';
import 'package:barrr/models/app_user.dart';
import 'package:barrr/models/job.dart';
import 'package:barrr/models/job_offer.dart';
import 'package:barrr/models/warranty_claim.dart';
import 'package:barrr/services/fcm_service.dart';
import 'package:barrr/services/geo_write_throttle.dart';
import 'package:barrr/services/location_service.dart';
import 'package:barrr/services/warranty_claims_repository.dart';


part 'technician_account.part.dart';

class TechnicianHome extends StatefulWidget {
  const TechnicianHome({super.key, required this.profile});

  final AppUser profile;

  @override
  State<TechnicianHome> createState() => _TechnicianHomeState();
}

class _TechnicianHomeState extends State<TechnicianHome>
    with WidgetsBindingObserver {
  StreamSubscription? _posSub;
  StreamSubscription<List<JobOffer>>? _offersSub;
  StreamSubscription<Job?>? _activeJobSub;
  StreamSubscription? _acceptedJobsSub;
  Timer? _geoHeartbeat;
  late final ValueNotifier<LatLng> _meNotifier;
  List<JobOffer> _liveOffers = const [];
  final Set<String> _closedOffers = {};
  final _knownAcceptedIds = <String>{};
  var _acceptedWatchPrimed = false;
  Job? _activeJob;
  var _showOfferQueue = false;
  CityZone? _zone;
  var _booted = false;
  var _tab = 0;
  var _haveLiveGeo = false;
  final _geoThrottle = GeoWriteThrottle();
  VoidCallback? _fcmFocusListener;
  FcmService? _fcm;
  Stream<AppUser?>? _userStream;
  Stream<Job?>? _activeJobStream;
  Stream<List<Job>>? _recentJobsStream;

  static bool _withinOneDay(DateTime? at) {
    if (at == null) return true;
    return DateTime.now().difference(at) < const Duration(days: 1);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _meNotifier = ValueNotifier(
      const LatLng(AppConstants.defaultLat, AppConstants.defaultLng),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!_booted) return;
    switch (state) {
      case AppLifecycleState.resumed:
        unawaited(_resumeTracking());
      case AppLifecycleState.inactive:
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
      case AppLifecycleState.detached:
        _stopTracking();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scope = AppScope.of(context);
    final uid = widget.profile.id;
    // الملف الشخصي + العروض الواردة + الطلب النشط دائماً (لا تفويت عرض طارئ).
    _userStream ??= scope.users.watch(uid);
    if (_booted) return;
    _booted = true;
    _activeJobSub = scope.jobs.watchActiveForTechnician(uid).listen((job) {
      if (!mounted) return;
      setState(() {
        _activeJob = job;
        if (jobBlocksIncomingOffers(job)) {
          _showOfferQueue = false;
        }
      });
    });
    _offersSub = scope.jobs.watchPendingOffers(uid).listen((offers) {
      if (!mounted) return;
      final live =
          offers.where((o) => !_closedOffers.contains(o.id)).toList();
      setState(() {
        _liveOffers = live;
        if (live.isEmpty) {
          _showOfferQueue = false;
        } else if (!jobBlocksIncomingOffers(_activeJob) && !_showOfferQueue) {
          _showOfferQueue = true;
          _tab = 0;
        }
      });
    });
    _fcm = scope.fcm;
    _fcmFocusListener = () {
      final id = scope.fcm.focusJobId.value;
      if (id == null || id.isEmpty || !mounted) return;
      final hasMatch = _liveOffers.any((o) => o.jobId == id);
      setState(() {
        _tab = 0;
        if (hasMatch && !jobBlocksIncomingOffers(_activeJob)) {
          _showOfferQueue = true;
        }
      });
      scope.fcm.focusJobId.value = null;
    };
    scope.fcm.focusJobId.addListener(_fcmFocusListener!);
    _acceptedJobsSub =
        scope.jobs.watchRecentForTechnician(widget.profile.id).listen(
      (jobs) {
        if (!mounted) return;
        final acceptedIds = jobs
            .where(
              (j) =>
                  j.technicianId == widget.profile.id &&
                  _withinOneDay(j.createdAt) &&
                  (j.status == JobStatus.quoted ||
                      j.status == JobStatus.enRoute ||
                      j.status == JobStatus.arrived ||
                      j.status == JobStatus.inProgress ||
                      j.status == JobStatus.finalQuote ||
                      j.status == JobStatus.providerQueued),
            )
            .map((j) => j.id)
            .toSet();
        if (!_acceptedWatchPrimed) {
          _knownAcceptedIds
            ..clear()
            ..addAll(acceptedIds);
          _acceptedWatchPrimed = true;
          return;
        }
        final newly = acceptedIds.difference(_knownAcceptedIds);
        _knownAcceptedIds
          ..clear()
          ..addAll(acceptedIds);
        if (newly.isEmpty) return;
        unawaited(AppSoundService.playAcceptClient());
        setState(() {
          _tab = 0;
          _showOfferQueue = false;
        });
        AppSnackBar.showSuccess(
          context,
          'العميل قبل عرضك — راجع الطلب النشط',
        );
      },
      onError: (_) {},
    );
    _boot();
  }

  Stream<List<Job>> _ensureRecentJobs() {
    return _recentJobsStream ??=
        AppScope.of(context).jobs.watchRecentForTechnician(widget.profile.id);
  }

  Future<void> _boot() async {
    final scope = AppScope.of(context);
    final zone = await scope.settings.getActiveCity();
    final fallback = zone != null
        ? LatLng(zone.centerLat, zone.centerLng)
        : const LatLng(AppConstants.defaultLat, AppConstants.defaultLng);
    final located = await scope.location.currentWithStatus(fallback: fallback);
    _meNotifier.value = located.latLng;
    _haveLiveGeo = located.outcome == LocationOutcome.ok;
    _zone = zone;
    _startTracking(writeInitialGeo: _haveLiveGeo);
    unawaited(scope.users.ensureProviderReady(widget.profile.id));
    unawaited(scope.jobs.normalizeProviderQueue(widget.profile.id));
    unawaited(
      scope.jobs.redispatchWaitingJobs(
        providerRole: widget.profile.role.name,
      ),
    );
    if (mounted) setState(() {});
  }

  Future<void> _resumeTracking() async {
    final scope = AppScope.of(context);
    final located = await scope.location.currentWithStatus(
      fallback: _meNotifier.value,
    );
    if (!mounted) return;
    if (located.outcome == LocationOutcome.ok) {
      _meNotifier.value = located.latLng;
      _haveLiveGeo = true;
      _startTracking(writeInitialGeo: true);
      return;
    }
    _startTracking();
  }

  void _startTracking({bool writeInitialGeo = false}) {
    _posSub?.cancel();
    _geoHeartbeat?.cancel();
    final scope = AppScope.of(context);
    _posSub = scope.location.track().listen((p) {
      final next = LatLng(p.latitude, p.longitude);
      _meNotifier.value = next;
      _haveLiveGeo = true;
      final geo = GeoPoint(p.latitude, p.longitude);
      if (!_geoThrottle.shouldWrite(geo)) return;
      scope.users.setGeo(widget.profile.id, geo);
    });
    _geoHeartbeat = Timer.periodic(AppConstants.geoHeartbeatInterval, (_) {
      if (!_haveLiveGeo) return;
      final me = _meNotifier.value;
      final geo = GeoPoint(me.latitude, me.longitude);
      if (!_geoThrottle.shouldWrite(geo, force: true)) return;
      scope.users.setGeo(widget.profile.id, geo);
    });
    if (!writeInitialGeo) return;
    final me = _meNotifier.value;
    final geo = GeoPoint(me.latitude, me.longitude);
    if (_geoThrottle.shouldWrite(geo, force: true)) {
      scope.users.setGeo(widget.profile.id, geo);
    }
  }

  void _stopTracking() {
    _posSub?.cancel();
    _posSub = null;
    _geoHeartbeat?.cancel();
    _geoHeartbeat = null;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (_fcmFocusListener != null) {
      _fcm?.focusJobId.removeListener(_fcmFocusListener!);
    }
    _stopTracking();
    _offersSub?.cancel();
    _activeJobSub?.cancel();
    _acceptedJobsSub?.cancel();
    _meNotifier.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FieldShell(
      tab: _tab,
      onTab: (i) => setState(() => _tab = i),
      items: const [
        FieldNavItem(icon: Icons.home_rounded, label: 'الرئيسية'),
        FieldNavItem(icon: Icons.receipt_long_outlined, label: 'الطلبات'),
        FieldNavItem(
            icon: Icons.account_balance_wallet_outlined, label: 'المحفظة'),
        FieldNavItem(icon: Icons.person_outline_rounded, label: 'حسابي'),
      ],
      body: _buildTabBody(),
    );
  }

  Widget _buildTabBody() {
    final userStream = _userStream;
    if (userStream == null) {
      return const Center(child: CircularProgressIndicator());
    }
    _activeJobStream ??= AppScope.of(context)
        .jobs
        .watchActiveForTechnician(widget.profile.id);
    return IndexedStack(
      index: _tab,
      sizing: StackFit.expand,
      children: [
        _TechnicianMapTab(
          profileId: widget.profile.id,
          fallbackProfile: widget.profile,
          zone: _zone,
          meListenable: _meNotifier,
          userStream: userStream,
          activeJobStream: _activeJobStream!,
          liveOffers: _liveOffers,
          showOfferQueue: _showOfferQueue &&
              !jobBlocksIncomingOffers(_activeJob),
          onSoftDismissOffer: (id) => setState(() {
            _closedOffers.add(id);
            _liveOffers =
                _liveOffers.where((o) => o.id != id).toList(growable: false);
            if (_liveOffers.isEmpty) _showOfferQueue = false;
          }),
          onConsumedOffer: (id) => setState(() {
            _closedOffers.add(id);
            _liveOffers =
                _liveOffers.where((o) => o.id != id).toList(growable: false);
            if (_liveOffers.isEmpty) _showOfferQueue = false;
          }),
          haveLiveGeo: _haveLiveGeo,
          onLocated: (point) {
            _meNotifier.value = point;
            _haveLiveGeo = true;
            final geo = GeoPoint(point.latitude, point.longitude);
            if (_geoThrottle.shouldWrite(geo, force: true)) {
              unawaited(
                AppScope.of(context).users.setGeo(widget.profile.id, geo),
              );
            }
            if (mounted) setState(() {});
          },
        ),
        _ordersTab(userStream, _ensureRecentJobs()),
        _walletTab(userStream),
        _accountTab(userStream),
      ],
    );
  }

  Widget _ordersTab(
    Stream<AppUser?> userStream,
    Stream<List<Job>> recentJobsStream,
  ) {
    return StreamBuilder<AppUser?>(
      stream: userStream,
      builder: (context, snap) {
        final me = snap.data ?? widget.profile;
        return Column(
          children: [
            if (_liveOffers.isNotEmpty &&
                !jobBlocksIncomingOffers(_activeJob))
              Material(
                color: const Color(0xFFFFF4D6),
                child: InkWell(
                  onTap: () => setState(() {
                    _showOfferQueue = true;
                    _tab = 0;
                  }),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                    child: Row(
                      children: [
                        const Icon(Icons.notification_important_outlined),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _liveOffers.length == 1
                                ? 'طلب جديد بانتظار ردّك'
                                : '${_liveOffers.length} طلبات جديدة بانتظار ردّك',
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ),
                        const Icon(Icons.chevron_left),
                      ],
                    ),
                  ),
                ),
              ),
            StreamBuilder<List<WarrantyClaim>>(
              stream:
                  WarrantyClaimsRepository().watchOpenForProvider(me.id),
              builder: (context, claimsSnap) {
                final open = claimsSnap.data ?? const <WarrantyClaim>[];
                if (open.isEmpty) return const SizedBox.shrink();
                return Material(
                  color: const Color(0xFFE8F5E9),
                  child: InkWell(
                    onTap: () {
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) =>
                              ProviderWarrantyClaimsScreen(profile: me),
                        ),
                      );
                    },
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                      child: Row(
                        children: [
                          const Icon(Icons.verified_user_outlined),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              open.length == 1
                                  ? 'ضمان — توجّه للعميل لفحص المشكلة'
                                  : '${open.length} مطالبات ضمان — توجّه للعملاء',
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
                );
              },
            ),
            Expanded(
              child: OrdersScreen(
                stream: recentJobsStream,
                profile: me,
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _walletTab(Stream<AppUser?> userStream) {
    return StreamBuilder<AppUser?>(
      stream: userStream,
      builder: (context, snap) {
        final me = snap.data ?? widget.profile;
        return ProviderWalletPage(
          me: me,
          kind: ProviderWalletKind.technician,
          city: _zone?.nameAr,
          onAccount: () => setState(() => _tab = 3),
        );
      },
    );
  }

  Widget _accountTab(Stream<AppUser?> userStream) {
    return StreamBuilder<AppUser?>(
      stream: userStream,
      builder: (context, snap) {
        return _AccountPage(
          me: snap.data ?? widget.profile,
          city: _zone?.nameAr,
          isActive: _tab == 3,
          onOpenOrders: () => setState(() => _tab = 1),
          onOpenWallet: () => setState(() => _tab = 2),
        );
      },
    );
  }
}

class _TechnicianMapTab extends StatelessWidget {
  const _TechnicianMapTab({
    required this.profileId,
    required this.fallbackProfile,
    required this.zone,
    required this.meListenable,
    required this.userStream,
    required this.activeJobStream,
    required this.liveOffers,
    required this.showOfferQueue,
    required this.onSoftDismissOffer,
    required this.onConsumedOffer,
    required this.onLocated,
    required this.haveLiveGeo,
  });

  final String profileId;
  final AppUser fallbackProfile;
  final CityZone? zone;
  final ValueNotifier<LatLng> meListenable;
  final Stream<AppUser?> userStream;
  final Stream<Job?> activeJobStream;
  final List<JobOffer> liveOffers;
  final bool showOfferQueue;
  final ValueChanged<String> onSoftDismissOffer;
  final ValueChanged<String> onConsumedOffer;
  final ValueChanged<LatLng> onLocated;
  final bool haveLiveGeo;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<AppUser?>(
      stream: userStream,
      builder: (context, profileSnap) {
        final me = profileSnap.data ?? fallbackProfile;
        final ready = me.canReceiveJobs;
        return StreamBuilder<Job?>(
          stream: activeJobStream,
          builder: (context, jobSnap) {
            final job = jobSnap.data;
            return Stack(
                  children: [
                    ValueListenableBuilder<LatLng>(
                      valueListenable: meListenable,
                      builder: (context, mePoint, _) {
                        final markers = <Marker>[
                          pinMarker(mePoint, color: AppColors.emerald),
                          if (job != null)
                            pinMarker(
                              LatLng(
                                job.displayLocation.latitude,
                                job.displayLocation.longitude,
                              ),
                              color: AppColors.amber,
                            ),
                        ];
                        final circles = <CircleMarker>[
                          if (zone != null)
                            coverageCircle(
                              centerLat: zone!.centerLat,
                              centerLng: zone!.centerLng,
                              radiusKm: zone!.radiusKm,
                            ),
                        ];
                        return Stack(
                          children: [
                            OsmMap(
                              center: mePoint,
                              zoom: 14,
                              markers: markers,
                              circles: circles,
                              onLocated: onLocated,
                            ),
                            Positioned(
                              top: 0,
                              left: 0,
                              right: 0,
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  FieldTopBar(
                                    city: zone?.nameAr,
                                    caption: 'الفني',
                                    trailing: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        ProviderActiveSwitch(user: me),
                                        NotificationsBellButton(uid: me.id),
                                      ],
                                    ),
                                  ),
                                  if (!haveLiveGeo)
                                    Material(
                                      color: const Color(0xFFFFF3E0),
                                      child: Padding(
                                        padding: const EdgeInsets.fromLTRB(
                                          16,
                                          10,
                                          16,
                                          10,
                                        ),
                                        child: Row(
                                          children: [
                                            const Icon(
                                              Icons.location_off_outlined,
                                              color: Color(0xFFE65100),
                                              size: 20,
                                            ),
                                            const SizedBox(width: 10),
                                            const Expanded(
                                              child: Text(
                                                'لم يُحدَّد موقعك الفعلي بعد. اضغط زر الموقع على الخريطة واسمح بالوصول.',
                                                style: TextStyle(
                                                  fontSize: 12.5,
                                                  height: 1.35,
                                                  fontWeight: FontWeight.w600,
                                                  color: Color(0xFFBF360C),
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  StreamBuilder<List<WarrantyClaim>>(
                                    stream: WarrantyClaimsRepository()
                                        .watchOpenForProvider(me.id),
                                    builder: (context, claimsSnap) {
                                      final open = claimsSnap.data ??
                                          const <WarrantyClaim>[];
                                      if (open.isEmpty) {
                                        return const SizedBox.shrink();
                                      }
                                      return Material(
                                        color: const Color(0xFFE8F5E9),
                                        child: InkWell(
                                          onTap: () {
                                            Navigator.of(context).push(
                                              MaterialPageRoute<void>(
                                                builder: (_) =>
                                                    ProviderWarrantyClaimsScreen(
                                                  profile: me,
                                                ),
                                              ),
                                            );
                                          },
                                          child: Padding(
                                            padding: const EdgeInsets.fromLTRB(
                                              16,
                                              10,
                                              16,
                                              10,
                                            ),
                                            child: Row(
                                              children: [
                                                const Icon(
                                                  Icons.verified_user_outlined,
                                                ),
                                                const SizedBox(width: 8),
                                                Expanded(
                                                  child: Text(
                                                    open.length == 1
                                                        ? 'ضمان — توجّه للعميل لفحص المشكلة'
                                                        : '${open.length} مطالبات ضمان — توجّه للعملاء',
                                                    style: const TextStyle(
                                                      fontWeight:
                                                          FontWeight.w700,
                                                    ),
                                                  ),
                                                ),
                                                const Icon(Icons.chevron_left),
                                              ],
                                            ),
                                          ),
                                        ),
                                      );
                                    },
                                  ),
                                ],
                              ),
                            ),
                            Align(
                              alignment: Alignment.bottomCenter,
                              child: ProviderVisitDock(
                                providerId: profileId,
                                activeJob: job,
                                panelBuilder: (active) =>
                                    TechJobPanel(job: active, me: me),
                                idlePanel: Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                    16,
                                    0,
                                    16,
                                    12,
                                  ),
                                  child: FieldCard(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          !me.isOnline
                                              ? 'غير نشط — فعّل الاستقبال لاستلام الطلبات'
                                              : ready
                                                  ? 'بانتظار طلبات الخدمة'
                                                  : (me.isApproved
                                                      ? 'اشحن المحفظة لاستقبال الطلبات'
                                                      : AppStrings
                                                          .pendingVerify),
                                          style: const TextStyle(
                                              fontWeight: FontWeight.w700),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          'الرصيد ${formatIqd(me.walletBalance)}',
                                          style: const TextStyle(
                                            color: AppColors.inkSoft,
                                            fontSize: 12,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                    if (showOfferQueue &&
                        liveOffers.isNotEmpty &&
                        !jobBlocksIncomingOffers(job))
                      Positioned.fill(
                        child: OfferOverlay(
                          offers: liveOffers,
                          providerName: me.name,
                          onSoftDismiss: onSoftDismissOffer,
                          onConsumed: onConsumedOffer,
                        ),
                      ),
                  ],
                );
          },
        );
      },
    );
  }
}
