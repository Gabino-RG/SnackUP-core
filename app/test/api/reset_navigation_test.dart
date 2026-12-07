import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:snackup/api/portal_audience.dart';
import 'package:snackup/api/rest_session.dart';
import 'package:snackup/features/portal/request_access_screen.dart';
import 'package:snackup/features/portal/reset_access_screen.dart';
import 'package:snackup/features/portal/rest_portal_app.dart';

void main() {
  for (final audience in [
    PortalAudience.kitchen,
    PortalAudience.administration,
  ]) {
    testWidgets(
      '${audience.name}: same-tab recovery replaces routes and dialogs without login',
      (tester) async {
        tester.view.physicalSize = const Size(1000, 1200);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final links = StreamController<Uri>.broadcast(sync: true);
        final calls = <String>[];
        final resets = <Map<String, dynamic>>[];
        final origin = audience == PortalAudience.kitchen
            ? 'http://cocina.localhost:18080'
            : 'http://administracion.localhost:18080';
        final session = RestSession(
          audience: audience,
          baseUri: Uri.parse('$origin/api/legacy/v1/'),
          client: MockClient((request) async {
            calls.add(request.url.path);
            if (request.url.path.endsWith('/auth/options')) {
              return http.Response(
                jsonEncode({
                  'passwordLogin': true,
                  'selfRegistration': true,
                  'googleEnabled': false,
                }),
                200,
                headers: {'content-type': 'application/json'},
              );
            }
            if (request.url.path.endsWith('/auth/refresh')) {
              return http.Response(
                '{"error":{"code":"UNAUTHENTICATED"}}',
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
        addTearDown(() async {
          await tester.pumpWidget(const SizedBox.shrink());
          await links.close();
          session.dispose();
        });
        await tester.pumpWidget(
          RestPortalApp(session: session, resetLinks: links.stream),
        );
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('portal-email')),
          'qa@utsjr.edu.mx',
        );
        await tester.tap(find.text('Olvidé mi contraseña'));
        await tester.pumpAndSettle();
        expect(
          find.textContaining('recibirás las instrucciones para recuperar'),
          findsOneWidget,
        );
        await tester.tap(find.text('Crea tu cuenta'));
        await tester.pumpAndSettle();
        expect(find.byType(RequestAccessScreen), findsOneWidget);
        unawaited(
          showDialog<void>(
            context: tester.element(find.byType(RequestAccessScreen)),
            builder: (_) =>
                const AlertDialog(content: Text('Diálogo anterior')),
          ),
        );
        await tester.pumpAndSettle();
        final beforeLink = calls.length;

        links.add(
          Uri.parse(
            '$origin/#/reset-password?token=first-staff-reset-token-123456',
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byType(RequestAccessScreen, skipOffstage: false),
          findsNothing,
        );
        expect(find.byType(AlertDialog, skipOffstage: false), findsNothing);
        expect(find.byType(ResetAccessScreen), findsOneWidget);
        expect(calls.length, beforeLink);
        expect(session.phase, PortalSessionPhase.signedOut);

        await tester.enterText(
          find.byType(TextFormField).first,
          'Staff-new-password-123!',
        );
        await tester.enterText(
          find.byType(TextFormField).last,
          'Staff-new-password-123!',
        );
        await tester.tap(find.text('Guardar contraseña'));
        await tester.pumpAndSettle();
        expect(find.text('Contraseña actualizada'), findsOneWidget);
        expect(resets.single['token'], 'first-staff-reset-token-123456');
        expect(session.phase, PortalSessionPhase.signedOut);

        links.add(
          Uri.parse(
            '$origin/#/reset-password?token=second-staff-reset-token-123456',
          ),
        );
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
        await tester.pumpWidget(const SizedBox.shrink());
        expect(links.hasListener, isFalse);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
