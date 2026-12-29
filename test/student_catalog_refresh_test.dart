import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:socket_io_client/socket_io_client.dart' as io;
import 'package:snackup/features/home/user_home_screen.dart';
import 'package:snackup/features/user/profile_orders_screen.dart';
import 'package:snackup/features/user/cart_screen.dart';
import 'package:snackup/student/product_reviews.dart';
import 'package:snackup/student/student_api.dart';

class TestSocket extends io.Socket {
  TestSocket()
    : super(
        io.io('http://localhost:8000', <String, dynamic>{
          'autoConnect': false,
          'forceNew': true,
        }).io,
        '/',
        {},
      );

  final subscriptions = <String>{};

  @override
  io.Socket connect() {
    connected = true;
    emitReserved('connect');
    return this;
  }

  @override
  void emitWithAck(
    String event,
    dynamic data, {
    Function? ack,
    bool binary = false,
  }) {
    if (event == 'subscribe') {
      subscriptions.addAll((data['topics'] as List).cast<String>());
    } else if (event == 'unsubscribe') {
      subscriptions.removeAll((data['topics'] as List).cast<String>());
    }
    ack?.call({'ok': true});
  }

  void receive(String type, String id) => emitEvent([
    type,
    {
      'id': id,
      'data': {'id': 'product-1', 'businessId': 'business-1', 'version': id},
    },
  ]);

  @override
  void dispose() {
    connected = false;
    clearListeners();
  }
}

http.Response jsonReply(Object value, [int status = 200]) => http.Response(
  jsonEncode(value),
  status,
  headers: {'content-type': 'application/json'},
);

Map<String, dynamic> page(List<Object> data) => {
  'data': data,
  'pagination': {
    'page': 1,
    'limit': 100,
    'total': data.length,
    'totalPages': data.isEmpty ? 0 : 1,
  },
};

class Harness {
  Harness({this.catalogHandler}) {
    api = StudentApi(
      baseUrl: 'http://localhost:8000/api/v1',
      client: MockClient((request) async {
        final path = request.url.path.replaceFirst('/api/v1', '');
        requests.add(path);
        if (path == '/auth/login') {
          return jsonReply({
            'user': {
              'id': account,
              'role': 'ALUMNO',
              'displayName': 'Estudiante',
            },
            'tokens': {
              'accessToken': 'access',
              'refreshToken': 'refresh',
              'accessTokenExpiresAt': DateTime.now()
                  .add(const Duration(hours: 1))
                  .toUtc()
                  .toIso8601String(),
            },
          });
        }
        if (path == '/auth/logout') return jsonReply({});
        if (catalogHandler != null) return catalogHandler!(request);
        if (path == '/businesses') {
          return jsonReply(
            page([
              {
                'id': 'business-1',
                'name': 'Cafetería',
                'isOpen': true,
                'isActive': true,
              },
            ]),
          );
        }
        if (path == '/products/featured') return jsonReply(page([]));
        throw StateError('Unexpected request $path');
      }),
      socketFactory: (_, __) => socket,
    );
  }

  final Future<http.Response> Function(http.Request)? catalogHandler;
  final socket = TestSocket();
  String account = 'student';
  final requests = <String>[];
  late final StudentApi api;
  bool _disposed = false;
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    api.dispose();
  }

  Future<void> login() => api.login('student@example.test', 'test password');
  int count(String path) => requests.where((value) => value == path).length;
}

void main() {
  Future<void> open(WidgetTester tester, Harness h, Widget screen) async {
    await h.login();
    await tester.pumpWidget(
      ChangeNotifierProvider<StudentApi>.value(
        value: h.api,
        child: MaterialApp(home: screen),
      ),
    );
    await tester.pumpAndSettle();
    h.requests.clear();
  }

  Future<void> close(WidgetTester tester, Harness h) async {
    await tester.pumpWidget(const SizedBox.shrink());
    h.dispose();
  }

  testWidgets(
    'Home retains current-session content during refresh but clears it on account change',
    (tester) async {
      var hold = false;
      final pending = <Completer<http.Response>>[];
      final h = Harness(
        catalogHandler: (request) async {
          if (request.url.path.endsWith('/products/featured') && hold) {
            final next = Completer<http.Response>();
            pending.add(next);
            return next.future;
          }
          return jsonReply(page([]));
        },
      );
      addTearDown(h.dispose);
      await open(tester, h, const UserHomeScreen());
      expect(find.text('Pronto habrá más destacados'), findsOneWidget);
      hold = true;
      h.socket.receive('product.updated', 'refresh-retained');
      await tester.pump(const Duration(seconds: 2));
      await tester.pump();
      expect(find.text('Pronto habrá más destacados'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      h.account = 'other-student';
      await h.login();
      await tester.pump();
      await tester.pump();
      expect(pending, hasLength(2));
      expect(find.text('Pronto habrá más destacados'), findsNothing);
      pending[0].complete(jsonReply(page([])));
      pending[1].complete(jsonReply(page([])));
      await tester.pumpAndSettle();
      expect(find.text('Pronto habrá más destacados'), findsOneWidget);
      await close(tester, h);
    },
  );

  testWidgets(
    'Cart coalesces private snapshot reads at the view without sharing them across callers',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      var hold = false;
      final pending = <Completer<http.Response>>[];
      final h = Harness(
        catalogHandler: (request) async {
          if (request.url.path.endsWith('/users/me/cart/items') && hold) {
            final next = Completer<http.Response>();
            pending.add(next);
            return next.future;
          }
          return jsonReply(page([]));
        },
      );
      addTearDown(h.dispose);
      await open(tester, h, const CartScreen());
      hold = true;
      for (var i = 0; i < 5; i++) {
        h.socket.receive('product.updated', 'cart-$i');
        await tester.pump(const Duration(seconds: 2));
        await tester.pump();
      }
      expect(pending, hasLength(1));
      expect(find.byType(CircularProgressIndicator), findsNothing);
      pending[0].complete(jsonReply(page([])));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1));
      expect(pending, hasLength(2));
      pending[1].complete(jsonReply(page([])));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 5));
      expect(pending, hasLength(2));
      expect(find.byType(LinearProgressIndicator), findsNothing);
      await close(tester, h);
    },
  );

  testWidgets('fixed catalog window cannot be postponed by continuous events', (
    tester,
  ) async {
    final h = Harness();
    addTearDown(h.dispose);
    await h.login();
    final catalog = h.api.catalogRevision, urgent = h.api.revision;
    var notifications = 0;
    h.api.addListener(() => notifications++);
    for (var i = 0; i < 20; i++) {
      h.socket.receive('product.updated', 'continuous-$i');
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(h.api.catalogRevision, catalog + 1);
    expect(h.api.revision, urgent);
    expect(notifications, 1);
    await tester.pump(const Duration(seconds: 2));
    expect(h.api.catalogRevision, inInclusiveRange(catalog + 1, catalog + 2));
    final finalRevision = h.api.catalogRevision;
    h.socket.receive('product.updated', 'continuous-19'); // duplicate envelope
    await tester.pump(const Duration(seconds: 3));
    expect(h.api.catalogRevision, finalRevision);
    h.dispose();
  });

  testWidgets(
    'orders and chat remain immediate and do not reload Home catalog',
    (tester) async {
      final h = Harness();
      addTearDown(h.dispose);
      await open(tester, h, const UserHomeScreen());
      final urgent = h.api.revision, catalog = h.api.catalogRevision;
      h.socket.receive('product.updated', 'stock');
      h.socket.receive('order.updated', 'order');
      expect(h.api.revision, urgent + 1);
      h.socket.receive('chat.message', 'chat');
      expect(h.api.revision, urgent + 2);
      expect(h.api.catalogRevision, catalog);
      await tester.pump();
      expect(h.requests, isEmpty);
      h.socket.receive('resync.required', 'resync');
      expect(h.api.catalogRevision, catalog + 1);
      await tester.pumpAndSettle();
      expect(h.count('/products/featured'), 1);
      expect(h.count('/businesses'), 1);
      await tester.pump(const Duration(seconds: 3));
      expect(h.count('/products/featured'), 1);
      await close(tester, h);
    },
  );

  testWidgets(
    'business changes refresh both lists and manual refresh is immediate',
    (tester) async {
      final h = Harness();
      addTearDown(h.dispose);
      await open(tester, h, const UserHomeScreen());
      h.socket.receive('business.updated', 'business');
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(h.count('/businesses'), 1);
      expect(h.count('/products/featured'), 1);
      h.socket.receive('product.updated', 'pending-stock');
      final refresh = tester
          .widget<RefreshIndicator>(find.byType(RefreshIndicator))
          .onRefresh();
      await tester.pumpAndSettle();
      await refresh;
      expect(h.count('/businesses'), 2);
      expect(h.count('/products/featured'), 2);
      await tester.pump(const Duration(seconds: 3));
      expect(h.count('/products/featured'), 2);
      await close(tester, h);
    },
  );

  testWidgets('hidden Home defers GETs then reconciles on return', (
    tester,
  ) async {
    final h = Harness();
    addTearDown(h.dispose);
    await open(tester, h, const UserHomeScreen());
    final context = tester.element(find.byType(UserHomeScreen));
    final navigator = Navigator.of(context);
    unawaited(
      navigator.push(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('Covered')),
        ),
      ),
    );
    await tester.pumpAndSettle();
    h.socket.receive('product.updated', 'covered-stock');
    h.socket.receive('business.updated', 'covered-business');
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(h.requests, isEmpty);
    navigator.pop();
    await tester.pumpAndSettle();
    expect(h.count('/products/featured'), 1);
    expect(h.count('/businesses'), 1);
    await close(tester, h);
  });

  testWidgets(
    'catalog final snapshot is bounded during updates in a slow GET',
    (tester) async {
      final pending = <Completer<http.Response>>[];
      final h = Harness(
        catalogHandler: (_) {
          final next = Completer<http.Response>();
          pending.add(next);
          return next.future;
        },
      );
      addTearDown(h.dispose);
      await h.login();
      final first = h.api.getObject('/products/product-1');
      await tester.pump();
      h.socket.receive('product.updated', 'during-first');
      await tester.pump(const Duration(seconds: 2));
      final second = h.api.getObject('/products/product-1');
      await tester.pump();
      expect(pending, hasLength(1));
      pending[0].complete(jsonReply({'id': 'product-1', 'stock': 2}));
      await tester.pump();
      expect(pending, hasLength(2));
      h.socket.receive('product.updated', 'during-followup');
      await tester.pump(const Duration(seconds: 2));
      final third = h.api.getObject('/products/product-1');
      await tester.pump();
      expect(pending, hasLength(2));
      pending[1].complete(jsonReply({'id': 'product-1', 'stock': 1}));
      await tester.pump();
      final values = await Future.wait([first, second, third]);
      expect(values.map((x) => x['stock']), everyElement(1));
      expect(
        pending,
        hasLength(2),
      ); // Future completes despite continuous events.
      final before = h.api.catalogRevision;
      await tester.pump(const Duration(seconds: 2));
      expect(h.api.catalogRevision, before + 1);
      final finalRead = h.api.getObject('/products/product-1');
      await tester.pump();
      pending[2].complete(jsonReply({'id': 'product-1', 'stock': 0}));
      await tester.pump();
      expect((await finalRead)['stock'], 0);
      await tester.pump(const Duration(seconds: 10));
      expect(pending, hasLength(3));
      h.dispose();
    },
  );

  test(
    'normalized query shares; filters, private reads and public auth do not',
    () async {
      final pending = Completer<http.Response>();
      final h = Harness(catalogHandler: (_) => pending.future);
      addTearDown(h.dispose);
      await h.login();
      final reads = [
        h.api.getObject(
          '/products/search',
          query: {'q': 'taco', 'limit': '20'},
        ),
        h.api.getObject('/products/search?limit=20', query: {'q': 'taco'}),
        h.api.getObject('/products/search', query: {'q': 'pan', 'limit': '20'}),
        h.api.getObject('/products/search', query: {'q': 'taco', 'page': '2'}),
        h.api.getObject('/users/me/orders/active'),
        h.api.getObject('/users/me/orders/active'),
        h.api.getObject('/auth/options', authenticated: false),
        h.api.getObject('/auth/options', authenticated: false),
      ];
      await Future<void>.delayed(Duration.zero);
      expect(h.count('/products/search'), 3);
      expect(h.count('/users/me/orders/active'), 2);
      expect(h.count('/auth/options'), 2);
      pending.complete(jsonReply(page([])));
      await Future.wait(reads);
    },
  );

  testWidgets('failed flight is released without retry loops', (tester) async {
    var fail = true;
    final h = Harness(
      catalogHandler: (_) async => fail
          ? jsonReply({
              'error': {'code': 'SERVICE_BUSY', 'message': 'Busy'},
            }, 503)
          : jsonReply({'id': 'product-1', 'stock': 3}),
    );
    addTearDown(h.dispose);
    await h.login();
    await expectLater(
      h.api.getObject('/products/product-1'),
      throwsA(isA<ApiException>()),
    );
    await tester.pump(const Duration(seconds: 10));
    expect(h.count('/products/product-1'), 1);
    fail = false;
    expect((await h.api.getObject('/products/product-1'))['stock'], 3);
    expect(h.count('/products/product-1'), 2);
    h.dispose();
  });

  testWidgets(
    'session change rejects old GET and cancels pending event notification',
    (tester) async {
      final pending = <Completer<http.Response>>[];
      final h = Harness(
        catalogHandler: (_) {
          final next = Completer<http.Response>();
          pending.add(next);
          return next.future;
        },
      );
      addTearDown(h.dispose);
      await h.login();
      final old = h.api.getObject('/products/product-1');
      final rejected = expectLater(
        old,
        throwsA(
          isA<ApiException>().having((e) => e.code, 'code', 'SESSION_CHANGED'),
        ),
      );
      await tester.pump();
      h.socket.receive('product.updated', 'old-session');
      h.account = 'second';
      await h.login();
      final revision = h.api.catalogRevision;
      final fresh = h.api.getObject('/products/product-1');
      await tester.pump();
      expect(pending, hasLength(2));
      pending[0].complete(jsonReply({'id': 'old'}));
      pending[1].complete(jsonReply({'id': 'new'}));
      await tester.pump();
      await rejected;
      expect((await fresh)['id'], 'new');
      await tester.pump(const Duration(seconds: 3));
      expect(h.api.catalogRevision, revision);
      h.socket.receive('product.updated', 'before-dispose');
      h.dispose();
      await tester.pump(const Duration(seconds: 3));
      expect(h.api.catalogRevision, revision);
    },
  );

  testWidgets(
    'cart and favorite writes refresh the profile once per mutation',
    (tester) async {
      const product = {
        'id': 'product-1',
        'name': 'Torta',
        'price': 35.50,
        'isAvailable': true,
      };
      var saved = true;
      var cartWrites = 0;
      final h = Harness(
        catalogHandler: (request) async {
          final path = request.url.path;
          if (path.endsWith('/users/me')) {
            return jsonReply({'id': 'student', 'displayName': 'Estudiante'});
          }
          if (path.endsWith('/products/product-1')) return jsonReply(product);
          if (request.method == 'POST' && path.endsWith('/cart/items')) {
            cartWrites++;
            return jsonReply({'quantity': 1});
          }
          if (request.method == 'DELETE' &&
              path.endsWith('/favorites/product-1')) {
            saved = false;
            return http.Response('', 204);
          }
          if (path.endsWith('/favorites') && saved) {
            return jsonReply(
              page([
                {
                  'id': 'favorite-1',
                  'productId': 'product-1',
                  'product': product,
                  'available': true,
                },
              ]),
            );
          }
          return jsonReply(page([]));
        },
      );
      addTearDown(h.dispose);
      await open(tester, h, const ProfileOrdersScreen(initialTab: 2));
      await tester.tap(find.text('Añadir al carrito'));
      // The progress indicator keeps animating behind the confirmation.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text('Añadir'));
      await tester.pumpAndSettle();
      expect(cartWrites, 1);
      expect(h.count('/users/me/favorites'), 1);
      expect(h.count('/users/me/orders/history'), 1);
      expect(tester.takeException(), isNull);

      h.requests.clear();
      await tester.tap(find.byTooltip('Quitar favorito'));
      await tester.pumpAndSettle();
      expect(saved, isFalse);
      expect(h.count('/users/me/favorites'), 1);
      expect(h.count('/users/me/orders/history'), 1);
      expect(find.text('Todavía no tienes favoritos'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await close(tester, h);
    },
  );

  testWidgets(
    'slow favorites keep one request and one reconciliation, without private list fanout',
    (tester) async {
      final pending = <Completer<http.Response>>[];
      var hold = false;
      final h = Harness(
        catalogHandler: (request) async {
          final path = request.url.path;
          if (path.endsWith('/users/me')) {
            return jsonReply({'id': 'student', 'displayName': 'Estudiante'});
          }
          if (path.endsWith('/favorites') && hold) {
            final next = Completer<http.Response>();
            pending.add(next);
            return next.future;
          }
          return jsonReply(page([]));
        },
      );
      addTearDown(h.dispose);
      await open(tester, h, const ProfileOrdersScreen(initialTab: 2));
      hold = true;
      for (var i = 0; i < 5; i++) {
        h.socket.receive('product.updated', 'slow-$i');
        await tester.pump(const Duration(seconds: 2));
        await tester.pump();
      }
      expect(pending, hasLength(1));
      expect(h.count('/users/me/orders/active'), 0);
      expect(h.count('/users/me/orders/history'), 0);
      expect(h.count('/users/me'), 0);
      expect(find.text('Todavía no tienes favoritos'), findsOneWidget);
      pending[0].complete(jsonReply(page([])));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1));
      expect(pending, hasLength(2));
      pending[1].complete(jsonReply(page([])));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 5));
      expect(pending, hasLength(2));
      expect(find.byType(CircularProgressIndicator), findsNothing);
      // A transient failure must not poison subsequent refreshes.
      h.socket.receive('product.updated', 'failed-favorites');
      await tester.pump(const Duration(seconds: 2));
      await tester.pump();
      pending[2].complete(
        jsonReply({
          'error': {'code': 'SERVICE_BUSY', 'message': 'Busy'},
        }, 503),
      );
      await tester.pumpAndSettle();
      h.socket.receive('product.updated', 'retry-favorites');
      await tester.pump(const Duration(seconds: 2));
      await tester.pump();
      expect(pending, hasLength(4));
      pending[3].complete(jsonReply(page([])));
      await tester.pumpAndSettle();
      expect(find.text('Todavía no tienes favoritos'), findsOneWidget);
      await close(tester, h);
    },
  );

  testWidgets(
    'public product reviews refresh on product events without an order revision',
    (tester) async {
      var comment = 'Primera opinión';
      final h = Harness(
        catalogHandler: (_) async => jsonReply(
          page([
            {
              'rating': 5,
              'comment': comment,
              'createdAt': '2026-12-07T10:00:00Z',
            },
          ]),
        ),
      );
      addTearDown(h.dispose);
      await open(
        tester,
        h,
        const Scaffold(body: PublicProductReviews(productId: 'product-1')),
      );
      final revision = h.api.revision;
      comment = 'Opinión actualizada';
      h.socket.receive('product.updated', 'review');
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(h.api.revision, revision);
      expect(find.text(comment), findsOneWidget);
      expect(h.count('/products/product-1/reviews'), 1);
      await close(tester, h);
    },
  );
  testWidgets('stock events coalesce and do not reload business cards', (
    tester,
  ) async {
    final harness = Harness();
    addTearDown(harness.dispose);
    await harness.login();
    await tester.pumpWidget(
      ChangeNotifierProvider<StudentApi>.value(
        value: harness.api,
        child: const MaterialApp(home: UserHomeScreen()),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      harness.socket.subscriptions,
      contains('business:business-1:products'),
    );
    harness.requests.clear();
    for (var i = 0; i < 5; i++) {
      harness.socket.receive('product.updated', 'event-$i');
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump();
    }
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(harness.count('/products/featured'), 1);
    expect(harness.count('/businesses'), 0);
    await tester.pumpWidget(const SizedBox.shrink());
    harness.dispose();
  });

  test('overlapping catalog GETs share only their in-flight request', () async {
    final pending = Completer<http.Response>();
    final harness = Harness(catalogHandler: (_) => pending.future);
    addTearDown(harness.dispose);
    await harness.login();
    final one = harness.api.getObject('/businesses');
    final two = harness.api.getObject('/businesses');
    await Future<void>.delayed(Duration.zero);
    expect(harness.count('/businesses'), 1);
    pending.complete(jsonReply(page([])));
    await Future.wait([one, two]);
    await harness.api.getObject('/businesses');
    expect(harness.count('/businesses'), 2);
  });
}
