import 'dart:async';
import 'dart:math';

import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';

import 'student_api.dart';

/// Socket events are the normal path. Recheck just the visible route after
/// browser suspension or an undetected missed event. Random intervals prevent
/// a class opening the app at once from producing synchronized periodic GETs.
mixin StudentViewSync<T extends StatefulWidget> on State<T> {
  final _jitter = Random();
  late final AppLifecycleListener _listener;
  Timer? _syncTimer;
  bool _currentRoute = false;
  bool _resumePending = false;
  bool _visible = true;

  @protected
  Duration? get syncInterval => Duration(seconds: 45 + _jitter.nextInt(31));

  @protected
  void syncVisibleView() => context.read<StudentApi>().refreshCatalog();

  @override
  void initState() {
    super.initState();
    final state = WidgetsBinding.instance.lifecycleState;
    _visible =
        state == null ||
        state == AppLifecycleState.resumed ||
        state == AppLifecycleState.inactive;
    _listener = AppLifecycleListener(
      onStateChange: (state) {
        final wasVisible = _visible;
        _visible =
            state == AppLifecycleState.resumed ||
            state == AppLifecycleState.inactive;
        if (wasVisible != _visible || state == AppLifecycleState.resumed) {
          _resumePending = true;
          restartViewSync();
        }
      },
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _currentRoute = ModalRoute.of(context)?.isCurrent != false;
    if (!_currentRoute || _syncTimer == null) restartViewSync();
  }

  @protected
  void restartViewSync() {
    _syncTimer?.cancel();
    _syncTimer = null;
    if (!mounted ||
        !_visible ||
        !_currentRoute ||
        !context.read<StudentApi>().signedIn) {
      return;
    }
    final delay = _resumePending
        ? Duration(milliseconds: 150 + _jitter.nextInt(501))
        : syncInterval;
    if (delay == null) return;
    _syncTimer = Timer(delay, () {
      _syncTimer = null;
      if (!mounted || !_visible || !_currentRoute) return;
      final api = context.read<StudentApi>();
      if (!api.signedIn) return;
      if (_resumePending) {
        _resumePending = false;
        api.invalidate();
      } else {
        syncVisibleView();
      }
      if (_syncTimer == null) restartViewSync();
    });
  }

  @override
  void dispose() {
    _syncTimer?.cancel();
    _listener.dispose();
    super.dispose();
  }
}
