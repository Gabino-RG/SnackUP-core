import 'package:flutter/material.dart';
import '../theme/app_colors.dart';
import '../theme/app_text.dart';

class OrderItemsSummary extends StatefulWidget {
  final List<dynamic> items;

  const OrderItemsSummary({super.key, required this.items});

  @override
  State<OrderItemsSummary> createState() => _OrderItemsSummaryState();
}

class _OrderItemsSummaryState extends State<OrderItemsSummary> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final items = widget.items;
    final total = items.fold<int>(
      0,
      (sum, item) => sum + (item['quantity'] as int? ?? 1),
    );
    final expandable = items.length > 2;
    final expanded = expandable && _expanded;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Resumen del Pedido',
          style: AppText.body.copyWith(
            fontWeight: FontWeight.w600,
            color: AppColors.textPrimary,
          ),
        ),
        const SizedBox(height: 8),
        if (expanded)
          for (final item in items)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${item['quantity'] ?? 1}x ${item['name'] ?? ''}',
                    style: AppText.body.copyWith(color: AppColors.textPrimary),
                  ),
                  if ((item['notes'] as String? ?? '').trim().isNotEmpty)
                    Text(
                      'Notas: ${item['notes']}',
                      style: AppText.notes.copyWith(
                        color: AppColors.textSecondary,
                      ),
                    ),
                ],
              ),
            )
        else
          Text(
            items
                .take(2)
                .map(
                  (item) => '${item['quantity'] ?? 1}x ${item['name'] ?? ''}',
                )
                .join(', '),
            style: AppText.body.copyWith(color: AppColors.textPrimary),
          ),
        if (expandable) ...[
          if (!expanded)
            Text(
              '+ ${items.length - 2} productos más',
              style: AppText.notes.copyWith(color: AppColors.textSecondary),
            ),
          TextButton.icon(
            onPressed: () => setState(() => _expanded = !expanded),
            icon: Icon(expanded ? Icons.expand_less : Icons.expand_more),
            label: Text(expanded ? 'Ver menos' : 'Ver pedido completo'),
          ),
        ],
        const SizedBox(height: 4),
        Text(
          '$total productos en total',
          style: AppText.notes.copyWith(
            color: AppColors.textSecondary,
            fontSize: 12,
          ),
        ),
      ],
    );
  }
}
