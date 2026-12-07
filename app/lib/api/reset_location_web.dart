import 'dart:async';
import 'dart:js_interop';

@JS('history.replaceState')
external void _replaceState(JSAny? state, JSString title, JSString url);

@JS('window.addEventListener')
external void _addEventListener(JSString type, JSFunction callback);

@JS('window.removeEventListener')
external void _removeEventListener(JSString type, JSFunction callback);

extension type _HashChangeEvent(JSObject _) implements JSObject {
  external JSString get newURL;
}

void clearResetLocation() {
  _replaceState(null, ''.toJS, Uri.base.replace(fragment: '').toString().toJS);
}

Stream<Uri> resetLocationChanges() {
  late final StreamController<Uri> changes;
  final callback = ((JSObject event) {
    // Keep the event URL even if another router listener already changed it.
    final location = Uri.tryParse(_HashChangeEvent(event).newURL.toDart);
    if (location != null) changes.add(location);
  }).toJS;
  changes = StreamController<Uri>.broadcast(
    sync: true,
    onListen: () => _addEventListener('hashchange'.toJS, callback),
    onCancel: () => _removeEventListener('hashchange'.toJS, callback),
  );
  return changes.stream;
}
