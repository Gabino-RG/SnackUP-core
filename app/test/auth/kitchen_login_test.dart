import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snackup/api/api_client.dart';
import 'package:snackup/api/portal_audience.dart';
import 'package:snackup/api/rest_session.dart';
import 'package:snackup/features/portal/rest_portal_app.dart';

void main() {
  late List<http.Request> requests;
  setUp(() {
    requests = [];
    SharedPreferences.setMockInitialValues({});
  });

  RestSession makeSession({
    PortalAudience? audience = PortalAudience.kitchen,
    bool recovery = true,
  }) {
    final client = MockClient((request) async {
      requests.add(request);
      final body = switch (request.url.path.split('/').last) {
        'options' => {
          'passwordLogin': true,
          'selfRegistration': recovery,
          'googleEnabled': false,
        },
        'login' => {
          'tokens': {
            'accessToken': 'test-token',
            'accessTokenExpiresAt': DateTime.now()
                .toUtc()
                .add(const Duration(minutes: 15))
                .toIso8601String(),
          },
        },
        'me' => {
          'id': 'local-owner',
          'role': 'business',
          'businessId': 'kitchen-id',
          'displayName': 'Local',
        },
        'forgot-password' => {'status': 'received'},
        _ => throw StateError('Unexpected request'),
      };
      return http.Response(jsonEncode(body), 200);
    });
    final session = RestSession(
      client: client,
      baseUri: Uri.parse('https://snackup.example/api/legacy/v1/'),
      audience: audience,
    )..phase = PortalSessionPhase.signedOut;
    addTearDown(session.dispose);
    return session;
  }

  test('kitchen permits only ASCII usernames of 3 to 32 characters', () async {
    final session = makeSession();
    expect(session.acceptsLoginIdentifier(' A_1 '), isTrue);
    expect(session.acceptsLoginIdentifier('a' * 32), isTrue);
    for (final value in [
      '',
      'ab',
      '1local',
      '_local',
      'local a',
      'local!',
      'cafetería',
      'Kitchen',
      'local@',
      'a' * 33,
    ]) {
      await expectLater(
        session.signIn(value, 'pw'),
        throwsA(isA<ApiException>()),
      );
    }
    await expectLater(
      session.signIn('local', ''),
      throwsA(isA<ApiException>()),
    );
    expect(requests, isEmpty);
  });

  test(
    'short names cannot enter other portals or request an email reset',
    () async {
      for (final audience in [PortalAudience.administration, null]) {
        final session = makeSession(audience: audience);
        await expectLater(
          session.signIn('local', 'pw'),
          throwsA(isA<ApiException>()),
        );
        expect(session.acceptsLoginIdentifier('staff@example.edu'), isTrue);
      }
      final kitchen = makeSession();
      await expectLater(
        kitchen.forgotPassword(' Local_01 '),
        throwsA(
          isA<ApiException>().having(
            (error) => error.message,
            'message',
            RestSession.kitchenRecoveryHelp,
          ),
        ),
      );
      expect(requests, isEmpty);
      await kitchen.forgotPassword(' Local@Example.EDU ');
      expect(requests.single.url.path, endsWith('/auth/forgot-password'));
      expect(jsonDecode(requests.single.body), {'email': 'local@example.edu'});
    },
  );

  Future<void> showLogin(WidgetTester tester, RestSession session) async {
    await tester.pumpWidget(
      RestPortalApp(
        session: session,
        restoreOnStart: false,
        businessBuilder: (profile) => Text(profile.businessId!),
      ),
    );
    await tester.pumpAndSettle();
  }

  for (final input in [' Local_1.A-b ', ' Contact@Example.EDU ']) {
    testWidgets('kitchen submits the normalized identifier $input', (
      tester,
    ) async {
      final kitchen = makeSession();
      await showLogin(tester, kitchen);
      expect(find.text('Usuario o correo electrónico'), findsOneWidget);
      final fields = tester.widgetList<TextField>(find.byType(TextField));
      expect(fields.first.autofillHints, contains(AutofillHints.username));
      expect(fields.first.keyboardType, TextInputType.text);
      expect(fields.last.autofillHints, contains(AutofillHints.password));
      expect(find.byType(AutofillGroup), findsOneWidget);
      await tester.enterText(find.byKey(const ValueKey('portal-email')), input);
      await tester.enterText(
        find.byKey(const ValueKey('portal-password')),
        ' pw ',
      );
      final submit = find.byKey(const ValueKey('portal-login'));
      await tester.ensureVisible(submit);
      await tester.tap(submit);
      await tester.pumpAndSettle();
      final login = requests.singleWhere(
        (r) => r.url.path.endsWith('/auth/login'),
      );
      expect(login.method, 'POST');
      expect(jsonDecode(login.body), {
        'email': input.trim().toLowerCase(),
        'password': ' pw ',
      });
      expect(find.text('kitchen-id'), findsOneWidget);
    });
  }

  testWidgets('kitchen recovery directs local usernames to the administrator', (
    tester,
  ) async {
    await showLogin(tester, makeSession());
    await tester.enterText(
      find.byKey(const ValueKey('portal-email')),
      'Local_1',
    );
    final recover = find.text('Olvidé mi contraseña');
    await tester.ensureVisible(recover);
    await tester.tap(recover);
    await tester.pumpAndSettle();
    expect(find.text(RestSession.kitchenRecoveryHelp), findsOneWidget);
    expect(requests.single.url.path, endsWith('/auth/options'));
  });

  testWidgets('kitchen shows the contact route when email recovery is off', (
    tester,
  ) async {
    await showLogin(tester, makeSession(recovery: false));
    expect(
      find.textContaining(RestSession.kitchenRecoveryHelp),
      findsOneWidget,
    );
  });

  testWidgets('administration keeps the existing email-only form', (
    tester,
  ) async {
    await showLogin(
      tester,
      makeSession(audience: PortalAudience.administration),
    );
    expect(find.text('Correo electrónico'), findsOneWidget);
    expect(find.textContaining('Usuario o correo'), findsNothing);
    await tester.enterText(
      find.byKey(const ValueKey('portal-email')),
      'local_1',
    );
    await tester.enterText(find.byKey(const ValueKey('portal-password')), 'pw');
    final submit = find.byKey(const ValueKey('portal-login'));
    await tester.ensureVisible(submit);
    await tester.tap(submit);
    await tester.pumpAndSettle();
    expect(find.text('Escribe un correo válido.'), findsOneWidget);
    expect(requests.single.url.path, endsWith('/auth/options'));
  });
}
