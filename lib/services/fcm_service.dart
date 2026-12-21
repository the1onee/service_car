import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:barrr/core/app_environment.dart';
import 'package:barrr/core/app_snackbar.dart';
import 'package:barrr/core/app_sound.dart';
import 'package:barrr/core/constants.dart';
import 'package:barrr/firebase_options.dart';
import 'package:barrr/firebase_options_staging.dart';
import 'package:barrr/services/dispatch_service.dart';
import 'package:barrr/services/install_token_store.dart';
import 'package:barrr/services/job_repository.dart';
import 'package:barrr/services/user_repository.dart';

/// معالج الخلفية — يجب أن يكون دالة عليا ويُسجَّل قبل runApp.
@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  final options = AppEnvironmentConfig.isStaging
      ? StagingFirebaseOptions.currentPlatform
      : DefaultFirebaseOptions.currentPlatform;
  await Firebase.initializeApp(options: options);
}

class FcmService with WidgetsBindingObserver {
  FcmService(this._users, {this.messengerKey, this.jobs, this.dispatch});

  static const _alerts = MethodChannel('barrr/provider_alerts');
  final UserRepository _users;
  final JobRepository? jobs;
  final DispatchService? dispatch;
  final GlobalKey<ScaffoldMessengerState>? messengerKey;

  /// عند فتح إشعار يحمل jobId — الشاشات الرئيسية تنتقل لتبويب الطلب / عرض الفني.
  final ValueNotifier<String?> focusJobId = ValueNotifier<String?>(null);

  final requestFocus = ValueNotifier<
      ({String type, String jobId, String? offerId, bool fromTap})?>(null);

  final _foregroundEvents = <String>{};
  StreamSubscription<String>? _tokenSub;
  StreamSubscription<RemoteMessage>? _foregroundSub;
  StreamSubscription<RemoteMessage>? _openedSub;
  StreamSubscription<User?>? _authSub;
  String? _uid;
  String? _token;
  bool _provider = false;
  bool _permissionGranted = false;
  bool _initialRead = false;
  int _session = 0;
  ({String token, bool androidOverlay, String? activityToken})? _registered;
  Future<void> _tokenWrites = Future.value();

  bool get supportsOverlaySettings =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  Future<void> openOverlaySettings() async {
    if (supportsOverlaySettings) await _native<void>('openOverlaySettings');
  }

  Future<bool> notificationsEnabled() async {
    if (kIsWeb || Firebase.apps.isEmpty) return true;
    try {
      if (defaultTargetPlatform == TargetPlatform.android) {
        final native = await _native<bool>('areNotificationsEnabled');
        if (native == false) return false;
      }
      final status =
          (await FirebaseMessaging.instance.getNotificationSettings())
              .authorizationStatus;
      return status == AuthorizationStatus.authorized ||
          status == AuthorizationStatus.provisional;
    } catch (error) {
      debugPrint('Notification permission check: ${error.runtimeType}');
      return false;
    }
  }

  Future<bool> requestNotifications() async {
    if (kIsWeb || Firebase.apps.isEmpty) return true;
    try {
      final settings = await FirebaseMessaging.instance.requestPermission(
        alert: true,
        badge: true,
        sound: true,
        provisional: false,
      );
      final granted =
          settings.authorizationStatus == AuthorizationStatus.authorized ||
              settings.authorizationStatus == AuthorizationStatus.provisional;
      if (granted) unawaited(_refreshRegistration(settings));
      return granted;
    } catch (error) {
      debugPrint('Notification permission request: ${error.runtimeType}');
      return false;
    }
  }

  Future<void> openNotificationSettings() async {
    if (kIsWeb) return;
    if (defaultTargetPlatform == TargetPlatform.android) {
      await _native<void>('openNotificationSettings');
      return;
    }
    await launchUrl(Uri.parse('app-settings:'));
  }

  Future<T?> _native<T>(String method, [Object? arguments]) async {
    try {
      return await _alerts.invokeMethod<T>(method, arguments);
    } on MissingPluginException {
      return null;
    } on PlatformException catch (error) {
      debugPrint('Provider alerts $method: ${error.code}');
      return null;
    }
  }

  bool _isCurrent(int session, String uid) =>
      _session == session &&
      _uid == uid &&
      FirebaseAuth.instance.currentUser?.uid == uid;

  Future<void> init(String uid, {bool provider = false}) async {
    if (kIsWeb) return;
    // في اختبارات الوحدة لا تُهيَّأ Firebase — تجنّب لمس Messaging.
    if (Firebase.apps.isEmpty) return;
    if (FirebaseAuth.instance.currentUser?.uid != uid) {
      Future<void>.delayed(const Duration(milliseconds: 600), () {
        if (FirebaseAuth.instance.currentUser?.uid == uid) {
          unawaited(init(uid, provider: provider));
        }
      });
      return;
    }
    if (_uid == uid && _provider == provider) {
      unawaited(_refreshRegistration());
      return;
    }
    final session = ++_session;
    _uid = uid;
    _provider = provider;
    _token = null;
    _registered = null;
    _permissionGranted = false;
    _foregroundEvents.clear();
    try {
      final messaging = FirebaseMessaging.instance;

      if (_authSub == null) {
        _authSub = FirebaseAuth.instance.authStateChanges().listen((user) {
          if (_uid != null && user?.uid != _uid) unawaited(clearSession());
        });
        WidgetsBinding.instance.addObserver(this);
        _alerts.setMethodCallHandler(_onNativeCall);
      }
      _foregroundSub ??= FirebaseMessaging.onMessage.listen(_showForeground);
      _openedSub ??= FirebaseMessaging.onMessageOpenedApp.listen(_onOpened);
      await _native<void>('setProviderSession', {
        'uid': uid,
        'provider': provider,
      });
      if (!_isCurrent(session, uid)) return;
      await _drainNativeOpen();
      if (!_isCurrent(session, uid)) return;
      if (!_initialRead) {
        _initialRead = true;
        final initial = await messaging.getInitialMessage();
        if (_isCurrent(session, uid) && initial != null) _onOpened(initial);
      }

      final settings = await messaging.requestPermission(
        alert: true,
        badge: true,
        sound: true,
        provisional: false,
      );
      if (!_isCurrent(session, uid)) return;
      await _tokenSub?.cancel();
      if (!_isCurrent(session, uid)) return;
      _tokenSub = messaging.onTokenRefresh.listen((token) {
        if (token.isEmpty || !_isCurrent(session, uid)) return;
        _token = token;
        unawaited(_registerToken());
      });
      await _refreshRegistration(settings);
    } catch (e, st) {
      debugPrint('FCM init failed: $e\n$st');
    }
  }

  Future<void> _refreshRegistration([NotificationSettings? settings]) async {
    final uid = _uid;
    final session = _session;
    if (uid == null || !_isCurrent(session, uid)) return;
    try {
      final messaging = FirebaseMessaging.instance;
      final status = (settings ?? await messaging.getNotificationSettings())
          .authorizationStatus;
      final overlay = _provider &&
          supportsOverlaySettings &&
          await _native<bool>('canDrawOverlays') == true;
      if (!_isCurrent(session, uid)) return;
      final authorized = status == AuthorizationStatus.authorized ||
          status == AuthorizationStatus.provisional;
      _permissionGranted = authorized || overlay;
      if (!authorized) return;
      if (defaultTargetPlatform == TargetPlatform.iOS) {
        await messaging.setForegroundNotificationPresentationOptions(
          alert: true,
          badge: true,
          sound: true,
        );
      }
      final token = _token ?? await messaging.getToken();
      if (!_isCurrent(session, uid)) return;
      if (token == null || token.isEmpty) {
        debugPrint('FCM getToken returned empty');
        return;
      }
      _token = token;
      await _registerToken();
    } catch (error) {
      debugPrint('FCM registration refresh: ${error.runtimeType}');
    }
  }

  Future<void> _registerToken() {
    final session = _session;
    _tokenWrites = _tokenWrites.then((_) async {
      final uid = _uid;
      final token = _token;
      if (uid == null ||
          token == null ||
          !_permissionGranted ||
          !_isCurrent(session, uid)) {
        return;
      }
      final capabilities = _provider
          ? await _native<Map<Object?, Object?>>('getCapabilities')
          : null;
      if (!_isCurrent(session, uid) || token != _token) return;
      final activityToken = capabilities?['liveActivityToken'];
      final registration = (
        token: token,
        androidOverlay: capabilities?['androidOverlay'] == true,
        activityToken: activityToken is String && activityToken.isNotEmpty
            ? activityToken
            : null,
      );
      if (registration == _registered) return;
      await _users.updateFcm(
        uid,
        registration.token,
        androidOverlay: registration.androidOverlay,
        liveActivityToken: registration.activityToken,
      );
      if (_isCurrent(session, uid)) {
        final firstRegistration = _registered == null;
        _registered = registration;
        if (firstRegistration) await InstallTokenStore.claim(uid);
      }
    }).catchError((Object error) {
      debugPrint('FCM token registration failed: $error');
    });
    return _tokenWrites;
  }

  Future<void> _drainNativeOpen() async {
    final payload = await _native<Map<Object?, Object?>>('takePendingOpen');
    if (payload == null) return;
    if (payload['price'] != null) {
      await _submitNativeQuote(payload);
      return;
    }
    final type = switch (payload['type']) {
      'quote' => 'customerQuote',
      'accepted' => 'customerAccepted',
      _ => 'offer',
    };
    _focusPayload({...payload, 'type': type}, fromTap: true);
  }

  /// السعر المُدخل من شاشة الطلب على شاشة القفل؛ عند تعذّره يُفتح الطلب للمحاولة يدوياً.
  Future<void> _submitNativeQuote(Map<Object?, Object?> payload) async {
    final uid = _uid;
    final jobId = _id(payload['jobId']);
    final offerId = _id(payload['offerId']);
    final price = double.tryParse('${payload['price']}');
    final jobs = this.jobs;
    final dispatch = this.dispatch;
    if (!_isForSession(payload) ||
        uid == null ||
        jobId == null ||
        offerId == null ||
        jobs == null ||
        dispatch == null) {
      return;
    }
    String? problem = AppConstants.serviceAmountError(price);
    if (problem == null) {
      try {
        final offer = await jobs.getPendingOfferById(offerId);
        final me = await _users.get(uid);
        if (offer == null || me == null || offer.technicianId != uid) {
          problem = 'لم يعد هذا الطلب متاحاً لك.';
        } else {
          final ok = await dispatch.acceptOffer(
            offerId: offer.id,
            technicianId: uid,
            technicianName: me.name,
            initialPrice: price!,
            partCondition: offer.partCondition,
            deliveryType: me.isWorkshop ? 'delivery' : '',
          );
          if (!ok) problem = 'فاتك الطلب أو انتهت المهلة.';
        }
      } catch (e) {
        debugPrint('Native quote failed: $e');
        problem = 'تعذّر إرسال العرض. حاول مجدداً.';
      }
    }
    if (_uid != uid) return;
    final messenger = messengerKey?.currentState;
    if (problem == null) {
      unawaited(AppSoundService.playOfferPenguin());
      if (messenger != null) {
        AppSnackBar.showOnMessenger(messenger, 'تم إرسال عرضك للعميل');
      }
      focusJobId.value = jobId;
      return;
    }
    if (messenger != null) AppSnackBar.showOnMessenger(messenger, problem);
    if (problem == 'لم يعد هذا الطلب متاحاً لك.' ||
        problem == 'فاتك الطلب أو انتهت المهلة.') {
      return;
    }
    focusRequest(type: 'offer', jobId: jobId, offerId: offerId, fromTap: true);
  }

  Future<void> _onNativeCall(MethodCall call) async {
    switch (call.method) {
      case 'capabilitiesChanged':
        await _registerToken();
      case 'openOffer':
        await _drainNativeOpen();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _uid != null) {
      unawaited(_drainNativeOpen());
      unawaited(_refreshRegistration());
    }
  }

  void focusRequest({
    required String type,
    required String jobId,
    String? offerId,
    bool fromTap = true,
  }) {
    if ((type != 'offer' && type != 'customerQuote') || _id(jobId) == null) {
      return;
    }
    requestFocus.value =
        (type: type, jobId: jobId, offerId: _id(offerId), fromTap: fromTap);
  }

  bool _isForSession(Map<Object?, Object?> data) {
    return _uid != null &&
        (data['recipientUid'] == null || data['recipientUid'] == _uid);
  }

  static String? _id(Object? value) {
    if (value is! String ||
        value.isEmpty ||
        value.length > 512 ||
        value == '.' ||
        value == '..' ||
        value.contains('/')) {
      return null;
    }
    return value;
  }

  void _focusPayload(Map<Object?, Object?> data, {required bool fromTap}) {
    if (!_isForSession(data)) return;
    final jobId = _id(data['jobId']);
    if (jobId == null) return;
    final type = data['type'];
    if (type is String &&
        ((type == 'offer' && _provider) ||
            (type == 'customerQuote' && !_provider))) {
      focusRequest(
          type: type,
          jobId: jobId,
          offerId: _id(data['offerId']),
          fromTap: fromTap);
    } else if (type != 'offer' && type != 'customerQuote') {
      focusJobId.value = jobId;
    }
  }

  void _presentRequest(Map<Object?, Object?> data) {
    if (!_isForSession(data)) return;
    final id = _id(data['offerId']) ?? _id(data['jobId']);
    if (id == null || !_foregroundEvents.add('${data['type']}:$id')) return;
    if (_foregroundEvents.length > 128) {
      _foregroundEvents.remove(_foregroundEvents.first);
    }

    // iOS uses the alert's bundled sound. Android rings natively for 3s; playing
    // here as well cuts that loop after the 0.6s clip.
    final playSound = defaultTargetPlatform != TargetPlatform.iOS &&
        defaultTargetPlatform != TargetPlatform.android;
    if (data['type'] == 'offer' && _provider) {
      if (playSound) unawaited(AppSoundService.playOfferPenguin());
      // Android already shows the native request screen; opening the in-app
      // overlay too makes a second card that only says "طلب جديد".
      if (defaultTargetPlatform != TargetPlatform.android) {
        _focusPayload(data, fromTap: false);
      }
    } else if (data['type'] == 'customerQuote' && !_provider) {
      if (playSound) unawaited(AppSoundService.playAcceptClient());
      final messenger = messengerKey?.currentState;
      if (messenger == null) return;
      AppSnackBar.showOnMessenger(
        messenger,
        'وصل عرض جديد على طلبك',
        action: SnackBarAction(
          label: 'عرض العروض',
          onPressed: () => _focusPayload(data, fromTap: true),
        ),
      );
    }
  }

  void _showForeground(RemoteMessage message) {
    final data = message.data;
    if (!_isForSession(data)) return;
    if (data['type'] == 'offer' || data['type'] == 'customerQuote') {
      _presentRequest(data);
      return;
    }

    final jobId = _id(data['jobId']);
    final title = message.notification?.title?.trim();
    final body = message.notification?.body?.trim();
    final text = [
      if (title != null && title.isNotEmpty) title,
      if (body != null && body.isNotEmpty) body,
    ].join('\n');
    if (text.isEmpty) return;

    // Android shows acceptance on the native screen; this path is iOS in the foreground.
    if (data['type'] == 'customerAccepted' && _provider) {
      unawaited(AppSoundService.playAcceptClient());
      if (jobId != null) focusJobId.value = jobId;
    }

    final messenger = messengerKey?.currentState;
    if (messenger == null) return;
    AppSnackBar.showOnMessenger(
      messenger,
      text,
      action: SnackBarAction(
        label: 'عرض',
        onPressed: () => _onOpened(message),
      ),
    );
  }

  void _onOpened(RemoteMessage message) {
    _focusPayload(message.data, fromTap: true);
  }

  Future<void> clearSession() async {
    if (kIsWeb || _uid == null) return;
    ++_session;
    _uid = null;
    _token = null;
    _registered = null;
    _permissionGranted = false;
    _foregroundEvents.clear();
    requestFocus.value = null;
    focusJobId.value = null;
    final tokenSub = _tokenSub;
    _tokenSub = null;
    await _native<void>('setProviderSession');
    await tokenSub?.cancel();
  }

  Future<void> dispose() async {
    await clearSession();
    WidgetsBinding.instance.removeObserver(this);
    if (!kIsWeb) _alerts.setMethodCallHandler(null);
    await _authSub?.cancel();
    await _foregroundSub?.cancel();
    await _openedSub?.cancel();
  }
}
