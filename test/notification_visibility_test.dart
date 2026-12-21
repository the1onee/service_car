import 'package:flutter_test/flutter_test.dart';
import 'package:barrr/services/fcm_service.dart';
import 'package:barrr/services/notifications_repository.dart';
import 'package:barrr/services/user_repository.dart';

void main() {
  final now = DateTime.utc(2026, 6, 1);

  test(
      'request focus keeps exact job and offer IDs and the source of the action',
      () {
    final service = FcmService(UserRepository());
    service.focusRequest(
        type: 'offer', jobId: 'job-1', offerId: 'offer-3', fromTap: false);
    expect(service.requestFocus.value, (
      type: 'offer',
      jobId: 'job-1',
      offerId: 'offer-3',
      fromTap: false,
    ));

    service.focusRequest(
        type: 'customerQuote', jobId: 'job-2', offerId: 'offer-4');
    expect(service.requestFocus.value, (
      type: 'customerQuote',
      jobId: 'job-2',
      offerId: 'offer-4',
      fromTap: true,
    ));
  });

  test('request focus rejects invalid document paths and unrelated event types',
      () {
    final service = FcmService(UserRepository());
    service.focusRequest(type: 'offer', jobId: '../job');
    service.focusRequest(type: 'wallet', jobId: 'job-1');
    expect(service.requestFocus.value, isNull);
  });

  test('admin inbox stays after the one-day system window', () {
    expect(
      isInboxNotificationVisible(
        type: 'admin',
        jobId: null,
        createdAt: now.subtract(const Duration(days: 3)),
        now: now,
        jobClosed: false,
      ),
      isTrue,
    );
    expect(
      isInboxNotificationVisible(
        type: 'system',
        jobId: null,
        createdAt: now.subtract(const Duration(days: 3)),
        now: now,
        jobClosed: false,
      ),
      isFalse,
    );
  });

  test('admin inbox is hidden after 30 days', () {
    expect(
      isInboxNotificationVisible(
        type: 'admin',
        jobId: '',
        createdAt: now.subtract(const Duration(days: 31)),
        now: now,
        jobClosed: false,
      ),
      isFalse,
    );
  });
}
