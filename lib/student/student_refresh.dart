import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';

/// Enable mouse drags only in the student lists that support pull-to-refresh.
/// The inherited behavior still controls touch, wheel and trackpad gestures.
class StudentRefresh extends StatefulWidget {
  const StudentRefresh({
    super.key,
    this.indicatorKey,
    this.notificationPredicate = defaultScrollNotificationPredicate,
    required this.onRefresh,
    required this.child,
  });

  final GlobalKey<RefreshIndicatorState>? indicatorKey;
  final ScrollNotificationPredicate notificationPredicate;
  final RefreshCallback onRefresh;
  final Widget child;

  @override
  State<StudentRefresh> createState() => _StudentRefreshState();
}

class _StudentRefreshState extends State<StudentRefresh> {
  BuildContext? _textRegion;

  void _setTextRegion(BuildContext? region) {
    if (mounted && _textRegion != region) setState(() => _textRegion = region);
  }

  @override
  Widget build(BuildContext context) {
    final scroll = ScrollConfiguration.of(context);
    return MouseRegion(
      // A conditional pickup code can disappear before the pointer exits.
      onHover: (_) {
        if (_textRegion?.mounted == false) _setTextRegion(null);
      },
      child: ScrollConfiguration(
        behavior: _textRegion?.mounted == true
            ? scroll
            : scroll.copyWith(
                dragDevices: {...scroll.dragDevices, PointerDeviceKind.mouse},
              ),
        child: RefreshIndicator(
          key: widget.indicatorKey,
          notificationPredicate: widget.notificationPredicate,
          onRefresh: widget.onRefresh,
          child: widget.child,
        ),
      ),
    );
  }
}

/// Leave mouse drags to text selection, including multiline notes.
class StudentTextRegion extends StatelessWidget {
  const StudentTextRegion({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final refresh = context.findAncestorStateOfType<_StudentRefreshState>();
    return MouseRegion(
      onEnter: (_) => refresh?._setTextRegion(context),
      onExit: (_) => refresh?._setTextRegion(null),
      child: child,
    );
  }
}
