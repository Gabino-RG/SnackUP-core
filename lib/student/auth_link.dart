export 'auth_link_stub.dart' if (dart.library.js_interop) 'auth_link_web.dart';

/// Null means ordinary navigation; empty means an invalid recovery link.
String? resetTokenFromLocation(Uri location) {
  final fragment = Uri.tryParse(location.fragment);
  if (fragment == null ||
      fragment.path != '/reset-password' ||
      fragment.hasScheme ||
      fragment.hasAuthority) {
    return null;
  }
  try {
    final tokens = fragment.queryParametersAll['token'];
    if (tokens == null || tokens.length != 1) return '';
    final token = tokens.single;
    return token.length >= 20 && token.length <= 256 ? token : '';
  } on FormatException {
    return '';
  }
}
