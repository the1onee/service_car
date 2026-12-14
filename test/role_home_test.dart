import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:barrr/features/shell/role_home.dart';
import 'package:barrr/models/app_user.dart';

import 'support/test_app_scope.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  AppUser user(UserRole role) => AppUser(
        id: 'uid-${role.name}',
        role: role,
        name: 'مستخدم',
        phone: '7700000000',
      );

  Future<TestSession> pumpRole(WidgetTester tester, UserRole role) async {
    final profile = user(role);
    final session = TestSession(initialUid: profile.id, profile: profile);
    addTearDown(session.dispose);
    await tester.pumpWidget(
      session.wrap(
        RoleHome(profile: profile, homeBuilder: stubRoleHome),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    return session;
  }

  test('roleHomeKeyFor maps every role', () {
    expect(roleHomeKeyFor(user(UserRole.admin)), 'home-admin');
    expect(roleHomeKeyFor(user(UserRole.oilWorkshop)), 'home-oil-workshop');
    expect(roleHomeKeyFor(user(UserRole.paintShop)), 'home-paint-shop');
    expect(roleHomeKeyFor(user(UserRole.workshop)), 'home-workshop');
    expect(roleHomeKeyFor(user(UserRole.technician)), 'home-technician');
    expect(roleHomeKeyFor(user(UserRole.customer)), 'home-customer');
  });

  testWidgets('admin home key', (tester) async {
    final session = await pumpRole(tester, UserRole.admin);
    expect(find.byKey(const ValueKey('home-admin')), findsOneWidget);
    expect(find.text('stub-home-admin'), findsOneWidget);
    expect(session.users.providerReadyUids, isEmpty);
  });

  testWidgets('customer home key', (tester) async {
    final session = await pumpRole(tester, UserRole.customer);
    expect(find.byKey(const ValueKey('home-customer')), findsOneWidget);
    expect(session.users.providerReadyUids, isEmpty);
  });

  testWidgets('technician home key', (tester) async {
    final session = await pumpRole(tester, UserRole.technician);
    expect(find.byKey(const ValueKey('home-technician')), findsOneWidget);
    expect(session.users.providerReadyUids, isEmpty);
  });

  testWidgets('workshop home key', (tester) async {
    final session = await pumpRole(tester, UserRole.workshop);
    expect(find.byKey(const ValueKey('home-workshop')), findsOneWidget);
    expect(session.users.providerReadyUids, ['uid-workshop']);
  });

  testWidgets('oil workshop home key', (tester) async {
    final session = await pumpRole(tester, UserRole.oilWorkshop);
    expect(find.byKey(const ValueKey('home-oil-workshop')), findsOneWidget);
    expect(session.users.providerReadyUids, ['uid-oilWorkshop']);
  });

  testWidgets('paint shop home key', (tester) async {
    final session = await pumpRole(tester, UserRole.paintShop);
    expect(find.byKey(const ValueKey('home-paint-shop')), findsOneWidget);
    expect(session.users.providerReadyUids, ['uid-paintShop']);
  });
}
