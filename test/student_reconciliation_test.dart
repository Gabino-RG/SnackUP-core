import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:snackup/features/home/user_home_screen.dart';
import 'package:snackup/features/user/menu_screen.dart';
import 'package:snackup/features/user/product_detail_screen.dart';
import 'package:snackup/features/user/show_qr_screen.dart';
import 'package:snackup/student/student_api.dart';
import 'student_catalog_refresh_test.dart'
    show Harness, TestSocket, jsonReply, page;

// Isolated widget regressions. HTTP, socket events and clocks are controlled.
class _LostAckSocket extends TestSocket {
  @override
  void emitWithAck(
    String event,
    dynamic data, {
    Function? ack,
    bool binary = false,
  }) {}
}

Future<void> _open(WidgetTester tester, Harness h, Widget view) async {
  addTearDown(h.dispose);
  await h.login();
  await tester.pumpWidget(
    ChangeNotifierProvider<StudentApi>.value(
      value: h.api,
      child: MaterialApp(home: view),
    ),
  );
  await tester.pumpAndSettle();
  h.requests.clear();
}

Future<void> _close(WidgetTester tester, Harness h) async {
  await tester.pumpWidget(const SizedBox.shrink());
  h.dispose();
}

Map<String, dynamic> _local(String id, {bool open = true}) => {
  'id': id,
  'name': 'Local $id',
  'isActive': true,
  'isOpen': open,
};

Map<String, dynamic> _order(String status, {String? code}) => {
  'id': 'o4',
  'businessId': 'l1',
  'userId': 'student',
  'orderNumber': 4,
  'items': [],
  'total': 30,
  'paymentStatus': 'pay_at_pickup',
  'paymentMethod': 'Efectivo',
  'createdAt': '2026-10-01T11:00:00Z',
  'status': status,
  'pickupCode': code,
};

void main() {
  testWidgets(
    'catalog signal discovers an unknown business and retires old rooms',
    (tester) async {
      var active = 'one';
      final h = Harness(
        catalogHandler: (r) async => jsonReply(
          page(r.url.path.endsWith('/businesses') ? [_local(active)] : []),
        ),
      );
      await _open(tester, h, const UserHomeScreen());
      expect(find.text('Local one'), findsOneWidget);
      active = 'two';
      for (var i = 0; i < 10; i++) {
        h.socket.receive('catalog.changed', 'signal-$i');
      }
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(find.text('Local two'), findsOneWidget);
      expect(find.text('Local one'), findsNothing);
      expect(h.socket.subscriptions, contains('business:two'));
      expect(h.socket.subscriptions, isNot(contains('business:one')));
      expect(h.count('/businesses'), inInclusiveRange(1, 2));
      await _close(tester, h);
    },
  );

  testWidgets(
    'hidden tab pauses checks and reopens the business on resume without an event',
    (tester) async {
      var open = false;
      final h = Harness(
        catalogHandler: (r) async => jsonReply(
          page(
            r.url.path.endsWith('/businesses')
                ? [_local('one', open: open)]
                : [],
          ),
        ),
      );
      await _open(tester, h, const UserHomeScreen());
      expect(find.text('Cerrado'), findsOneWidget);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      open = true;
      await tester.pump(const Duration(minutes: 23));
      expect(h.requests, isEmpty);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(h.count('/businesses'), 1);
      expect(find.text('Abierto'), findsOneWidget);
      await _close(tester, h);
    },
  );

  testWidgets(
    'a missed reopening is recovered by the visible catalog without a tight loop',
    (tester) async {
      var open = false;
      final h = Harness(
        catalogHandler: (r) async => jsonReply(
          page(
            r.url.path.endsWith('/businesses')
                ? [_local('one', open: open)]
                : [],
          ),
        ),
      );
      await _open(tester, h, const UserHomeScreen());
      open = true;
      await tester.pump(const Duration(seconds: 44));
      expect(h.requests, isEmpty);
      await tester.pump(const Duration(seconds: 32));
      await tester.pumpAndSettle();
      expect(h.count('/businesses'), 1);
      expect(find.text('Abierto'), findsOneWidget);
      await _close(tester, h);
    },
  );

  testWidgets('menu title and open state use the same fresh REST snapshot', (
    tester,
  ) async {
    var changed = false;
    final h = Harness(
      catalogHandler: (r) async => r.url.path.endsWith('/products')
          ? jsonReply(page([]))
          : jsonReply({
              ..._local('one', open: changed),
              'name': changed ? 'Nuevo' : 'Original',
            }),
    );
    await _open(
      tester,
      h,
      const MenuScreen(businessId: 'one', businessName: 'Original'),
    );
    expect(find.textContaining('Este local está cerrado'), findsOneWidget);
    changed = true;
    h.socket.receive('business.updated', 'open');
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.text('Nuevo'), findsOneWidget);
    expect(find.textContaining('Este local está cerrado'), findsNothing);
    await _close(tester, h);
  });

  testWidgets('product detail reads the reopened local after reconnecting', (
    tester,
  ) async {
    var open = false;
    final h = Harness(
      catalogHandler: (r) async {
        final path = r.url.path;
        if (path.endsWith('/products/p1')) {
          return jsonReply({
            'id': 'p1',
            'name': 'Burrito',
            'businessId': 'one',
            'price': 35,
            'isAvailable': true,
            'stock': 4,
            'totalReviews': 0,
          });
        }
        if (path.endsWith('/businesses/one')) {
          return jsonReply(_local('one', open: open));
        }
        return jsonReply(page([]));
      },
    );
    await _open(tester, h, const ProductDetailScreen(productId: 'p1'));
    expect(find.text('Local cerrado'), findsOneWidget);
    h.socket.connected = false;
    h.socket.emitReserved('disconnect', 'transport close');
    await tester.pumpAndSettle();
    open = true;
    h.socket.connect();
    await tester.pumpAndSettle();
    expect(find.text('Disponible'), findsOneWidget);
    expect(find.text('Local cerrado'), findsNothing);
    await _close(tester, h);
  });

  testWidgets(
    'one lost subscription ACK is repaired without repeated socket restarts',
    (tester) async {
      final sockets = <TestSocket>[];
      final api = StudentApi(
        baseUrl: 'http://localhost:8000/api/v1',
        client: MockClient(
          (_) async => jsonReply({
            'user': {'id': 'student', 'role': 'ALUMNO'},
            'tokens': {'accessToken': 'local', 'refreshToken': 'local'},
          }),
        ),
        socketFactory: (_, __) {
          final socket = sockets.isEmpty ? _LostAckSocket() : TestSocket();
          sockets.add(socket);
          return socket;
        },
      );
      await api.login('qa@example.test', 'only a fixture');
      await tester.pump(const Duration(seconds: 11));
      expect(sockets, hasLength(1));
      await tester.pump(const Duration(seconds: 10));
      expect(sockets, hasLength(2));
      expect(sockets.last.subscriptions, contains('user:student:orders'));
      await tester.pump(const Duration(seconds: 60));
      expect(sockets, hasLength(2));
      api.dispose();
    },
  );

  testWidgets(
    'rapid kitchen changes recover the final ready state after losing the last event',
    (tester) async {
      var order = _order('pending');
      final h = Harness(catalogHandler: (_) async => jsonReply(order));
      await _open(tester, h, const ShowQrScreen(orderId: 'o4'));
      for (final status in ['accepted', 'preparing']) {
        order = _order(status);
        h.socket.receive('order.updated', status);
        await tester.pump(const Duration(milliseconds: 720));
        await tester.pumpAndSettle();
      }
      expect(find.text('En preparación'), findsOneWidget);
      order = _order('ready', code: 'ABC123');
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(find.text('ABC123'), findsOneWidget);
      expect(h.count('/orders/o4'), 3);
      order = _order('completed');
      h.socket.receive('order.updated', 'done');
      await tester.pumpAndSettle();
      expect(find.text('ABC123'), findsNothing);
      h.requests.clear();
      await tester.pump(const Duration(minutes: 2));
      expect(h.requests, isEmpty);
      await _close(tester, h);
    },
  );

  testWidgets(
    'a burst during a slow read triggers one follow-up for a missing code',
    (tester) async {
      var order = _order('preparing');
      final first = Completer<http.Response>();
      var hold = false;
      final h = Harness(
        catalogHandler: (_) async => hold ? first.future : jsonReply(order),
      );
      await _open(tester, h, const ShowQrScreen(orderId: 'o4'));
      hold = true;
      for (var i = 0; i < 8; i++) {
        h.socket.receive('order.updated', 'transition-$i');
        await tester.pump();
      }
      expect(h.count('/orders/o4'), 1);
      hold = false;
      order = _order('ready');
      first.complete(jsonReply(_order('preparing')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();
      expect(h.count('/orders/o4'), 2);
      expect(find.byKey(const ValueKey('pickup-code')), findsNothing);
      order = _order('ready', code: 'ABC123');
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(find.text('ABC123'), findsOneWidget);
      expect(h.count('/orders/o4'), 3);
      await _close(tester, h);
    },
  );
}
