import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:barrr/core/app_brand.dart';
import 'package:barrr/core/app_scope.dart';
import 'package:barrr/core/theme.dart';
import 'package:barrr/services/fcm_service.dart';

/// يمنع دخول التطبيق حتى تُفعَّل إشعارات النظام.
class NotificationGate extends StatefulWidget {
  const NotificationGate({super.key, required this.child});

  final Widget child;

  @override
  State<NotificationGate> createState() => _NotificationGateState();
}

class _NotificationGateState extends State<NotificationGate>
    with WidgetsBindingObserver {
  /// آخر نتيجة معروفة؛ تمنع وميض شاشة التفعيل عند إعادة بناء الصفحة الرئيسية.
  static bool? _known;

  bool? _allowed = (kIsWeb || Firebase.apps.isEmpty) ? true : _known;
  var _busy = false;

  FcmService get _fcm => AppScope.of(context).fcm;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (_allowed != true) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _refresh());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _allowed != true) _refresh();
  }

  Future<void> _refresh() async {
    final allowed = await _fcm.notificationsEnabled();
    _known = allowed;
    if (!mounted) return;
    setState(() => _allowed = allowed);
  }

  Future<void> _enable() async {
    if (_busy) return;
    setState(() => _busy = true);
    final granted = await _fcm.requestNotifications();
    if (!mounted) return;
    if (!granted) await _fcm.openNotificationSettings();
    await _refresh();
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    if (_allowed == true) return widget.child;
    if (_allowed == null) {
      return const ColoredBox(color: AppColors.canvas, child: SizedBox.expand());
    }
    return Scaffold(
      body: DecoratedBox(
        decoration: const BoxDecoration(gradient: AppTheme.brandGradient),
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 32, 24, 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  AppBrand.appName,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const Spacer(),
                const Icon(Icons.notifications_active_rounded,
                    size: 72, color: Colors.white),
                const SizedBox(height: 20),
                const Text(
                  'فعّل الإشعارات للمتابعة',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 12),
                const Text(
                  'بدون إشعارات لا يصلك تنبيه الطلب. يجب تفعيلها لفتح التطبيق.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.white70, height: 1.5, fontSize: 15),
                ),
                const Spacer(),
                FilledButton(
                  onPressed: _busy ? null : _enable,
                  style: FilledButton.styleFrom(
                    backgroundColor: Colors.white,
                    foregroundColor: AppColors.slate,
                    minimumSize: const Size.fromHeight(52),
                  ),
                  child: _busy
                      ? const SizedBox(
                          width: 22,
                          height: 22,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text('تفعيل الإشعارات'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
