import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:snackup/api/api_client.dart';
import 'package:snackup/catalog/local_catalog_repository.dart';
import 'package:snackup/features/operations/business_portal.dart';
import 'package:snackup/features/operations/order_dialogs.dart';
import 'package:snackup/operations/kitchen_controller.dart';
import 'operations_repository_test.dart' show repo, reply, orderData;

const business = {'id': 'b1', 'name': 'Central', 'isOpen': true, 'version': 1};

void main() {
  test(
    'Una lectura iniciada durante la cancelación no revive un pedido',
    () async {
      final cancel = Completer<http.Response>(),
          late = Completer<http.Response>();
      final started = Completer<void>(), read = Completer<void>();
      var reads = 0, writes = 0;
      final controller = KitchenController(
        repo((request) async {
          if (request.url.path.endsWith('/businesses/b1')) {
            return reply(business);
          }
          if (request.method == 'POST') {
            writes++;
            started.complete();
            return cancel.future;
          }
          reads++;
          if (reads == 2) {
            read.complete();
            return late.future;
          }
          return reply({
            'data': [if (reads == 1) orderData()],
          });
        }),
        'b1',
      );
      addTearDown(controller.dispose);
      await controller.refresh();
      final order = controller.orders.single;
      final action = controller.act(order, 'cancel', reason: 'store_issue');
      await started.future;
      final pending = controller.refresh();
      await read.future;
      cancel.complete(reply(orderData(status: 'cancelled', version: 2)));
      await action;
      expect(controller.orders, isEmpty);
      late.complete(
        reply({
          'data': [orderData()],
        }),
      );
      await pending;
      await Future<void>.delayed(Duration.zero);
      expect(controller.orders, isEmpty);
      expect(controller.newCount, 0);
      expect(reads, 3);
      await expectLater(
        controller.act(order, 'accept'),
        throwsA(isA<ApiException>()),
      );
      expect(writes, 1);
    },
  );

  testWidgets(
    'Una cancelación remota invalida el diálogo abierto sin repetir el envío',
    (tester) async {
      var hasOrder = true;
      final controller = KitchenController(
        repo((request) async {
          expect(request.method, 'GET');
          if (request.url.path.endsWith('/businesses/b1')) {
            return reply(business);
          }
          return reply({
            'data': [if (hasOrder) orderData()],
          });
        }),
        'b1',
      );
      addTearDown(controller.dispose);
      await controller.refresh();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: OrderActionDialog(
              order: controller.orders.single,
              controller: controller,
              cancel: true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      hasOrder = false;
      await controller.refresh();
      await tester.pumpAndSettle();
      expect(find.textContaining('El pedido ya cambió'), findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Confirmar cancelación'),
            )
            .onPressed,
        isNull,
      );
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'La pestaña sin foco sigue recibiendo cancelaciones y actualiza el resumen',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      var hasOrder = true, summaries = 0, activeReads = 0;
      final repository = repo((request) async {
        if (request.url.path.endsWith('/businesses/b1')) return reply(business);
        if (request.url.path.endsWith('/stats')) {
          summaries++;
          return reply({
            'completed': 0,
            'cancelled': hasOrder ? 0 : 1,
            'totalSold': 0,
          });
        }
        activeReads++;
        return reply({
          'data': [if (hasOrder) orderData()],
        });
      });
      await tester.pumpWidget(
        MaterialApp(
          home: BusinessPortal(
            businessId: 'b1',
            catalog: LocalCatalogRepository(MemoryCatalogStore()),
            repository: repository,
            token: () => Future.value('session'),
            onSignOut: () {},
            enableRealtime: false,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Pedido #101'), findsOneWidget);
      expect(find.bySemanticsLabel('1 pedido nuevo'), findsOneWidget);
      await tester.tap(find.text('Resumen'));
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('0 cancelaciones'), findsOneWidget);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      hasOrder = false;
      await tester.pump(const Duration(seconds: 10));
      await tester.pumpAndSettle();
      // Hidden Flutter pages suppress frame rendering. Check the read while
      // hidden, then verify the frame before the foreground resync starts.
      expect(activeReads, 2);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pumpAndSettle();
      expect(summaries, 2);
      expect(find.bySemanticsLabel('1 cancelación'), findsOneWidget);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cocina'));
      await tester.pumpAndSettle();
      expect(find.text('Pedido #101'), findsNothing);
      expect(find.bySemanticsLabel('0 pedidos nuevos'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
