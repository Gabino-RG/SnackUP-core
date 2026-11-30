/// Pickup times belong to today's local calendar; never silently roll to tomorrow.
DateTime pickupToday(DateTime now, int hour, int minute) =>
    DateTime(now.year, now.month, now.day, hour, minute);

bool pickupIsFuture(DateTime? pickup, DateTime now) =>
    pickup == null || pickup.isAfter(now);

/// Rebuild historical selections from the current catalogue, not saved prices.
Map<String, dynamic>? currentReorderItem(
  Map<String, dynamic> previous,
  Map<String, dynamic>? product,
) {
  if (product == null || product['isAvailable'] != true) return null;
  final price = product['price'];
  final stock = product['stock'];
  final quantity = previous['quantity'];
  if (price is! num ||
      !price.isFinite ||
      price <= 0 ||
      stock is! int ||
      quantity is! int ||
      quantity <= 0 ||
      quantity > stock) {
    return null;
  }
  return {
    'productId': previous['productId'],
    'businessId': product['businessId'],
    'name': product['name'],
    'price': price,
    'imageUrl': product['imageUrl'] ?? '',
    'hasPhoto': product['hasPhoto'] == true,
    'quantity': quantity,
    'notes': previous['notes'] ?? '',
  };
}
