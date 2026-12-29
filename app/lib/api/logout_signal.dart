import 'logout_signal_stub.dart'
    if (dart.library.js_interop) 'logout_signal_web.dart'
    as platform;

/// One channel per API and staff portal. No credentials or user data cross tabs.
class LogoutSignal {
  const LogoutSignal(this.events, this.publish);

  factory LogoutSignal.browser(String scope) {
    final (events, publish) = platform.connect('snackup.staff.logout.$scope');
    return LogoutSignal(events, publish);
  }

  final Stream<void> events;
  final void Function() publish;
}
