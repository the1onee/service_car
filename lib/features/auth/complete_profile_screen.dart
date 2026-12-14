import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';
import 'package:barrr/core/app_brand.dart';
import 'package:barrr/core/app_scope.dart';
import 'package:barrr/core/app_snackbar.dart';
import 'package:barrr/core/phone.dart';
import 'package:barrr/core/theme.dart';
import 'package:barrr/core/user_error.dart';
import 'package:barrr/features/shared/address_map_picker.dart';
import 'package:barrr/models/app_user.dart';

/// إكمال الاسم والعنوان بعد التسجيل/الدخول — مرة واحدة حتى تكتمل البيانات.
class CompleteProfileScreen extends StatefulWidget {
  const CompleteProfileScreen({super.key, required this.profile});

  final AppUser profile;

  @override
  State<CompleteProfileScreen> createState() => _CompleteProfileScreenState();
}

class _CompleteProfileScreenState extends State<CompleteProfileScreen> {
  late final TextEditingController _name;
  LatLng? _geo;
  String _address = '';
  var _saving = false;

  bool get _needsAddress => !widget.profile.usesLiveLocation;

  @override
  void initState() {
    super.initState();
    final me = widget.profile;
    final seedName = me.hasRealName ? me.name.trim() : '';
    _name = TextEditingController(text: seedName);
    _address = me.address.trim();
    if (me.geo != null) {
      _geo = LatLng(me.geo!.latitude, me.geo!.longitude);
    }
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  String get _addressPickerTitle {
    return switch (widget.profile.role) {
      UserRole.workshop ||
      UserRole.oilWorkshop ||
      UserRole.paintShop =>
        'تحديد عنوان الورشة',
      _ => 'تحديد عنوانك',
    };
  }

  bool get _nameValid {
    final n = _name.text.trim();
    if (n.length < 2) return false;
    return !nameLooksLikePhoneNumber(n, phone: widget.profile.phone);
  }

  bool get _addressValid => _address.trim().isNotEmpty && _geo != null;

  bool get _canSubmit =>
      !_saving && _nameValid && (!_needsAddress || _addressValid);

  Future<void> _pickAddress() async {
    final picked = await pickAddressOnMap(
      context,
      initial: _geo,
      title: _addressPickerTitle,
      requireInZone: widget.profile.role != UserRole.workshop,
    );
    if (picked == null || !mounted) return;
    setState(() {
      _geo = picked.latLng;
      _address = picked.label.isNotEmpty
          ? picked.label
          : '${picked.latLng.latitude.toStringAsFixed(5)}, '
              '${picked.latLng.longitude.toStringAsFixed(5)}';
    });
  }

  Future<void> _submit() async {
    if (!_canSubmit) return;
    final name = _name.text.trim();
    if (nameLooksLikePhoneNumber(name, phone: widget.profile.phone)) {
      AppSnackBar.showError(context, 'أدخل اسمك الحقيقي وليس رقم الهاتف');
      return;
    }
    if (_needsAddress) {
      final geo = _geo;
      if (geo == null || _address.trim().isEmpty) {
        AppSnackBar.showError(context, 'حدد عنوانك على الخريطة');
        return;
      }
    }

    setState(() => _saving = true);
    try {
      final scope = AppScope.of(context);
      final uid = widget.profile.id;
      await scope.users.updateProfile(uid, name: name);
      if (_needsAddress) {
        final geo = _geo!;
        await scope.users.setAddressAndGeo(
          uid,
          address: _address.trim(),
          geo: GeoPoint(geo.latitude, geo.longitude),
        );
      }
      final authUser = FirebaseAuth.instance.currentUser;
      if (authUser != null) {
        try {
          await authUser.updateDisplayName(name);
        } catch (_) {}
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      AppSnackBar.showError(
        context,
        userFacingError(e, prefix: 'تعذر حفظ البيانات.'),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: DecoratedBox(
        decoration: const BoxDecoration(gradient: AppTheme.brandGradient),
        child: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
                child: Text(
                  AppBrand.appName,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                  child: Material(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(20),
                    clipBehavior: Clip.antiAlias,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(18, 20, 18, 16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const Text(
                            'أكمل بيانات حسابك',
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            _needsAddress
                                ? 'أدخل اسمك الحقيقي وحدد عنوانك للمتابعة. تظهر هذه الخطوة مرة واحدة فقط.'
                                : 'أدخل اسمك الحقيقي للمتابعة. موقعك يُؤخذ تلقائياً عند تفعيل الاستقبال.',
                            style: const TextStyle(
                              fontSize: 13,
                              height: 1.45,
                              color: AppColors.inkSoft,
                            ),
                          ),
                          const SizedBox(height: 20),
                          const Text(
                            'الاسم',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: AppColors.inkSoft,
                            ),
                          ),
                          const SizedBox(height: 8),
                          TextField(
                            controller: _name,
                            textInputAction: TextInputAction.next,
                            onChanged: (_) => setState(() {}),
                            decoration: InputDecoration(
                              hintText: 'مثال: أحمد محمد',
                              filled: true,
                              fillColor: AppColors.recessed,
                              prefixIcon: const Icon(Icons.person_outline),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide: BorderSide.none,
                              ),
                            ),
                          ),
                          if (_needsAddress) ...[
                            const SizedBox(height: 18),
                            const Text(
                              'العنوان',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: AppColors.inkSoft,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Material(
                              color: AppColors.recessed,
                              borderRadius: BorderRadius.circular(12),
                              child: InkWell(
                                onTap: _saving ? null : _pickAddress,
                                borderRadius: BorderRadius.circular(12),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 14,
                                  ),
                                  child: Row(
                                    children: [
                                      const Icon(
                                        Icons.location_on_outlined,
                                        color: AppColors.amberDeep,
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: Text(
                                          _addressValid
                                              ? _address
                                              : 'اضغط لتحديد العنوان على الخريطة',
                                          style: TextStyle(
                                            fontSize: 14,
                                            fontWeight: _addressValid
                                                ? FontWeight.w600
                                                : FontWeight.w500,
                                            color: _addressValid
                                                ? AppColors.ink
                                                : AppColors.inkSoft,
                                          ),
                                        ),
                                      ),
                                      const Icon(
                                        Icons.chevron_left,
                                        color: AppColors.inkSoft,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ],
                          const Spacer(),
                          SizedBox(
                            height: 48,
                            child: FilledButton(
                              onPressed: _canSubmit ? _submit : null,
                              child: _saving
                                  ? const SizedBox(
                                      width: 22,
                                      height: 22,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2.5,
                                        color: Colors.white,
                                      ),
                                    )
                                  : const Text('متابعة'),
                            ),
                          ),
                        ],
                      ),
                    ),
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
