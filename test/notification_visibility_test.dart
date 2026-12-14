import 'package:flutter_test/flutter_test.dart';
import 'package:barrr/services/notifications_repository.dart';

void main() {
  final now = DateTime.utc(2026, 6, 1);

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
