import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

class OrderFulfillmentException implements Exception {
  final String message;
  const OrderFulfillmentException(this.message);

  @override
  String toString() => message;
}

/// A deterministic transition plan; Firestore applies it in one transaction.
class OrderFulfillmentPlan {
  final Map<String, dynamic> order;
  final Map<String, Map<String, dynamic>> products;
  const OrderFulfillmentPlan(this.order, this.products);

  bool get isEmpty => order.isEmpty;
}

bool _reserved(Map<String, dynamic> order) {
  final value = order['stockReserved'];
  if (value != null && value is! bool) {
    throw const OrderFulfillmentException(
      'El pedido tiene datos de inventario inválidos.',
    );
  }
  return value == true;
}

String? _inventoryAction(Map<String, dynamic> order, String nextStatus) {
  final status = order['status'];
  if (status == nextStatus) return null;
  if (status == 'pending' && nextStatus == 'preparing') return 'reserve';
  if (_reserved(order)) {
    if (nextStatus == 'cancelled' &&
        (status == 'preparing' || status == 'ready')) {
      return 'release';
    }
    if (status == 'ready' && nextStatus == 'completed') return 'consume';
  }
  return null;
}

/// Missing stockReserved means an older order whose stock was never deducted.
/// Such an order can finish or cancel without inventing replacement units.
OrderFulfillmentPlan planOrderFulfillment({
  required String orderId,
  required Map<String, dynamic> order,
  required String nextStatus,
  Map<String, Map<String, dynamic>> products = const {},
  String? reason,
}) {
  final status = order['status'];
  if (status == nextStatus) return const OrderFulfillmentPlan({}, {});
  final reserved = _reserved(order);
  final canCancel =
      nextStatus == 'cancelled' &&
      const {'pending', 'preparing', 'ready'}.contains(status);
  final forward =
      (status == 'pending' && nextStatus == 'preparing') ||
      (status == 'preparing' && nextStatus == 'ready') ||
      (status == 'ready' && nextStatus == 'completed');
  if (!canCancel && !forward) {
    throw const OrderFulfillmentException(
      'El estado del pedido cambió. Actualiza antes de continuar.',
    );
  }
  final trimmedReason = reason?.trim();
  if (canCancel &&
      (trimmedReason == null ||
          trimmedReason.isEmpty ||
          trimmedReason.length > 250)) {
    throw const OrderFulfillmentException(
      'Escribe un motivo de cancelación de hasta 250 caracteres.',
    );
  }
  if (status == 'pending' && reserved) {
    throw const OrderFulfillmentException(
      'El pedido tiene una reserva de inventario inválida.',
    );
  }

  final action = _inventoryAction(order, nextStatus);
  final updates = <String, Map<String, dynamic>>{};
  if (action != null) {
    final items = order['items'];
    if (items is! List || items.isEmpty || items.length > 8) {
      throw const OrderFulfillmentException(
        'El pedido tiene productos inválidos.',
      );
    }
    for (var index = 0; index < items.length; index++) {
      final item = items[index];
      if (item is! Map ||
          item['productId'] is! String ||
          (item['productId'] as String).isEmpty ||
          item['quantity'] is! int ||
          (item['quantity'] as int) <= 0 ||
          (item['quantity'] as int) > 1000000) {
        throw const OrderFulfillmentException(
          'El pedido tiene cantidades inválidas.',
        );
      }
      final id = item['productId'] as String;
      if (updates.containsKey(id)) {
        throw const OrderFulfillmentException(
          'El pedido contiene productos repetidos.',
        );
      }
      final product = products[id];
      if (product == null || product['businessId'] != order['businessId']) {
        throw const OrderFulfillmentException(
          'Uno de los productos ya no existe en este negocio.',
        );
      }
      final stock = product['stock'];
      final committed = product['reservedStock'] ?? 0;
      if (stock is! int || stock < 0 || committed is! int || committed < 0) {
        throw const OrderFulfillmentException(
          'El inventario del producto no es válido.',
        );
      }
      final quantity = item['quantity'] as int;
      if (action == 'reserve' &&
          (product['isAvailable'] != true || stock < quantity)) {
        throw OrderFulfillmentException(
          'No hay stock suficiente de ${product['name'] ?? 'un producto'}.',
        );
      }
      if (action != 'reserve' && committed < quantity) {
        throw const OrderFulfillmentException(
          'La reserva del pedido no coincide con el inventario.',
        );
      }
      final nextStock =
          stock +
          (action == 'release'
              ? quantity
              : action == 'reserve'
              ? -quantity
              : 0);
      final nextCommitted =
          committed + (action == 'reserve' ? quantity : -quantity);
      if (nextStock > 1000000 || nextCommitted > 1000000) {
        throw const OrderFulfillmentException(
          'El inventario supera el máximo permitido.',
        );
      }
      updates[id] = {
        'stock': nextStock,
        'reservedStock': nextCommitted,
        // Exhaustion does not change the operator's explicit visibility flag.
        // This lets cancellation expose restored stock without reopening a
        // product that the operator hid after accepting the order.
        'stockOperation': {
          'orderId': orderId,
          'action': action,
          'quantity': quantity,
          'itemIndex': index,
          'beforeStock': stock,
          'beforeReserved': committed,
        },
      };
    }
  }
  return OrderFulfillmentPlan({
    'status': nextStatus,
    if (action == 'reserve') 'stockReserved': true,
    if (nextStatus == 'completed' || nextStatus == 'cancelled')
      'stockReserved': false,
    if (canCancel) 'cancellationReason': trimmedReason,
  }, updates);
}

/// Only the authenticated business owner can accept or fulfil an order.
/// All reads precede writes; Firestore retries conflicting inventory changes.
class OrderFulfillmentService {
  final FirebaseFirestore _firestore;
  final FirebaseAuth _auth;

  OrderFulfillmentService({FirebaseFirestore? firestore, FirebaseAuth? auth})
    : _firestore = firestore ?? FirebaseFirestore.instance,
      _auth = auth ?? FirebaseAuth.instance;

  Future<void> updateStatus({
    required String orderId,
    required String nextStatus,
    String? reason,
  }) async {
    final uid = _auth.currentUser?.uid;
    if (uid == null) {
      throw const OrderFulfillmentException(
        'Inicia sesión con la cuenta del negocio.',
      );
    }
    final orderRef = _firestore.collection('orders').doc(orderId);
    await _firestore.runTransaction((transaction) async {
      final snapshot = await transaction.get(orderRef);
      final order = snapshot.data();
      if (order == null || order['businessId'] is! String) {
        throw const OrderFulfillmentException(
          'El pedido ya no está disponible.',
        );
      }
      final profile = await transaction.get(
        _firestore.collection('users').doc(uid),
      );
      final business = await transaction.get(
        _firestore.collection('businesses').doc(order['businessId'] as String),
      );
      if (profile.data()?['role'] != 'business' ||
          business.data()?['ownerId'] != uid) {
        throw const OrderFulfillmentException(
          'Solo el negocio del pedido puede realizar esta operación.',
        );
      }
      final products = <String, Map<String, dynamic>>{};
      if (_inventoryAction(order, nextStatus) != null) {
        final items = order['items'];
        if (items is! List || items.isEmpty || items.length > 8) {
          throw const OrderFulfillmentException(
            'El pedido tiene productos inválidos.',
          );
        }
        for (final item in items) {
          if (item is! Map ||
              item['productId'] is! String ||
              (item['productId'] as String).isEmpty) {
            throw const OrderFulfillmentException(
              'El pedido tiene productos inválidos.',
            );
          }
          final id = item['productId'] as String;
          final product = await transaction.get(
            _firestore.collection('products').doc(id),
          );
          if (product.data() != null) products[id] = product.data()!;
        }
      }
      final plan = planOrderFulfillment(
        orderId: orderId,
        order: order,
        nextStatus: nextStatus,
        products: products,
        reason: reason,
      );
      if (plan.isEmpty) return;
      for (final entry in plan.products.entries) {
        final data = {...entry.value};
        data['stockOperation'] = {
          ...data['stockOperation'] as Map<String, dynamic>,
          'at': FieldValue.serverTimestamp(),
        };
        transaction.update(
          _firestore.collection('products').doc(entry.key),
          data,
        );
      }
      transaction.update(orderRef, {
        ...plan.order,
        'statusUpdatedAt': FieldValue.serverTimestamp(),
      });
    });
  }
}
