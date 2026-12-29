import 'logout_signal_stub.dart'
    if (dart.library.js_interop) 'logout_signal_web.dart'
    as platform;

/// No account data is shared. Only the originating tab revokes the session.
class StudentLogoutSignal {
  const StudentLogoutSignal(
    this.events,
    this.publish,
    this.pending,
    this.setPending,
  );

  factory StudentLogoutSignal.browser(String api) {
    final key =
        'snackup.student.logout.${Uri.tryParse(api)?.path ?? '/api/v1'}';
    final (events, publish) = platform.connect(key);
    final pendingKey = '$key.pending';
    return StudentLogoutSignal(
      events,
      publish,
      () => platform.pending(pendingKey),
      (value) => platform.setPending(pendingKey, value),
    );
  }

  final Stream<void> events;
  final void Function() publish;
  final bool Function() pending;
  final void Function(bool) setPending;
}
