import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:snackup/features/user/profile_orders_screen.dart';
import 'package:snackup/features/user/rate_order_screen.dart';
import 'package:snackup/features/user/show_qr_screen.dart';
import 'package:snackup/student/product_reviews.dart';
import 'package:snackup/student/student_api.dart';

// Widget regression fixtures only. Browser/PostgreSQL evidence is recorded
// separately; this fake verifies which real screen/button creates each payload.
class _RatingNavigationApi extends StudentApi {
  _RatingNavigationApi() : super(realtimeEnabled: false);
  final posts = <Map<String, dynamic>>[];
  final order = <String, dynamic>{
    'id': 'order-17',
    'orderNumber': 17,
    'businessId': 'cafeteria',
    'userId': 'student',
    'status': 'completed',
    'isRated': false,
    'version': 1,
    'total': 25,
    'paymentMethod': 'Efectivo',
    'paymentStatus': 'pay_at_pickup',
    'createdAt': '2026-12-07T10:00:00Z',
    'items': [
      {
        'productId': 'taco',
        'name': 'Taco',
        'quantity': 1,
        'price': 25,
        'notes': '',
      },
    ],
  };

  @override
  Map<String, dynamic> get user => {'id': 'student', 'role': 'ALUMNO'};

  @override
  Future<Map<String, dynamic>> getObject(
    String path, {
    Map<String, String>? query,
    bool authenticated = true,
  }) async {
    if (path == '/orders/order-17') return Map.of(order);
    if (path == '/users/me') return user;
    if (path == '/users/me/orders/history') {
      return {
        'data': [Map.of(order)],
        'pagination': {'totalPages': 1},
      };
    }
    throw StateError('Unexpected read: $path');
  }

  @override
  Future<List<Map<String, dynamic>>> getAll(
    String path, {
    Map<String, String>? query,
  }) async {
    if (path == '/businesses') {
      return [
        {'id': 'cafeteria', 'name': 'Cafetería del campus'},
      ];
    }
    if (path == '/users/me/orders/active' || path == '/users/me/favorites') {
      return [];
    }
    throw StateError('Unexpected list: $path');
  }

  @override
  Future<dynamic> request(
    String method,
    String path, {
    Map<String, dynamic>? body,
    Map<String, String>? query,
    Map<String, String>? headers,
    bool authenticated = true,
  }) async {
    posts.add({'method': method, 'path': path, 'body': body});
    if (path == '/orders/order-17/rating') order['isRated'] = true;
    return {'id': 'saved'};
  }
}

void main() {
  for (final size in [const Size(390, 844), const Size(1280, 900)]) {
    for (final fromHistory in [true, false]) {
      for (final business in [true, false]) {
        final origin = fromHistory ? 'history' : 'order detail';
        final target = business ? 'cafeteria' : 'product';
        testWidgets('$origin opens and submits $target at ${size.width}px', (
          tester,
        ) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          final api = _RatingNavigationApi();
          addTearDown(() async {
            await tester.pumpWidget(const SizedBox.shrink());
            api.dispose();
          });
          await tester.pumpWidget(
            ChangeNotifierProvider<StudentApi>.value(
              value: api,
              child: MaterialApp(
                home: fromHistory
                    ? const ProfileOrdersScreen(initialTab: 1)
                    : const ShowQrScreen(orderId: 'order-17'),
              ),
            ),
          );
          await tester.pumpAndSettle();
          final entry = find.text(
            business ? 'Calificar cafetería' : 'Calificar platillos',
          );
          await tester.ensureVisible(entry);
          await tester.tap(entry);
          await tester.pumpAndSettle();
          expect(api.posts, isEmpty);

          if (business) {
            expect(find.byType(RateOrderScreen), findsOneWidget);
            expect(find.byType(RateProductScreen), findsNothing);
            expect(find.text('Calificar cafetería'), findsOneWidget);
            final score = find.byKey(const ValueKey('rating-3'));
            await tester.ensureVisible(score);
            await tester.tap(score);
            final comment = find.byType(TextField);
            await tester.ensureVisible(comment);
            await tester.enterText(comment, 'Opinión de la cafetería');
          } else {
            expect(find.byType(RateProductScreen), findsOneWidget);
            expect(find.byType(RateOrderScreen), findsNothing);
            await tester.tap(find.byType(DropdownButtonFormField<String>));
            await tester.pumpAndSettle();
            await tester.tap(find.text('Taco').last);
            await tester.pumpAndSettle();
            await tester.tap(find.byKey(const ValueKey('product-rating-5')));
            await tester.enterText(find.byType(TextField), 'Opinión del taco');
          }
          FocusManager.instance.primaryFocus?.unfocus();
          await tester.pumpAndSettle();
          final submit = find.byKey(
            ValueKey(business ? 'submit-rating' : 'submit-product-review'),
          );
          await tester.ensureVisible(submit);
          await tester.tap(submit);
          await tester.pumpAndSettle();
          expect(api.posts, [
            {
              'method': 'POST',
              'path': business
                  ? '/orders/order-17/rating'
                  : '/orders/order-17/reviews',
              'body': business
                  ? {'rating': 3, 'comment': 'Opinión de la cafetería'}
                  : {
                      'reviews': [
                        {
                          'productId': 'taco',
                          'rating': 5,
                          'comment': 'Opinión del taco',
                        },
                      ],
                    },
            },
          ]);
          if (business) {
            expect(find.text('Cafetería calificada'), findsOneWidget);
            expect(find.text('Calificar cafetería'), findsNothing);
            expect(find.text('Calificar platillos'), findsOneWidget);
          } else {
            expect(api.order['isRated'], isFalse);
          }
          expect(tester.takeException(), isNull);
        });
      }
    }
  }
}
