@TestOn('browser')
library;

import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter_test/flutter_test.dart';
import 'package:snackup/student/api_platform_web.dart';

@JS('navigator')
external JSObject get _navigator;

@JS('navigator.locks')
external JSObject? get _browserLocks;

@JS('Object.getOwnPropertyDescriptor')
external JSObject? _ownDescriptor(JSObject target, String name);

@JS('Object.defineProperty')
external JSObject _defineProperty(
  JSObject target,
  String name,
  JSObject descriptor,
);

@JS('Reflect.deleteProperty')
external bool _deleteProperty(JSObject target, String name);

@JS('Promise.reject')
external JSPromise<JSAny?> _rejectedPromise(JSAny? reason);

@JS('Error')
extension type _BrowserError._(JSObject _) implements JSObject {
  external factory _BrowserError(String message);
}

void main() {
  test(
    'rejected browser lock reports its error before the action starts',
    () async {
      final previous = _ownDescriptor(_navigator, 'locks');
      var requested = false;
      var actionStarted = false;

      JSPromise<JSAny?> rejectBeforeCallback(
        JSString name,
        JSFunction callback,
      ) {
        requested = true;
        return _rejectedPromise(
          _BrowserError('Synthetic lock rejected before callback'),
        );
      }

      final manager = JSObject()
        ..setProperty('request'.toJS, rejectBeforeCallback.toJS);
      final descriptor = JSObject()
        ..setProperty('value'.toJS, manager)
        ..setProperty('configurable'.toJS, true.toJS);
      _defineProperty(_navigator, 'locks', descriptor);
      try {
        final operation = withAuthLock<int>('snackup-test:rejected', () async {
          actionStarted = true;
          return 42;
        });
        await expectLater(
          operation.timeout(const Duration(seconds: 1)),
          throwsA(
            predicate<Object>(
              (error) =>
                  error is! TimeoutException &&
                  error.toString().contains(
                    'Synthetic lock rejected before callback',
                  ),
              'the original rejected Web Locks promise, without hanging',
            ),
          ),
        );
        expect(requested, isTrue);
        expect(actionStarted, isFalse);
      } finally {
        if (previous == null) {
          _deleteProperty(_navigator, 'locks');
        } else {
          _defineProperty(_navigator, 'locks', previous);
        }
      }
    },
  );

  test('real browser lock returns the action result', () async {
    expect(_browserLocks, isNotNull);
    expect(await withAuthLock<int>('snackup-test:result', () async => 42), 42);
  });

  test('real browser releases the lock after an action error', () async {
    const name = 'snackup-test:action-error';
    await expectLater(
      withAuthLock<int>(
        name,
        () async => throw StateError('Synthetic action error'),
      ),
      throwsStateError,
    );
    expect(
      await withAuthLock<int>(
        name,
        () async => 7,
      ).timeout(const Duration(seconds: 2)),
      7,
    );
  });

  test('real browser serializes actions sharing the same lock', () async {
    const name = 'snackup-test:serialized';
    final entered = Completer<void>();
    final release = Completer<void>();
    final sequence = <String>[];
    final first = withAuthLock<int>(name, () async {
      sequence.add('first entered');
      entered.complete();
      await release.future;
      sequence.add('first finished');
      return 1;
    });
    try {
      await entered.future.timeout(const Duration(seconds: 2));
      final second = withAuthLock<int>(name, () async {
        sequence.add('second entered');
        return 2;
      });
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(sequence, ['first entered']);
      release.complete();
      expect(
        await Future.wait([first, second]).timeout(const Duration(seconds: 2)),
        [1, 2],
      );
      expect(sequence, ['first entered', 'first finished', 'second entered']);
    } finally {
      if (!release.isCompleted) release.complete();
    }
  });
}
