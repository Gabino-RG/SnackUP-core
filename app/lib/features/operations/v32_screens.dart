import 'dart:async';
import 'package:flutter/material.dart';
import '../../api/api_client.dart';
import '../../operations/models.dart';
import '../../operations/panel_text.dart';
import '../admin/panel_motion.dart';
import '../../operations/v32_repository.dart';

class SpecialOrdersScreen extends StatefulWidget {
  const SpecialOrdersScreen({
    super.key,
    required this.repository,
    required this.businessId,
    this.ordersRevision = 0,
    this.refreshBoard,
  });
  final V32Repository repository;
  final String businessId;
  final int ordersRevision;
  final VoidCallback? refreshBoard;
  @override
  State<SpecialOrdersScreen> createState() => _SpecialOrdersScreenState();
}

class _SpecialOrdersScreenState extends State<SpecialOrdersScreen> {
  List<Map<String, dynamic>> _orders = [];
  bool _history = false, _busy = false;
  bool _loadAgain = false;
  int _page = 1, _pages = 0, _timeout = 30;
  DateTime _day = campusNow();
  String? _error, _notice;
  Timer? _deadlineTimer;

  @override
  void dispose() {
    _deadlineTimer?.cancel();
    super.dispose();
  }

  void _scheduleDeadline() {
    _deadlineTimer?.cancel();
    final now = DateTime.now().toUtc();
    final upcoming =
        _orders
            .where((o) => o['status'] == 'ready')
            .map(deadline)
            .whereType<DateTime>()
            .where((d) => d.isAfter(now))
            .toList()
          ..sort();
    if (upcoming.isEmpty) return;
    _deadlineTimer = Timer(upcoming.first.difference(now), () {
      if (!mounted) return;
      setState(() {});
      _scheduleDeadline();
    });
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant SpecialOrdersScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.ordersRevision != oldWidget.ordersRevision) _load();
  }

  Future<void> _load() async {
    if (_busy) {
      _loadAgain = true;
      return;
    }
    _loadAgain = false;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final business = await widget.repository.business(widget.businessId);
      final result = await widget.repository.orders(
        widget.businessId,
        date: _history ? dayKey(_day) : null,
        page: _page,
      );
      if (mounted) {
        setState(() {
          _orders = (result['data'] as List).map(object).toList();
          _pages = integer(object(result['pagination']), 'totalPages');
          _timeout = integer(business, 'pickupTimeoutMinutes', minimum: 5);
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = v32Message(e);
          _orders = [];
        });
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        _scheduleDeadline();
        if (_loadAgain) unawaited(_load());
      }
    }
  }

  DateTime? deadline(Map<String, dynamic> order) {
    final ready = DateTime.tryParse('${order['readyAt']}');
    if (ready == null) return null;
    final scheduled = DateTime.tryParse('${order['scheduledPickupTime']}');
    return (scheduled != null && scheduled.isAfter(ready) ? scheduled : ready)
        .add(Duration(minutes: _timeout));
  }

  Future<void> _act(Map<String, dynamic> order, bool release) async {
    if (_busy) return;
    final agreed = await confirmOperation(
      context,
      release
          ? 'Confirmar que el vale NO fue canjeado'
          : 'Cancelar pedido no recogido',
      release
          ? 'Confirma con el responsable que este vale no se utilizó. Se liberará su reserva; un vale consumido nunca se libera.'
          : 'El pedido listo se cancelará sin reponer existencias. Si tiene vale, la reserva se conserva hasta confirmar por separado que no se canjeó.',
    );
    if (!agreed || !mounted || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    String? error;
    try {
      if (release) {
        await widget.repository.releaseVoucher(order);
      } else {
        await widget.repository.notCollected(order, voucherNotRedeemed: false);
        if (mounted) widget.refreshBoard?.call();
      }
    } catch (e) {
      error = v32Message(e);
    }
    if (!mounted) return;
    setState(() => _busy = false);
    await _load();
    if (mounted) {
      setState(() {
        _error = error ?? _error;
        _notice = error == null && _error == null
            ? (release
                  ? 'Reserva del vale liberada.'
                  : 'Pedido cancelado porque no se recogió.')
            : null;
      });
    }
  }

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.all(20),
    children: [
      Text(
        'Pedidos programados y vales',
        style: Theme.of(context).textTheme.headlineSmall,
      ),
      const Text(
        'Las cancelaciones ordinarias se hacen desde Cocina. Aquí puedes gestionar pedidos listos no recogidos y liberar vales de pedidos cancelados.',
      ),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Ver historial para liberar vales'),
        value: _history,
        onChanged: _busy
            ? null
            : (value) {
                setState(() {
                  _history = value;
                  _page = 1;
                  _notice = null;
                });
                _load();
              },
      ),
      if (_history)
        OutlinedButton(
          onPressed: _busy
              ? null
              : () async {
                  final chosen = await showDatePicker(
                    context: context,
                    initialDate: _day,
                    firstDate: DateTime(2020),
                    lastDate: campusNow(),
                  );
                  if (chosen != null && mounted) {
                    setState(() {
                      _day = chosen;
                      _page = 1;
                    });
                    _load();
                  }
                },
          child: Text('Día ${dayKey(_day)}'),
        ),
      TextButton(
        onPressed: _busy ? null : _load,
        child: const Text('Actualizar pedidos y plazos'),
      ),
      if (_busy) const LinearProgressIndicator(),
      if (_error != null)
        Text(
          _error!,
          style: TextStyle(color: Theme.of(context).colorScheme.error),
        ),
      if (_notice != null) Text(_notice!),
      if (!_busy && _orders.isEmpty)
        const Text('No hay pedidos en esta página.'),
      for (final order in _orders)
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Pedido #${order['orderNumber']} · ${order['customerName']}',
                ),
                Text(
                  '${KitchenStatus.values.firstWhere((s) => s.name == order['status']).label} · ${paymentLabel(order['paymentMethod'])}',
                ),
                if (order['scheduledPickupTime'] != null)
                  Text(
                    'Recogida programada: ${campusStamp(DateTime.tryParse('${order['scheduledPickupTime']}'))}',
                  ),
                if (order['status'] == 'ready') ...[
                  Text('Plazo de recogida: ${campusStamp(deadline(order))}'),
                  TextButton(
                    onPressed:
                        _busy ||
                            deadline(order) == null ||
                            DateTime.now().toUtc().isBefore(deadline(order)!)
                        ? null
                        : () => _act(order, false),
                    child: const Text('No recogido: cancelar'),
                  ),
                ],
                if (order['status'] == 'cancelled' &&
                    order['paymentMethod'] == 'ValeComida' &&
                    order['voucherState'] == 'reserved')
                  TextButton(
                    onPressed: _busy ? null : () => _act(order, true),
                    child: const Text(
                      'Confirmar que el vale no se canjeó y liberarlo',
                    ),
                  ),
                if (order['voucherState'] == 'released')
                  const Text('Vale liberado.'),
                if (order['voucherState'] == 'consumed')
                  const Text('Vale canjeado.'),
              ],
            ),
          ),
        ),
      Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          IconButton(
            tooltip: 'Página anterior',
            onPressed: _busy || _page <= 1
                ? null
                : () {
                    setState(() => _page--);
                    _load();
                  },
            icon: const Icon(Icons.chevron_left),
          ),
          Flexible(
            child: Text(
              'Página $_page de ${_pages == 0 ? 1 : _pages}',
              textAlign: TextAlign.center,
            ),
          ),
          IconButton(
            tooltip: 'Página siguiente',
            onPressed: _busy || _page >= _pages
                ? null
                : () {
                    setState(() => _page++);
                    _load();
                  },
            icon: const Icon(Icons.chevron_right),
          ),
        ],
      ),
    ],
  );
}

class DetailedStatsScreen extends StatefulWidget {
  const DetailedStatsScreen({
    super.key,
    required this.repository,
    required this.businessId,
    this.ordersRevision = 0,
  });
  final V32Repository repository;
  final String businessId;
  final int ordersRevision;
  @override
  State<DetailedStatsScreen> createState() => _DetailedStatsScreenState();
}

class _DetailedStatsScreenState extends State<DetailedStatsScreen> {
  Map<String, dynamic>? _data;
  int _days = 7;
  bool _busy = false, _loadAgain = false;
  String? _error;
  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant DetailedStatsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.ordersRevision != oldWidget.ordersRevision) _load();
  }

  Future<void> _load() async {
    if (_busy) {
      _loadAgain = true;
      return;
    }
    _loadAgain = false;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final today = campusNow();
      final result = await widget.repository.stats(
        widget.businessId,
        dayKey(today.subtract(Duration(days: _days - 1))),
        dayKey(today),
      );
      if (mounted) setState(() => _data = result);
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = v32Message(e);
          _data = null;
        });
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        if (_loadAgain) unawaited(_load());
      }
    }
  }

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.all(20),
    children: [
      Text(
        'Estadísticas del local',
        style: Theme.of(context).textTheme.headlineSmall,
      ),
      const Text(
        'Ventas de pedidos entregados, según la fecha de entrega y la zona horaria del local. El medio de pago registrado no acredita un cobro ni una conciliación bancaria.',
      ),
      Wrap(
        spacing: 8,
        children: [
          for (final days in [7, 30])
            ChoiceChip(
              label: Text('Últimos $days días'),
              selected: _days == days,
              onSelected: _busy
                  ? null
                  : (_) {
                      setState(() => _days = days);
                      _load();
                    },
            ),
          TextButton(
            onPressed: _busy ? null : _load,
            child: const Text('Actualizar estadísticas'),
          ),
        ],
      ),
      if (_busy) const LinearProgressIndicator(),
      if (_error != null)
        Text(
          _error!,
          style: TextStyle(color: Theme.of(context).colorScheme.error),
        ),
      if (_data != null) ...[
        Text(
          '${_orderCounts(_data!)} · Ventas: ${money(cents(_data!['totalSold']))}',
        ),
        const SizedBox(height: 16),
        const Text(
          'Por medio de pago',
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
        for (final row in _data!['paymentMethods'] as List)
          ListTile(
            title: Text(paymentLabel(row['paymentMethod'])),
            subtitle: Text(
              counted(
                row['completed'] as int,
                'pedido entregado',
                'pedidos entregados',
              ),
            ),
            trailing: Text(money(cents(row['totalSold']))),
          ),
        const Text(
          'Productos más vendidos',
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
        for (final row in _data!['topProducts'] as List)
          ListTile(
            title: Text('${row['name']}'),
            subtitle: Text(
              counted(row['quantity'] as int, 'unidad', 'unidades'),
            ),
            trailing: Text(money(cents(row['totalSold']))),
          ),
        const Text(
          'Detalle diario',
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
        for (final row in _data!['daily'] as List)
          ListTile(
            title: Text('${row['date']}'),
            subtitle: Text(_orderCounts(row)),
            trailing: Text(money(cents(row['totalSold']))),
          ),
      ],
    ],
  );

  String _orderCounts(Map<String, dynamic> row) =>
      '${counted(row['completed'] as int, 'pedido entregado', 'pedidos entregados')} · '
      '${counted(row['cancelled'] as int, 'cancelación', 'cancelaciones')}';
}

Future<bool> confirmOperation(
  BuildContext context,
  String title,
  String message,
) async =>
    await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Volver'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Confirmar'),
          ),
        ],
      ),
    ) ??
    false;

class V32OperationsScreen extends StatefulWidget {
  const V32OperationsScreen({
    super.key,
    required this.repository,
    required this.businessId,
    this.businessVersion,
    this.ordersRevision = 0,
    this.refreshBoard,
  });
  final V32Repository repository;
  final String businessId;
  final int? businessVersion;
  final int ordersRevision;
  final VoidCallback? refreshBoard;
  @override
  State<V32OperationsScreen> createState() => _V32OperationsScreenState();
}

class _V32OperationsScreenState extends State<V32OperationsScreen> {
  int _section = 0;
  @override
  Widget build(BuildContext context) => Column(
    children: [
      Padding(
        padding: const EdgeInsets.all(12),
        child: Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final entry in [
              'Chat',
              'Horarios',
              'Pedidos y vales',
              'Estadísticas',
            ].asMap().entries)
              ChoiceChip(
                label: Text(entry.value),
                selected: _section == entry.key,
                onSelected: (_) => setState(() => _section = entry.key),
              ),
          ],
        ),
      ),
      Expanded(
        child: PanelEntrance(
          key: ValueKey('operation-$_section'),
          child: switch (_section) {
            0 => KitchenChatScreen(
              repository: widget.repository,
              businessId: widget.businessId,
            ),
            1 => ClosingScreen(
              repository: widget.repository,
              businessId: widget.businessId,
              businessVersion: widget.businessVersion,
            ),
            2 => SpecialOrdersScreen(
              repository: widget.repository,
              businessId: widget.businessId,
              ordersRevision: widget.ordersRevision,
              refreshBoard: widget.refreshBoard,
            ),
            _ => DetailedStatsScreen(
              repository: widget.repository,
              businessId: widget.businessId,
              ordersRevision: widget.ordersRevision,
            ),
          },
        ),
      ),
    ],
  );
}

class ClosingScreen extends StatefulWidget {
  const ClosingScreen({
    super.key,
    required this.repository,
    required this.businessId,
    this.readOnly = false,
    this.businessVersion,
  });
  final V32Repository repository;
  final String businessId;
  final bool readOnly;
  final int? businessVersion;
  @override
  State<ClosingScreen> createState() => _ClosingScreenState();
}

class _ClosingScreenState extends State<ClosingScreen> {
  Map<String, dynamic>? _business;
  final _time = TextEditingController(), _timeout = TextEditingController();
  bool _enabled = false, _busy = false;
  bool _refreshAfterBusy = false, _stale = true;
  bool _scheduleConflict = false, _waitConflict = false;
  bool get _locked => _busy || _stale || widget.readOnly;

  String? _error, _notice;

  bool get _closingProcessedToday =>
      _business?['timezone'] == 'America/Mexico_City' &&
      _business?['lastAutoCloseDate'] == dayKey(campusNow());
  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant ClosingScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.businessVersion != null &&
        widget.businessVersion != oldWidget.businessVersion &&
        widget.businessVersion != _business?['version']) {
      if (_busy) {
        _refreshAfterBusy = true;
      } else {
        unawaited(_load());
      }
    }
  }

  @override
  void dispose() {
    _time.dispose();
    _timeout.dispose();
    super.dispose();
  }

  // The schedule and pickup timeout are separate PATCH requests. Merge each
  // independently. A new business version must never authorize a stale draft.
  (bool, String) _schedule(Map<String, dynamic> b) =>
      (b['autoCloseEnabled'] == true, b['closeTimeLocal'] as String? ?? '');

  void _acceptSchedule(Map<String, dynamic> b) {
    final (enabled, time) = _schedule(b);
    _enabled = enabled;
    if (_time.text != time) _time.text = time;
    _scheduleConflict = false;
  }

  void _acceptWait(Map<String, dynamic> b) {
    final wait = '${b['pickupTimeoutMinutes']}';
    if (_timeout.text != wait) _timeout.text = wait;
    _waitConflict = false;
  }

  void _merge(Map<String, dynamic> incoming) {
    final before = _business;
    final local = (_enabled, _time.text);
    if (before == null ||
        widget.readOnly ||
        local == _schedule(before) ||
        local == _schedule(incoming)) {
      _acceptSchedule(incoming);
    } else if (_schedule(before) != _schedule(incoming)) {
      _scheduleConflict = true;
    }
    if (before == null ||
        widget.readOnly ||
        _timeout.text == '${before['pickupTimeoutMinutes']}' ||
        _timeout.text == '${incoming['pickupTimeoutMinutes']}') {
      _acceptWait(incoming);
    } else if (before['pickupTimeoutMinutes'] !=
        incoming['pickupTimeoutMinutes']) {
      _waitConflict = true;
    }
    _business = incoming;
    _stale = false;
  }

  Widget _conflict({required bool schedule}) {
    final current = _business!;
    final (enabled, time) = _schedule(current);
    final label = schedule ? 'horario' : 'plazo';
    final saved = schedule
        ? 'Cierre ${enabled ? 'activado' : 'desactivado'} · ${time.isEmpty ? 'sin hora' : time}'
        : 'Espera de ${current['pickupTimeoutMinutes']} minutos';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'El $label cambió en otra sesión. $saved. Elige qué conservar antes de guardar.',
        ),
        Wrap(
          children: [
            TextButton(
              onPressed: _locked
                  ? null
                  : () => setState(() {
                      if (schedule) {
                        _acceptSchedule(current);
                      } else {
                        _acceptWait(current);
                      }
                    }),
              child: Text('Usar $label del servidor'),
            ),
            TextButton(
              onPressed: _locked
                  ? null
                  : () => setState(() {
                      if (schedule) {
                        _scheduleConflict = false;
                      } else {
                        _waitConflict = false;
                      }
                    }),
              child: Text('Conservar mi $label'),
            ),
          ],
        ),
      ],
    );
  }

  Future<void> _load() async {
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    try {
      final b = await widget.repository.business(widget.businessId);
      if (!mounted) return;
      setState(() => _merge(b));
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = v32Message(e);
          _notice = null;
          _stale = true;
        });
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        if (_refreshAfterBusy) {
          _refreshAfterBusy = false;
          unawaited(_load());
        }
      }
    }
  }

  Future<void> _save(Future<void> Function(int) action) async {
    if (_locked || _business == null) return;
    final version = integer(_business!, 'version', minimum: 1);
    setState(() {
      _busy = true;
      _notice = null;
      _error = null;
    });
    String? error;
    try {
      await action(version);
    } catch (e) {
      error = v32Message(e);
    }
    if (!mounted) return;
    await _load();
    if (mounted) {
      setState(() {
        _error = error ?? _error;
        _notice =
            error == null &&
                _error == null &&
                !_scheduleConflict &&
                !_waitConflict
            ? 'Configuración guardada.'
            : null;
      });
    }
  }

  Future<void> _postpone() async {
    final originalVersion = _business?['version'];
    final chosen = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(campusNow()),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: true),
        child: child!,
      ),
    );
    if (chosen == null || !mounted) return;
    final today = campusNow();
    // This portal's campus is Mexico City (UTC-6). Disable this conversion for
    // any differently configured business instead of silently using device time.
    final until = DateTime.utc(
      today.year,
      today.month,
      today.day,
      chosen.hour + 6,
      chosen.minute,
    );
    if (!await confirmOperation(
      context,
      'Posponer cierre de hoy',
      'Cerrar a las ${chosen.hour.toString().padLeft(2, '0')}:${chosen.minute.toString().padLeft(2, '0')} (America/Mexico_City). Esto no reabre un local cerrado.',
    )) {
      return;
    }
    if (mounted) {
      if (_locked || _business?['version'] != originalVersion) {
        setState(
          () => _error =
              'El horario cambió. Revísalo antes de posponer el cierre.',
        );
        return;
      }
      await _save(
        (version) =>
            widget.repository.postpone(widget.businessId, version, until),
      );
    }
  }

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.all(20),
    children: [
      Text(
        widget.readOnly
            ? 'Horario del local · Consulta'
            : 'Horarios y recogida',
        style: Theme.of(context).textTheme.headlineSmall,
      ),
      const SizedBox(height: 12),
      const Text(
        'El cierre detiene los pedidos nuevos y permite atender los recibidos. Los programados no se cancelan automáticamente. La apertura siempre es manual.',
      ),
      if (_busy) const LinearProgressIndicator(),
      if (_error != null)
        Text(
          _error!,
          style: TextStyle(color: Theme.of(context).colorScheme.error),
        ),
      if (_notice != null && _error == null) Text(_notice!),
      Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          onPressed: _busy ? null : _load,
          icon: const Icon(Icons.refresh),
          label: const Text('Actualizar horario'),
        ),
      ),
      if (_business != null) ...[
        Text('Zona horaria del local: ${_business!['timezone']}'),
        Text('Estado: ${_business!['isOpen'] == true ? 'Abierto' : 'Cerrado'}'),
        if (_closingProcessedToday)
          const ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.info_outline),
            title: Text('El cierre automático de hoy ya se ejecutó.'),
            subtitle: Text(
              'El horario que guardes se aplicará a partir del próximo día. Hoy, la apertura y el cierre son manuales.',
            ),
          ),
        if (_business!['postponedCloseAt'] != null)
          Text(
            'Cierre pospuesto: ${campusStamp(DateTime.tryParse('${_business!['postponedCloseAt']}'))} · hora de la universidad',
          ),
        if (_scheduleConflict) _conflict(schedule: true),
        if (widget.readOnly)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Cierre automático'),
            subtitle: Text(_enabled ? 'Activado' : 'Desactivado'),
          )
        else
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Cierre automático'),
            value: _enabled,
            onChanged: widget.readOnly || _busy
                ? null
                : (value) => setState(() => _enabled = value),
          ),
        const SizedBox(height: 16),
        if (widget.readOnly)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Hora de cierre'),
            subtitle: Text(_time.text.isEmpty ? 'Sin configurar' : _time.text),
          )
        else
          TextField(
            controller: _time,
            enabled: !widget.readOnly && !_busy,
            decoration: const InputDecoration(
              labelText: 'Hora de cierre (HH:mm)',
              hintText: '18:30',
            ),
          ),
        if (!widget.readOnly) ...[
          const SizedBox(height: 12),
          FilledButton(
            onPressed: _locked || _scheduleConflict
                ? null
                : () {
                    final time = _time.text.trim();
                    if ((_enabled || time.isNotEmpty) &&
                        !RegExp(
                          r'^(?:[01][0-9]|2[0-3]):[0-5][0-9]$',
                        ).hasMatch(time)) {
                      setState(() {
                        _notice = null;
                        _error = 'Escribe una hora entre 00:00 y 23:59.';
                      });
                      return;
                    }
                    _save(
                      (v) => widget.repository.closing(
                        widget.businessId,
                        v,
                        _enabled,
                        time.isEmpty ? null : time,
                      ),
                    );
                  },
            child: const Text('Guardar horario'),
          ),
          OutlinedButton(
            onPressed:
                _locked ||
                    _scheduleConflict ||
                    _closingProcessedToday ||
                    _business!['autoCloseEnabled'] != true ||
                    _business!['timezone'] != 'America/Mexico_City'
                ? null
                : _postpone,
            child: const Text('Posponer cierre de hoy'),
          ),
        ],
        const Divider(height: 32),
        const Text(
          'Puedes cancelar un pedido listo que no se haya recogido cuando venza este plazo. Se cuenta desde que el pedido está listo o desde la hora de recogida programada, lo que ocurra después. La cancelación no repone existencias.',
        ),
        const SizedBox(height: 16),
        if (_waitConflict) _conflict(schedule: false),
        if (widget.readOnly)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Espera de recogida'),
            subtitle: Text('${_timeout.text} minutos'),
          )
        else
          TextField(
            controller: _timeout,
            enabled: !widget.readOnly && !_busy,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(
              labelText: 'Espera de recogida (5–180 minutos)',
            ),
          ),
        if (!widget.readOnly)
          FilledButton(
            onPressed: _locked || _waitConflict
                ? null
                : () {
                    final value = int.tryParse(_timeout.text);
                    if (value == null || value < 5 || value > 180) {
                      setState(() {
                        _notice = null;
                        _error = 'La espera debe estar entre 5 y 180 minutos.';
                      });
                      return;
                    }
                    _save(
                      (v) => widget.repository.timeout(
                        widget.businessId,
                        v,
                        value,
                      ),
                    );
                  },
            child: const Text('Guardar espera'),
          ),
      ],
    ],
  );
}

class KitchenChatScreen extends StatefulWidget {
  const KitchenChatScreen({
    super.key,
    required this.repository,
    required this.businessId,
    this.orderId,
  });
  final V32Repository repository;
  final String businessId;
  final String? orderId;
  @override
  State<KitchenChatScreen> createState() => _KitchenChatScreenState();
}

class _KitchenChatScreenState extends State<KitchenChatScreen>
    with WidgetsBindingObserver {
  final _draft = TextEditingController();
  Timer? _poll;
  List<Map<String, dynamic>> _chats = [], _messages = [];
  String? _chat, _error;
  bool _loading = false, _writing = false, _visible = true;
  bool _loadFailed = false;
  int _page = 1, _pages = 0, _revision = 0;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _draft.addListener(_rememberDraft);
    _start();
    _poll = Timer.periodic(const Duration(seconds: 10), (_) {
      if (_visible) _load();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _visible = state == AppLifecycleState.resumed;
    if (_visible) _load();
  }

  @override
  void dispose() {
    _revision++;
    _poll?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _draft.removeListener(_rememberDraft);
    _draft.dispose();
    super.dispose();
  }

  void _rememberDraft() {
    final selected = _chat;
    if (selected != null) {
      widget.repository.saveChatDraft(selected, _draft.text);
    }
  }

  void _restoreDraft() {
    final text = _chat == null ? '' : widget.repository.chatDraft(_chat!);
    _draft.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }

  Future<void> _start() async {
    if (widget.orderId != null) {
      setState(() => _writing = true);
      try {
        final chat = await widget.repository.openChat(
          widget.businessId,
          widget.orderId!,
        );
        if (mounted) {
          _chat = requiredText(chat, 'id');
          _restoreDraft();
        }
      } catch (e) {
        if (mounted) setState(() => _error = v32Message(e));
      } finally {
        if (mounted) setState(() => _writing = false);
      }
    }
    if (mounted) _load();
  }

  Future<void> _load() async {
    if (_loading || _writing || !mounted) return;
    final revision = ++_revision, selected = _chat;
    setState(() => _loading = true);
    try {
      if (selected == null) {
        final data = await widget.repository.chats(widget.businessId, _page);
        if (mounted && revision == _revision) {
          setState(() {
            if (_loadFailed) _error = null;
            _loadFailed = false;
            _chats = (data['data'] as List).map(object).toList();
            _pages = integer(object(data['pagination']), 'totalPages');
          });
        }
      } else {
        final messages = await widget.repository.messages(selected);
        if (mounted && revision == _revision) {
          setState(() {
            if (_loadFailed) _error = null;
            _loadFailed = false;
            _messages = messages;
          });
        }
      }
    } catch (e) {
      if (mounted && revision == _revision) {
        setState(() {
          _loadFailed = true;
          _error = v32Message(e);
          if (e is ApiException && e.code == 'CHAT_NOT_FOUND') {
            if (selected != null) widget.repository.clearChatDraft(selected);
            _chat = null;
            _messages = [];
            _draft.clear();
          }
        });
      }
    } finally {
      if (mounted && revision == _revision) setState(() => _loading = false);
    }
  }

  void _select(String? id) {
    if (_writing || _loading) return;
    if (!mounted) return;
    setState(() {
      _revision++;
      _loading = false;
      _chat = id;
      _messages = [];
      _restoreDraft();
      _error = null;
    });
    _load();
  }

  Future<void> _send() async {
    final selected = _chat, text = _draft.text.trim();
    if (_writing ||
        _loading ||
        selected == null ||
        text.isEmpty ||
        text.length > 1000) {
      return;
    }
    setState(() {
      _writing = true;
      _loadFailed = false;
      _error = null;
    });
    try {
      await widget.repository.send(selected, text);
      if (mounted) _draft.clear();
      await Future<void>.delayed(const Duration(seconds: 1));
    } catch (e) {
      if (mounted) {
        setState(
          () => _error =
              '${v32Message(e)} Comprueba los mensajes antes de repetir el envío.',
        );
      }
    } finally {
      if (mounted) {
        setState(() => _writing = false);
        _load();
      }
    }
  }

  Future<void> _close() async {
    if (_writing || _loading || _chat == null) return;
    final selected = _chat!;
    if (!await confirmOperation(
      context,
      'Cerrar y borrar conversación',
      'Se borrarán la conversación y sus mensajes del servidor para ambos participantes. No podrás recuperar este historial.',
    )) {
      return;
    }
    if (!mounted) return;
    setState(() {
      _revision++;
      _loading = false;
      _writing = true;
      _error = null;
    });
    try {
      await widget.repository.closeChat(selected);
      if (mounted) {
        setState(() {
          _chat = null;
          _messages = [];
          _draft.clear();
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = v32Message(e));
    } finally {
      if (mounted) {
        setState(() => _writing = false);
        _load();
      }
    }
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final compact =
          constraints.maxHeight < 600 ||
          MediaQuery.textScalerOf(context).scale(14) > 18;
      if (compact) {
        return SingleChildScrollView(child: _content(context, compact: true));
      }
      return _content(context, compact: false);
    },
  );

  Widget _messageArea({required bool compact, required Widget child}) =>
      compact ? SizedBox(height: 240, child: child) : Expanded(child: child);

  Widget _content(BuildContext context, {required bool compact}) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Chat con alumnos',
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            const Text(
              'Los mensajes se actualizan cada 10 segundos mientras esta pantalla está abierta. Las conversaciones vencen tras 24 horas de inactividad. Para iniciar una, usa “Chat con el alumno” en Cocina. Esta conversación puede incluir mensajes de pedidos anteriores del mismo alumno.',
            ),
            if (_error != null)
              Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            Wrap(
              spacing: 8,
              children: [
                TextButton(
                  onPressed: _loading || _writing
                      ? null
                      : () {
                          setState(() => _error = null);
                          _load();
                        },
                  child: const Text('Actualizar chat'),
                ),
                if (_chat != null) ...[
                  TextButton(
                    onPressed: _loading || _writing
                        ? null
                        : () => _select(null),
                    child: const Text('Conversaciones'),
                  ),
                  TextButton(
                    onPressed: _loading || _writing ? null : _close,
                    child: const Text('Cerrar y borrar'),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
      if (_loading || _writing) const LinearProgressIndicator(),
      _messageArea(
        compact: compact,
        child: _chat == null
            ? ListView(
                children: [
                  if (_chats.isEmpty && !_loading)
                    const ListTile(
                      title: Text('No hay conversaciones activas.'),
                    ),
                  for (final chat in _chats)
                    ListTile(
                      leading: const Icon(Icons.chat_bubble_outline),
                      title: const Text('Conversación del alumno'),
                      subtitle: Text(
                        'Último mensaje: ${campusStamp(DateTime.tryParse('${chat['lastActivityAt']}'))}',
                      ),
                      onTap: _loading || _writing
                          ? null
                          : () => _select(requiredText(chat, 'id')),
                    ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      IconButton(
                        tooltip: 'Conversaciones anteriores',
                        onPressed: _loading || _page <= 1
                            ? null
                            : () {
                                setState(() => _page--);
                                _load();
                              },
                        icon: const Icon(Icons.chevron_left),
                      ),
                      Flexible(
                        child: Text(
                          'Página $_page de ${_pages == 0 ? 1 : _pages}',
                          textAlign: TextAlign.center,
                        ),
                      ),
                      IconButton(
                        tooltip: 'Más conversaciones',
                        onPressed: _loading || _page >= _pages
                            ? null
                            : () {
                                setState(() => _page++);
                                _load();
                              },
                        icon: const Icon(Icons.chevron_right),
                      ),
                    ],
                  ),
                ],
              )
            : ListView(
                reverse: true,
                padding: const EdgeInsets.all(12),
                children: [
                  for (final message in _messages.reversed)
                    Align(
                      alignment: message['senderRole'] == 'COCINA'
                          ? Alignment.centerRight
                          : Alignment.centerLeft,
                      child: Card(
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                message['senderRole'] == 'COCINA'
                                    ? 'Cocina'
                                    : 'Alumno',
                                style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              Text('${message['text']}'),
                              Text(
                                campusStamp(
                                  DateTime.tryParse('${message['createdAt']}'),
                                ),
                                style: const TextStyle(fontSize: 11),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
      ),
      if (_chat != null)
        Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            children: [
              TextField(
                controller: _draft,
                enabled: !_writing,
                maxLength: 1000,
                minLines: 1,
                maxLines: 3,
                decoration: const InputDecoration(
                  labelText: 'Mensaje al alumno',
                ),
              ),
              FilledButton(
                onPressed: _writing || _loading ? null : _send,
                child: const Text('Enviar mensaje'),
              ),
            ],
          ),
        ),
    ],
  );
}
