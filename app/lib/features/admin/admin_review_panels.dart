import 'package:flutter/material.dart';

import '../../operations/panel_text.dart';
import 'domain/admin_models.dart';
import 'admin_theme.dart';

/// Indicators retain their natural height when text is enlarged on a phone.
class AdminMetricTile extends StatelessWidget {
  const AdminMetricTile({
    super.key,
    required this.title,
    required this.value,
    required this.description,
    required this.icon,
    required this.color,
  });

  final String title, value, description;
  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final palette = PanelPalette.of(context);
    return _Surface(
      child: Row(
        children: [
          Container(
            width: 64,
            height: 72,
            decoration: BoxDecoration(
              color: color.withValues(alpha: .10),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Icon(icon, size: 40, color: color),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    color: palette.muted,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  value,
                  style: TextStyle(
                    color: palette.ink,
                    fontSize: 30,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  description,
                  style: TextStyle(
                    color: palette.muted,
                    fontSize: 11,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class LocalRatingsCard extends StatelessWidget {
  const LocalRatingsCard({
    super.key,
    required this.business,
    required this.statistics,
    required this.onOpinions,
    required this.onAnalyze,
  });

  final AdminBusiness business;
  final ReviewStatistics statistics;
  final VoidCallback onOpinions, onAnalyze;

  @override
  Widget build(BuildContext context) {
    final palette = PanelPalette.of(context);
    final stats = statistics;
    final histogram = stats.histogram;
    return Semantics(
      container: true,
      label: 'Calificaciones de ${business.name}',
      child: _Surface(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.storefront_rounded, size: 30, color: palette.accent),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    business.name,
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                      color: palette.ink,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),
            if (stats.rating == null)
              Text(
                'Sin valoraciones generales',
                style: TextStyle(color: palette.muted, fontSize: 16),
              )
            else ...[
              Wrap(
                spacing: 12,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    '${stats.rating!.toStringAsFixed(1)} / 5',
                    style: TextStyle(
                      fontSize: 30,
                      fontWeight: FontWeight.w800,
                      color: palette.ink,
                    ),
                  ),
                  Semantics(
                    label:
                        'Promedio general ${stats.rating!.toStringAsFixed(1)} de 5 estrellas',
                    child: ExcludeSemantics(
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          for (var star = 1; star <= 5; star++)
                            Icon(
                              stats.rating! >= star
                                  ? Icons.star_rounded
                                  : stats.rating! >= star - .5
                                  ? Icons.star_half_rounded
                                  : Icons.star_outline_rounded,
                              color: palette.accent,
                              size: 22,
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 4),
            Text(
              '${counted(stats.validCount, 'valoración general', 'valoraciones generales')} · ${counted(stats.reviews.length, 'opinión', 'opiniones')}',
              style: TextStyle(color: palette.muted, fontSize: 12),
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 22,
              runSpacing: 12,
              children: [
                _aspect(context, 'Servicio', stats.service, stats.serviceCount),
                _aspect(context, 'Alimentos', stats.food, stats.foodCount),
              ],
            ),
            const SizedBox(height: 20),
            const Text(
              'Distribución de estrellas',
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 4),
            Text(
              'Cantidad y porcentaje dentro de este local',
              style: TextStyle(color: palette.muted, fontSize: 11),
            ),
            if (stats.validCount == 0)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 16),
                child: Text(
                  'No hay calificaciones generales para estos filtros.',
                  style: TextStyle(color: palette.muted, fontSize: 12),
                ),
              )
            else
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Column(
                  children: [
                    for (var star = 5; star >= 0; star--)
                      _ratingRow(
                        context,
                        star,
                        histogram[star]!,
                        stats.validCount,
                      ),
                  ],
                ),
              ),
            if (stats.reviews.length > stats.validCount)
              Text(
                '${counted(stats.reviews.length - stats.validCount, 'opinión sin calificación general', 'opiniones sin calificación general')}. La distribución solo usa calificaciones registradas.',
                style: TextStyle(color: palette.muted, fontSize: 11),
              ),
            const SizedBox(height: 10),
            Text(
              '${counted(stats.negativeCount, 'opinión', 'opiniones')} de 0–2 estrellas',
              style: TextStyle(
                fontSize: 12,
                color: stats.negativeCount > 0 ? palette.danger : palette.muted,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                TextButton(
                  onPressed: onOpinions,
                  child: const Text('Ver opiniones →'),
                ),
                OutlinedButton.icon(
                  onPressed: onAnalyze,
                  icon: const Icon(Icons.insights_outlined, size: 18),
                  label: const Text('Analizar local'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _aspect(BuildContext context, String title, double? value, int count) {
    final palette = PanelPalette.of(context);
    return Semantics(
      key: ValueKey('local-aspect-${business.id}-$title'),
      container: true,
      label: title,
      value: value == null
          ? 'Sin valoraciones'
          : '${value.toStringAsFixed(1)} de 5 estrellas; ${counted(count, 'respuesta', 'respuestas')}',
      child: ExcludeSemantics(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: TextStyle(color: palette.muted, fontSize: 12)),
            Text(
              value == null
                  ? 'Sin valoraciones'
                  : '${value.toStringAsFixed(1)} / 5',
              style: TextStyle(
                color: palette.ink,
                fontWeight: FontWeight.w700,
                fontSize: 15,
              ),
            ),
            Text(
              counted(count, 'respuesta', 'respuestas'),
              style: TextStyle(color: palette.muted, fontSize: 11),
            ),
          ],
        ),
      ),
    );
  }

  Widget _ratingRow(BuildContext context, int star, int count, int total) {
    final palette = PanelPalette.of(context);
    final percent = 100 * count / total;
    return Semantics(
      label:
          '${counted(star, 'estrella', 'estrellas')}: ${counted(count, 'valoración', 'valoraciones')}, ${percent.toStringAsFixed(0)} por ciento',
      child: ExcludeSemantics(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 5),
          child: Row(
            children: [
              SizedBox(width: 36, child: Text('$star ★')),
              const SizedBox(width: 8),
              Expanded(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: LinearProgressIndicator(
                    value: count / total,
                    minHeight: 8,
                    backgroundColor: palette.layer,
                    color: star <= 2 ? palette.danger : palette.accent,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Text(
                '$count · ${percent.toStringAsFixed(0)}%',
                style: TextStyle(fontSize: 12, color: palette.ink),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class CareerRatings extends StatelessWidget {
  const CareerRatings({
    super.key,
    required this.statistics,
    required this.name,
  });
  final ReviewStatistics statistics;
  final String Function(ReviewStatistics) name;

  @override
  Widget build(BuildContext context) {
    final palette = PanelPalette.of(context);
    final groups = statistics.byCareer.values.toList()
      ..sort((a, b) => b.reviews.length.compareTo(a.reviews.length));
    if (groups.isEmpty) return const Text('Sin opiniones en este periodo.');
    return Column(
      children: [
        for (var i = 0; i < groups.length; i++) ...[
          if (i > 0) Divider(height: 28, color: palette.border),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.school_outlined, color: palette.accent, size: 24),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name(groups[i]),
                      style: TextStyle(
                        color: palette.ink,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 18,
                      runSpacing: 6,
                      children: [
                        Text(
                          groups[i].rating == null
                              ? 'Promedio: sin calificaciones'
                              : 'Promedio: ${groups[i].rating!.toStringAsFixed(1)} / 5',
                        ),
                        Text(
                          counted(
                            groups[i].validCount,
                            'valoración general',
                            'valoraciones generales',
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${counted(groups[i].reviews.length, 'opinión', 'opiniones')} en la selección',
                      style: TextStyle(color: palette.muted, fontSize: 11),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }
}

class ResultsReading extends StatelessWidget {
  const ResultsReading({
    super.key,
    required this.statistics,
    required this.loadedCount,
    required this.filters,
    required this.partial,
    required this.onReviewNegative,
  });
  final ReviewStatistics statistics;
  final int loadedCount;
  final List<String> filters;
  final bool partial;
  final VoidCallback onReviewNegative;

  @override
  Widget build(BuildContext context) {
    final palette = PanelPalette.of(context);
    final stats = statistics;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '${counted(stats.reviews.length, 'opinión en esta vista', 'opiniones en esta vista')} de $loadedCount ${loadedCount == 1 ? 'cargada' : 'cargadas'}',
          style: TextStyle(
            color: palette.ink,
            fontWeight: FontWeight.w700,
            fontSize: 16,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          filters.join(' · '),
          style: TextStyle(color: palette.muted, fontSize: 12, height: 1.5),
        ),
        const SizedBox(height: 16),
        Wrap(
          spacing: 12,
          runSpacing: 8,
          children: [
            _count(context, 'General', stats.validCount),
            _count(context, 'Servicio', stats.serviceCount),
            _count(context, 'Alimentos', stats.foodCount),
          ],
        ),
        const SizedBox(height: 16),
        Text(
          stats.reviews.isEmpty
              ? 'No hay opiniones para esta selección. Amplía el periodo o limpia los filtros para consultar otros resultados.'
              : 'Cada promedio usa únicamente las respuestas disponibles de ese aspecto. Una opinión sin calificación no equivale a cero estrellas. Compara los locales considerando también cuántas respuestas tienen.',
          style: TextStyle(color: palette.ink, fontSize: 12, height: 1.5),
        ),
        const SizedBox(height: 10),
        Text(
          'Aquí se muestran opiniones sobre los locales, no reseñas de productos, ventas ni tiempos de espera. Carrera y grupo corresponden a los datos de la opinión; el horario es el de su publicación (UTC−6).',
          style: TextStyle(color: palette.muted, fontSize: 12, height: 1.5),
        ),
        if (partial) ...[
          const SizedBox(height: 12),
          Text(
            'La carga está incompleta. Carga los registros restantes antes de interpretar estos valores como el total.',
            style: TextStyle(
              color: palette.danger,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
        if (stats.negativeCount > 0) ...[
          const SizedBox(height: 16),
          Text(
            '${counted(stats.negativeCount, 'opinión tiene', 'opiniones tienen')} entre 0 y 2 estrellas. Lee su contexto y revisa su seguimiento antes de acordar una acción.',
            style: TextStyle(color: palette.ink, fontSize: 12),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: onReviewNegative,
            icon: const Icon(Icons.forum_outlined, size: 18),
            label: const Text('Revisar opiniones de 0–2 estrellas'),
          ),
        ],
      ],
    );
  }

  Widget _count(BuildContext context, String label, int value) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    decoration: BoxDecoration(
      color: PanelPalette.of(context).layer,
      borderRadius: BorderRadius.circular(10),
    ),
    child: Text('$label: ${counted(value, 'respuesta', 'respuestas')}'),
  );
}

class _Surface extends StatelessWidget {
  const _Surface({required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(18),
    decoration: BoxDecoration(
      color: PanelPalette.of(context).surface,
      border: Border.all(color: PanelPalette.of(context).border),
      borderRadius: BorderRadius.circular(16),
    ),
    child: child,
  );
}
