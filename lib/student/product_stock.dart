/// Applies the same per-item limit in the product page and cart.
/// A missing stock value means inventory is not tracked by the kitchen.
int productQuantityLimit(Map<String, dynamic>? product) {
  if (product == null) return 0;
  final stock = product['stock'];
  return stock is num ? stock.toInt().clamp(0, 99) : 99;
}
