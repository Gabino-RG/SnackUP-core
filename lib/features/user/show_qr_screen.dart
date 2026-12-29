import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:snackup/student/student_api.dart';
import 'package:snackup/student/student_refresh.dart';
import 'package:snackup/student/student_view_sync.dart';
import 'package:snackup/student/student_widgets.dart';
import 'package:snackup/theme/student_colors.dart';
import 'package:snackup/theme/student_text.dart';

import 'rate_order_screen.dart';
import 'student_chat_screen.dart';
import 'package:snackup/student/product_reviews.dart';

class ShowQrScreen extends StatefulWidget {
  final String orderId;
  const ShowQrScreen({super.key, required this.orderId});

  @override
  State<ShowQrScreen> createState() => _ShowQrScreenState();
}

class _ShowQrScreenState extends State<ShowQrScreen>
    with StudentViewSync<ShowQrScreen> {
  StudentApi? _api;
  String? _ownerId;
  int _revision = -1;
  int _session = -1;
  String? _orderId;
  final _jitter = math.Random();
  Future<Map<String, dynamic>>? _future;
  Future<Map<String, dynamic>>? _inFlight;
  bool _pending = false;
  bool _confirmTransition = false;
  int _missingCodeRetries = 0;
  String? _status;

  // The current checkout issues six alphanumeric characters. Older orders
  // can still have an eight-digit code. Never invent or repair a secret.
  static final _codeFormat = RegExp(r'^(?:[A-Z0-9]{6}|[0-9]{8})$');

  static String? _pickupCode(Object? value) =>
      value is String && _codeFormat.hasMatch(value) ? value : null;

  bool get _sameOrder =>
      _ownerId != null &&
      _ownerId == _api?.user?['id'] &&
      _session == _api?.sessionGeneration &&
      _orderId == widget.orderId;

  bool _interruptedPickup(Object? error) =>
      _sameOrder &&
      _status == 'ready' &&
      error is ApiException &&
      (error.status == 408 ||
          error.status >= 500 ||
          (error.status == 0 &&
              (error.code == 'NETWORK_ERROR' ||
                  error.code == 'REQUEST_TIMEOUT')));

  @override
  Duration? get syncInterval {
    if (_inFlight != null || _ownerId != _api?.user?['id']) return null;
    if (_pending) return Duration(milliseconds: 150 + _jitter.nextInt(251));
    if (_status == 'completed' || _status == 'cancelled') return null;
    if (_confirmTransition ||
        _missingCodeRetries > 0 && _missingCodeRetries <= 2) {
      return Duration(milliseconds: 1500 + _jitter.nextInt(1001));
    }
    // Poll only an open order detail. Preparation is the short window where
    // losing a single notification would keep the pickup code hidden.
    return _status == 'preparing'
        ? Duration(seconds: 10 + _jitter.nextInt(7))
        : Duration(seconds: 20 + _jitter.nextInt(16));
  }

  @override
  void syncVisibleView() => _reload();

  @override
  void didUpdateWidget(covariant ShowQrScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.orderId != widget.orderId && _api != null) _sync(_api!);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync(context.watch<StudentApi>());
  }

  void _sync(StudentApi api) {
    _ownerId ??= api.user?['id'] as String?;
    if (!identical(_api, api) ||
        _session != api.sessionGeneration ||
        _orderId != widget.orderId) {
      _session = api.sessionGeneration;
      _orderId = widget.orderId;
      _future = _inFlight = null;
      _pending = _confirmTransition = false;
      _missingCodeRetries = 0;
      _status = null;
      _api = api;
      _revision = -1;
    }
    if (ModalRoute.of(context)?.isCurrent == false) return;
    if (_revision != api.revision) {
      _confirmTransition = _revision >= 0;
      _revision = api.revision;
      _future = _load();
    }
  }

  Future<Map<String, dynamic>> _load() {
    final current = _inFlight;
    if (current != null) {
      // Coalesce events received during a GET into one final, fresh read.
      _pending = true;
      return current;
    }
    _pending = false;
    final request = _readOrder();
    _inFlight = request;
    restartViewSync();
    void completed(Map<String, dynamic>? result, [Object? error]) {
      if (!mounted || !identical(_inFlight, request)) return;
      _inFlight = null;
      // On a transient read failure retain only the last known status,
      // never the previous order, QR or copy action.
      if (!_interruptedPickup(error)) _status = result?['status'] as String?;
      if (_status == 'ready' && _pickupCode(result?['pickupCode']) == null) {
        _missingCodeRetries++;
      } else {
        _missingCodeRetries = 0;
      }
      if (_status == 'ready' || result == null) _confirmTransition = false;
      restartViewSync();
    }

    request.then<void>(
      completed,
      onError: (Object error, StackTrace _) => completed(null, error),
    );
    return request;
  }

  Future<Map<String, dynamic>> _readOrder() async {
    final user = _ownerId;
    if (!_sameOrder) {
      throw const ApiException(
        401,
        'SESSION_CHANGED',
        'Tu sesión cambió. Vuelve a abrir tu pedido.',
      );
    }
    final id = widget.orderId;
    final order = await _api!.getObject('/orders/${Uri.encodeComponent(id)}');
    if (!_sameOrder ||
        user != _ownerId ||
        order['userId'] != user ||
        order['id'] != id) {
      throw const ApiException(
        403,
        'NOT_OWN_ORDER',
        'Este pedido no pertenece a tu cuenta.',
      );
    }
    return order;
  }

  void _reload() => setState(() {
    _confirmTransition = false;
    _future = _load();
  });

  Widget _pickupRetry() => ErrorPanel(
    error: const ApiException(
      409,
      'MISSING_PICKUP_CODE',
      'No pudimos comprobar el código de recogida. Vuelve a intentarlo antes de recoger tu pedido.',
    ),
    onRetry: _reload,
  );

  String _explanation(String status) => switch (status) {
    'pending' => 'El negocio recibió tu solicitud y todavía debe aceptarla.',
    'accepted' =>
      'El negocio aceptó tu pedido. Pronto comenzará su preparación.',
    'preparing' =>
      'El negocio está preparando tu comida. Te avisaremos cuando esté lista.',
    'ready' =>
      'Tu pedido está listo. Muestra este código únicamente al personal del negocio al recogerlo.',
    'completed' => 'Este pedido ya fue entregado. Gracias por usar SnackUP.',
    'cancelled' =>
      'Este pedido fue cancelado y su código ya no puede usarse para recoger.',
    _ => 'Actualiza para consultar el estado más reciente de tu pedido.',
  };

  Widget _content(Map<String, dynamic> order) {
    // Recheck in the render path as well: a provider account change must never
    // keep the previous account's pickup secret visible during the next GET.
    if (!_sameOrder ||
        order['id'] != widget.orderId ||
        order['userId'] != _ownerId) {
      return const Center(child: Text('Este pedido no pertenece a tu cuenta.'));
    }
    final status = order['status'] as String;
    final ready = status == 'ready';
    final code = _pickupCode(order['pickupCode']);
    final items = (order['items'] as List).cast<Map>();
    final color = status == 'cancelled'
        ? AppColors.error
        : ready || status == 'completed'
        ? AppColors.success
        : AppColors.primary;
    return ListView(
      padding: const EdgeInsets.all(20),
      physics: const AlwaysScrollableScrollPhysics(),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('Pedido #${order['orderNumber']}', style: AppText.h1),
                const SizedBox(height: 12),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Chip(
                    avatar: Icon(
                      ready ? Icons.check_circle_outline : Icons.receipt_long,
                      size: 18,
                      color: color,
                    ),
                    label: Text(statusLabel(status)),
                    backgroundColor: color.withValues(alpha: .1),
                  ),
                ),
                const SizedBox(height: 12),
                if (!ready || code != null)
                  Text(_explanation(status), style: AppText.body),
                if (order['scheduledPickupTime'] != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Text(
                      'Recogida programada: ${dateText(order['scheduledPickupTime'])}',
                    ),
                  ),
                const SizedBox(height: 24),
                if (ready && code != null)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Column(
                        children: [
                          const Text('Código de recogida', style: AppText.h3),
                          const SizedBox(height: 16),
                          LayoutBuilder(
                            builder: (context, constraints) => QrImageView(
                              data: code,
                              version: QrVersions.auto,
                              size: math.min(220.0, constraints.maxWidth),
                              backgroundColor: Colors.white,
                              eyeStyle: const QrEyeStyle(
                                eyeShape: QrEyeShape.square,
                                color: AppColors.primary,
                              ),
                              dataModuleStyle: const QrDataModuleStyle(
                                dataModuleShape: QrDataModuleShape.square,
                                color: AppColors.textPrimary,
                              ),
                            ),
                          ),
                          const SizedBox(height: 16),
                          StudentTextRegion(
                            child: SelectableText(
                              code,
                              key: const ValueKey('pickup-code'),
                              textAlign: TextAlign.center,
                              style: AppText.h1.copyWith(
                                fontSize: 32,
                                letterSpacing: 4,
                                color: AppColors.primary,
                              ),
                            ),
                          ),
                          const SizedBox(height: 8),
                          const Text(
                            'Si el lector no funciona, el personal puede introducir este mismo código.',
                            style: AppText.notes,
                            textAlign: TextAlign.center,
                          ),
                          _CopyPickupCode(code: code),
                        ],
                      ),
                    ),
                  ),
                if (ready && code == null) _pickupRetry(),
                if (!ready && !['completed', 'cancelled'].contains(status))
                  const Card(
                    child: Padding(
                      padding: EdgeInsets.all(20),
                      child: Row(
                        children: [
                          Icon(
                            Icons.schedule,
                            color: AppColors.primary,
                            size: 32,
                          ),
                          SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              'El código se mostrará cuando tu pedido esté listo.',
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                const SizedBox(height: 20),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('Resumen del pedido', style: AppText.h3),
                        const SizedBox(height: 16),
                        ...items.map(
                          (item) => Padding(
                            padding: const EdgeInsets.only(bottom: 12),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('${item['quantity']} × ${item['name']}'),
                                if ((item['notes'] as String? ?? '').isNotEmpty)
                                  Text(
                                    item['notes'].toString(),
                                    style: AppText.notes,
                                  ),
                                Text(
                                  money(
                                    (item['price'] as num) *
                                        (item['quantity'] as num),
                                  ),
                                  style: AppText.notes,
                                ),
                              ],
                            ),
                          ),
                        ),
                        const Divider(),
                        Text(
                          'Total: ${money(order['total'])}',
                          style: AppText.h3,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'Forma de pago: ${paymentLabel(order['paymentMethod'])}',
                        ),
                        Text(
                          order['paymentStatus'] == 'pay_at_pickup'
                              ? 'Pago al recoger'
                              : 'Confirma el pago con el negocio',
                          style: AppText.notes,
                        ),
                        const SizedBox(height: 12),
                        Text(
                          'Creado: ${dateText(order['createdAt'])}',
                          style: AppText.notes,
                        ),
                        if (order['cancelNotes'] != null &&
                            order['cancelNotes'].toString().isNotEmpty)
                          Text(
                            'Motivo de cancelación: ${order['cancelNotes']}',
                          ),
                      ],
                    ),
                  ),
                ),
                if (status == 'completed' && order['isRated'] != true)
                  Padding(
                    padding: const EdgeInsets.only(top: 16),
                    child: FilledButton.icon(
                      onPressed: () async {
                        await Navigator.push(
                          context,
                          MaterialPageRoute<void>(
                            builder: (_) =>
                                RateOrderScreen(orderId: widget.orderId),
                          ),
                        );
                        if (mounted) _reload();
                      },
                      icon: const Icon(Icons.star_outline),
                      label: const Text('Calificar cafetería'),
                    ),
                  ),
                if (order['isRated'] == true)
                  const Padding(
                    padding: EdgeInsets.only(top: 16),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Chip(
                        label: Text('Cafetería calificada'),
                        avatar: Icon(Icons.star, size: 16),
                      ),
                    ),
                  ),
                if (status == 'completed')
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: OutlinedButton.icon(
                      onPressed: () => Navigator.push(
                        context,
                        MaterialPageRoute<void>(
                          builder: (_) =>
                              RateProductScreen(orderId: widget.orderId),
                        ),
                      ),
                      icon: const Icon(Icons.restaurant_outlined),
                      label: const Text('Calificar platillos'),
                    ),
                  ),
                const SizedBox(height: 16),
                OutlinedButton.icon(
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute<void>(
                      builder: (_) => StudentChatScreen(
                        businessId: order['businessId'] as String,
                        orderId: widget.orderId,
                      ),
                    ),
                  ),
                  icon: const Icon(Icons.chat_bubble_outline),
                  label: const Text('Chat con Cocina'),
                ),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  onPressed: _reload,
                  icon: const Icon(Icons.refresh),
                  label: const Text('Actualizar estado'),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: AppColors.componentBase,
    appBar: AppBar(
      title: const Text('Mi pedido'),
      backgroundColor: AppColors.background,
    ),
    body: StudentRefresh(
      onRefresh: () async {
        final next = _load();
        setState(() {
          _future = next;
        });
        try {
          await next;
        } catch (_) {
          /* The error remains visible with retry. */
        }
      },
      child: FutureBuilder<Map<String, dynamic>>(
        key: ValueKey(Object.hash(_api, _session, _ownerId, widget.orderId)),
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              children: [
                if (_interruptedPickup(snapshot.error))
                  _pickupRetry()
                else
                  ErrorPanel(error: snapshot.error!, onRetry: _reload),
              ],
            );
          }
          if (!snapshot.hasData ||
              (snapshot.connectionState == ConnectionState.waiting &&
                  snapshot.data?['status'] == 'ready')) {
            return const Center(child: CircularProgressIndicator());
          }
          return Column(
            children: [
              if (snapshot.connectionState == ConnectionState.waiting)
                const LinearProgressIndicator(),
              Expanded(child: _content(snapshot.data!)),
            ],
          );
        },
      ),
    ),
  );
}

// Keep feedback in the pickup card. It cannot follow the user to a new route
// or dismiss someone else's message on the shared ScaffoldMessenger.
class _CopyPickupCode extends StatefulWidget {
  const _CopyPickupCode({required this.code});
  final String code;

  @override
  State<_CopyPickupCode> createState() => _CopyPickupCodeState();
}

class _CopyPickupCodeState extends State<_CopyPickupCode> {
  Timer? _timer;
  int _attempt = 0;
  bool? _copied;

  void _reset() {
    _attempt++;
    _timer?.cancel();
    _copied = null;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (ModalRoute.isCurrentOf(context) == false) _reset();
  }

  @override
  void didUpdateWidget(covariant _CopyPickupCode oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.code != widget.code) _reset();
  }

  Future<void> _copy() async {
    final attempt = ++_attempt;
    bool copied;
    try {
      await Clipboard.setData(ClipboardData(text: widget.code));
      copied = true;
    } catch (_) {
      copied = false;
    }
    if (!mounted ||
        attempt != _attempt ||
        ModalRoute.isCurrentOf(context) == false) {
      return;
    }
    _timer?.cancel();
    setState(() => _copied = copied);
    _timer = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _copied = null);
    });
  }

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: TextButton.icon(
      onPressed: _copy,
      icon: Icon(_copied == true ? Icons.check : Icons.copy),
      label: Text(switch (_copied) {
        true => 'Código de recogida copiado.',
        false => 'No se pudo copiar. Selecciona el código.',
        null => 'Copiar código',
      }),
    ),
  );

  @override
  void dispose() {
    _reset();
    super.dispose();
  }
}
