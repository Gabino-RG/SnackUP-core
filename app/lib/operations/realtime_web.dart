// Browser-only implementation selected by realtime.dart's conditional import.
// ignore: deprecated_member_use, avoid_web_libraries_in_flutter
import 'dart:html' as html;
import 'dart:async';
import 'dart:convert';
import 'realtime_topics.dart';

/// Notifications invalidate REST data; event payloads never authorize UI writes.
class OperationsRealtime {
  OperationsRealtime({
    required this.baseUri,
    required String businessId,
    required this.token,
    required this.changed,
    this.catalogChanged,
    required this.connected,
  }) : _topics = RealtimeTopics.kitchen(businessId);
  OperationsRealtime.admin({
    required this.baseUri,
    required this.token,
    required this.changed,
    required this.connected,
  }) : catalogChanged = null,
       _topics = RealtimeTopics.admin();
  final Uri baseUri;
  final RealtimeTopics _topics;
  final Future<String> Function() token;
  final void Function() changed;
  final void Function()? catalogChanged;
  final void Function(bool) connected;
  html.WebSocket? _socket;
  StreamSubscription<html.Event>? _online;
  Timer? _retry, _refresh, _deadline;
  final _subscriptions = <StreamSubscription<dynamic>>[];
  bool _closed = false;
  int _failures = 0;
  void start() {
    if (_closed || _socket != null) return;
    _online ??= html.window.onOnline.listen((_) {
      if (_closed) return;
      if (_socket == null) {
        _retry?.cancel();
        start();
      } else {
        catalogChanged?.call();
      }
    });
    try {
      final socket = html.WebSocket(
        baseUri
            .resolve('realtime')
            .replace(scheme: baseUri.scheme == 'https' ? 'wss' : 'ws')
            .toString(),
      );
      _socket = socket;
      var subscribed = false;
      _deadline = Timer(const Duration(seconds: 10), _disconnect);
      _subscriptions.add(
        socket.onOpen.listen((_) async {
          try {
            final access = await token();
            if (_closed || !identical(_socket, socket)) return;
            socket.send(jsonEncode({'action': 'auth', 'token': access}));
            socket.send(
              jsonEncode({'action': 'subscribe', 'topics': _topics.names}),
            );
          } catch (_) {
            if (identical(_socket, socket)) _disconnect();
          }
        }),
      );
      _subscriptions.add(
        socket.onMessage.listen((event) {
          try {
            if (_closed || !identical(_socket, socket)) return;
            final data = jsonDecode(event.data as String);
            if (data is! Map) return;
            if (data['type'] == 'ping') {
              socket.send('{"action":"pong"}');
              return;
            }
            if (data['type'] == 'subscribed') {
              if (subscribed || !_topics.confirms(data['topics'])) return;
              subscribed = true;
              _deadline?.cancel();
              _failures = 0;
              connected(true);
              if (!_topics.reviews) changed();
              _refresh?.cancel();
              _refresh = Timer.periodic(const Duration(minutes: 1), (_) async {
                try {
                  final access = await token();
                  if (!_closed && identical(_socket, socket)) {
                    socket.send(
                      jsonEncode({'action': 'auth', 'token': access}),
                    );
                  }
                } catch (_) {
                  if (identical(_socket, socket)) _disconnect();
                }
              });
              return;
            }
            if (data['type'] == 'error' || data['type'] == 'unauthorized') {
              _disconnect();
              return;
            }
            if (subscribed && _topics.accepts(data)) {
              if (data['type'] == 'product.updated') {
                catalogChanged?.call();
              } else {
                changed();
              }
            }
          } catch (_) {
            /* An invalid event cannot replace authoritative REST state. */
          }
        }),
      );
      _subscriptions.add(socket.onClose.listen((_) => _disconnect()));
      _subscriptions.add(socket.onError.listen((_) => _disconnect()));
    } catch (_) {
      _disconnect();
    }
  }

  void _disconnect() {
    if (_closed) return;
    _clear();
    connected(false);
    _failures++;
    _retry?.cancel();
    _retry = Timer(Duration(seconds: _failures >= 3 ? 60 : 10), start);
  }

  void _clear() {
    _deadline?.cancel();
    _refresh?.cancel();
    for (final sub in _subscriptions) {
      sub.cancel();
    }
    _subscriptions.clear();
    final socket = _socket;
    _socket = null;
    socket?.close();
  }

  void close() {
    _closed = true;
    _retry?.cancel();
    _online?.cancel();
    _clear();
  }
}
