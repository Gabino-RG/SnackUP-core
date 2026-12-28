import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:snackup/api/api_client.dart';
import 'package:snackup/features/operations/admin_management.dart';
import 'package:snackup/operations/operations_repository.dart';

const _suffix = '@kitchen.snackup.invalid';
const _password = 'Prueba local 34';

Map<String, dynamic> _body(http.Request request) =>
    jsonDecode(utf8.decode(request.bodyBytes)) as Map<String, dynamic>;

Future<List<http.Request>> _open(
  WidgetTester tester, {
  String? email,
  String role = 'business',
  bool duplicate = false,
  bool mobile = false,
}) async {
  tester.view.physicalSize = mobile
      ? const Size(390, 844)
      : const Size(1280, 960);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final writes = <http.Request>[];
  final account = {
    'id': 'u1',
    'displayName': 'Persona encargada',
    'email': email,
    'role': role,
    'businessId': role == 'business' ? 'local-1' : null,
    'version': 3,
    'isActive': true,
  };
  http.Response reply(Object value, [int status = 200]) =>
      http.Response.bytes(utf8.encode(jsonEncode(value)), status);
  http.Response page(List<Object> rows) => reply({
    'data': rows,
    'pagination': {'page': 1, 'totalPages': 1, 'total': rows.length},
  });
  final client = MockClient((request) async {
    if (request.method != 'GET') {
      writes.add(request);
      if (duplicate) {
        return reply({
          'error': {'code': 'EMAIL_EXISTS'},
        }, 409);
      }
      return reply({...account, ..._body(request), 'version': 4});
    }
    if (request.url.path.endsWith('/institution')) {
      return reply({
        'university': {'name': 'Universidad'},
        'cafeteria': {'id': 'caf', 'name': 'Cafetería'},
        'adminEmailDomains': ['staff.example.edu'],
      });
    }
    if (request.url.path.endsWith('/admin/businesses')) {
      return page([
        {'id': 'local-1', 'name': 'Local uno', 'isOpen': false, 'version': 1},
      ]);
    }
    if (request.url.path.endsWith('/admin/users')) {
      return page([if (email != null) account]);
    }
    return reply({}, 404);
  });
  addTearDown(client.close);
  final repository = OperationsRepository(
    ApiClient(
      baseUri: Uri.parse('https://staff.example.edu/api/legacy/v1/'),
      client: client,
    ),
  );
  await tester.pumpWidget(
    MaterialApp(
      home: AdminManagement(
        repository: repository,
        currentUserId: 'master',
        canManageAccounts: true,
        createAccountOnOpen: email == null,
      ),
    ),
  );
  await tester.pumpAndSettle();
  if (email != null) await _tap(tester, 'Cuentas');
  return writes;
}

Future<void> _tap(WidgetTester tester, String label) async {
  final target = find.text(label).last;
  await tester.ensureVisible(target);
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Future<void> _type(WidgetTester tester, int index, String value) async {
  final target = find.byType(TextFormField).at(index);
  await tester.ensureVisible(target);
  await tester.enterText(target, value);
  await tester.pumpAndSettle();
}

Future<void> _edit(WidgetTester tester) async {
  await tester.tap(find.byTooltip('Editar Persona encargada'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'crea un usuario de cocina desde el móvil sin enviar correo ficticio',
    (tester) async {
      final writes = await _open(tester, mobile: true);
      await _type(tester, 0, 'Persona encargada');
      await _type(tester, 1, ' Cocina_1 ');
      await _type(tester, 2, _password);
      await _tap(tester, 'Guardar');
      expect(find.textContaining('Selecciona un local'), findsOneWidget);
      expect(writes, isEmpty);
      await _tap(tester, 'Sin local');
      await _tap(tester, 'Local uno');
      await _tap(tester, 'Guardar');
      expect(writes.single.method, 'POST');
      expect(writes.single.url.path, '/api/legacy/v1/admin/users');
      expect(_body(writes.single), {
        'displayName': 'Persona encargada',
        'email': 'cocina_1',
        'password': _password,
        'role': 'business',
        'businessId': 'local-1',
        'isActive': true,
      });
    },
  );

  testWidgets('rechaza usuarios inválidos y el dominio de almacenamiento', (
    tester,
  ) async {
    final writes = await _open(tester);
    await _type(tester, 0, 'Persona encargada');
    await _type(tester, 2, _password);
    await _tap(tester, 'Sin local');
    await _tap(tester, 'Local uno');
    for (final value in ['ab', '1local', 'mi local', 'café', 'a' * 33]) {
      await _type(tester, 1, value);
      await _tap(tester, 'Guardar');
      expect(find.textContaining('de 3 a 32 caracteres'), findsOneWidget);
    }
    await _type(tester, 1, 'local$_suffix');
    await _tap(tester, 'Guardar');
    expect(find.text('Escribe un correo válido.'), findsOneWidget);
    expect(writes, isEmpty);
  });

  testWidgets(
    'mantiene el correo institucional obligatorio para Administración',
    (tester) async {
      final writes = await _open(tester);
      await _type(tester, 0, 'Persona encargada');
      await _type(tester, 1, 'cocina_1');
      await _type(tester, 2, _password);
      await _tap(tester, 'Local de cafetería');
      await _tap(tester, 'Administración institucional');
      await _tap(tester, 'Guardar');
      expect(find.text('Escribe un correo válido.'), findsOneWidget);
      await _type(tester, 1, 'user@otro.example.edu');
      await _tap(tester, 'Guardar');
      expect(
        find.textContaining('Usa un correo institucional'),
        findsOneWidget,
      );
      expect(writes, isEmpty);
      await _type(tester, 1, 'USUARIO@staff.example.edu');
      await _tap(tester, 'Guardar');
      final data = _body(writes.single);
      expect(data['role'], 'admin');
      expect(data['businessId'], isNull);
      expect(data['email'], 'usuario@staff.example.edu');
    },
  );

  testWidgets(
    'oculta el sufijo en la lista y el editor y omite una clave vacía',
    (tester) async {
      final writes = await _open(
        tester,
        email: 'tienda.1$_suffix',
        mobile: true,
      );
      expect(find.textContaining('tienda.1'), findsOneWidget);
      expect(find.textContaining(_suffix), findsNothing);
      await _edit(tester);
      expect(find.text('tienda.1'), findsOneWidget);
      expect(find.textContaining(_suffix), findsNothing);
      expect(find.text('Nueva contraseña (opcional)'), findsOneWidget);
      await _tap(tester, 'Guardar');
      final request = writes.single;
      expect(request.method, 'PATCH');
      expect(request.url.path, '/api/legacy/v1/admin/users/u1');
      final data = _body(request);
      expect(data['email'], 'tienda.1');
      expect(data['expectedVersion'], 3);
      expect(data.containsKey('password'), isFalse);
    },
  );

  testWidgets(
    'la maestra puede restablecer una clave local de 12 caracteres o más',
    (tester) async {
      final writes = await _open(tester, email: 'tienda-1$_suffix');
      await _edit(tester);
      await _type(tester, 2, 'x' * 11);
      await _tap(tester, 'Guardar');
      expect(find.textContaining('de 12 a 128 caracteres'), findsOneWidget);
      expect(writes, isEmpty);
      await _type(tester, 2, _password);
      await _tap(tester, 'Guardar');
      expect(_body(writes.single)['password'], _password);
    },
  );

  for (final role in ['admin', 'business']) {
    testWidgets('respeta la cuenta por correo de $role', (tester) async {
      const email = 'tienda@staff.example.edu';
      final writes = await _open(tester, email: email, role: role);
      await _edit(tester);
      expect(find.text(email), findsOneWidget);
      expect(find.text('Nueva contraseña (opcional)'), findsNothing);
      await _tap(tester, 'Guardar');
      final data = _body(writes.single);
      expect(data['email'], email);
      expect(data['role'], role);
      expect(data.containsKey('password'), isFalse);
    });
  }

  testWidgets('un usuario de Cocina duplicado muestra el mensaje de usuario', (
    tester,
  ) async {
    final writes = await _open(tester, duplicate: true);
    await _type(tester, 0, 'Persona encargada');
    await _type(tester, 1, 'tienda');
    await _type(tester, 2, _password);
    await _tap(tester, 'Sin local');
    await _tap(tester, 'Local uno');
    await _tap(tester, 'Guardar');
    expect(writes, hasLength(1));
    expect(find.text('Ese nombre de usuario ya está en uso.'), findsOneWidget);
  });
}
