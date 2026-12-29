import 'dart:async';
import 'package:flutter/foundation.dart';
import '../api/api_client.dart';
import 'models.dart';
import 'operations_repository.dart';

class KitchenController extends ChangeNotifier {
  KitchenController(this.repository, this.businessId);
  final OperationsRepository repository;
  final String businessId;
  BusinessRecord? business;
  List<KitchenOrder> orders = [];
  String? error;
  DateTime? lastSync;
  bool loading = false, closed = false, stale = true, updatingBusiness = false;
  final busy = <String>{};
  final _seen = <String>{};
  final _unread = <String>{};
  bool _initialized = false, _refreshAgain = false;
  int _revision = 0;
  int _ordersRevision = 0;
  int get ordersRevision => _ordersRevision;
  int get newCount => _unread.length;
  VoidCallback? onNewOrders;
  Future<void> refresh() async {
    if (closed) return;
    if (loading) {
      _refreshAgain = true;
      return;
    }
    final revision = _revision;
    loading = true;
    notifyListeners();
    try {
      final result = await Future.wait<dynamic>([
        repository.business(businessId),
        repository.active(businessId),
      ]);
      if (closed || revision != _revision) return;
      final next = result[1] as List<KitchenOrder>;
      final previous = {for (final order in orders) order.id: order.version};
      if (previous.length != next.length ||
          next.any((order) => previous[order.id] != order.version)) {
        _ordersRevision++;
      }
      final pending = next
          .where((o) => o.status == KitchenStatus.pending)
          .map((o) => o.id)
          .toSet();
      _unread.retainAll(pending);
      final fresh = _initialized ? pending.difference(_seen) : <String>{};
      _unread.addAll(fresh);
      _seen
        ..clear()
        ..addAll(next.map((o) => o.id));
      _initialized = true;
      business = result[0] as BusinessRecord;
      orders = next;
      stale = false;
      error = null;
      lastSync = DateTime.now();
      if (fresh.isNotEmpty) onNewOrders?.call();
    } catch (e) {
      if (!closed && revision == _revision) {
        stale = true;
        error = operationsMessage(e);
      }
    } finally {
      if (!closed) {
        loading = false;
        notifyListeners();
        if (_refreshAgain) {
          _refreshAgain = false;
          unawaited(refresh());
        }
      }
    }
  }

  void acknowledge() {
    if (!closed && newCount != 0) {
      _unread.clear();
      notifyListeners();
    }
  }

  Future<void> setOpen(bool value) async {
    if (business == null || updatingBusiness || stale) return;
    _revision++;
    updatingBusiness = true;
    notifyListeners();
    try {
      await repository.setOpen(business!, value);
    } finally {
      if (!closed) {
        updatingBusiness = false;
        await refresh();
      }
    }
  }

  Future<void> act(
    KitchenOrder order,
    String action, {
    String? method,
    String? code,
    String? reason,
    String? notes,
  }) async {
    if (closed || busy.contains(order.id)) return;
    if (stale) {
      throw const ApiException(
        'Actualiza el tablero antes de modificar un pedido.',
      );
    }
    if (!orders.any((o) => o.id == order.id && o.version == order.version)) {
      throw const ApiException(
        'El pedido cambió en otro dispositivo.',
        code: 'INVALID_STATUS_TRANSITION',
      );
    }
    _revision++;
    busy.add(order.id);
    notifyListeners();
    try {
      final updated = await repository.act(
        order,
        action,
        method: method,
        code: code,
        reason: reason,
        notes: notes,
      );
      if (!closed) {
        // A poll can start *during* the write and finish after its response.
        // Never let that older snapshot reintroduce a cancelled order.
        _revision++;
        _ordersRevision++;
        if (loading) _refreshAgain = true;
        if (updated.status != KitchenStatus.pending) _unread.remove(updated.id);
        orders = [
          for (final o in orders)
            if (o.id != updated.id) o,
          if (updated.status.active) updated,
        ]..sort((a, b) => a.createdAt!.compareTo(b.createdAt!));
      }
    } on ApiException catch (e) {
      if (!closed && e.code != 'VERIFICATION_FAILED') stale = true;
      if ([
        'VERSION_CONFLICT',
        'INVALID_STATUS_TRANSITION',
        'TIMEOUT',
        'NETWORK',
      ].contains(e.code)) {
        await refresh();
      }
      rethrow;
    } finally {
      if (!closed) {
        busy.remove(order.id);
        notifyListeners();
      }
    }
  }

  @override
  void dispose() {
    closed = true;
    super.dispose();
  }
}

String operationsMessage(Object e) {
  if (e is ApiException) {
    return switch (e.code) {
      'VERIFICATION_FAILED' =>
        'El código no coincide. Pide al cliente su código de este pedido.',
      'MEAL_VOUCHER_DATE_EXPIRED' =>
        'El vale corresponde a otro día y ya no se puede entregar. Consulta con el responsable del local.',
      'VERSION_CONFLICT' =>
        'Otro dispositivo actualizó este registro. Revisa la información actual antes de repetir.',
      'INVALID_STATUS_TRANSITION' =>
        'El pedido ya cambió de estado. Revisa el tablero actualizado.',
      'LAST_ADMIN' => 'Debe quedar al menos una cuenta administrativa activa.',
      'EMAIL_EXISTS' => 'Ya existe una cuenta con ese correo.',
      'REQUEST_ALREADY_REVIEWED' =>
        'Esta solicitud ya fue revisada. Actualiza la lista.',
      'IDENTITY_CONFIRMATION_REQUIRED' =>
        'Confirma que verificaste la identidad antes de autorizar.',
      'APPROVAL_REQUIRED' => 'Revisa primero la solicitud de acceso.',
      'MASTER_REQUIRED' => 'Solo la cuenta maestra puede administrar accesos.',
      'MASTER_PROTECTED' => 'La cuenta maestra debe conservar su acceso.',
      'INSTITUTIONAL_EMAIL_REQUIRED' =>
        'Usa un correo institucional autorizado por la universidad.',
      'BUSINESS_ALREADY_ASSIGNED' =>
        'Este local ya tiene una cuenta activa. Edita esa cuenta o suspéndela antes de asignar otra.',
      'BUSINESS_HAS_ACTIVE_ORDERS' =>
        'Termina los pedidos activos antes de desactivar el local.',
      _ => e.message,
    };
  }
  return 'No se pudo completar la operación. Actualiza para comprobar el resultado antes de repetir.';
}
