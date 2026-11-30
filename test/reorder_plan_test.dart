import 'package:flutter_test/flutter_test.dart';
import 'package:snackup/features/user/reorder_plan.dart';

void main() {
  const history = {
    'productId': 'flautas',
    'name': 'Nombre anterior',
    'price': 20,
    'quantity': 2,
    'notes': 'Sin salsa',
  };
  const current = {
    'businessId': 'cafeteria',
    'name': 'Flautas de pollo',
    'price': 25.5,
    'stock': 3,
    'isAvailable': true,
    'imageUrl': 'https://example.com/flautas.jpg',
    'hasPhoto': true,
  };

  test(
    'reorders with the current name, price and image, preserving quantity',
    () {
      final plan = buildReorderPlan([history], {'flautas': current});
      expect(plan.omissions, isEmpty);
      expect(plan.cartItems.single, {
        'productId': 'flautas',
        'businessId': 'cafeteria',
        'name': 'Flautas de pollo',
        'price': 25.5,
        'quantity': 2,
        'notes': 'Sin salsa',
        'imageUrl': 'https://example.com/flautas.jpg',
        'hasPhoto': true,
      });
      expect(
        plan.cartItems.single['price'] * plan.cartItems.single['quantity'],
        51,
      );
    },
  );

  test('omits insufficient stock without silently reducing the quantity', () {
    final plan = buildReorderPlan(
      [history],
      {
        'flautas': {...current, 'stock': 1},
      },
    );
    expect(plan.cartItems, isEmpty);
    expect(plan.omissions.single, contains('pediste 2 y solo quedan 1'));
  });

  test('reports removed, unavailable and sold-out products individually', () {
    final plan = buildReorderPlan(
      [
        history,
        {...history, 'productId': 'removed'},
        {...history, 'productId': 'sold-out'},
      ],
      {
        'flautas': {...current, 'isAvailable': false},
        'removed': null,
        'sold-out': {...current, 'stock': 0},
      },
    );
    expect(plan.cartItems, isEmpty);
    expect(plan.omissions, hasLength(3));
    expect(plan.omissions.last, contains('no hay existencias'));
  });

  test(
    'a partial reorder keeps valid products and explains every omission',
    () {
      final plan = buildReorderPlan(
        [
          history,
          {...history, 'productId': 'removed'},
        ],
        {'flautas': current},
      );
      expect(plan.cartItems.single['productId'], 'flautas');
      expect(plan.omissions, hasLength(1));
    },
  );

  test('rejects invalid quantity and catalog prices instead of old values', () {
    for (final quantity in [0, -1, 1.5, null]) {
      expect(
        buildReorderPlan(
          [
            {...history, 'quantity': quantity},
          ],
          {'flautas': current},
        ).cartItems,
        isEmpty,
      );
    }
    for (final price in [0, -1, double.nan, double.infinity, '25', null]) {
      expect(
        buildReorderPlan(
          [history],
          {
            'flautas': {...current, 'price': price},
          },
        ).cartItems,
        isEmpty,
      );
    }
  });

  test('malformed or repeated history cannot overwrite the same cart line', () {
    final plan = buildReorderPlan(
      [
        history,
        history,
        null,
        {...history, 'productId': 'bad/path'},
      ],
      {'flautas': current},
    );
    expect(plan.cartItems, hasLength(1));
    expect(plan.omissions, hasLength(3));
  });
}
