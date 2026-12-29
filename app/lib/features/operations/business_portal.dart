import 'dart:async';
import 'package:audioplayers/audioplayers.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:flutter/material.dart';
import '../../catalog/catalog.dart';
import '../../operations/models.dart';
import '../../operations/panel_text.dart';
import '../../operations/kitchen_controller.dart';
import '../../operations/operations_repository.dart';
import '../../operations/realtime.dart';
import '../catalog/catalog_screen.dart';
import '../admin/admin_theme.dart';
import '../admin/panel_motion.dart';
import '../admin/panel_appearance.dart';
import 'order_dialogs.dart';
import 'history_screen.dart';
import 'record_editor.dart';
import '../../operations/v32_repository.dart';
import '../../api/api_client.dart';
import '../../notifications/push_notifications_card.dart';
import 'v32_screens.dart';
import 'chat_activity_button.dart';

class BusinessPortal extends StatefulWidget {
  const BusinessPortal({
    super.key,
    required this.businessId,
    required this.catalog,
    required this.repository,
    required this.token,
    required this.onSignOut,
    this.enableRealtime = true,
    this.v32,
  });
  final String businessId;
  final CatalogRepository catalog;
  final OperationsRepository repository;
  final Future<String> Function() token;
  final VoidCallback onSignOut;
  final bool enableRealtime;
  final V32Repository? v32;
  @override
  State<BusinessPortal> createState() => _BusinessPortalState();
}

class _BusinessPortalState extends State<BusinessPortal>
    with WidgetsBindingObserver {
  late final KitchenController _kitchen;
  OperationsRealtime? _realtime;
  final _catalogUpdates = StreamController<void>.broadcast(sync: true);
  Timer? _poll, _eventDebounce;
  AudioPlayer? _audio;
  int _section = 0, _mobileColumn = 0;
  bool _sound = false, _live = false, _visible = true;
  String _search = '';
  final _searchField = TextEditingController();
  List<String> get _labels => [
    'Cocina',
    'Productos',
    'Historial',
    'Resumen',
    'Mi local',
    if (widget.v32 != null) 'Operación',
  ];
  List<IconData> get _icons => [
    Icons.restaurant_menu,
    Icons.inventory_2_outlined,
    Icons.receipt_long_outlined,
    Icons.bar_chart,
    Icons.storefront,
    if (widget.v32 != null) Icons.chat_outlined,
  ];
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _kitchen = KitchenController(widget.repository, widget.businessId)
      ..onNewOrders = _notify;
    _kitchen.refresh();
    _startUpdates();
  }

  void _invalidateCatalog() {
    if (mounted && _visible && _section == 1 && !_catalogUpdates.isClosed) {
      _catalogUpdates.add(null);
    }
  }

  void _refreshVisibleData() {
    _kitchen.refresh();
    _invalidateCatalog();
  }

  void _schedulePoll() {
    _poll?.cancel();
    _poll = Timer.periodic(
      Duration(seconds: _live ? 60 : 10),
      (_) => _refreshVisibleData(),
    );
  }

  void _startUpdates() {
    if (!_visible) return;
    _schedulePoll();
    if (widget.enableRealtime && _realtime == null) {
      _realtime = OperationsRealtime(
        baseUri: widget.repository.api.baseUri,
        businessId: widget.businessId,
        token: widget.token,
        catalogChanged: _invalidateCatalog,
        changed: () {
          // Bound the wait even if a burst of orders never goes quiet.
          if (_eventDebounce?.isActive ?? false) return;
          _eventDebounce = Timer(
            const Duration(milliseconds: 350),
            _kitchen.refresh,
          );
        },
        connected: (value) {
          if (mounted && _visible && _live != value) {
            setState(() => _live = value);
            _schedulePoll();
            if (value) _invalidateCatalog();
          }
        },
      );
      _realtime!.start();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Switching browser tabs must not disconnect the kitchen. A browser may
    // freeze hidden pages, so also resync immediately on returning.
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.hidden) {
      return;
    }
    _visible = state == AppLifecycleState.resumed;
    if (_visible) {
      _refreshVisibleData();
      _startUpdates();
    } else {
      _poll?.cancel();
      _eventDebounce?.cancel();
      _realtime?.close();
      _realtime = null;
      _live = false;
    }
  }

  Future<void> _notify() async {
    if (_sound) {
      try {
        _audio ??= AudioPlayer();
        await _audio!.play(AssetSource('sounds/notification_bell.mp3'));
      } catch (_) {
        if (mounted) setState(() => _sound = false);
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _poll?.cancel();
    _eventDebounce?.cancel();
    _realtime?.close();
    _catalogUpdates.close();
    _audio?.dispose();
    _kitchen.dispose();
    _searchField.dispose();
    super.dispose();
  }

  void _message(Object e) {
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(operationsMessage(e))));
    }
  }

  Future<void> _action(KitchenOrder order) async {
    if (order.status == KitchenStatus.ready) {
      await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (_) => OrderActionDialog(
          order: order,
          controller: _kitchen,
          cancel: false,
        ),
      );
    } else {
      try {
        await _kitchen.act(order, order.status.action!);
      } catch (e) {
        _message(e);
      }
    }
  }

  Future<void> _open(bool value) async {
    final agreed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          value ? 'Abrir recepción de pedidos' : 'Cerrar recepción de pedidos',
        ),
        content: Text(
          value
              ? 'Los clientes podrán enviar pedidos a tu local.'
              : 'Se pausarán los pedidos nuevos. Los pedidos que ya recibiste siguen pendientes de atención.',
        ),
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
    );
    if (agreed == true) {
      try {
        await _kitchen.setOpen(value);
      } catch (e) {
        _message(e);
      }
    }
  }

  void _navigate(int index) {
    setState(() => _section = index);
    if (index == 0) _kitchen.acknowledge();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _kitchen,
    builder: (context, _) {
      final wide = MediaQuery.sizeOf(context).width >= 980;
      final b = _kitchen.business;
      return Scaffold(
        appBar: AppBar(
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                b?.name ?? 'SnackUP · Local',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              Text(
                b?.cafeteriaName ?? 'Cafetería universitaria',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11,
                  color: PanelPalette.of(context).muted,
                ),
              ),
            ],
          ),
          backgroundColor: PanelPalette.of(context).surface,
          actions: [
            const PanelThemeButton(),
            if (widget.v32 != null)
              ChatActivityButton(
                key: ValueKey(widget.businessId),
                repository: widget.v32!,
                businessId: widget.businessId,
              ),
            IconButton(
              tooltip: _sound
                  ? 'Silenciar pedidos'
                  : 'Activar sonido de pedidos',
              onPressed: () {
                setState(() => _sound = !_sound);
                if (_sound) _notify();
              },
              icon: Icon(_sound ? Icons.volume_up : Icons.volume_off_outlined),
            ),
            IconButton(
              tooltip: 'Actualizar tablero',
              onPressed: _kitchen.loading ? null : _refreshVisibleData,
              icon: const Icon(Icons.refresh),
            ),
            IconButton(
              tooltip: 'Cerrar sesión',
              onPressed: widget.onSignOut,
              icon: const Icon(Icons.logout),
            ),
          ],
        ),
        bottomNavigationBar: wide
            ? null
            : NavigationBar(
                labelTextStyle: WidgetStateProperty.resolveWith(
                  (states) => TextStyle(
                    fontSize: 11,
                    letterSpacing: 0,
                    fontWeight: states.contains(WidgetState.selected)
                        ? FontWeight.w700
                        : FontWeight.w500,
                    color: states.contains(WidgetState.selected)
                        ? PanelPalette.of(context).ink
                        : PanelPalette.of(context).muted,
                  ),
                ),
                selectedIndex: _section,
                onDestinationSelected: _navigate,
                destinations: [
                  for (var i = 0; i < _labels.length; i++)
                    DefaultTextStyle.merge(
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.ellipsis,
                      child: NavigationDestination(
                        icon: _navIcon(i),
                        label: _labels[i],
                      ),
                    ),
                ],
              ),
        body: SafeArea(
          child: Column(
            children: [
              AnimatedContainer(
                duration: panelDuration(context, 320),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [
                      AdminColors.navy,
                      b?.isOpen == true
                          ? const Color(0xFF006857)
                          : const Color(0xFF334155),
                    ],
                  ),
                ),
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 7,
                ),
                child: Row(
                  children: [
                    Icon(
                      b?.isOpen == true
                          ? Icons.check_circle_rounded
                          : Icons.pause_circle_outline_rounded,
                      size: 19,
                      color: b?.isOpen == true
                          ? const Color(0xFF7BE5CE)
                          : Colors.white70,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        b == null
                            ? 'Conectando con tu local…'
                            : b.isOpen
                            ? 'Recibiendo pedidos'
                            : 'Recepción de pedidos cerrada',
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    if (b != null)
                      Semantics(
                        label: 'Recibir pedidos',
                        child: Switch(
                          value: b.isOpen,
                          onChanged:
                              _kitchen.stale ||
                                  _kitchen.updatingBusiness ||
                                  !b.isActive
                              ? null
                              : _open,
                          activeColor: AdminColors.teal,
                        ),
                      ),
                  ],
                ),
              ),
              if (_kitchen.loading) const LinearProgressIndicator(minHeight: 2),
              if (_kitchen.error != null)
                MaterialBanner(
                  content: Text(
                    '${_kitchen.error} Los datos visibles pueden estar desactualizados.',
                  ),
                  actions: [
                    TextButton(
                      onPressed: _kitchen.loading ? null : _kitchen.refresh,
                      child: const Text('Reintentar'),
                    ),
                  ],
                ),
              if (_kitchen.newCount > 0)
                MaterialBanner(
                  leading: Icon(
                    Icons.notifications_active,
                    color: PanelPalette.of(context).accent,
                  ),
                  content: Text(
                    counted(
                      _kitchen.newCount,
                      'pedido nuevo',
                      'pedidos nuevos',
                    ),
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => _navigate(0),
                      child: const Text('Revisar pedidos'),
                    ),
                  ],
                ),
              Expanded(
                child: Row(
                  children: [
                    if (wide)
                      NavigationRail(
                        selectedIndex: _section,
                        labelType: NavigationRailLabelType.all,
                        onDestinationSelected: _navigate,
                        destinations: [
                          for (var i = 0; i < _labels.length; i++)
                            NavigationRailDestination(
                              icon: _navIcon(i),
                              label: Text(_labels[i]),
                            ),
                        ],
                      ),
                    Expanded(
                      child: PanelEntrance(
                        key: ValueKey('section-$_section'),
                        child: switch (_section) {
                          0 => _board(),
                          1 => CatalogScreen(
                            businessId: widget.businessId,
                            repository: widget.catalog,
                            updates: widget.catalog.isLocal
                                ? null
                                : _catalogUpdates.stream,
                          ),
                          2 => HistoryScreen(
                            repository: widget.repository,
                            businessId: widget.businessId,
                            ordersRevision: _kitchen.ordersRevision,
                          ),
                          3 => HistoryScreen(
                            key: const ValueKey('sales'),
                            repository: widget.repository,
                            businessId: widget.businessId,
                            summaryOnly: true,
                            ordersRevision: _kitchen.ordersRevision,
                          ),
                          5 => V32OperationsScreen(
                            repository: widget.v32!,
                            businessId: widget.businessId,
                            businessVersion: b?.version,
                            ordersRevision: _kitchen.ordersRevision,
                            refreshBoard: _kitchen.refresh,
                          ),
                          _ => _settings(),
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
  Widget _navIcon(int i) {
    final icon = Icon(_icons[i]);
    if (i != 0) return icon;
    final pending = _kitchen.orders
        .where((o) => o.status == KitchenStatus.pending)
        .length;
    if (pending == 0) return icon;
    return Badge(
      label: Text(
        '$pending',
        semanticsLabel: counted(
          pending,
          'pedido pendiente',
          'pedidos pendientes',
        ),
      ),
      child: icon,
    );
  }

  String _stageCount(int stage, int count) => switch (stage) {
    0 => counted(count, 'pedido nuevo', 'pedidos nuevos'),
    1 => counted(count, 'pedido en preparación', 'pedidos en preparación'),
    _ => counted(
      count,
      'pedido listo para entregar',
      'pedidos listos para entregar',
    ),
  };
  Widget _board() {
    final rows = _kitchen.orders
        .where(
          (o) => '${o.number} ${o.customer}'.toLowerCase().contains(
            _search.toLowerCase(),
          ),
        )
        .toList();
    final groups = [
      rows.where((o) => o.status == KitchenStatus.pending).toList(),
      rows
          .where(
            (o) => [
              KitchenStatus.accepted,
              KitchenStatus.preparing,
            ].contains(o.status),
          )
          .toList(),
      rows.where((o) => o.status == KitchenStatus.ready).toList(),
    ];
    return LayoutBuilder(
      builder: (context, c) {
        final wide = c.maxWidth >= 1050;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Wrap(
                spacing: 20,
                runSpacing: 12,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SizedBox(
                    width: wide ? 320 : c.maxWidth - 32,
                    child: Row(
                      children: [
                        _stageEmblem(
                          Icons.receipt_long_rounded,
                          PanelPalette.of(context).accent,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Gestión de pedidos',
                                style: TextStyle(
                                  fontSize: 23,
                                  fontWeight: FontWeight.w800,
                                  color: PanelPalette.of(context).ink,
                                ),
                              ),
                              Text(
                                'De la cocina a la entrega',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: PanelPalette.of(context).muted,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  SizedBox(
                    width: wide ? 300 : c.maxWidth - 32,
                    child: TextField(
                      controller: _searchField,
                      onChanged: (v) => setState(() => _search = v),
                      decoration: const InputDecoration(
                        labelText: 'Buscar pedido o cliente',
                        prefixIcon: Icon(Icons.search),
                      ),
                    ),
                  ),
                  Text(
                    _kitchen.lastSync == null
                        ? 'Cargando pedidos…'
                        : '${_live ? 'En vivo' : 'Actualización cada 10 s'} · ${campusStamp(_kitchen.lastSync)}',
                    style: TextStyle(
                      fontSize: 11,
                      color: PanelPalette.of(context).muted,
                    ),
                  ),
                ],
              ),
            ),
            if (!wide)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                child: SegmentedButton<int>(
                  showSelectedIcon: false,
                  style: ButtonStyle(
                    padding: WidgetStateProperty.all(
                      const EdgeInsets.symmetric(horizontal: 8),
                    ),
                  ),
                  segments: [
                    for (var i = 0; i < 3; i++)
                      ButtonSegment(
                        value: i,
                        label: Text(
                          '${['Nuevos', 'Preparando', 'Listos'][i]} (${groups[i].length})',
                          semanticsLabel: _stageCount(i, groups[i].length),
                          style: const TextStyle(fontSize: 11),
                        ),
                      ),
                  ],
                  selected: {_mobileColumn},
                  onSelectionChanged: (v) =>
                      setState(() => _mobileColumn = v.first),
                ),
              ),
            if (const bool.fromEnvironment('REVIEW_MODE'))
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: OutlinedButton.icon(
                    icon: const Icon(Icons.science_outlined),
                    label: const Text('Recibir pedido de prueba'),
                    onPressed: _kitchen.stale
                        ? null
                        : () async {
                            try {
                              final ticket = await widget.repository.api.json(
                                'POST',
                                'review/orders',
                                body: {'businessId': widget.businessId},
                              );
                              await _kitchen.refresh();
                              if (context.mounted) {
                                await showDialog<void>(
                                  context: context,
                                  builder: (ctx) => AlertDialog(
                                    title: Text(
                                      'Pedido de prueba #${ticket['orderNumber']}',
                                    ),
                                    content: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        const Text(
                                          'Simula el comprobante del cliente. Guarda el código para verificar la entrega.',
                                        ),
                                        QrImageView(
                                          data: ticket['pickupCode'] as String,
                                          size: 180,
                                        ),
                                        SelectableText(
                                          'Código: ${ticket['pickupCode']}',
                                          style: const TextStyle(
                                            fontSize: 24,
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                      ],
                                    ),
                                    actions: [
                                      TextButton(
                                        onPressed: () => Navigator.pop(ctx),
                                        child: const Text('Ir a cocina'),
                                      ),
                                    ],
                                  ),
                                );
                              }
                            } catch (e) {
                              _message(e);
                            }
                          },
                  ),
                ),
              ),
            Expanded(
              child: wide
                  ? Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (var i = 0; i < 3; i++)
                          Expanded(child: _column(i, groups[i])),
                      ],
                    )
                  : _column(_mobileColumn, groups[_mobileColumn]),
            ),
          ],
        );
      },
    );
  }

  Color _stageColor(int index) => switch (index) {
    0 => PanelPalette.of(context).pending,
    1 => Theme.of(context).colorScheme.primary,
    _ => PanelPalette.of(context).accent,
  };

  IconData _stageIcon(int index) => [
    Icons.access_time_rounded,
    Icons.restaurant_rounded,
    Icons.check_circle_rounded,
  ][index];

  Widget _stageEmblem(IconData icon, Color color) => Container(
    padding: const EdgeInsets.all(11),
    decoration: BoxDecoration(
      color: color.withValues(alpha: .12),
      shape: BoxShape.circle,
    ),
    child: Icon(icon, color: color, size: 25),
  );

  Widget _column(int index, List<KitchenOrder> orders) => Container(
    margin: const EdgeInsets.fromLTRB(8, 0, 8, 12),
    decoration: BoxDecoration(
      color: PanelPalette.of(context).layer,
      borderRadius: BorderRadius.circular(16),
    ),
    child: Column(
      children: [
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: _stageColor(index).withValues(alpha: .07),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
            border: Border(
              bottom: BorderSide(
                color: _stageColor(index).withValues(alpha: .2),
              ),
            ),
          ),
          child: Row(
            children: [
              _stageEmblem(_stageIcon(index), _stageColor(index)),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      ['Nuevos', 'Preparando', 'Listos para entregar'][index],
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 16,
                        color: _stageColor(index),
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      [
                        'Revisa y acepta cada pedido',
                        'Aceptados y en preparación',
                        'Verifica el código al entregar',
                      ][index],
                      style: TextStyle(
                        fontSize: 11,
                        color: PanelPalette.of(context).muted,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Semantics(
                container: true,
                excludeSemantics: true,
                label: _stageCount(index, orders.length),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 11,
                    vertical: 7,
                  ),
                  decoration: BoxDecoration(
                    color: PanelPalette.of(context).surface,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    '${orders.length}',
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      color: _stageColor(index),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: orders.isEmpty
              ? Center(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _stageEmblem(
                          _stageIcon(index),
                          PanelPalette.of(context).muted,
                        ),
                        const SizedBox(height: 12),
                        Text(
                          _kitchen.lastSync == null
                              ? 'Esperando conexión…'
                              : _search.isNotEmpty
                              ? 'Sin coincidencias en esta etapa.'
                              : 'Sin pedidos en esta etapa.',
                          textAlign: TextAlign.center,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          _search.isNotEmpty
                              ? 'Prueba con otro número o nombre.'
                              : 'Los pedidos aparecerán aquí al actualizarse.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 12,
                            color: PanelPalette.of(context).muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                )
              : ListView.builder(
                  key: PageStorageKey('kitchen-${widget.businessId}-$index'),
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  itemCount: orders.length,
                  itemBuilder: (_, i) => _card(orders[i]),
                ),
        ),
      ],
    ),
  );
  Widget _card(KitchenOrder o) {
    final disabled = _kitchen.stale || _kitchen.busy.contains(o.id);
    final minutes = DateTime.now()
        .toUtc()
        .difference(o.createdAt!)
        .inMinutes
        .clamp(0, 99999);
    final accent = switch (o.status) {
      KitchenStatus.pending => PanelPalette.of(context).pending,
      KitchenStatus.ready => PanelPalette.of(context).accent,
      _ => PanelPalette.of(context).ink,
    };
    return PanelEntrance(
      key: ValueKey(o.id),
      child: Card(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: accent.withValues(alpha: .30)),
        ),
        shadowColor: accent.withValues(alpha: .14),
        elevation: o.status == KitchenStatus.pending ? 3 : 1,
        margin: const EdgeInsets.only(bottom: 12),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 12,
                runSpacing: 8,
                children: [
                  Text(
                    'Pedido #${o.number}',
                    style: const TextStyle(
                      fontSize: 19,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 7,
                    ),
                    decoration: BoxDecoration(
                      color: PanelPalette.of(
                        context,
                      ).accent.withValues(alpha: .10),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      money(o.totalCents),
                      style: TextStyle(
                        color: PanelPalette.of(context).accent,
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                o.customer,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              AnimatedContainer(
                duration: panelDuration(context),
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: .09),
                  borderRadius: BorderRadius.circular(8),
                  border: Border(left: BorderSide(color: accent, width: 3)),
                ),
                margin: const EdgeInsets.symmetric(vertical: 8),
                padding: const EdgeInsets.symmetric(
                  vertical: 6,
                  horizontal: 10,
                ),
                child: Text(
                  o.status.label,
                  style: TextStyle(color: accent, fontWeight: FontWeight.w700),
                ),
              ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _infoChip(
                    Icons.access_time_rounded,
                    'Hace $minutes min',
                    PanelPalette.of(context).muted,
                  ),
                  if (o.scheduledAt != null)
                    _infoChip(
                      Icons.schedule_rounded,
                      'Recogida: ${campusStamp(o.scheduledAt)}',
                      Theme.of(context).colorScheme.primary,
                    ),
                ],
              ),
              const Divider(),
              for (final item in o.items)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${item.quantity} × ${item.name}',
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      if (item.notes.isNotEmpty)
                        Text(
                          'Nota: ${item.notes}',
                          style: TextStyle(
                            color: PanelPalette.of(context).danger,
                          ),
                        ),
                    ],
                  ),
                ),
              Text(
                '${counted(o.items.fold<int>(0, (total, item) => total + item.quantity), 'producto', 'productos')} · ${paymentLabel(o.payment)}',
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 14),
              if (widget.v32 != null)
                OutlinedButton.icon(
                  icon: const Icon(Icons.chat_outlined),
                  label: const Text('Chat con el alumno'),
                  onPressed: disabled
                      ? null
                      : () => Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => Scaffold(
                              appBar: AppBar(
                                title: const Text('Chat con el alumno'),
                              ),
                              body: KitchenChatScreen(
                                repository: widget.v32!,
                                businessId: widget.businessId,
                                orderId: o.id,
                              ),
                            ),
                          ),
                        ),
                ),
              FilledButton(
                onPressed: disabled ? null : () => _action(o),
                child: Text(
                  _kitchen.busy.contains(o.id)
                      ? 'Guardando…'
                      : o.status.button!,
                ),
              ),
              if (o.status.canCancel)
                TextButton(
                  onPressed: disabled
                      ? null
                      : () => showDialog<bool>(
                          context: context,
                          barrierDismissible: false,
                          builder: (_) => OrderActionDialog(
                            order: o,
                            controller: _kitchen,
                            cancel: true,
                          ),
                        ),
                  child: Text(
                    'Cancelar pedido',
                    style: TextStyle(color: PanelPalette.of(context).danger),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _infoChip(IconData icon, String text, Color color) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
    decoration: BoxDecoration(
      color: color.withValues(alpha: .08),
      borderRadius: BorderRadius.circular(9),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 16, color: color),
        const SizedBox(width: 5),
        Flexible(
          child: Text(text, style: TextStyle(fontSize: 12, color: color)),
        ),
      ],
    ),
  );

  Widget _settings() {
    final b = _kitchen.business;
    if (b == null) {
      return const Center(
        child: Text('Actualiza la conexión para ver tu local.'),
      );
    }
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Text('Mi local', style: Theme.of(context).textTheme.headlineLarge),
        const SizedBox(height: 24),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(b.name, style: Theme.of(context).textTheme.titleLarge),
                const SizedBox(height: 8),
                Text(b.category),
                Text(b.description),
                const SizedBox(height: 16),
                Text('Zona horaria: ${b.timezone}'),
                const SizedBox(height: 16),
                FilledButton.icon(
                  onPressed: _kitchen.stale
                      ? null
                      : () async {
                          final saved = await showDialog<bool>(
                            context: context,
                            barrierDismissible: false,
                            builder: (_) => RecordEditor(
                              title: 'Editar mi local',
                              fields: const [
                                RecordField('name', 'Nombre', maxLength: 100),
                                RecordField(
                                  'category',
                                  'Categoría',
                                  maxLength: 60,
                                ),
                                RecordField(
                                  'description',
                                  'Descripción',
                                  maxLength: 600,
                                  required: false,
                                  multiline: true,
                                ),
                              ],
                              initial: {
                                'name': b.name,
                                'category': b.category,
                                'description': b.description,
                              },
                              save: (d) async {
                                await widget.repository.editBusiness(
                                  b,
                                  name: d['name'] as String,
                                  category: d['category'] as String,
                                  description: d['description'] as String,
                                );
                              },
                            ),
                          );
                          if (saved != null) await _kitchen.refresh();
                        },
                  icon: const Icon(Icons.edit_outlined),
                  label: const Text('Editar información'),
                ),
              ],
            ),
          ),
        ),
        SwitchListTile(
          title: const Text('Recibir pedidos'),
          subtitle: const Text(
            'Controla la misma recepción que el interruptor superior.',
          ),
          value: b.isOpen,
          onChanged: _kitchen.stale || _kitchen.updatingBusiness || !b.isActive
              ? null
              : _open,
        ),
        if (widget.v32 != null)
          PushNotificationsCard(
            sessionKey: widget.v32!.api,
            request: (method, path, {body}) =>
                widget.v32!.api.json(method, path, body: body),
            errorMessage: v32Message,
            registrationIsMissing: (error) =>
                error is ApiException && error.status == 404,
          ),
      ],
    );
  }
}
