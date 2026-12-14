import 'dart:async';

import 'package:barrr/core/app_scope.dart';
import 'package:barrr/features/customer/customer_search_wait.dart';
import 'package:barrr/features/customer/job_status_panel.dart';
import 'package:barrr/features/jobs/job_detail_screen.dart';
import 'package:barrr/models/app_user.dart';
import 'package:barrr/models/job.dart';
import 'package:barrr/models/job_offer.dart';
import 'package:barrr/services/auth_service.dart';
import 'package:barrr/services/dispatch_service.dart';
import 'package:barrr/services/fcm_service.dart';
import 'package:barrr/services/job_repository.dart';
import 'package:barrr/services/location_service.dart';
import 'package:barrr/services/settings_repository.dart';
import 'package:barrr/services/user_repository.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _customer = AppUser(
  id: 'customer',
  role: UserRole.customer,
  name: 'Customer',
  phone: '',
);

Job _job({
  String id = 'job',
  required String service,
  required JobStatus status,
  required DateTime createdAt,
}) =>
    Job(
      id: id,
      customerId: _customer.id,
      serviceId: service,
      status: status,
      approxLocation: const GeoPoint(30, 47),
      createdAt: createdAt,
    );

class _Jobs extends JobRepository {
  final quotes = StreamController<List<JobOffer>>.broadcast();
  final liveJob = StreamController<Job?>.broadcast();

  @override
  Stream<List<JobOffer>> watchJobQuotes(String jobId) => quotes.stream;

  @override
  Stream<Job?> watchJob(String jobId) => liveJob.stream;

  Future<void> dispose() async {
    await quotes.close();
    await liveJob.close();
  }
}

Widget _app(_Jobs jobs, Widget home) {
  final users = UserRepository();
  return AppScope(
    auth: AuthService(),
    users: users,
    jobs: jobs,
    dispatch: DispatchService(jobs),
    location: LocationService(),
    fcm: FcmService(users),
    settings: SettingsRepository(),
    child: MaterialApp(home: home),
  );
}

Widget _panel(Job job, _Jobs jobs, {required bool fullscreen}) => _app(
      jobs,
      Scaffold(
        body: CustomerJobPanel(job: job, me: _customer, fullscreen: fullscreen),
      ),
    );

void main() {
  testWidgets('map panel changes copy at 3 minutes without an offer event',
      (tester) async {
    final jobs = _Jobs();
    addTearDown(jobs.dispose);
    final job = _job(
      service: 'technician',
      status: JobStatus.offerPending,
      createdAt: DateTime.now(),
    );
    await tester.pumpWidget(_panel(job, jobs, fullscreen: false));
    jobs.quotes.add([]);
    await tester.pump();

    await tester.pump(const Duration(minutes: 2, seconds: 59));
    expect(find.text(providerSearchTitle(job)), findsWidgets);
    expect(find.text(noOffersYet), findsNothing);

    await tester.pump(const Duration(seconds: 1));
    expect(find.text(noOffersYet), findsOneWidget);
    expect(find.text(providerSearchTitle(job)), findsNothing);
  });

  testWidgets(
      'order details stops spinning at 3 minutes and clears missing jobs',
      (tester) async {
    final jobs = _Jobs();
    addTearDown(jobs.dispose);
    final job = _job(
      service: 'parts',
      status: JobStatus.dispatching,
      createdAt: DateTime.now(),
    );
    await tester.pumpWidget(_app(
      jobs,
      Scaffold(body: Builder(builder: (context) {
        return TextButton(
          onPressed: () => openJobDetail(context, job, _customer),
          child: const Text('Open order'),
        );
      })),
    ));
    await tester.tap(find.text('Open order'));
    await tester.pump();
    jobs.liveJob.add(job);
    await tester.pump(const Duration(milliseconds: 400));

    await tester.pump(const Duration(minutes: 2, seconds: 59));
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.text('لم يصل عرض بعد'), findsNothing);

    await tester.pump(const Duration(seconds: 1));
    expect(find.text('لم يصل عرض بعد'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text(providerSearchTitle(job)), findsNothing);

    jobs.liveJob.add(null);
    await tester.pump();
    expect(find.text('لم يعد هذا الطلب متاحاً.'), findsOneWidget);
    expect(find.text('لم يصل عرض بعد'), findsNothing);
  });

  for (final service in ['parts', 'technician']) {
    testWidgets('$service has no search messaging when comparing or cancelled',
        (tester) async {
      final jobs = _Jobs();
      addTearDown(jobs.dispose);
      final createdAt = DateTime.now();
      final pending = _job(
        service: service,
        status: JobStatus.offerPending,
        createdAt: createdAt,
      );
      await tester.pumpWidget(_panel(pending, jobs, fullscreen: true));
      expect(find.text(providerSearchTitle(pending)), findsWidgets);

      final comparing = _job(
        service: service,
        status: JobStatus.comparing,
        createdAt: createdAt,
      );
      await tester.pumpWidget(_panel(comparing, jobs, fullscreen: true));
      jobs.quotes.add([]);
      await tester.pump(const Duration(minutes: 3));
      expect(find.text('لا توجد عروض متاحة.'), findsOneWidget);
      expect(find.text(providerSearchTitle(pending)), findsNothing);
      expect(find.text(noOffersYet), findsNothing);

      final cancelled = _job(
        service: service,
        status: JobStatus.cancelled,
        createdAt: createdAt,
      );
      await tester.pumpWidget(_panel(cancelled, jobs, fullscreen: true));
      expect(find.text('تم إلغاء الطلب'), findsOneWidget);
      expect(find.text(providerSearchTitle(pending)), findsNothing);
      expect(find.text(noOffersYet), findsNothing);
    });
  }
}
