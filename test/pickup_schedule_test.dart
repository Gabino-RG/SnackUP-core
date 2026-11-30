import 'package:flutter_test/flutter_test.dart';
import 'package:snackup/features/user/pickup_schedule.dart';

void main() {
  final evening = DateTime(2026, 11, 29, 19, 44, 20);

  test('accepts a future pickup on the selected day', () {
    expect(
      pickupTimeToday(evening, hour: 20, minute: 15),
      DateTime(2026, 11, 29, 20, 15),
    );
  });

  test('rejects a past hour and the current minute', () {
    expect(pickupTimeToday(evening, hour: 8, minute: 13), isNull);
    expect(pickupTimeToday(evening, hour: 19, minute: 44), isNull);
    expect(
      pickupTimeToday(DateTime(2026, 11, 29, 19, 44), hour: 19, minute: 44),
      isNull,
    );
  });

  test('rechecks expiry while the catalog is being consulted', () {
    final pickup = pickupTimeToday(evening, hour: 19, minute: 45)!;
    expect(isFuturePickupToday(pickup, evening), isTrue);
    expect(
      isFuturePickupToday(pickup, DateTime(2026, 11, 29, 19, 45, 1)),
      isFalse,
    );
  });

  test('a selected pickup is never silently moved after midnight', () {
    final pickup = DateTime(2026, 11, 29, 23, 59);
    expect(isFuturePickupToday(pickup, DateTime(2026, 11, 30, 0, 1)), isFalse);
    expect(isFuturePickupToday(DateTime(2026, 11, 30, 20), evening), isFalse);
  });

  test('the suggestion stays today near midnight or leaves ASAP available', () {
    expect(
      suggestedPickupToday(DateTime(2026, 11, 29, 23, 40)),
      DateTime(2026, 11, 29, 23, 59),
    );
    expect(suggestedPickupToday(DateTime(2026, 11, 29, 23, 59)), isNull);
    expect(suggestedPickupToday(DateTime(2026, 12, 31, 23, 59, 40)), isNull);
  });

  test('invalid clock values cannot overflow into another day', () {
    expect(pickupTimeToday(evening, hour: 24, minute: 0), isNull);
    expect(pickupTimeToday(evening, hour: 20, minute: 60), isNull);
    expect(pickupTimeToday(evening, hour: -1, minute: 0), isNull);
  });
}
