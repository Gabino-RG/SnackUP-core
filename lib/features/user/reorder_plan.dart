class ReorderPlan {
  const ReorderPlan({required this.cartItems, required this.omissions});

  final List<Map<String, dynamic>> cartItems;
  final List<String> omissions;
}

/// Rebuilds a historical order from the current catalog, never its old prices.
ReorderPlan buildReorderPlan(
  List<dynamic> previousItems,
  Map<String, Map<String, dynamic>?> currentProducts,
) {
  final cartItems = <Map<String, dynamic>>[];
  final omissions = <String>[];
  final seen = <String>{};
  for (final item in previousItems) {
    if (item is! Map) {
      omissions.add('Un producto del pedido tiene datos incompletos.');
      continue;
    }
    final id = item['productId'];
    final oldName = item['name'];
    final label = oldName is String && oldName.trim().isNotEmpty
        ? oldName.trim()
        : 'Producto';
    if (id is! String || id.trim().isEmpty || id.contains('/')) {
      omissions.add('$label: no se pudo identificar el producto.');
      continue;
    }
    if (!seen.add(id)) {
      omissions.add('$label: aparece repetido en el pedido anterior.');
      continue;
    }
    final product = currentProducts[id];
    final currentName = product?['name'];
    final name = currentName is String && currentName.trim().isNotEmpty
        ? currentName
        : label;
    if (product == null || product['isAvailable'] != true) {
      omissions.add('$name: ya no está disponible.');
      continue;
    }
    final quantity = item['quantity'];
    final stock = product['stock'];
    if (quantity is! int || quantity < 1) {
      omissions.add('$name: la cantidad del pedido anterior no es válida.');
      continue;
    }
    if (stock is! int || stock < quantity) {
      omissions.add(
        stock is int && stock > 0
            ? '$name: pediste $quantity y solo quedan $stock.'
            : '$name: no hay existencias.',
      );
      continue;
    }
    final price = product['price'];
    final businessId = product['businessId'];
    if (currentName is! String ||
        currentName.trim().isEmpty ||
        currentName.length > 120 ||
        price is! num ||
        !price.isFinite ||
        price <= 0 ||
        price > 1000000 ||
        businessId is! String ||
        businessId.trim().isEmpty) {
      omissions.add('$name: sus datos actuales necesitan una actualización.');
      continue;
    }
    cartItems.add({
      'productId': id,
      'businessId': businessId,
      'name': currentName,
      'price': price,
      'imageUrl': product['imageUrl'] is String ? product['imageUrl'] : '',
      'hasPhoto': product['hasPhoto'] == true,
      'quantity': quantity,
      'notes': item['notes'] is String ? item['notes'] : '',
    });
  }
  return ReorderPlan(cartItems: cartItems, omissions: omissions);
}
