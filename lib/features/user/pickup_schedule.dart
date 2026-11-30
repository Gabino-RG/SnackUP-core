/// A pickup time stays attached to the day on which it was selected.
/// Passing midnight must never silently move it to the following day.
bool isFuturePickupToday(DateTime pickup, DateTime now) =>
    pickup.year == now.year &&
    pickup.month == now.month &&
    pickup.day == now.day &&
    pickup.isAfter(now);

DateTime? pickupTimeToday(
  DateTime now, {
  required int hour,
  required int minute,
}) {
  if (hour < 0 || hour > 23 || minute < 0 || minute > 59) return null;
  final pickup = DateTime(now.year, now.month, now.day, hour, minute);
  return isFuturePickupToday(pickup, now) ? pickup : null;
}

/// Suggests a future minute today, or null when only ASAP remains available.
DateTime? suggestedPickupToday(DateTime now) {
  final inThirtyMinutes = DateTime(
    now.year,
    now.month,
    now.day,
    now.hour,
    now.minute,
  ).add(const Duration(minutes: 30));
  if (isFuturePickupToday(inThirtyMinutes, now)) return inThirtyMinutes;
  final lastMinute = DateTime(now.year, now.month, now.day, 23, 59);
  return isFuturePickupToday(lastMinute, now) ? lastMinute : null;
}
