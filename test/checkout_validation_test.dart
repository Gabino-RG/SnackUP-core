import 'package:flutter_test/flutter_test.dart';
import 'package:snackup/services/checkout_validation.dart';

void main() {
  final now = DateTime(2026, 11, 29, 19, 44);
  test('rechaza la hora pasada observada por QA y el minuto actual', () {
    expect(pickupIsFuture(pickupToday(now, 8, 13), now), isFalse);
    expect(pickupIsFuture(pickupToday(now, 19, 44), now), isFalse);
  });
  test('permite hora futura o pedido inmediato', () {
    expect(pickupIsFuture(pickupToday(now, 20, 0), now), isTrue);
    expect(pickupIsFuture(null, now), isTrue);
  });
  test('revalida una selección vencida sin moverla a otro día', () {
    final pickup = pickupToday(now, 20, 0);
    expect(pickupIsFuture(pickup, DateTime(2026, 11, 30, 0, 1)), isFalse);
  });
  const previous = {
    'productId': 'p',
    'name': 'Viejo',
    'price': 20,
    'quantity': 2,
    'notes': 'Sin hielo',
  };
  const product = {
    'businessId': 'b',
    'name': 'Agua',
    'price': 25,
    'isAvailable': true,
    'stock': 3,
    'hasPhoto': true,
  };
  test('recompra usa nombre precio y foto vigentes y conserva selección', () {
    final result = currentReorderItem(previous, product)!;
    expect(result['price'], 25);
    expect(result['name'], 'Agua');
    expect(result['quantity'], 2);
    expect(result['notes'], 'Sin hielo');
    expect(result['hasPhoto'], isTrue);
  });
  test('omite producto eliminado no disponible o sin stock suficiente', () {
    expect(currentReorderItem(previous, null), isNull);
    expect(
      currentReorderItem(previous, {...product, 'isAvailable': false}),
      isNull,
    );
    expect(currentReorderItem(previous, {...product, 'stock': 1}), isNull);
  });
  test('omite precios y cantidades inválidos', () {
    expect(
      currentReorderItem(previous, {...product, 'price': double.nan}),
      isNull,
    );
    expect(currentReorderItem({...previous, 'quantity': 0}, product), isNull);
  });
}
