import 'package:binlink_mobile/features/household/providers/household_provider.dart';
import 'package:binlink_mobile/shared/components/refresh_action.dart';
import 'package:binlink_mobile/shared/components/slide_to_confirm.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('household live updates', () {
    late HouseholdProvider p;
    setUp(() {
      p = HouseholdProvider()
        ..bookingsForTest = [
          {'id': 'b1', 'status': 'SEARCHING', 'paymentStatus': 'UNPAID'},
        ];
    });
    tearDown(() => p.dispose());

    test('every step shows without the tracking screen open', () {
      p.liveEventForTest('booking:accepted', {'bookingId': 'b1', 'collector': {'id': 'c1', 'fullName': 'Kofi'}});
      expect(p.activeBooking!['status'], 'ACCEPTED');
      expect(p.activeBooking!['collector']['fullName'], 'Kofi');
      for (final s in ['ON_THE_WAY', 'ARRIVED', 'COLLECTED']) {
        p.liveEventForTest('booking:status', {'bookingId': 'b1', 'status': s});
        expect(p.activeBooking!['status'], s);
      }
      p.liveEventForTest('booking:paid', {'bookingId': 'b1'});
      expect(p.bookingById('b1')!['paymentStatus'], 'PAID');
    });

    test('closing the tracking screen keeps live updates on', () {
      p.listenToBooking('b1');
      p.stopListening('b1');
      p.liveEventForTest('booking:status', {'bookingId': 'b1', 'status': 'ARRIVED'});
      expect(p.activeBooking!['status'], 'ARRIVED');
    });

    test('an acceptance is announced once, live or found by the backup check', () async {
      final seen = <String>[];
      p.onBookingAccepted.listen((b) => seen.add(b['id'] as String));
      p.bookingsForTest = [{'id': 'b1', 'status': 'ON_THE_WAY'}];
      p.liveEventForTest('booking:accepted', {'bookingId': 'b1'});
      await Future<void>.delayed(Duration.zero);
      expect(seen, ['b1']);
    });

    test('events for another booking change nothing', () {
      p.liveEventForTest('booking:status', {'bookingId': 'other', 'status': 'CANCELLED'});
      expect(p.activeBooking!['status'], 'SEARCHING');
    });
  });

  testWidgets('a new pickup step gets a slider that can be moved', (tester) async {
    var confirmed = <String>[];
    Widget page(String step) => MaterialApp(
          home: Scaffold(
            body: SlideToConfirm(
              key: ValueKey(step),
              label: step,
              icon: Icons.check,
              onConfirmed: () async {
                confirmed.add(step);
                return true;
              },
            ),
          ),
        );
    for (final step in ['arrived', 'collected']) {
      await tester.pumpWidget(page(step));
      await tester.dragFrom(tester.getTopLeft(find.byType(SlideToConfirm)) + const Offset(30, 28), const Offset(900, 0));
      await tester.pump(const Duration(seconds: 1));
    }
    expect(confirmed, ['arrived', 'collected']);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('refresh button reports success and failure', (tester) async {
    var ok = true;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: RefreshAction(onRefresh: () async => ok, color: Colors.black)),
    ));
    await tester.tap(find.byTooltip('Refresh'));
    await tester.pumpAndSettle();
    expect(find.text('Up to date'), findsOneWidget);
    ok = false;
    await tester.tap(find.byTooltip('Refresh'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Could not refresh'), findsOneWidget);
  });
}
