import 'dart:async';
import 'dart:js_interop';
import 'dart:math';

@JS('window.addEventListener')
external void _listen(JSString name, JSFunction callback);
@JS('window.removeEventListener')
external void _remove(JSString name, JSFunction callback);
@JS('window.localStorage.getItem')
external JSString? _get(JSString key);
@JS('window.localStorage.setItem')
external void _set(JSString key, JSString value);

@JS('BroadcastChannel')
extension type _Channel._(JSObject _) implements JSObject {
  external _Channel(JSString name);
  external set onmessage(JSFunction callback);
  external void postMessage(JSString value);
  external void close();
}

extension type _Message(JSObject _) implements JSObject {
  external JSAny? get data;
}

String? _marker(String key) {
  try {
    return _get(key.toJS)?.toDart;
  } catch (_) {
    return null;
  }
}

bool pending(String key) => _marker(key) == '1';

void setPending(String key, bool value) {
  try {
    _set(key.toJS, (value ? '1' : '0').toJS);
  } catch (_) {
    // A restricted browser can still close active tabs via the channel.
  }
}

(Stream<void>, void Function()) connect(String key) {
  late final StreamController<void> events;
  _Channel? channel;
  var previous = _marker(key);
  void changed(String? marker) {
    if (marker == null || marker == previous || !events.hasListener) return;
    previous = marker;
    events.add(null);
  }

  // Storage survives a page being frozen in the browser's back/forward cache.
  // The channel also works when browser settings prohibit localStorage.
  final check = ((JSObject _) => changed(_marker(key))).toJS;
  const triggers = ['storage', 'pageshow', 'focus'];
  events = StreamController<void>.broadcast(
    sync: true,
    onListen: () {
      for (final name in triggers) {
        _listen(name.toJS, check);
      }
      try {
        channel = _Channel(key.toJS)
          ..onmessage = ((_Message event) {
            final data = event.data;
            if (data != null && data.isA<JSString>()) {
              changed(_marker(key) ?? (data as JSString).toDart);
            }
          }).toJS;
      } catch (_) {
        // Older browsers still receive the storage event.
      }
    },
    onCancel: () {
      for (final name in triggers) {
        _remove(name.toJS, check);
      }
      channel?.close();
    },
  );
  void publish() {
    final marker =
        '${DateTime.now().microsecondsSinceEpoch}-${Random().nextInt(1 << 30)}';
    previous = marker;
    try {
      _set(key.toJS, marker.toJS);
    } catch (_) {
      // Storage access can be disabled independently of messaging.
    }
    try {
      channel?.postMessage(marker.toJS);
    } catch (_) {
      // Local sign-out must still finish if browser messaging fails.
    }
  }

  return (events.stream, publish);
}
