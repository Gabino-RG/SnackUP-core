import 'dart:async';
import 'realtime_stub.dart' if (dart.library.html) 'realtime_web.dart';
export 'realtime_stub.dart' if (dart.library.html) 'realtime_web.dart';

enum ReviewUpdate { connected, disconnected, changed }

Stream<ReviewUpdate> watchReviews({
  required Uri baseUri,
  required Future<String> Function() token,
}) {
  late final StreamController<ReviewUpdate> updates;
  final socket = OperationsRealtime.admin(
    baseUri: baseUri,
    token: token,
    connected: (live) =>
        updates.add(live ? ReviewUpdate.connected : ReviewUpdate.disconnected),
    changed: () => updates.add(ReviewUpdate.changed),
  );
  updates = StreamController<ReviewUpdate>(
    onListen: socket.start,
    onCancel: socket.close,
  );
  return updates.stream;
}
