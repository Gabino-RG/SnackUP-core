export 'reset_location_stub.dart'
    if (dart.library.js_interop) 'reset_location_web.dart';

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
