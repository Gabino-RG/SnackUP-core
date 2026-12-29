// Pruebas de widgets aisladas, sin conexión al servidor.
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snackup/features/operations/access_requests_screen.dart';
import 'package:snackup/features/operations/history_screen.dart';
import 'package:snackup/notifications/push_notifications_card.dart';
import 'operations/operations_repository_test.dart' show repo, reply, orderData;

void main() {
  Future<void> click(WidgetTester t, Finder target) async {
    if (target.evaluate().isEmpty &&
        find.byType(ListView).evaluate().length == 1) {
      await t.drag(find.byType(ListView), const Offset(0, -400));
      await t.pumpAndSettle();
    }
    await t.ensureVisible(target);
    await t.pump(const Duration(milliseconds: 350));
    await t.tap(target);
    for (var i = 0; i < 6; i++) {
      await t.pump(const Duration(milliseconds: 150));
    }
    expect(t.takeException(), isNull);
  }

  void size(WidgetTester t, double width) {
    t.view.physicalSize = Size(width, 1050);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
  }

  for (final width in [390.0, 1440.0]) {
    testWidgets('Historial a $width px. Reintentar, detalle, páginas y fecha', (
      t,
    ) async {
      size(t, width);
      final pages = <int>[];
      final repository = repo((req) async {
        expect(req.url.path, endsWith('/businesses/b1/orders/history'));
        final page = int.parse(req.url.queryParameters['page']!);
        pages.add(page);
        if (pages.length == 1) return reply({'data': null});
        return reply({
          'data': [
            {...orderData(status: 'completed'), 'orderNumber': 100 + page},
          ],
          'summary': {'completed': 2, 'cancelled': 1, 'totalSold': 170},
          'pagination': {'page': page, 'totalPages': 2, 'total': 2},
        });
      });
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: HistoryScreen(repository: repository, businessId: 'b1'),
          ),
        ),
      );
      await t.pumpAndSettle();
      await click(t, find.text('Reintentar'));
      expect(find.text(r'$170.00'), findsOneWidget);
      expect(find.text('Cancelación'), findsOneWidget);
      expect(find.bySemanticsLabel('1 cancelación'), findsOneWidget);
      expect(find.bySemanticsLabel('2 pedidos entregados'), findsOneWidget);
      await click(t, find.text('#101 · Ana'));
      expect(find.text('1 × Hamburguesa'), findsOneWidget);
      await click(t, find.text('#101 · Ana'));
      await click(t, find.byTooltip('Página siguiente'));
      expect(find.text('#102 · Ana'), findsOneWidget);
      await click(t, find.byTooltip('Página anterior'));
      await click(t, find.byTooltip('Actualizar'));
      await click(t, find.textContaining('Día '));
      await click(t, find.text('OK'));
      expect(pages, [1, 1, 2, 1, 1, 1]);
    });
    testWidgets(
      'Resumen a $width px. Rango de siete días, actualización y fechas',
      (t) async {
        size(t, width);
        var queries = 0;
        final repository = repo((req) async {
          expect(req.url.path, endsWith('/businesses/b1/stats'));
          final from = DateTime.parse(req.url.queryParameters['from']!);
          final to = DateTime.parse(req.url.queryParameters['to']!);
          expect(to.difference(from).inDays, 6);
          queries++;
          return reply({
            'completed': queries,
            'cancelled': 0,
            'totalSold': 85 * queries,
          });
        });
        await t.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: HistoryScreen(
                repository: repository,
                businessId: 'b1',
                summaryOnly: true,
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
        expect(find.text(r'$85.00'), findsOneWidget);
        expect(find.text('Pedido entregado'), findsOneWidget);
        expect(find.bySemanticsLabel('1 pedido entregado'), findsOneWidget);
        expect(find.bySemanticsLabel('0 cancelaciones'), findsOneWidget);
        await t.pump(const Duration(seconds: 65));
        expect(queries, 1);
        await click(t, find.byTooltip('Actualizar'));
        expect(find.text(r'$170.00'), findsOneWidget);
        await click(t, find.textContaining('Desde '));
        await click(t, find.text('OK'));
        await click(t, find.textContaining('Hasta '));
        await click(t, find.text('OK'));
        expect(queries, 4);
        expect(find.text(r'$340.00'), findsOneWidget);
        await t.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: HistoryScreen(
                repository: repository,
                businessId: 'b1',
                summaryOnly: true,
                ordersRevision: 1,
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
        expect(queries, 5);
        expect(find.bySemanticsLabel('5 pedidos entregados'), findsOneWidget);
      },
    );
    testWidgets(
      'Solicitudes a $width px. Paginación, reintento y validación previa a la decisión',
      (t) async {
        size(t, width);
        final pages = <int>[];
        final writes = <Map<String, dynamic>>[];
        final repository = repo((req) async {
          if (req.method == 'POST') {
            expect(
              req.url.path,
              endsWith('/admin/access-requests/u1/decision'),
            );
            writes.add(jsonDecode(req.body) as Map<String, dynamic>);
            return reply({'ok': true});
          }
          if (req.url.path.endsWith('/admin/businesses')) {
            return reply({
              'data': [],
              'pagination': {'page': 1, 'totalPages': 0, 'total': 0},
            });
          }
          expect(req.url.path, endsWith('/admin/access-requests'));
          final page = int.parse(req.url.queryParameters['page']!);
          pages.add(page);
          if (pages.length == 1) return reply({'data': null});
          if (writes.isNotEmpty) {
            return reply({
              'data': [],
              'pagination': {'page': 1, 'totalPages': 0, 'total': 0},
            });
          }
          return reply({
            'data': [
              {
                'id': 'u$page',
                'email': 'u$page@example.test',
                'displayName': 'Persona $page',
                'version': 8,
                'requestedRole': 'business',
              },
            ],
            'pagination': {'page': page, 'totalPages': 2, 'total': 2},
          });
        });
        await t.pumpWidget(
          MaterialApp(home: AccessRequestsScreen(repository: repository)),
        );
        await t.pumpAndSettle();
        await click(t, find.text('Reintentar'));
        await click(t, find.byTooltip('Página siguiente'));
        expect(find.text('Persona 2'), findsOneWidget);
        await click(t, find.byTooltip('Página anterior'));
        await click(t, find.byTooltip('Actualizar solicitudes'));
        await click(t, find.text('Revisar Persona 1'));
        await click(t, find.text('Guardar'));
        expect(writes, isEmpty);
        expect(
          find.text('Confirma que verificaste la identidad de la persona.'),
          findsOneWidget,
        );
        await click(t, find.text('Pendiente de verificar').first);
        await click(t, find.text('Sí, verifiqué su identidad').last);
        await click(t, find.text('Guardar'));
        expect(writes, isEmpty);
        expect(
          find.text('Crea y selecciona el local antes de autorizar.'),
          findsOneWidget,
        );
        await click(t, find.text('Autorizar acceso').first);
        await click(t, find.text('Rechazar solicitud').last);
        await click(t, find.text('Guardar'));
        expect(writes.single['decision'], 'reject');
        expect(writes.single['expectedVersion'], 8);
        expect(find.text('No hay solicitudes pendientes.'), findsOneWidget);
        expect(pages, [1, 1, 2, 1, 1, 1]);
      },
    );
    testWidgets(
      'Avisos a $width px. Si el navegador no los admite, no envía solicitudes',
      (t) async {
        size(t, width);
        var calls = 0;
        Future<void> open(int session) async {
          await t.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: PushNotificationsCard(
                  sessionKey: session,
                  request: (method, path, {body}) async {
                    calls++;
                  },
                ),
              ),
            ),
          );
          await t.pumpAndSettle();
          expect(
            find.textContaining('no ofrece notificaciones web'),
            findsOneWidget,
          );
          expect(
            t
                .widget<FilledButton>(
                  find.byWidgetPredicate((w) => w is FilledButton),
                )
                .onPressed,
            isNull,
          );
        }

        await open(1);
        await click(t, find.text('Actualizar'));
        await open(2);
        expect(calls, 0);
      },
    );
  }
}
