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
import 'package:barrr/services/user_repository.dart';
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
  StreamSubscription<AppUser?>? _savedGeoSub;
  Timer? _geoHeartbeat;
  final _map = MapController();
  LatLng? _point;
  DateTime? _pointOrder;
  LocationResult? _pendingFix;
  LocationResult? _writingFix;
  Future<void>? _pendingWrite;
  int _trackingGeneration = 0;
  bool _trackingAllowed = true;
  ProviderOfferFocus? _offerFocus;
  List<JobOffer> get _liveOffers => _offerFocus?.visibleOffers ?? const [];
  final _knownAcceptedIds = <String>{};
  var _acceptedWatchPrimed = false;
  Job? _activeJob;
  var _activeJobLoaded = false;
  CityZone? _zone;
  var _booted = false;
  var _tab = 0;
  var _haveLiveGeo = false;
  var _activationPrompted = false;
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
    final geo = widget.profile.geo;
    if (geo != null) {
      _point = LatLng(geo.latitude, geo.longitude);
      _pointOrder = widget.profile.savedGeoOrder;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.resumed:
        _trackingAllowed = true;
        if (_booted) unawaited(_resumeTracking());
      case AppLifecycleState.inactive:
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
      case AppLifecycleState.detached:
        _trackingAllowed = false;
        if (_pendingFix != null && mounted) {
          _scheduleWrite(AppScope.of(context).users, force: true);
        }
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
    // الملف الشخصي + العروض الواردة + الطلب النشط دائماً (لا تفويت عرض طارئ).
    _userStream ??= scope.users.watch(uid);
    if (_booted) return;
    _booted = true;
    _savedGeoSub = _userStream!.listen(_adoptSavedGeo, onError: (_) {});
    _activeJobSub = scope.jobs.watchActiveForTechnician(uid).listen((job) {
      if (!mounted) return;
      setState(() {
        _activeJob = job;
        _activeJobLoaded = true;
      });
      _offerFocus?.retry();
    });
    final focus = _offerFocus = ProviderOfferFocus(
      context: context,
      providerId: uid,
      fcm: scope.fcm,
      jobs: scope.jobs,
      canOpen: () => _activeJobLoaded &&
          !jobBlocksIncomingOffers(_activeJob),
      onOpen: (_, __) => setState(() {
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
      unawaited(_maybePromptActivation());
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
          }
        });
        AppSnackBar.showSuccess(
          context,
          'العميل قبل عرضك — راجع الطلب النشط',
        );
      },
      onError: (_) {},
    );
    unawaited(_boot(scope));
  }

  Future<void> _maybePromptActivation() async {
    if (_activationPrompted || !mounted) return;
    _activationPrompted = true;
    await promptProviderActivationIfNeeded(
      context: context,
      user: widget.profile,
      ensureSavedLocation: _ensureSavedLocation,
    );
  }

  void _refreshOfferQueue() {
    if (!mounted) return;
    setState(() {});
  }

  void _closeOffer(String id) {
    _offerFocus!.dismiss(id);
    _refreshOfferQueue();
  }

  Stream<List<Job>> _ensureRecentJobs() {
    return _recentJobsStream ??=
        AppScope.of(context).jobs.watchRecentForTechnician(widget.profile.id);
  }

  void _adoptSavedGeo(AppUser? user) {
    final geo = user?.geo;
    if (!mounted || geo == null) return;
    final at = user!.savedGeoOrder;
    final previous = _pointOrder;
    if (_point != null &&
        (at == null || (previous != null && !at.isAfter(previous)))) {
      return;
    }
    final recenter = !_haveLiveGeo;
    setState(() {
      _point = LatLng(geo.latitude, geo.longitude);
      _pointOrder = at;
      _pendingFix = null;
      _haveLiveGeo = false;
    });
    if (recenter) _centerOnPoint();
  }

  void _centerOnPoint() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final point = _point;
      if (mounted && point != null) _map.move(point, _map.camera.zoom);
    });
  }

  LatLng get _center =>
      _point ??
      (_zone == null
          ? const LatLng(AppConstants.defaultLat, AppConstants.defaultLng)
          : LatLng(_zone!.centerLat, _zone!.centerLng));

  Future<void> _boot(AppScope scope) async {
    if (_trackingAllowed) unawaited(_resumeTracking());
    unawaited(scope.users.ensureProviderReady(widget.profile.id));
    unawaited(scope.jobs.normalizeProviderQueue(widget.profile.id));
    unawaited(
      scope.jobs.redispatchWaitingJobs(
        providerRole: widget.profile.role.name,
      ),
    );
    try {
      final zone = await scope.settings.getActiveCity();
      if (!mounted) return;
      setState(() => _zone = zone);
      if (_point == null && zone != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _point == null) _map.move(_center, 14);
        });
      }
    } catch (_) {
      // Location tracking doesn't depend on the city settings request.
    }
  }

  Future<void> _resumeTracking() async {
    final scope = AppScope.of(context);
    _stopTracking();
    final generation = _trackingGeneration;
    await _refreshLocation();
    if (!_isTracking(generation)) return;
    _posSub = scope.location.trackFresh().listen(
      (position) {
        if (!_isTracking(generation)) return;
        final fix = LocationResult(
          latLng: LatLng(position.latitude, position.longitude),
          outcome: LocationOutcome.ok,
          capturedAt: position.timestamp,
        );
        if (_acceptFix(fix)) _scheduleWrite(scope.users);
      },
      onError: (_) {},
    );
    _geoHeartbeat = Timer.periodic(AppConstants.geoHeartbeatInterval, (_) {
      if (_isTracking(generation)) _scheduleWrite(scope.users, force: true);
    });
  }

  bool _isTracking(int generation) =>
      mounted && _trackingAllowed && generation == _trackingGeneration;

  Future<LocationResult> _refreshLocation() async {
    final generation = _trackingGeneration;
    final scope = AppScope.of(context);
    final result =
        await scope.location.currentFreshWithStatus(fallback: _center);
    if (!_isTracking(generation)) {
      return LocationResult(latLng: _center, outcome: LocationOutcome.error);
    }
    if (result.outcome != LocationOutcome.ok) return result;
    if (_acceptFix(result)) {
      _scheduleWrite(scope.users, force: true);
    }
    // A competing location read may already have confirmed a newer point.
    return LocationResult(latLng: _center, outcome: LocationOutcome.ok);
  }

  Future<LocationResult> _ensureSavedLocation() async {
    final scope = AppScope.of(context);
    final result = _point == null
        ? await _refreshLocation()
        : LocationResult(latLng: _center, outcome: LocationOutcome.ok);
    if (mounted && result.outcome == LocationOutcome.ok) {
      await _writePendingFix(scope.users);
    }
    return result;
  }

  bool _acceptFix(LocationResult fix) {
    final at = fix.capturedAt;
    final previous = _pointOrder;
    if (at == null || (previous != null && !at.isAfter(previous))) return false;
    final recenter = !_haveLiveGeo;
    setState(() {
      _point = fix.latLng;
      _pointOrder = at;
      _pendingFix = fix;
      _haveLiveGeo = true;
    });
    if (recenter) _centerOnPoint();
    return true;
  }

  void _scheduleWrite(UserRepository users, {bool force = false}) {
    final fix = _pendingFix;
    if (fix == null || identical(fix, _writingFix)) return;
    final geo = GeoPoint(fix.latLng.latitude, fix.latLng.longitude);
    if (_geoThrottle.shouldWrite(geo, force: force)) {
      unawaited(_writePendingFix(users).catchError((Object error) {
        debugPrint('Technician location write failed: $error');
      }));
    }
  }

  Future<void> _writePendingFix(UserRepository users) {
    final fix = _pendingFix;
    if (fix == null) return Future.value();
    if (identical(fix, _writingFix)) return _pendingWrite!;
    _writingFix = fix;
    return _pendingWrite = users
        .setTechnicianGeo(
      widget.profile.id,
      GeoPoint(fix.latLng.latitude, fix.latLng.longitude),
      capturedAt: fix.capturedAt!,
    )
        .then((_) {
      if (identical(_pendingFix, fix)) _pendingFix = null;
    }).whenComplete(() {
      if (!identical(_writingFix, fix)) return;
      _writingFix = null;
      _pendingWrite = null;
    });
  }

  void _stopTracking() {
    _trackingGeneration++;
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
    _activeJobSub?.cancel();
    _acceptedJobsSub?.cancel();
    _savedGeoSub?.cancel();
    _map.dispose();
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
    _activeJobStream ??=
        AppScope.of(context).jobs.watchActiveForTechnician(widget.profile.id);
    return IndexedStack(
      index: _tab,
      sizing: StackFit.expand,
      children: [
        _TechnicianMapTab(
          profileId: widget.profile.id,
          fallbackProfile: widget.profile,
          zone: _zone,
          mapController: _map,
          center: _center,
          point: _point,
          userStream: userStream,
          activeJobStream: _activeJobStream!,
          liveOffers: _liveOffers,
          focusedOffer: _offerFocus!.focus,
          onCloseOffer: _closeOffer,
          onOfferInteraction: _offerFocus!.setInteracting,
          haveLiveGeo: _haveLiveGeo,
          locate: _refreshLocation,
          ensureSavedLocation: _ensureSavedLocation,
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
            if (_liveOffers.isNotEmpty && !jobBlocksIncomingOffers(_activeJob))
              Material(
                color: const Color(0xFFFFF4D6),
                child: InkWell(
                  onTap: () => setState(() {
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
              stream: WarrantyClaimsRepository().watchOpenForProvider(me.id),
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
    required this.mapController,
    required this.center,
    required this.point,
    required this.userStream,
    required this.activeJobStream,
    required this.liveOffers,
    required this.focusedOffer,
    required this.onCloseOffer,
    required this.onOfferInteraction,
    required this.locate,
    required this.ensureSavedLocation,
    required this.haveLiveGeo,
  });

  final String profileId;
  final AppUser fallbackProfile;
  final CityZone? zone;
  final MapController mapController;
  final LatLng center;
  final LatLng? point;
  final Stream<AppUser?> userStream;
  final Stream<Job?> activeJobStream;
  final List<JobOffer> liveOffers;
  final ({String id, int revision})? focusedOffer;
  final ValueChanged<String> onCloseOffer;
  final void Function(String, bool) onOfferInteraction;
  final Future<LocationResult> Function() locate;
  final Future<LocationResult> Function() ensureSavedLocation;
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
                Builder(
                  builder: (context) {
                    final markers = <Marker>[
                      if (point != null)
                        pinMarker(point!, color: AppColors.emerald),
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
                          mapController: mapController,
                          center: center,
                          zoom: 14,
                          markers: markers,
                          circles: circles,
                          locate: locate,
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
                                    ProviderActiveSwitch(
                                      user: me,
                                      ensureSavedLocation: ensureSavedLocation,
                                    ),
                                    NotificationsBellButton(uid: me.id),
                                  ],
                                ),
                              ),
                              if (!haveLiveGeo && point != null)
                                Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                    16,
                                    8,
                                    16,
                                    0,
                                  ),
                                  child: Align(
                                    alignment: Alignment.centerRight,
                                    child: Material(
                                      color: Colors.white,
                                      elevation: 1,
                                      borderRadius: BorderRadius.circular(20),
                                      child: InkWell(
                                        borderRadius: BorderRadius.circular(20),
                                        onTap: () async {
                                          final result = await locate();
                                          if (!context.mounted) return;
                                          if (result.outcome ==
                                              LocationOutcome.ok) {
                                            mapController.move(
                                              result.latLng,
                                              16,
                                            );
                                            return;
                                          }
                                          ScaffoldMessenger.of(context)
                                              .showSnackBar(
                                            SnackBar(
                                              content: Text(
                                                LocationService.messageFor(
                                                  result.outcome,
                                                ),
                                              ),
                                            ),
                                          );
                                        },
                                        child: const Padding(
                                          padding: EdgeInsets.symmetric(
                                            horizontal: 12,
                                            vertical: 8,
                                          ),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Icon(
                                                Icons.my_location,
                                                size: 16,
                                                color: AppColors.inkSoft,
                                              ),
                                              SizedBox(width: 6),
                                              Text(
                                                'آخر موقع محفوظ · تحديث',
                                                style: TextStyle(
                                                  fontSize: 12.5,
                                                  fontWeight: FontWeight.w700,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                )
                              else if (!haveLiveGeo)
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
                            idlePanel: liveOffers.isNotEmpty
                                ? const SizedBox.shrink()
                                : Padding(
                              padding: const EdgeInsets.fromLTRB(
                                16,
                                0,
                                16,
                                12,
                              ),
                              child: FieldCard(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      !me.isOnline
                                          ? 'غير نشط — فعّل الاستقبال لاستلام الطلبات'
                                          : !ready
                                              ? (me.isApproved
                                                  ? 'اشحن المحفظة لاستقبال الطلبات'
                                                  : AppStrings.pendingVerify)
                                              : !me.hasSavedLiveGeo
                                                  ? 'حدّد موقعك لاستقبال طلبات الخدمة'
                                                  : 'بانتظار طلبات الخدمة',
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
                if (liveOffers.isNotEmpty &&
                    !jobBlocksIncomingOffers(job))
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
