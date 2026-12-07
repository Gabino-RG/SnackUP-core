import 'dart:js_interop';

@JS('window.location.assign')
external void _assignLocation(JSString url);

void beginExternalLogin(Uri uri) => _assignLocation(uri.toString().toJS);
