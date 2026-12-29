import 'dart:async';

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snackup/features/admin/academic_picker.dart';
import 'package:snackup/features/admin/admin_dashboard_screen.dart';
import 'package:snackup/features/admin/data/admin_repository.dart';
import 'package:snackup/features/admin/domain/academic_directory.dart';
import 'package:snackup/operations/realtime.dart';
import 'package:snackup/operations/realtime_topics.dart';
import 'academic_directory_test.dart' show LiveReferences;

class _Reviews extends LiveReferences {
  final pages = <bool>[];
  int references = 0, active = 0, maxActive = 0;
  Completer<void>? delay;
  bool paginated = false;

  @override
  Future<AdminReferenceData> loadReferences() {
    references++;
    return super.loadReferences();
  }

  @override
  Future<AdminPage> loadNextPage({bool reset = false}) async {
    pages.add(reset);
    active++;
    if (active > maxActive) maxActive = active;
    final response = await super.loadNextPage(reset: reset);
    if (delay != null) await delay!.future;
    active--;
    return AdminPage(
      businesses: response.businesses,
      reviews: paginated ? [response.reviews[reset ? 0 : 1]] : response.reviews,
      hasMore: reset && paginated,
    );
  }
}

void main() {
  test('El canal de Administración solo acepta señales vacías y únicas', () {
    final admin = RealtimeTopics.admin(), kitchen = RealtimeTopics.kitchen('b');
    expect(admin.names, ['admin:reviews']);
    expect(admin.confirms(['admin:reviews']), isTrue);
    expect(admin.confirms(['admin:reviews', 'business:b']), isFalse);
    expect(kitchen.confirms(['business:b', 'business:b:orders']), isTrue);
    expect(kitchen.confirms(admin.names), isFalse);
    final event = <String, dynamic>{
      'id': 'unique',
      'topic': 'admin:reviews',
      'type': 'reviews.changed',
      'data': <String, dynamic>{},
    };
    for (final invalid in [
      {'id': ''},
      {'topic': 'business:b'},
      {'type': 'order.updated'},
      {
        'data': {'note': 'private'},
      },
      {'data': null},
    ]) {
      expect(admin.accepts({...event, ...invalid}), isFalse);
    }
    expect(kitchen.accepts(event), isFalse);
    expect(admin.accepts(event), isTrue);
    expect(admin.accepts(event), isFalse);
    expect(
      kitchen.accepts({
        ...event,
        'topic': 'business:b:orders',
        'type': 'order.updated',
      }),
      isTrue,
    );
  });

  late _Reviews repo;
  late StreamController<ReviewUpdate> signals;
  setUp(() {
    repo = _Reviews();
    signals = StreamController<ReviewUpdate>.broadcast(sync: true);
    addTearDown(signals.close);
  });
  Future<void> open(WidgetTester tester, {bool connected = true}) async {
    tester.view.physicalSize = const Size(1440, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: AdminDashboardScreen(
          repository: repo,
          autoRefresh: true,
          reviewUpdates: () => signals.stream,
        ),
      ),
    );
    if (connected) signals.add(ReviewUpdate.connected);
    await settle(tester);
    expect(repo.pages, [true]);
  }

  List<double> trend(WidgetTester tester) => tester
      .widget<LineChart>(find.byType(LineChart))
      .data
      .lineBarsData
      .single
      .spots
      .map((p) => p.y)
      .toList();

  testWidgets('Filtra por carrera y actualiza la gráfica una vez por ráfaga', (
    tester,
  ) async {
    await open(tester);
    expect(
      find.textContaining('al recibir cambios y cada minuto'),
      findsOneWidget,
    );
    expect(trend(tester), [2, 2]);
    final career = find.byWidgetPredicate(
      (w) => w is AcademicPicker && w.label == 'Carrera',
    );
    await tester.ensureVisible(career);
    await tester.tap(career);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Desarrollo de Software').last);
    await tester.pumpAndSettle();
    repo.rating = 5;
    for (var i = 0; i < 35; i++) {
      signals.add(ReviewUpdate.changed);
    }
    await settle(tester);
    expect(repo.pages, [true, true]);
    expect(repo.references, 1);
    expect(tester.widget<AcademicPicker>(career).value, 'software');
    expect(trend(tester), [5, 5]);
    await tester.pumpWidget(const SizedBox());
    expect(signals.hasListener, isFalse);
  });

  testWidgets('No pierde avisos durante una lectura y conserva ambas páginas', (
    tester,
  ) async {
    repo.paginated = true;
    await open(tester);
    final button = find.text('Cargar 200 más');
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(repo.pages, [true, false]);
    final delay = Completer<void>();
    repo.delay = delay;
    signals.add(ReviewUpdate.changed);
    await tester.pump(const Duration(milliseconds: 550));
    expect(repo.pages, [true, false, true]);
    repo.rating = 4;
    for (var i = 0; i < 10; i++) {
      signals.add(ReviewUpdate.changed);
    }
    await tester.pump(const Duration(seconds: 1));
    expect(repo.maxActive, 1);
    repo.delay = null;
    delay.complete();
    await tester.pump();
    await settle(tester);
    expect(repo.pages, [true, false, true, false, true, false]);
    expect(repo.maxActive, 1);
    expect(trend(tester), [4, 4]);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'Sin conexión inicial carga por REST, reconcilia al conectar y cada minuto',
    (tester) async {
      await open(tester, connected: false);
      expect(find.textContaining('automática cada minuto'), findsOneWidget);
      repo.rating = 3;
      signals.add(ReviewUpdate.connected);
      await settle(tester);
      expect(trend(tester), [3, 3]);
      signals.add(ReviewUpdate.disconnected);
      await tester.pump();
      expect(find.textContaining('al recibir cambios'), findsNothing);
      repo.rating = 4;
      signals.add(ReviewUpdate.connected);
      signals.add(ReviewUpdate.changed);
      await settle(tester);
      expect(trend(tester), [4, 4]);
      repo.rating = 1;
      await tester.pump(const Duration(seconds: 60));
      await tester.pumpAndSettle();
      expect(trend(tester), [1, 1]);
      expect(repo.pages.length, 4);
      expect(repo.references, 2);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('Recupera de una sola vez los avisos pendientes al reanudar', (
    tester,
  ) async {
    await open(tester);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    repo.rating = 0;
    signals.add(ReviewUpdate.changed);
    signals.add(ReviewUpdate.changed);
    await tester.pump(const Duration(seconds: 2));
    expect(repo.pages.length, 1);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settle(tester);
    expect(repo.pages.length, 2);
    expect(trend(tester), [0, 0]);
    await tester.pumpWidget(const SizedBox());
  });
}

Future<void> settle(WidgetTester tester) async {
  await tester.pump(const Duration(milliseconds: 550));
  await tester.pumpAndSettle();
}
