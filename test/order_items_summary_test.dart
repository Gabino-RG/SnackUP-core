import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snackup/widgets/order_items_summary.dart';

const items = [
  {'name': 'Flautas', 'quantity': 2},
  {'name': 'Quesadilla', 'quantity': 1},
  {'name': 'Agua', 'quantity': 3, 'notes': 'Sin hielo'},
];
Widget frame(List<Widget> children) => MaterialApp(
  home: Scaffold(
    body: SingleChildScrollView(child: Column(children: children)),
  ),
);

void main() {
  testWidgets('despliega todos los productos y notas y permite contraer', (
    tester,
  ) async {
    await tester.pumpWidget(frame([const OrderItemsSummary(items: items)]));
    expect(find.text('3x Agua'), findsNothing);
    expect(find.text('6 productos en total'), findsOneWidget);
    await tester.tap(find.text('Ver pedido completo'));
    await tester.pump();
    expect(find.text('2x Flautas'), findsOneWidget);
    expect(find.text('1x Quesadilla'), findsOneWidget);
    expect(find.text('3x Agua'), findsOneWidget);
    expect(find.text('Notas: Sin hielo'), findsOneWidget);
    await tester.tap(find.text('Ver menos'));
    await tester.pump();
    expect(find.text('3x Agua'), findsNothing);
    expect(find.text('Ver pedido completo'), findsOneWidget);
  });
  testWidgets(
    'dos productos distintos no requieren desplegar por su cantidad',
    (tester) async {
      await tester.pumpWidget(
        frame([OrderItemsSummary(items: items.take(2).toList())]),
      );
      expect(find.text('3 productos en total'), findsOneWidget);
      expect(find.text('Ver pedido completo'), findsNothing);
    },
  );
  testWidgets('expandir un pedido no expande otro', (tester) async {
    await tester.pumpWidget(
      frame([
        const OrderItemsSummary(key: ValueKey('a'), items: items),
        const OrderItemsSummary(key: ValueKey('b'), items: items),
      ]),
    );
    await tester.tap(find.text('Ver pedido completo').first);
    await tester.pump();
    expect(find.text('3x Agua'), findsOneWidget);
    expect(find.text('Ver menos'), findsOneWidget);
    expect(find.text('Ver pedido completo'), findsOneWidget);
  });
}
