import 'package:flutter_test/flutter_test.dart';
import 'package:snackup/services/order_fulfillment_service.dart';

void main() {
  Map<String, dynamic> order({
    String status = 'pending',
    bool? reserved,
    int quantity = 2,
  }) => {
    'businessId': 'cafe',
    'status': status,
    if (reserved != null) 'stockReserved': reserved,
    'items': [
      {'productId': 'water', 'quantity': quantity},
    ],
  };
  Map<String, Map<String, dynamic>> products({
    int stock = 3,
    int committed = 0,
    bool visible = true,
  }) => {
    'water': {
      'businessId': 'cafe',
      'name': 'Agua',
      'stock': stock,
      'reservedStock': committed,
      'isAvailable': visible,
    },
  };
  OrderFulfillmentPlan plan(
    Map<String, dynamic> value,
    String next, {
    Map<String, Map<String, dynamic>>? catalog,
    String? reason,
  }) => planOrderFulfillment(
    orderId: 'order',
    order: value,
    nextStatus: next,
    products: catalog ?? products(),
    reason: reason,
  );

  test(
    'acceptance deducts available stock and records the exact reservation',
    () {
      final result = plan(order(), 'preparing');
      expect(result.order['stockReserved'], true);
      expect(result.products['water']!['stock'], 1);
      expect(result.products['water']!['reservedStock'], 2);
      expect(result.products['water']!['stockOperation'], {
        'orderId': 'order',
        'action': 'reserve',
        'quantity': 2,
        'itemIndex': 0,
        'beforeStock': 3,
        'beforeReserved': 0,
      });
    },
  );

  test(
    'the last units can be accepted without changing operator visibility',
    () {
      final result = plan(order(), 'preparing', catalog: products(stock: 2));
      expect(result.products['water']!['stock'], 0);
      expect(result.products['water']!.containsKey('isAvailable'), false);
    },
  );

  test(
    'a second order cannot reserve units already committed by another order',
    () {
      expect(
        () => plan(
          order(),
          'preparing',
          catalog: products(stock: 1, committed: 2),
        ),
        throwsA(isA<OrderFulfillmentException>()),
      );
    },
  );

  test('repeating acceptance is a no-op instead of a second deduction', () {
    expect(
      plan(order(status: 'preparing', reserved: true), 'preparing').isEmpty,
      true,
    );
  });

  test('ready preserves the reservation without another product write', () {
    final result = plan(order(status: 'preparing', reserved: true), 'ready');
    expect(result.products, isEmpty);
    expect(result.order, {'status': 'ready'});
  });

  for (final status in ['preparing', 'ready']) {
    test('cancelling $status returns committed units exactly once', () {
      final result = plan(
        order(status: status, reserved: true),
        'cancelled',
        catalog: products(stock: 1, committed: 2, visible: false),
        reason: ' Sin insumos ',
      );
      expect(result.order['stockReserved'], false);
      expect(result.order['cancellationReason'], 'Sin insumos');
      expect(result.products['water']!['stock'], 3);
      expect(result.products['water']!['reservedStock'], 0);
      expect(result.products['water']!.containsKey('isAvailable'), false);
      expect(
        plan(
          {...order(status: 'cancelled'), 'stockReserved': false},
          'cancelled',
          reason: 'Otro intento',
        ).isEmpty,
        true,
      );
    });
  }

  test('cancelling pending does not touch inventory', () {
    final result = plan(
      order(),
      'cancelled',
      catalog: {},
      reason: 'Sin insumos',
    );
    expect(result.products, isEmpty);
    expect(result.order['stockReserved'], false);
  });

  test('completion consumes the reservation without returning sold units', () {
    final result = plan(
      order(status: 'ready', reserved: true),
      'completed',
      catalog: products(stock: 1, committed: 2),
    );
    expect(result.products['water']!['stock'], 1);
    expect(result.products['water']!['reservedStock'], 0);
    expect(result.order['stockReserved'], false);
    expect(
      plan(order(status: 'completed', reserved: false), 'completed').isEmpty,
      true,
    );
    expect(
      () => plan(order(status: 'completed'), 'cancelled', reason: 'No'),
      throwsA(isA<OrderFulfillmentException>()),
    );
  });

  for (final marker in [null, false]) {
    test(
      'legacy orders with stockReserved=$marker never create replacement units',
      () {
        for (final status in ['preparing', 'ready']) {
          final cancellation = plan(
            order(status: status, reserved: marker),
            'cancelled',
            catalog: {},
            reason: 'Pedido anterior',
          );
          expect(cancellation.products, isEmpty);
        }
        expect(
          plan(
            order(status: 'ready', reserved: marker),
            'completed',
            catalog: {},
          ).products,
          isEmpty,
        );
        expect(
          plan(
            order(status: 'preparing', reserved: marker),
            'ready',
            catalog: {},
          ).products,
          isEmpty,
        );
      },
    );
  }

  test('invalid transitions and blank cancellation reasons are rejected', () {
    for (final next in ['ready', 'completed', 'unknown']) {
      expect(
        () => plan(order(), next),
        throwsA(isA<OrderFulfillmentException>()),
      );
    }
    expect(
      () => plan(order(), 'cancelled', reason: '   '),
      throwsA(isA<OrderFulfillmentException>()),
    );
  });

  test('missing, hidden, foreign or invalid inventory cannot be reserved', () {
    for (final catalog in <Map<String, Map<String, dynamic>>>[
      {},
      products(visible: false),
      {
        'water': {...products()['water']!, 'businessId': 'another-cafe'},
      },
      {
        'water': {...products()['water']!, 'stock': -1},
      },
    ]) {
      expect(
        () => plan(order(), 'preparing', catalog: catalog),
        throwsA(isA<OrderFulfillmentException>()),
      );
    }
    expect(
      () => plan(order(quantity: 0), 'preparing'),
      throwsA(isA<OrderFulfillmentException>()),
    );
  });

  test('duplicate lines and inconsistent reservation markers are rejected', () {
    final value = order();
    value['items'] = [value['items'][0], value['items'][0]];
    expect(
      () => plan(value, 'preparing'),
      throwsA(isA<OrderFulfillmentException>()),
    );
    expect(
      () => plan(
        order(status: 'preparing', reserved: true),
        'cancelled',
        catalog: products(committed: 1),
        reason: 'No',
      ),
      throwsA(isA<OrderFulfillmentException>()),
    );
    expect(
      () => plan(order(reserved: true), 'preparing'),
      throwsA(isA<OrderFulfillmentException>()),
    );
  });
}
