// Pruebas aisladas. No contactan Azure ni crean usuarios.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:snackup/features/admin/admin_dashboard_screen.dart';
import 'package:snackup/features/admin/admin_review_panels.dart';
import 'package:snackup/features/admin/data/admin_repository.dart';
import 'package:snackup/features/admin/data/demo_admin_repository.dart';
import 'package:snackup/features/admin/domain/admin_models.dart';
import 'package:snackup/features/operations/v32_screens.dart';
import 'operations/v32_features_test.dart' show FakeV32;

class Schedules extends FakeV32 {
  int current = 1;
  final List<String> writes = [];
  @override
  Future<Map<String, dynamic>> business(String id) async => {
    ...await super.business(id),
    'version': current,
    'autoCloseEnabled': current == 2,
    'closeTimeLocal': current == 2 ? '19:00' : '18:00',
    'pickupTimeoutMinutes': current == 2 ? 45 : 30,
  };
  @override
  Future<void> closing(
    String businessId,
    int version,
    bool enabled,
    String? time,
  ) async {
    writes.add('$version|$enabled|$time');
  }
}

class Ratings extends DemoAdminRepository {
  int reads = 0;
  @override
  Future<AdminPage> loadNextPage({bool reset = false}) async {
    reads++;
    final t = DateTime.now().toUtc().subtract(const Duration(days: 1));
    return AdminPage(
      businesses: const [AdminBusiness(id: 'b', name: 'Local')],
      reviews: [
        AdminReview(
          id: 'a',
          businessId: 'b',
          rating: 1,
          createdAt: t.subtract(const Duration(days: 1)),
        ),
        AdminReview(id: 'b', businessId: 'b', rating: 3, createdAt: t),
        if (reads > 1)
          AdminReview(id: 'c', businessId: 'b', rating: 5, createdAt: t),
      ],
    );
  }
}

void large(WidgetTester t) {
  t.view.physicalSize = const Size(1440, 1040);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.resetPhysicalSize);
  addTearDown(t.view.resetDevicePixelRatio);
}

void main() {
  testWidgets('Gráfica y distribución cambian al siguiente minuto visible', (
    t,
  ) async {
    large(t);
    final repo = Ratings();
    await t.pumpWidget(
      MaterialApp(
        home: AdminDashboardScreen(repository: repo, autoRefresh: true),
      ),
    );
    await t.pumpAndSettle();
    List<double> trend() => t
        .widget<LineChart>(find.byType(LineChart))
        .data
        .lineBarsData
        .single
        .spots
        .map((p) => p.y)
        .toList();
    ReviewStatistics rating() =>
        t.widget<LocalRatingsCard>(find.byType(LocalRatingsCard)).statistics;
    expect(repo.reads, 1);
    expect(trend(), [1.0, 3.0]);
    expect(rating().rating, 2);
    expect(rating().histogram[5], 0);
    expect(
      find.bySemanticsLabel(RegExp('1 estrella: 1 valoración, 50 por ciento')),
      findsOneWidget,
    );
    expect(find.bySemanticsLabel(RegExp('1 estrellas')), findsNothing);
    await t.pump(const Duration(seconds: 60));
    await t.pumpAndSettle();
    expect(repo.reads, 2);
    expect(trend(), [1.0, 4.0]);
    expect(rating().rating, 3);
    expect(rating().histogram[5], 1);
    await t.pumpWidget(const SizedBox());
  });
  for (final save in [false, true]) {
    testWidgets(
      save
          ? 'No debe poder sobrescribir el horario nuevo con datos intactos antiguos'
          : 'Los campos sin editar deben reflejar la nueva versión publicada',
      (t) async {
        large(t);
        final repo = Schedules();
        Future<void> open(int version) async {
          repo.current = version;
          await t.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: ClosingScreen(
                  repository: repo,
                  businessId: 'b',
                  businessVersion: version,
                ),
              ),
            ),
          );
          await t.pumpAndSettle();
        }

        List<String> values() => [
          t
              .widget<SwitchListTile>(find.byType(SwitchListTile))
              .value
              .toString(),
          ...t
              .widgetList<TextField>(find.byType(TextField))
              .map((f) => f.controller!.text),
        ];
        await open(1);
        expect(values(), ['false', '18:00', '30']);
        await open(2);
        if (save) {
          await t.tap(find.text('Guardar horario'));
          await t.pumpAndSettle();
          expect(repo.writes, isNot(contains('2|false|18:00')));
        } else {
          expect(values(), ['true', '19:00', '45']);
        }
        await t.pumpWidget(const SizedBox());
      },
    );
  }
}
