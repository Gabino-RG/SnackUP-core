import 'package:flutter/material.dart';

import 'student_api.dart';

typedef CatalogSnapshot<T> = ({T data, bool stale});

/// In-memory, per view and session. Only a transient read failure can fall
/// back to a previous response. Never use this for checkout or order codes.
class CatalogReader<T extends Object> {
  T? _last;
  int _revision = 0;

  void clear() {
    _revision++;
    _last = null;
  }

  Future<CatalogSnapshot<T>> read(Future<T> request) async {
    final revision = ++_revision;
    try {
      final data = await request;
      if (_revision == revision) _last = data;
      return (data: data, stale: false);
    } catch (error) {
      if (_revision != revision) rethrow;
      final last = _last;
      final transient =
          error is ApiException &&
          (error.code == 'NETWORK_ERROR' ||
              error.code == 'REQUEST_TIMEOUT' ||
              error.status == 408 ||
              error.status == 429 ||
              error.status >= 500);
      if (!transient || last == null) {
        _last = null;
        rethrow;
      }
      return (data: last, stale: true);
    }
  }
}

class CatalogWarning extends StatelessWidget {
  const CatalogWarning({super.key, required this.onRetry});

  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Card(
      color: Theme.of(context).colorScheme.errorContainer,
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'No se pudo actualizar. Los precios y la disponibilidad de la última consulta pueden haber cambiado.',
              style: TextStyle(
                color: Theme.of(context).colorScheme.onErrorContainer,
              ),
            ),
            TextButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh),
              label: Text(onRetry == null ? 'Actualizando…' : 'Reintentar'),
            ),
          ],
        ),
      ),
    ),
  );
}
