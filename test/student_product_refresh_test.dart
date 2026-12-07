import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:snackup/features/user/product_detail_screen.dart';
import 'package:snackup/student/student_api.dart';

// These widget regressions deliberately hold API futures. The API's HTTP and
// socket handling has separate MockClient/callback tests in student_catalog_refresh.
// Neither suite claims a real server or a physical-browser acceptance test.
class DetailApi extends StudentApi {
  DetailApi()
    : super(baseUrl: 'http://localhost/api/v1', realtimeEnabled: false);

  int session = 1;
  bool holdProducts = false;
  int listReads = 0;
  final productReads = <Completer<Map<String, dynamic>>>[];
  final favorites = <Map<String, dynamic>>[];
  final cart = <Map<String, dynamic>>[];
  Completer<List<Map<String, dynamic>>>? pendingFavorites;
  Completer<dynamic>? favoriteWrite;

  @override
  int get sessionGeneration => session;

  void changeSession() {
    session++;
    notifyListeners();
  }

  Map<String, dynamic> product(String id, {double price = 35}) => {
    'id': id,
    'businessId': 'business-1',
    'name': 'Producto $id sesión $session',
    'price': price,
    'stock': 20,
    'isAvailable': true,
    'totalReviews': 0,
  };

  @override
  Future<Map<String, dynamic>> getObject(
    String path, {
    Map<String, String>? query,
    bool authenticated = true,
  }) async {
    if (path.startsWith('/products/')) {
      final pending = Completer<Map<String, dynamic>>();
      productReads.add(pending);
      if (!holdProducts) pending.complete(product(path.split('/').last));
      return pending.future;
    }
    if (path.startsWith('/businesses/')) {
      return {
        'id': 'business-1',
        'name': 'Local',
        'isOpen': true,
        'isActive': true,
      };
    }
    throw StateError('Unexpected request $path');
  }

  @override
  Future<List<Map<String, dynamic>>> getAll(
    String path, {
    Map<String, String>? query,
  }) async {
    listReads++;
    if (path == '/users/me/favorites') {
      return pendingFavorites?.future ?? Future.value([...favorites]);
    }
    if (path == '/users/me/cart/items') return [...cart];
    throw StateError('Unexpected list request $path');
  }

  @override
  Future<dynamic> request(
    String method,
    String path, {
    Map<String, dynamic>? body,
    Map<String, String>? query,
    Map<String, String>? headers,
    bool authenticated = true,
  }) async {
    if (method == 'PUT' && path.startsWith('/users/me/favorites/')) {
      return favoriteWrite!.future;
    }
    throw StateError('Unexpected mutation $method $path');
  }

  @override
  String mediaUrl(Object? value) => '';
}

Widget detailApp(DetailApi api, {String id = 'one'}) =>
    ChangeNotifierProvider<StudentApi>.value(
      value: api,
      child: MaterialApp(home: ProductDetailScreen(productId: id)),
    );

Future<void> flush(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.pump();
  }
}

void main() {
  testWidgets(
    'slow reads keep content and coalesce repeated events without a queue',
    (tester) async {
      final api = DetailApi();
      addTearDown(api.dispose);
      await tester.pumpWidget(detailApp(api));
      await tester.pumpAndSettle();
      api.holdProducts = true;
      api.refreshCatalog();
      await flush(tester);
      for (var i = 0; i < 6; i++) {
        api.refreshCatalog();
        await tester.pump(const Duration(seconds: 2));
      }
      expect(api.productReads, hasLength(2));
      expect(api.listReads, 2);
      expect(find.textContaining('35.00'), findsWidgets);
      expect(find.byType(CircularProgressIndicator), findsNothing);

      api.productReads[1].complete(api.product('one', price: 40));
      await flush(tester);
      expect(find.textContaining('40.00'), findsWidgets);
      expect(api.productReads, hasLength(3));
      expect(api.listReads, 4);
      for (var i = 0; i < 4; i++) {
        api.refreshCatalog();
        await tester.pump(const Duration(seconds: 2));
      }
      expect(api.productReads, hasLength(3));
      api.productReads[2].complete(api.product('one', price: 45));
      await flush(tester);
      expect(find.textContaining('45.00'), findsWidgets);
      expect(api.productReads, hasLength(3));
      await tester.pump(const Duration(seconds: 2));
      expect(api.productReads, hasLength(4));
      api.productReads[3].complete(api.product('one', price: 50));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 10));
      expect(api.productReads, hasLength(4));
      expect(api.listReads, 8);
      expect(find.textContaining('50.00'), findsWidgets);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('events during initial load do not starve the first result', (
    tester,
  ) async {
    final api = DetailApi()..holdProducts = true;
    addTearDown(api.dispose);
    await tester.pumpWidget(detailApp(api));
    for (var i = 0; i < 3; i++) {
      api.refreshCatalog();
      await tester.pump(const Duration(seconds: 2));
    }
    expect(api.productReads, hasLength(1));
    api.productReads.first.complete(api.product('one'));
    await flush(tester);
    expect(find.textContaining('35.00'), findsWidgets);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(api.productReads, hasLength(2));
    api.productReads.last.complete(api.product('one', price: 40));
    await tester.pumpAndSettle();
    expect(find.textContaining('40.00'), findsWidgets);
  });

  testWidgets('changing session clears drafts and ignores old product result', (
    tester,
  ) async {
    final api = DetailApi();
    addTearDown(api.dispose);
    await tester.pumpWidget(detailApp(api));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byType(TextField));
    await tester.enterText(find.byType(TextField), 'Borrador de otra cuenta');
    api.holdProducts = true;
    api.refreshCatalog();
    await flush(tester);
    final oldResult = api.product('one', price: 99);
    api.holdProducts = false;
    api.changeSession();
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      isEmpty,
    );
    final readsAfterLogin = api.listReads;
    api.productReads[1].complete(oldResult);
    await tester.pumpAndSettle();
    expect(api.listReads, readsAfterLogin);
    expect(find.textContaining('99.00'), findsNothing);
    expect(find.text('Producto one sesión 2'), findsWidgets);
  });

  testWidgets(
    'changing product ID resets quantity and notes and ignores old work',
    (tester) async {
      final api = DetailApi();
      api.cart.add({
        'productId': 'one',
        'quantity': 3,
        'notes': 'Notas antiguas',
      });
      addTearDown(api.dispose);
      await tester.pumpWidget(detailApp(api));
      await tester.pumpAndSettle();
      api.holdProducts = true;
      api.refreshCatalog();
      await flush(tester);
      api.holdProducts = false;
      await tester.pumpWidget(detailApp(api, id: 'two'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        isEmpty,
      );
      expect(
        find.textContaining('Añadir al carrito · \$35.00'),
        findsOneWidget,
      );
      api.productReads[1].complete(api.product('one', price: 99));
      await tester.pumpAndSettle();
      expect(find.textContaining('99.00'), findsNothing);
      expect(find.text('Producto two sesión 1'), findsWidgets);
    },
  );

  testWidgets(
    'old favorites finishing after a new session cannot restore notes',
    (tester) async {
      final api = DetailApi()
        ..pendingFavorites = Completer<List<Map<String, dynamic>>>();
      addTearDown(api.dispose);
      await tester.pumpWidget(detailApp(api));
      await flush(tester);
      final oldFavorites = api.pendingFavorites!;
      api.pendingFavorites = null;
      api.cart.add({
        'productId': 'one',
        'quantity': 2,
        'notes': 'Cuenta actual',
      });
      api.changeSession();
      await tester.pumpAndSettle();
      oldFavorites.complete([
        {'productId': 'one', 'notes': 'Cuenta anterior'},
      ]);
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        'Cuenta actual',
      );
      expect(
        find.textContaining('Actualizar carrito · \$70.00'),
        findsOneWidget,
      );
      expect(find.text('Producto one sesión 2'), findsWidgets);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'hidden detail clears old identity without fetching until visible',
    (tester) async {
      final api = DetailApi();
      addTearDown(api.dispose);
      await tester.pumpWidget(detailApp(api));
      await tester.pumpAndSettle();
      final navigator = tester.state<NavigatorState>(find.byType(Navigator));
      unawaited(
        navigator.push(
          MaterialPageRoute<void>(
            builder: (_) => const Scaffold(body: Text('Otra pantalla')),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final priorReads = api.productReads.length;
      api.changeSession();
      await tester.pumpAndSettle();
      expect(api.productReads, hasLength(priorReads));
      expect(
        find.text('Producto one sesión 1', skipOffstage: false),
        findsNothing,
      );
      navigator.pop();
      await tester.pumpAndSettle();
      expect(api.productReads, hasLength(priorReads + 1));
      expect(find.text('Producto one sesión 2'), findsWidgets);
    },
  );

  testWidgets('product changed while covered loads when its route returns', (
    tester,
  ) async {
    final api = DetailApi();
    final productId = ValueNotifier('one');
    addTearDown(api.dispose);
    addTearDown(productId.dispose);
    await tester.pumpWidget(
      ChangeNotifierProvider<StudentApi>.value(
        value: api,
        child: MaterialApp(
          home: ValueListenableBuilder<String>(
            valueListenable: productId,
            builder: (_, id, __) => ProductDetailScreen(productId: id),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    unawaited(
      navigator.push(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('Otra pantalla')),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final readsBefore = api.productReads.length;
    productId.value = 'two';
    await tester.pumpAndSettle();
    expect(api.productReads, hasLength(readsBefore));
    navigator.pop();
    await tester.pumpAndSettle();
    expect(api.productReads, hasLength(readsBefore + 1));
    expect(find.text('Producto two sesión 1'), findsWidgets);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'a failed background read keeps the last result and does not loop',
    (tester) async {
      final api = DetailApi();
      addTearDown(api.dispose);
      await tester.pumpWidget(detailApp(api));
      await tester.pumpAndSettle();
      api.holdProducts = true;
      api.refreshCatalog();
      await flush(tester);
      api.productReads.last.completeError(
        const ApiException(503, 'SERVICE_BUSY', 'Inténtalo de nuevo.'),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('35.00'), findsWidgets);
      expect(find.text('Inténtalo de nuevo.'), findsOneWidget);
      expect(find.text('Reintentar'), findsOneWidget);
      await tester.pump(const Duration(seconds: 10));
      expect(api.productReads, hasLength(2));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('disposed product cancels pending reconciliation', (
    tester,
  ) async {
    final api = DetailApi()..holdProducts = true;
    addTearDown(api.dispose);
    await tester.pumpWidget(detailApp(api));
    api.refreshCatalog();
    await flush(tester);
    api.productReads.first.complete(api.product('one'));
    await flush(tester);
    api.refreshCatalog();
    await flush(tester);
    api.productReads.last.complete(api.product('one'));
    await flush(tester);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 10));
    expect(api.productReads, hasLength(2));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'favorite response from previous session cannot repopulate new view',
    (tester) async {
      final api = DetailApi()..favoriteWrite = Completer<dynamic>();
      addTearDown(api.dispose);
      await tester.pumpWidget(detailApp(api));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Guardar favorito'));
      await flush(tester);
      api.changeSession();
      await tester.pumpAndSettle();
      api.favoriteWrite!.complete({'productId': 'one', 'notes': 'Otra cuenta'});
      await tester.pumpAndSettle();
      expect(find.byTooltip('Guardar favorito'), findsOneWidget);
      expect(find.byTooltip('Quitar favorito'), findsNothing);
      expect(find.text('Guardado en tus favoritos'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
