import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:snackup/features/auth/auth_gate.dart';
import 'package:snackup/student/auth_link.dart';
import 'package:snackup/student/auth_screens.dart';
import 'package:snackup/student/student_api.dart';

class _ResetFixture {
  final links = StreamController<Uri>.broadcast(sync: true);
  final calls = <String>[];
  final resets = <Map<String, dynamic>>[];
  late final StudentApi api = StudentApi(
    realtimeEnabled: false,
    baseUrl: 'http://localhost:18080/api/v1',
    client: MockClient((request) async {
      calls.add(request.url.path);
      if (request.url.path.endsWith('/auth/options')) {
        return http.Response(
          jsonEncode({'selfRegistration': true, 'googleEnabled': false}),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.url.path.endsWith('/auth/refresh')) {
        return http.Response(
          jsonEncode({
            'error': {'code': 'UNAUTHENTICATED'},
          }),
          401,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.url.path.endsWith('/auth/reset-password')) {
        resets.add(jsonDecode(request.body) as Map<String, dynamic>);
      }
      return http.Response('', 204);
    }),
  );

  Future<void> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1000, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await links.close();
      api.dispose();
    });
    await api.restore();
    await tester.pumpWidget(
      ChangeNotifierProvider<StudentApi>.value(
        value: api,
        child: MaterialApp(home: AuthWrapper(authLinks: links.stream)),
      ),
    );
    await tester.pumpAndSettle();
  }

  void receive([String token = 'first-reset-token-for-test-12345']) => links
      .add(Uri.parse('http://localhost:18080/#/reset-password?token=$token'));
}

void main() {
  testWidgets('same-tab recovery dismisses the completed request dialog', (
    tester,
  ) async {
    final fixture = _ResetFixture();
    await fixture.open(tester);
    await tester.enterText(find.byType(TextFormField).first, 'qa@utsjr.edu.mx');
    await tester.tap(find.text('Olvidé mi contraseña'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Enviar enlace'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.textContaining('Solicitud recibida.'), findsOneWidget);
    final beforeLink = fixture.calls.length;

    fixture.receive();
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog, skipOffstage: false), findsNothing);
    expect(find.byType(PasswordResetScreen), findsOneWidget);
    expect(find.byType(TextFormField), findsNWidgets(2));
    expect(
      fixture.calls.length,
      beforeLink,
      reason: 'Opening a link must not authenticate or submit it.',
    );
    expect(fixture.api.signedIn, isFalse);

    await tester.enterText(
      find.byType(TextFormField).first,
      'New-test-password-123!',
    );
    await tester.enterText(
      find.byType(TextFormField).last,
      'New-test-password-123!',
    );
    await tester.tap(find.text('Guardar contraseña'));
    await tester.pumpAndSettle();
    expect(find.text('Contraseña actualizada'), findsOneWidget);
    expect(fixture.resets.single['token'], 'first-reset-token-for-test-12345');
    expect(fixture.api.signedIn, isFalse);

    fixture.receive('second-reset-token-for-test-12345');
    await tester.pumpAndSettle();
    expect(find.text('Contraseña actualizada'), findsNothing);
    expect(find.byType(TextFormField), findsNWidgets(2));
    expect(
      tester
          .widget<TextFormField>(find.byType(TextFormField).first)
          .controller!
          .text,
      isEmpty,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'recovery removes a registration route and unsubscribes on dispose',
    (tester) async {
      final fixture = _ResetFixture();
      await fixture.open(tester);
      await tester.tap(find.text('Crear cuenta de alumno'));
      await tester.pumpAndSettle();
      expect(find.byType(RegisterScreen), findsOneWidget);
      fixture.receive();
      await tester.pumpAndSettle();
      expect(find.byType(RegisterScreen, skipOffstage: false), findsNothing);
      expect(find.byType(PasswordResetScreen), findsOneWidget);
      fixture.links.add(Uri.parse('http://localhost:18080/#/catalogo'));
      await tester.pumpAndSettle();
      expect(find.byType(PasswordResetScreen), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(fixture.links.hasListener, isFalse);
      fixture.receive();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  test(
    'recovery parser ignores ordinary routes and rejects ambiguous tokens',
    () {
      expect(
        resetTokenFromLocation(Uri.parse('https://local/#/catalogo')),
        isNull,
      );
      expect(
        resetTokenFromLocation(Uri.parse('https://local/#/reset-password')),
        '',
      );
      expect(
        resetTokenFromLocation(
          Uri.parse('https://local/#/reset-password?token=short'),
        ),
        '',
      );
      expect(
        resetTokenFromLocation(
          Uri.parse(
            'https://local/#/reset-password?token=first-valid-token-123456&token=second-valid-token-123456',
          ),
        ),
        '',
      );
    },
  );
}
