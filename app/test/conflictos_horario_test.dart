import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snackup/features/operations/v32_screens.dart';
import 'operations/v32_features_test.dart' show FakeV32;

class Source extends FakeV32 {
  int clock = 1, waiting = 30;
  String hour = '18:00';
  bool enabled = true, failed = false, reject = false;
  final writes = <String>[];
  @override
  Future<Map<String, dynamic>> business(String id) async {
    if (failed) throw StateError('offline');
    return {
      ...await super.business(id),
      'version': clock,
      'closeTimeLocal': hour,
      'autoCloseEnabled': enabled,
      'pickupTimeoutMinutes': waiting,
    };
  }

  @override
  Future<void> closing(
    String businessId,
    int version,
    bool active,
    String? time,
  ) async {
    if (reject) {
      hour = '21:00';
      clock++;
      throw StateError('conflict');
    }
    writes.add('schedule|$version|$active|$time');
    enabled = active;
    hour = time ?? '';
    clock++;
  }

  @override
  Future<void> timeout(String businessId, int version, int minutes) async {
    writes.add('wait|$version|$minutes');
    waiting = minutes;
    clock++;
  }
}

void main() {
  late Source src;
  setUp(() => src = Source());
  Future<void> start(
    WidgetTester t, {
    bool readOnly = false,
    double width = 1300,
  }) async {
    t.view.physicalSize = Size(width, 1200);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ClosingScreen(
            businessId: 'b',
            repository: src,
            businessVersion: src.clock,
            readOnly: readOnly,
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  Future<void> press(WidgetTester t, String text) async {
    await t.ensureVisible(find.text(text));
    await t.pumpAndSettle();
    await t.tap(find.text(text));
    await t.pumpAndSettle();
  }

  List<String> fields(WidgetTester t) => t
      .widgetList<TextField>(find.byType(TextField))
      .map((f) => f.controller!.text)
      .toList();
  bool can(WidgetTester t, String s) =>
      t.widget<FilledButton>(find.widgetWithText(FilledButton, s)).onPressed !=
      null;
  testWidgets(
    'Mantiene la espera al guardar horario y guarda luego con la nueva versión',
    (t) async {
      await start(t);
      await t.enterText(find.byType(TextField).first, '19:30');
      await t.enterText(find.byType(TextField).last, '50');
      await press(t, 'Guardar horario');
      expect(fields(t), ['19:30', '50']);
      await press(t, 'Guardar espera');
      expect(src.writes, ['schedule|1|true|19:30', 'wait|2|50']);
    },
  );
  testWidgets(
    'Actualiza el plazo remoto sin alterar un horario sin guardar y viceversa',
    (t) async {
      await start(t);
      await t.enterText(find.byType(TextField).first, '19:30');
      src.waiting = 60;
      src.clock++;
      await start(t);
      expect(fields(t), ['19:30', '60']);
      expect(can(t, 'Guardar horario'), isTrue);
      await press(t, 'Guardar horario');
      expect(src.writes.single, 'schedule|2|true|19:30');
      await t.enterText(find.byType(TextField).last, '20');
      src.hour = '22:05';
      src.clock++;
      await start(t);
      expect(fields(t), ['22:05', '20']);
      expect(can(t, 'Guardar espera'), isTrue);
    },
  );
  testWidgets(
    'Conflictos independientes y decisión explícita en pantalla estrecha',
    (t) async {
      await start(t, width: 320);
      await t.enterText(find.byType(TextField).first, '19:30');
      await t.enterText(find.byType(TextField).last, '50');
      src.hour = '17:30';
      src.waiting = 45;
      src.clock++;
      await start(t, width: 320);
      await press(t, 'Actualizar horario');
      expect(fields(t), ['19:30', '50']);
      expect(can(t, 'Guardar horario'), isFalse);
      expect(can(t, 'Guardar espera'), isFalse);
      await press(t, 'Usar horario del servidor');
      expect(fields(t), ['17:30', '50']);
      expect(can(t, 'Guardar espera'), isFalse);
      await press(t, 'Conservar mi plazo');
      expect(src.writes, isEmpty);
      await press(t, 'Guardar espera');
      expect(src.writes.single, 'wait|2|50');
      expect(t.takeException(), isNull);
    },
  );
  testWidgets(
    'Conflicto al guardar conserva el horario escrito y detiene otro envío',
    (t) async {
      await start(t);
      await t.enterText(find.byType(TextField).first, '19:30');
      src.reject = true;
      await press(t, 'Guardar horario');
      expect(fields(t), ['19:30', '30']);
      expect(can(t, 'Guardar horario'), isFalse);
      expect(find.textContaining('21:00'), findsOneWidget);
      src.reject = false;
      await press(t, 'Conservar mi horario');
      await press(t, 'Guardar horario');
      expect(src.writes.single, 'schedule|2|true|19:30');
    },
  );
  testWidgets(
    'Una caída de red no pierde los cambios ni permite guardar a ciegas',
    (t) async {
      await start(t);
      await t.enterText(find.byType(TextField).last, '20');
      src.failed = true;
      await press(t, 'Actualizar horario');
      expect(fields(t), ['18:00', '20']);
      expect(can(t, 'Guardar horario'), isFalse);
      expect(can(t, 'Guardar espera'), isFalse);
      src.failed = false;
      src.hour = '16:00';
      src.clock++;
      await press(t, 'Actualizar horario');
      expect(fields(t), ['16:00', '20']);
      await press(t, 'Guardar espera');
      expect(src.writes.single, 'wait|2|20');
    },
  );
  testWidgets(
    'La consulta de Administración refleja valores actualizados sin ofrecer edición',
    (t) async {
      await start(t, readOnly: true);
      src.hour = '16:30';
      src.waiting = 50;
      src.clock++;
      await start(t, readOnly: true);
      expect(find.text('16:30'), findsOneWidget);
      expect(find.text('50 minutos'), findsOneWidget);
      expect(find.text('Guardar horario'), findsNothing);
      expect(find.text('Guardar espera'), findsNothing);
      expect(find.byType(TextField), findsNothing);
      expect(src.writes, isEmpty);
    },
  );
}
