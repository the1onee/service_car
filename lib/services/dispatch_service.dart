import 'package:firebase_auth/firebase_auth.dart';
import 'package:http/http.dart' as http;
import 'package:barrr/core/api_config.dart';
import 'package:barrr/models/job_offer.dart';
import 'package:barrr/services/job_repository.dart';

/// القبول من التطبيق. التوزيع يُشغَّل على السيرفر (مراقبات أو API).
class DispatchService {
  DispatchService(this._jobs);

  final JobRepository _jobs;

  /// يطلب من السيرفر توزيع الطلب فوراً عبر `/api/jobs/:id/dispatch`.
  /// عند فشل الـ API يلمس الطلب في Firestore لإيقاظ المراقبات.
  Future<void> dispatch(String jobId) async {
    final id = jobId.trim();
    if (id.isEmpty) return;
    final user = FirebaseAuth.instance.currentUser;
    if (user != null) {
      try {
        final token = await user.getIdToken();
        if (token != null && token.isNotEmpty) {
          final res = await http
              .post(
                ApiConfig.uri('/api/jobs/$id/dispatch'),
                headers: {
                  'Authorization': 'Bearer $token',
                  'Content-Type': 'application/json',
                },
              )
              .timeout(const Duration(seconds: 20));
          if (res.statusCode >= 200 && res.statusCode < 300) return;
        }
      } catch (_) {}
    }
    await _jobs.dispatch(id);
  }

  Future<bool> acceptOffer({
    required String offerId,
    required String technicianId,
    required String technicianName,
    required double initialPrice,
    String partCondition = '',
    int warrantyDays = 0,
    String warrantyNote = '',
    String deliveryType = '',
    String vendorNote = '',
  }) {
    return _jobs.acceptOffer(
      offerId: offerId,
      technicianId: technicianId,
      technicianName: technicianName,
      initialPrice: initialPrice,
      partCondition: partCondition,
      warrantyDays: warrantyDays,
      warrantyNote: warrantyNote,
      deliveryType: deliveryType,
      vendorNote: vendorNote,
    );
  }

  Future<void> onWindowExpired(String jobId) => _jobs.onWindowExpired(jobId);

  Future<bool> selectOffer({
    required String jobId,
    required JobOffer offer,
  }) {
    return _jobs.customerSelectOffer(jobId, offer);
  }
}
