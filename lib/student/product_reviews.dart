import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'student_api.dart';
import 'student_widgets.dart';

class PublicProductReviews extends StatefulWidget {
  const PublicProductReviews({super.key, required this.productId});
  final String productId;
  @override
  State<PublicProductReviews> createState() => _PublicProductReviewsState();
}

class _PublicProductReviewsState extends State<PublicProductReviews> {
  StudentApi? _api;
  int _revision = -1;
  int _catalogRevision = -1, _sessionGeneration = -1;
  int _page = 1;
  Future<Map<String, dynamic>>? _future;

  Future<Map<String, dynamic>> _load() => _api!.getObject(
    '/products/${Uri.encodeComponent(widget.productId)}/reviews',
    query: {'page': '$_page', 'limit': '5'},
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final api = context.watch<StudentApi>();
    if (api != _api || _sessionGeneration != api.sessionGeneration) {
      _future = null;
      _revision = _catalogRevision = -1;
      _sessionGeneration = api.sessionGeneration;
      _api = api;
    }
    if (ModalRoute.of(context)?.isCurrent == false) return;
    if (api.revision != _revision || api.catalogRevision != _catalogRevision) {
      _api = api;
      _revision = api.revision;
      _catalogRevision = api.catalogRevision;
      _page = 1;
      _future = _load();
    }
  }

  void _go(int page) => setState(() {
    _page = page;
    _future = _load();
  });

  @override
  Widget build(BuildContext context) => FutureBuilder<Map<String, dynamic>>(
    key: ValueKey(
      Object.hash(_api, _api?.sessionGeneration, _api?.user?['id']),
    ),
    future: _future,
    builder: (context, snapshot) {
      if (!snapshot.hasData &&
          snapshot.connectionState != ConnectionState.done) {
        return const Padding(
          padding: EdgeInsets.all(16),
          child: LinearProgressIndicator(),
        );
      }
      if (snapshot.hasError) {
        return Column(
          children: [
            Text(friendlyError(snapshot.error!)),
            TextButton(
              onPressed: () => _go(_page),
              child: const Text('Reintentar reseñas'),
            ),
          ],
        );
      }
      final data = snapshot.data!;
      final rows = (data['data'] as List).cast<Map>();
      final pages = (data['pagination'] as Map)['totalPages'] as int;
      if (rows.isEmpty) {
        return const Padding(
          padding: EdgeInsets.all(16),
          child: Text('Aún no hay reseñas de este platillo.'),
        );
      }
      return Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final row in rows) ...[
              StudentRatingLabel(
                '${row['rating']}',
                showScale: true,
                detail: ' · ${dateText(row['createdAt'])}',
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              if ((row['comment'] as String? ?? '').isNotEmpty)
                Text(row['comment'] as String),
              const Divider(height: 24),
            ],
            if (pages > 1)
              Wrap(
                alignment: WrapAlignment.center,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  TextButton(
                    onPressed: _page > 1 ? () => _go(_page - 1) : null,
                    child: const Text('Anteriores'),
                  ),
                  Text('$_page / $pages'),
                  TextButton(
                    onPressed: _page < pages ? () => _go(_page + 1) : null,
                    child: const Text('Siguientes'),
                  ),
                ],
              ),
          ],
        ),
      );
    },
  );
}

class RateProductScreen extends StatefulWidget {
  const RateProductScreen({super.key, required this.orderId});
  final String orderId;
  @override
  State<RateProductScreen> createState() => _RateProductScreenState();
}

class _RateProductScreenState extends State<RateProductScreen> {
  final _reviewed = <String>{};
  final _drafts = <String, ({int? rating, String comment})>{};
  StudentApi? _api;
  String? _owner;
  int _revision = -1;
  int _session = -1;
  Future<Map<String, dynamic>>? _future;
  String? _product;
  bool _busy = false;
  Object? _error;
  String? _notice;

  Future<Map<String, dynamic>> _load() async {
    if (_owner == null || _owner != _api!.user?['id']) {
      throw const ApiException(
        401,
        'SESSION_CHANGED',
        'Tu sesión cambió. Vuelve a abrir el pedido.',
      );
    }
    final order = await _api!.getObject(
      '/orders/${Uri.encodeComponent(widget.orderId)}',
    );
    if (_owner != _api!.user?['id'] || order['userId'] != _owner) {
      throw const ApiException(
        403,
        'NOT_OWN_ORDER',
        'Este pedido no pertenece a tu cuenta.',
      );
    }
    return order;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final api = context.watch<StudentApi>();
    _owner ??= api.user?['id'] as String?;
    if (_owner != api.user?['id'] ||
        _api != api ||
        _session != api.sessionGeneration) {
      _resetForm();
      _session = api.sessionGeneration;
    }
    if (api != _api || api.revision != _revision) {
      _api = api;
      _revision = api.revision;
      _future = _load();
    }
  }

  @override
  void didUpdateWidget(covariant RateProductScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.orderId != widget.orderId) {
      _resetForm();
      _revision = _api!.revision;
      _future = _load();
    }
  }

  void _resetForm() {
    _drafts.clear();
    _reviewed.clear();
    _product = null;
    _notice = null;
    _error = null;
    _busy = false;
    _revision = -1;
  }

  void _reload() => setState(() {
    _future = _load();
  });

  void _done(String product, String notice) {
    _reviewed.add(product);
    _drafts.remove(product);
    _product = null;
    _notice = notice;
  }

  void _selectProduct(String? product) {
    if (_busy || product == _product) return;
    setState(() {
      _product = product;
      _error = null;
      _notice = null;
    });
  }

  Future<void> _save(String product) async {
    final draft = _drafts[product];
    if (_busy || draft == null || draft.rating == null) return;
    final rating = draft.rating!;
    final comment = draft.comment.trim();
    final id = widget.orderId;
    final api = _api!;
    final session = _session;
    bool current() =>
        mounted &&
        widget.orderId == id &&
        identical(api, _api) &&
        session == api.sessionGeneration &&
        _owner == api.user?['id'];
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    try {
      final order = await _load();
      if (!current()) return;
      if (order['status'] != 'completed') {
        throw const ApiException(
          409,
          'ORDER_NOT_COMPLETED',
          'Solo puedes evaluar pedidos entregados.',
        );
      }
      if (!(order['items'] as List).any(
        (item) => item['productId'] == product,
      )) {
        throw const ApiException(
          422,
          'PRODUCT_NOT_PURCHASED',
          'El platillo no pertenece a este pedido.',
        );
      }
      await api.request(
        'POST',
        '/orders/${Uri.encodeComponent(id)}/reviews',
        body: {
          'reviews': [
            {'productId': product, 'rating': rating, 'comment': comment},
          ],
        },
      );
      if (current()) {
        setState(
          () => _done(
            product,
            '¡Gracias! Tu reseña del platillo quedó guardada.',
          ),
        );
      }
    } catch (error) {
      if (current()) {
        setState(() {
          if (error is ApiException && error.code == 'REVIEW_EXISTS') {
            _done(
              product,
              'Este platillo ya tenía una reseña tuya en este pedido.',
            );
          } else {
            _error = error;
          }
        });
        _reload();
      }
    } finally {
      if (current()) setState(() => _busy = false);
    }
  }

  Widget _form(Map<String, dynamic> order) {
    if (_owner != _api!.user?['id'] || order['userId'] != _owner) {
      return const Center(child: Text('Este pedido no pertenece a tu cuenta.'));
    }
    if (order['status'] != 'completed') {
      return const Center(
        child: Text(
          'Podrás calificar tus platillos cuando el pedido sea entregado.',
        ),
      );
    }
    final reviewed = {
      ..._reviewed,
      ...?((order['reviewedProductIds'] as List?)?.whereType<String>()),
    };
    final items = <String, String>{};
    for (final item in (order['items'] as List).cast<Map>()) {
      if (!reviewed.contains(item['productId'])) {
        items[item['productId'] as String] = item['name'] as String;
      }
    }
    // Repeated rows for the same dish represent one review. The last
    // unreviewed dish is selected even when a different review just closed.
    final selection = items.length == 1
        ? items.keys.single
        : items.containsKey(_product)
        ? _product
        : null;
    final draft = _drafts[selection];
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 600),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Pedido #${order['orderNumber']}',
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
                const SizedBox(height: 12),
                const Text(
                  'Califica cada platillo que recibiste. Tu puntuación y comentario se muestran sin tu nombre ni matrícula.',
                ),
                const SizedBox(height: 20),
                if (_notice != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 16),
                    child: Text(_notice!),
                  ),
                if (items.isEmpty)
                  const Text(
                    'Gracias por compartir tu opinión sobre estos platillos.',
                  )
                else ...[
                  DropdownButtonFormField<String>(
                    key: ValueKey('review-product-$selection-${items.length}'),
                    value: selection,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Platillo de tu pedido',
                    ),
                    items: [
                      for (final item in items.entries)
                        DropdownMenuItem(
                          value: item.key,
                          child: Text(
                            item.value,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: _busy ? null : _selectProduct,
                  ),
                  const SizedBox(height: 20),
                  Text(
                    selection == null
                        ? 'Elige un platillo para calificarlo.'
                        : 'Calificación de 0 a 5 estrellas',
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: List.generate(
                      6,
                      (value) => ChoiceChip(
                        key: ValueKey('product-rating-$value'),
                        label: StudentRatingLabel('$value'),
                        selected: draft?.rating == value,
                        onSelected: _busy || selection == null
                            ? null
                            : (_) => setState(() {
                                _drafts[selection] = (
                                  rating: value,
                                  comment: _drafts[selection]?.comment ?? '',
                                );
                              }),
                      ),
                    ),
                  ),
                  const SizedBox(height: 20),
                  TextFormField(
                    key: ValueKey((_session, widget.orderId, selection)),
                    initialValue: draft?.comment ?? '',
                    enabled: !_busy && selection != null,
                    onChanged: selection == null
                        ? null
                        : (value) {
                            _drafts[selection] = (
                              rating: _drafts[selection]?.rating,
                              comment: value,
                            );
                          },
                    maxLength: 2000,
                    maxLines: 4,
                    decoration: const InputDecoration(
                      labelText: 'Comentario sobre el platillo (opcional)',
                    ),
                  ),
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Text(friendlyError(_error!)),
                    ),
                  FilledButton(
                    key: const ValueKey('submit-product-review'),
                    onPressed:
                        _busy || selection == null || draft?.rating == null
                        ? null
                        : () => _save(selection),
                    child: Text(
                      _busy ? 'Enviando…' : 'Enviar reseña del platillo',
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Calificar platillos')),
    body: FutureBuilder<Map<String, dynamic>>(
      future: _future,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return ErrorPanel(error: snapshot.error!, onRetry: _reload);
        }
        if (snapshot.connectionState != ConnectionState.done ||
            !snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        return _form(snapshot.data!);
      },
    ),
  );

  @override
  void dispose() {
    _drafts.clear();
    super.dispose();
  }
}
