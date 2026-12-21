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
import 'package:barrr/features/jobs/orders_screen.dart';
import 'package:barrr/features/notifications/notifications_screen.dart';
import 'package:barrr/features/shared/field_ui.dart';
import 'package:barrr/features/shared/osm_map.dart';
import 'package:barrr/features/technician/offer_overlay.dart';
import 'package:barrr/features/technician/tech_job_panel.dart';
import 'package:barrr/models/app_settings.dart';
import 'package:barrr/models/app_user.dart';
import 'package:barrr/models/job.dart';
import 'package:barrr/models/job_offer.dart';
import 'package:barrr/services/fcm_service.dart';
import 'package:barrr/services/geo_write_throttle.dart';
import 'package:barrr/services/location_service.dart';

part 'oil_workshop_account.part.dart';

/// لوحة ورشة الزيوت: استقبال العروض ودورة الزيارة المنزلية.
///
/// طابور العروض يشارك [OfferOverlay] مع الفني (مثل [PaintShopHome] مع [TechnicianHome]).
class OilWorkshopHome extends StatefulWidget {
  const OilWorkshopHome({super.key, required this.profile});

  final AppUser profile;

  @override
  State<OilWorkshopHome> createState() => _OilWorkshopHomeState();
}

class _OilWorkshopHomeState extends State<OilWorkshopHome>
    with WidgetsBindingObserver {
  StreamSubscription? _posSub;
  StreamSubscription<List<JobOffer>>? _offersSub;
  StreamSubscription? _acceptedJobsSub;
  Timer? _geoHeartbeat;
  late final ValueNotifier<LatLng> _meNotifier;
  ProviderOfferFocus? _offerFocus;
  List<JobOffer> get _liveOffers => _offerFocus?.visibleOffers ?? const [];
  final _knownAcceptedIds = <String>{};
  var _acceptedWatchPrimed = false;
  CityZone? _zone;
  var _booted = false;
  var _tab = 0;
  var _showOfferQueue = false;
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
    ModalRoute.isCurrentOf(context);
    _offerFocus?.retry();
    final scope = AppScope.of(context);
    final uid = widget.profile.id;
    _userStream ??= scope.users.watch(uid);
    if (_booted) return;
    _booted = true;
    final focus = _offerFocus = ProviderOfferFocus(
      context: context,
      providerId: uid,
      fcm: scope.fcm,
      jobs: scope.jobs,
      // Oil workshops can still quote during a visit; don't replace a draft
      // or submission already on screen.
      canOpen: () => true,
      onOpen: (_, __) => setState(() {
        _showOfferQueue = true;
        _tab = 0;
      }),
      onInteractionEnded: _refreshOfferQueue,
    );
    _offersSub = scope.jobs.watchPendingOffers(uid).listen((offers) {
      if (!mounted) return;
      focus.updateOffers(offers);
      _refreshOfferQueue();
    }, onError: (_) {});
    _fcm = scope.fcm;
    _fcmFocusListener = () {
      final id = scope.fcm.focusJobId.value;
      if (id == null || id.isEmpty || !mounted) return;
      setState(() => _tab = 0);
      scope.fcm.focusJobId.value = null;
    };
    scope.fcm.focusJobId.addListener(_fcmFocusListener!);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _fcmFocusListener?.call();
    });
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
          if (!focus.isInteracting) {
            _tab = 0;
            _showOfferQueue = false;
          }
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

  void _refreshOfferQueue() {
    setState(() {
      if (_liveOffers.isEmpty) _showOfferQueue = false;
    });
  }

  void _closeOffer(String id) {
    _offerFocus!.dismiss(id);
    _refreshOfferQueue();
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
      scope.jobs.redispatchWaitingJobs(providerRole: 'oilWorkshop'),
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
    _offerFocus?.dispose();
    if (_fcmFocusListener != null) {
      _fcm?.focusJobId.removeListener(_fcmFocusListener!);
    }
    _stopTracking();
    _offersSub?.cancel();
    _acceptedJobsSub?.cancel();
    _meNotifier.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FieldShell(
      tab: _tab,
      onTab: (i) => setState(() {
        if (i != _tab) {
          _activeJobStream = null;
          _recentJobsStream = null;
        }
        _tab = i;
      }),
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
    if (_tab == 0) {
      _activeJobStream ??= AppScope.of(context)
          .jobs
          .watchActiveForTechnician(widget.profile.id);
    }
    final activeJobStream = _activeJobStream;
    return switch (_tab) {
      1 => _ordersTab(userStream, _ensureRecentJobs()),
      2 => _walletTab(userStream),
      3 => _accountTab(userStream),
      _ => _OilMapTab(
          profileId: widget.profile.id,
          fallbackProfile: widget.profile,
          zone: _zone,
          meListenable: _meNotifier,
          userStream: userStream,
          activeJobStream: activeJobStream!,
          liveOffers: _liveOffers,
          showOfferQueue: _showOfferQueue,
          focusedOffer: _offerFocus!.focus,
          onShowOffers: () => setState(() => _showOfferQueue = true),
          onCloseOffer: _closeOffer,
          onOfferInteraction: _offerFocus!.setInteracting,
          onLocated: (point) => _meNotifier.value = point,
        ),
    };
  }

  Widget _ordersTab(
    Stream<AppUser?> userStream,
    Stream<List<Job>> recentJobsStream,
  ) {
    return StreamBuilder<AppUser?>(
      stream: userStream,
      builder: (context, snap) {
        final me = snap.data ?? widget.profile;
        return OrdersScreen(
          stream: recentJobsStream,
          profile: me,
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
          kind: ProviderWalletKind.oilWorkshop,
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
          onOpenOrders: () => setState(() => _tab = 1),
          onOpenWallet: () => setState(() => _tab = 2),
        );
      },
    );
  }
}

class _OilMapTab extends StatelessWidget {
  const _OilMapTab({
    required this.profileId,
    required this.fallbackProfile,
    required this.zone,
    required this.meListenable,
    required this.userStream,
    required this.activeJobStream,
    required this.liveOffers,
    required this.showOfferQueue,
    required this.focusedOffer,
    required this.onShowOffers,
    required this.onCloseOffer,
    required this.onOfferInteraction,
    required this.onLocated,
  });

  final String profileId;
  final AppUser fallbackProfile;
  final CityZone? zone;
  final ValueNotifier<LatLng> meListenable;
  final Stream<AppUser?> userStream;
  final Stream<Job?> activeJobStream;
  final List<JobOffer> liveOffers;
  final bool showOfferQueue;
  final ({String id, int revision})? focusedOffer;
  final VoidCallback onShowOffers;
  final ValueChanged<String> onCloseOffer;
  final void Function(String, bool) onOfferInteraction;
  final ValueChanged<LatLng> onLocated;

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
                          child: FieldTopBar(
                            city: zone?.nameAr,
                            caption: 'ورشة الزيوت',
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                ProviderActiveSwitch(user: me),
                                if (me.oilWorkshopTier != null) ...[
                                  const SizedBox(width: 4),
                                  StatusPill(
                                    label: me.oilWorkshopTierLabel,
                                    color: AppColors.amberDeep,
                                    background: AppColors.amberTint,
                                  ),
                                ],
                                NotificationsBellButton(uid: me.id),
                              ],
                            ),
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
                              padding:
                                  const EdgeInsets.fromLTRB(16, 0, 16, 12),
                              child: FieldCard(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      !me.isOnline
                                          ? 'غير نشط — فعّل الاستقبال لاستلام الطلبات'
                                          : ready
                                              ? 'بانتظار طلبات الزيت'
                                              : (me.isApproved
                                                  ? 'اشحن المحفظة لاستقبال الطلبات'
                                                  : AppStrings.pendingVerify),
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      'الرصيد ${formatIqd(me.walletBalance)}',
                                      style: const TextStyle(
                                        color: AppColors.inkSoft,
                                        fontSize: 12,
                                      ),
                                    ),
                                    if (!showOfferQueue && liveOffers.isNotEmpty)
                                      TextButton(
                                        onPressed: onShowOffers,
                                        child: const Text('عرض الطلبات الواردة'),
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
                if (showOfferQueue && liveOffers.isNotEmpty)
                  Positioned.fill(
                    child: OfferOverlay(
                      offers: liveOffers,
                      focus: focusedOffer,
                      providerName: me.name,
                      onSoftDismiss: onCloseOffer,
                      onConsumed: onCloseOffer,
                      onInteractionChanged: onOfferInteraction,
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
