import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:snackup/features/auth/auth_gate.dart';
import 'package:snackup/student/logout_signal.dart';
import 'package:snackup/student/student_api.dart';

http.Response _json(Object? body, [int status = 200]) => http.Response(
  body == null ? '' : jsonEncode(body),
  status,
  headers: {'content-type': 'application/json'},
);

class _SessionFixture {
  _SessionFixture({StudentLogoutSignal? signal}) {
    api = StudentApi(
      realtimeEnabled: false,
      logoutSignal: signal,
      baseUrl: 'http://localhost:8000/api/v1',
      client: MockClient((request) async {
        final path = request.url.path;
        calls.add(path);
        if (path.endsWith('/auth/login')) {
          if (delayLogin != null) await delayLogin!.future;
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          final second = body['email'] == 'second@example.edu';
          final id = second ? 'student-b' : 'student-a';
          return _json({
            'user': {
              'id': id,
              'role': 'ALUMNO',
              'displayName': second ? 'Alumno B' : 'Alumno A',
              'email': body['email'],
            },
            'tokens': {
              'accessToken': 'access-$id',
              'refreshToken': 'refresh-$id',
              'accessTokenExpiresAt': DateTime.now()
                  .add(const Duration(minutes: 15))
                  .toUtc()
                  .toIso8601String(),
            },
          });
        }
        if (path.endsWith('/auth/logout')) {
          if (logoutUnavailable) throw http.ClientException('offline');
          return _json(null, 204);
        }
        if (path.endsWith('/auth/reset-password')) return _json(null, 204);
        if (path.endsWith('/auth/refresh') && refresh != null) {
          return refresh!.future;
        }
        if (path.endsWith('/auth/options')) {
          return _json({'selfRegistration': false, 'googleEnabled': false});
        }
        if (path.endsWith('/protected') || path.endsWith('/auth/refresh')) {
          return _json({
            'error': {'code': 'UNAUTHENTICATED', 'message': 'Sesión revocada.'},
          }, 401);
        }
        // The actual student home is rendered against an empty local catalog.
        // No image, font, Firebase or external API request is made by this test.
        return _json({
          'data': <Object>[],
          'pagination': {'page': 1, 'limit': 100, 'total': 0, 'totalPages': 0},
        });
      }),
    );
  }

  late final StudentApi api;
  Completer<http.Response>? refresh;
  Completer<void>? delayLogin;
  final List<String> calls = [];
  bool logoutUnavailable = false;
  final navigator = GlobalKey<NavigatorState>();

  Future<void> openPrivateRoute(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1200, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      api.dispose();
    });
    await api.login('first@example.edu', 'Long-password-123!');
    await tester.pumpWidget(
      ChangeNotifierProvider<StudentApi>.value(
        value: api,
        child: MaterialApp(navigatorKey: navigator, home: const AuthWrapper()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Alumno A'), findsOneWidget);

    navigator.currentState!.push(
      MaterialPageRoute<void>(
        builder: (_) => const Scaffold(
          body: Center(child: Text('Pedido privado de A · retiro SECRET-A')),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('SECRET-A'), findsOneWidget);
    expect(navigator.currentState!.canPop(), isTrue);
    expect(tester.takeException(), isNull);
  }

  void expectPrivateRouteClosed(WidgetTester tester) {
    // Include offstage widgets: the previous student's secret must be removed
    // from the route tree, not merely covered by the login screen.
    expect(find.textContaining('SECRET-A', skipOffstage: false), findsNothing);
    expect(find.textContaining('Alumno A', skipOffstage: false), findsNothing);
    expect(navigator.currentState!.canPop(), isFalse);
    expect(tester.takeException(), isNull);
  }
}

class _Tabs {
  final notices = StreamController<void>.broadcast(sync: true);
  bool pending = false;
  int sent = 0;
  late final signal = StudentLogoutSignal(
    notices.stream,
    () {
      sent++;
      notices.add(null);
    },
    () => pending,
    (value) => pending = value,
  );
}

void main() {
  test('a pending login cannot reopen a session after peer logout', () async {
    final tabs = _Tabs();
    addTearDown(tabs.notices.close);
    final tab = _SessionFixture(signal: tabs.signal);
    addTearDown(tab.api.dispose);
    await tab.api.restore();
    tab.delayLogin = Completer<void>();
    final signingIn = tab.api.login('first@example.edu', 'test-only');
    await Future<void>.delayed(Duration.zero);
    expect(tab.calls.last, '/api/v1/auth/login');
    tabs.signal.publish();
    tab.delayLogin!.complete();
    await expectLater(signingIn, throwsA(isA<ApiException>()));
    expect(tab.api.signedIn, isFalse);
    expect(tab.calls, isNot(contains('/api/v1/auth/logout')));
    await tab.api.login('first@example.edu', 'test-only');
    expect(tab.api.signedIn, isTrue);
  });

  testWidgets(
    'a peer logout removes private routes and dialogs without a second logout',
    (tester) async {
      final tabs = _Tabs();
      addTearDown(tabs.notices.close);
      final first = _SessionFixture(signal: tabs.signal);
      final second = _SessionFixture(signal: tabs.signal);
      addTearDown(second.api.dispose);
      await first.openPrivateRoute(tester);
      await second.api.login('first@example.edu', 'test-only');
      unawaited(
        showDialog<void>(
          context: tester.element(find.textContaining('SECRET-A')),
          builder: (_) => const AlertDialog(title: Text('Detalle privado')),
        ),
      );
      await tester.pumpAndSettle();
      await second.api.logout();
      await tester.pumpAndSettle();
      first.expectPrivateRouteClosed(tester);
      expect(find.text('Detalle privado', skipOffstage: false), findsNothing);
      expect(first.api.signedIn, isFalse);
      expect(first.calls, isNot(contains('/api/v1/auth/logout')));
      expect(tabs.sent, 1);
      expect(tabs.pending, isFalse);
      expect(find.text('Bienvenido a SnackUP'), findsOneWidget);
    },
  );

  testWidgets(
    'an offline peer logout prevents later restoration until revocation',
    (tester) async {
      final tabs = _Tabs();
      addTearDown(tabs.notices.close);
      final first = _SessionFixture(signal: tabs.signal);
      final second = _SessionFixture(signal: tabs.signal)
        ..logoutUnavailable = true;
      addTearDown(second.api.dispose);
      await first.openPrivateRoute(tester);
      await second.api.login('first@example.edu', 'test-only');
      await expectLater(second.api.logout(), throwsA(isA<ApiException>()));
      await tester.pumpAndSettle();
      first.expectPrivateRouteClosed(tester);
      expect(tabs.pending, isTrue);
      final reopened = _SessionFixture(signal: tabs.signal);
      addTearDown(reopened.api.dispose);
      await reopened.api.restore();
      expect(reopened.calls, ['/api/v1/auth/logout']);
      expect(reopened.api.signedIn, isFalse);
      expect(tabs.pending, isFalse);
      expect(tabs.sent, 1);
    },
  );

  test(
    'a late refresh cannot revive a session closed in another tab',
    () async {
      final tabs = _Tabs();
      addTearDown(tabs.notices.close);
      final tab = _SessionFixture(signal: tabs.signal);
      await tab.api.login('first@example.edu', 'test-only');
      tab.refresh = Completer<http.Response>();
      final restoring = tab.api.restore();
      await Future<void>.delayed(Duration.zero);
      expect(tab.calls.last, '/api/v1/auth/refresh');
      tabs.signal.publish();
      tab.refresh!.complete(
        _json({
          'tokens': {'accessToken': 'late-response'},
        }),
      );
      await restoring;
      expect(tab.calls, isNot(contains('/api/v1/auth/logout')));
      expect(tab.api.signedIn, isFalse);
      expect(tab.api.restoring, isFalse);
      tab.api.dispose();
      expect(tabs.notices.hasListener, isFalse);
    },
  );

  test(
    'password reset clears other student tabs after server confirmation',
    () async {
      final tabs = _Tabs();
      addTearDown(tabs.notices.close);
      final first = _SessionFixture(signal: tabs.signal);
      final second = _SessionFixture(signal: tabs.signal);
      addTearDown(first.api.dispose);
      addTearDown(second.api.dispose);
      await first.api.login('first@example.edu', 'test-only');
      await second.api.request(
        'POST',
        '/auth/reset-password',
        authenticated: false,
        body: {'token': 'test-only'},
      );
      expect(first.api.signedIn, isFalse);
      expect(tabs.sent, 1);
      expect(first.calls, isNot(contains('/api/v1/auth/logout')));
    },
  );

  testWidgets('logout removes a private route and its cached student content', (
    tester,
  ) async {
    final fixture = _SessionFixture();
    await fixture.openPrivateRoute(tester);

    await fixture.api.logout();
    await tester.pumpAndSettle();

    fixture.expectPrivateRouteClosed(tester);
    expect(find.text('Bienvenido a SnackUP'), findsOneWidget);
    expect(fixture.api.signedIn, isFalse);
  });

  testWidgets(
    'offline logout still removes routes containing the prior student data',
    (tester) async {
      final fixture = _SessionFixture()..logoutUnavailable = true;
      await fixture.openPrivateRoute(tester);

      await expectLater(fixture.api.logout(), throwsA(isA<ApiException>()));
      await tester.pumpAndSettle();

      fixture.expectPrivateRouteClosed(tester);
      expect(find.text('Bienvenido a SnackUP'), findsOneWidget);
      expect(fixture.api.signedIn, isFalse);
    },
  );

  testWidgets(
    'server revocation closes the private route after refresh is rejected',
    (tester) async {
      final fixture = _SessionFixture();
      await fixture.openPrivateRoute(tester);

      await expectLater(
        fixture.api.getObject('/protected'),
        throwsA(isA<ApiException>()),
      );
      await tester.pumpAndSettle();

      fixture.expectPrivateRouteClosed(tester);
      expect(fixture.calls, contains('/api/v1/auth/refresh'));
      expect(find.text('Bienvenido a SnackUP'), findsOneWidget);
      expect(fixture.api.signedIn, isFalse);
    },
  );

  testWidgets(
    'switching identity disposes the previous student route before showing new home',
    (tester) async {
      final fixture = _SessionFixture();
      await fixture.openPrivateRoute(tester);

      await fixture.api.login('second@example.edu', 'Other-password-123!');
      await tester.pumpAndSettle();

      fixture.expectPrivateRouteClosed(tester);
      expect(find.textContaining('Alumno B'), findsOneWidget);
      expect(fixture.api.user!['id'], 'student-b');
      expect(fixture.api.signedIn, isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
      await fixture.api.logout();
    },
  );
}
