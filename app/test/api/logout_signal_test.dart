import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:snackup/api/logout_signal.dart';
import 'package:snackup/api/portal_audience.dart';
import 'package:snackup/api/rest_session.dart';
import 'package:snackup/features/portal/rest_portal_app.dart';
import 'rest_session_test.dart' show reply, profile, tokens, now, base;

void main() {
  for (final portal in PortalAudience.values) {
    testWidgets(
      'Salir en otra pestaña elimina la ruta, el diálogo y el selector de ${portal.label}',
      (tester) async {
        final notices = StreamController<void>.broadcast(sync: true);
        addTearDown(notices.close);
        final signal = LogoutSignal(notices.stream, () => notices.add(null));
        var logouts = 0;
        final server = Completer<http.Response>();
        RestSession createSession() {
          final session = RestSession(
            baseUri: base,
            now: () => now,
            audience: portal,
            logoutSignal: signal,
            client: MockClient((request) async {
              switch (request.url.pathSegments.last) {
                case 'refresh':
                case 'login':
                  return reply(tokens());
                case 'me':
                  return reply(profile(role: portal.role));
                case 'logout':
                  logouts++;
                  return server.future;
                case 'options':
                  return reply({
                    'passwordLogin': true,
                    'selfRegistration': false,
                    'googleEnabled': false,
                  });
                default:
                  throw StateError('Unexpected request');
              }
            }),
          );
          addTearDown(session.dispose);
          return session;
        }

        final tab = createSession(), other = createSession();
        await other.restore();
        Widget home(PortalAccount account) =>
            const Scaffold(body: Text('Información privada'));
        await tester.pumpWidget(
          RestPortalApp(
            session: tab,
            adminBuilder: home,
            businessBuilder: home,
          ),
        );
        await tester.pumpAndSettle();
        expect(tab.account!.id, other.account!.id);
        unawaited(
          showDialog<void>(
            context: tester.element(find.text('Información privada')),
            builder: (_) => AlertDialog(
              title: const Text('Crear cuenta'),
              content: DropdownButton<String>(
                value: 'local',
                items: const [
                  DropdownMenuItem(
                    value: 'local',
                    child: Text('Local del usuario'),
                  ),
                  DropdownMenuItem(
                    value: 'admin',
                    child: Text('Acceso de administración'),
                  ),
                ],
                onChanged: (_) {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Local del usuario'));
        await tester.pumpAndSettle();
        expect(find.text('Acceso de administración'), findsOneWidget);
        final exiting = other.signOut();
        await tester.pumpAndSettle();
        expect(logouts, 1);
        expect(tab.account, isNull);
        expect(tab.phase, PortalSessionPhase.signedOut);
        expect(
          find.text('Acceso de administración', skipOffstage: false),
          findsNothing,
        );
        expect(find.text('Crear cuenta', skipOffstage: false), findsNothing);
        expect(
          find.text('Información privada', skipOffstage: false),
          findsNothing,
        );
        expect(find.byKey(const ValueKey('portal-login')), findsOneWidget);
        server.complete(http.Response('', 204));
        await exiting;
        expect(logouts, 1);
        await tab.signIn('staff@example.test', 'local');
        await tester.pumpAndSettle();
        expect(find.text('Información privada'), findsOneWidget);
        expect(find.text('Crear cuenta'), findsNothing);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  test(
    'La restauración tardía no reactiva la sesión al recibir un aviso de salida',
    () async {
      final notices = StreamController<void>.broadcast(sync: true);
      addTearDown(notices.close);
      final pending = Completer<http.Response>(), started = Completer<void>();
      final session = RestSession(
        baseUri: base,
        now: () => now,
        logoutSignal: LogoutSignal(
          notices.stream,
          () => fail('Reenvío de aviso'),
        ),
        client: MockClient((_) async {
          started.complete();
          return pending.future;
        }),
      );
      final operation = session.restore();
      await started.future;
      notices.add(null);
      pending.complete(reply(tokens()));
      await operation;
      expect(session.account, isNull);
      expect(session.phase, PortalSessionPhase.signedOut);
      session.dispose();
      expect(notices.hasListener, isFalse);
    },
  );
}
