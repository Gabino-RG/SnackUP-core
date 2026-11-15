import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snackup/features/admin/admin_dashboard_screen.dart';
import 'package:snackup/features/admin/admin_review_panels.dart';
import 'package:snackup/features/admin/admin_theme.dart';
import 'package:snackup/features/admin/data/admin_repository.dart';
import 'package:snackup/features/admin/data/demo_admin_repository.dart';
import 'package:snackup/features/admin/domain/admin_models.dart';

class RatingsRepository extends DemoAdminRepository {
  @override
  bool get isDemo => false;

  @override
  Future<AdminPage> loadNextPage({bool reset = false}) async => AdminPage(
    businesses: const [
      AdminBusiness(id: 'a', name: 'Cafetería A'),
      AdminBusiness(id: 'b', name: 'Cafetería B'),
      AdminBusiness(id: 'empty', name: 'Local sin opiniones'),
    ],
    reviews: [
      AdminReview(
        id: 'zero',
        businessId: 'a',
        rating: 0,
        foodRating: 4,
        career: 'Software',
        comment: 'Revisar servicio',
        createdAt: DateTime.now().toUtc(),
      ),
      AdminReview(
        id: 'five',
        businessId: 'a',
        rating: 5,
        serviceRating: 3,
        career: 'Software',
        comment: 'Muy bien',
        createdAt: DateTime.now().toUtc(),
      ),
      AdminReview(
        id: 'missing',
        businessId: 'a',
        serviceRating: 5,
        createdAt: DateTime.now().toUtc(),
      ),
      AdminReview(
        id: 'b',
        businessId: 'b',
        rating: 5,
        comment: 'Opinión del segundo local',
        createdAt: DateTime.now().toUtc(),
      ),
      AdminReview(
        id: 'unlisted',
        businessId: 'not-yet-loaded',
        rating: 1,
        createdAt: DateTime.now().toUtc(),
      ),
    ],
  );
}

void main() {
  Future<void> mount(
    WidgetTester tester, {
    Size size = const Size(1440, 1000),
    bool dark = false,
    double textScale = 1,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: dark ? adminDarkTheme() : adminTheme(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: AdminDashboardScreen(repository: RatingsRepository()),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
    'ratings show each local with its own sample and no global stars',
    (tester) async {
      await mount(tester);
      Finder card(String id) => find.byKey(ValueKey('local-ratings-$id'));
      expect(find.byType(LocalRatingsCard), findsNWidgets(4));
      expect(
        find.descendant(of: card('a'), matching: find.text('2.5 / 5')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: card('a'),
          matching: find.text('2 valoraciones generales · 3 opiniones'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: card('b'), matching: find.text('5.0 / 5')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: card('empty'),
          matching: find.text('Sin valoraciones generales'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: card('empty'),
          matching: find.byType(LinearProgressIndicator),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: card('not-yet-loaded'),
          matching: find.text('1.0 / 5'),
        ),
        findsOneWidget,
      );
      expect(find.text('Calificación general'), findsNothing);
      expect(find.text('Locales con opiniones'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(CareerRatings),
          matching: find.byType(LinearProgressIndicator),
        ),
        findsNothing,
      );
      final reading = tester.widget<ResultsReading>(
        find.byType(ResultsReading),
      );
      expect(reading.statistics.validCount, 4);
      expect(reading.statistics.serviceCount, 2);
      expect(reading.statistics.foodCount, 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'analyzing a local filters the chart cards and reading together',
    (tester) async {
      await mount(tester);
      final analyze = find.descendant(
        of: find.byKey(const ValueKey('local-ratings-b')),
        matching: find.text('Analizar local'),
      );
      await tester.ensureVisible(analyze);
      await tester.tap(analyze);
      await tester.pumpAndSettle();
      expect(find.byType(LocalRatingsCard), findsOneWidget);
      expect(find.text('Evolución de Cafetería B'), findsOneWidget);
      final reading = tester.widget<ResultsReading>(
        find.byType(ResultsReading),
      );
      expect(reading.statistics.reviews.single.businessId, 'b');
      expect(reading.filters, contains('Local: Cafetería B'));
      expect(reading.loadedCount, 5);
      await tester.ensureVisible(find.text('Limpiar filtros'));
      await tester.tap(find.text('Limpiar filtros'));
      await tester.pumpAndSettle();
      expect(find.byType(LocalRatingsCard), findsNWidgets(4));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'an unlisted local stays visible when its selected sample becomes empty',
    (tester) async {
      await mount(tester);
      final analyze = find.descendant(
        of: find.byKey(const ValueKey('local-ratings-not-yet-loaded')),
        matching: find.text('Analizar local'),
      );
      await tester.ensureVisible(analyze);
      await tester.tap(analyze);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byType(TextField).first);
      await tester.enterText(
        find.byType(TextField).first,
        'no matching comment',
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('local-ratings-not-yet-loaded')),
        findsOneWidget,
      );
      expect(find.text('Sin valoraciones generales'), findsOneWidget);
      expect(find.text('Todavía no hay locales registrados.'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'reading negative reviews opens the corresponding opinions only',
    (tester) async {
      await mount(tester);
      final action = find.text('Revisar opiniones de 0–2 estrellas');
      await tester.ensureVisible(action);
      await tester.tap(action);
      await tester.pumpAndSettle();
      expect(find.text('Opiniones del alumnado'), findsOneWidget);
      expect(find.text('Revisar servicio'), findsOneWidget);
      expect(find.text('Opinión del segundo local'), findsNothing);
      expect(find.text('Muy bien'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  for (final dark in [false, true]) {
    testWidgets(
      'mobile filters survive resize and navigation with semantics dark=$dark',
      (tester) async {
        final semantics = tester.ensureSemantics();
        try {
          await mount(tester, size: const Size(390, 844), dark: dark);

          void expectHealthy(String stage) {
            final exception = tester.takeException();
            expect(
              exception,
              isNull,
              reason:
                  '$stage${exception is Error ? '\n${exception.stackTrace}' : ''}',
            );
            expect(find.byType(ErrorWidget), findsNothing, reason: stage);
          }

          final filterHeading = find.text('Filtrar opiniones');
          await tester.ensureVisible(filterHeading);
          await tester.tap(filterHeading);
          await tester.pumpAndSettle();
          final search = find.byType(TextField);
          expect(search, findsOneWidget);
          await tester.ensureVisible(search);
          await tester.enterText(
            search,
            'sin coincidencias antes de redimensionar',
          );
          await tester.pumpAndSettle();
          expect(
            find.text('No hay opiniones que coincidan con los filtros.'),
            findsOneWidget,
          );
          expectHealthy('390 px: buscar sin coincidencias');

          await tester.ensureVisible(find.text('Limpiar filtros'));
          await tester.tap(find.text('Limpiar filtros'));
          await tester.pumpAndSettle();
          expect(tester.widget<TextField>(search).controller!.text, isEmpty);
          await tester.ensureVisible(filterHeading);
          await tester.tap(filterHeading);
          await tester.pumpAndSettle();
          expect(search, findsNothing);
          expectHealthy('390 px: limpiar y cerrar filtros');

          // Change the viewport on the existing state, without remounting it.
          tester.view.physicalSize = const Size(360, 800);
          await tester.pumpAndSettle();
          expectHealthy('360 px: cambio de tamaño en la misma sesión');

          final negativeAction = find.text(
            'Revisar opiniones de 0–2 estrellas',
          );
          await tester.ensureVisible(negativeAction);
          await tester.tap(negativeAction);
          await tester.pumpAndSettle();
          expect(find.text('Opiniones del alumnado'), findsOneWidget);
          expectHealthy('360 px: abrir opiniones negativas');

          await tester.tap(find.byTooltip('Open navigation menu'));
          await tester.pumpAndSettle();
          final overview = find.descendant(
            of: find.byType(Drawer),
            matching: find.text('Resumen general'),
          );
          await tester.tap(overview);
          await tester.pumpAndSettle();
          expect(find.byType(ResultsReading), findsOneWidget);
          expectHealthy('360 px: volver al resumen desde el menú');

          await tester.ensureVisible(filterHeading);
          await tester.tap(filterHeading);
          await tester.pumpAndSettle();
          expect(search, findsOneWidget);
          await tester.ensureVisible(search);
          await tester.pumpAndSettle();
          expect(search.hitTestable(), findsOneWidget);
          await tester.enterText(search, 'sin coincidencias después de volver');
          await tester.pumpAndSettle();
          expect(
            tester.widget<TextField>(search).controller!.text,
            'sin coincidencias después de volver',
          );
          expect(
            find.text('No hay opiniones que coincidan con los filtros.'),
            findsOneWidget,
          );
          expect(
            tester
                .getSemantics(find.byType(EditableText))
                .getSemanticsData()
                .value,
            'sin coincidencias después de volver',
          );
          expectHealthy(
            '360 px: buscador visible y accesible después de volver',
          );
        } finally {
          semantics.dispose();
        }
      },
    );
  }

  for (final width in [320.0, 360.0, 1440.0]) {
    for (final dark in [false, true]) {
      testWidgets(
        'ratings and large metric icons fit $width dark=$dark with enlarged text',
        (tester) async {
          await mount(
            tester,
            size: Size(width, 1000),
            dark: dark,
            textScale: 1.4,
          );
          expect(find.byType(AdminMetricTile), findsNWidgets(4));
          await tester.ensureVisible(find.byType(ResultsReading));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          final metric = find.byType(AdminMetricTile).first;
          final icon = find
              .descendant(of: metric, matching: find.byType(Icon))
              .first;
          final title = find.descendant(
            of: metric,
            matching: find.text('Locales con opiniones'),
          );
          expect(
            tester.getTopLeft(icon).dx,
            lessThan(tester.getTopLeft(title).dx),
          );
          expect(tester.widget<Icon>(icon).size, 40);
        },
      );
    }
  }
}
