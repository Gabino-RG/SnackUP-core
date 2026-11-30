import '../../widgets/order_items_summary.dart';
import '../../widgets/product_photo.dart';
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:another_stepper/another_stepper.dart';
import '../firestore_list_support.dart';
import 'show_qr_screen.dart';
import 'rate_order_screen.dart'; // NUEVO: Pantalla de calificación
import 'package:snackup/theme/app_colors.dart';
import 'package:snackup/theme/app_text.dart';
import 'reorder_plan.dart';

class ProfileOrdersScreen extends StatefulWidget {
  const ProfileOrdersScreen({super.key});

  @override
  State<ProfileOrdersScreen> createState() => _ProfileOrdersScreenState();
}

class _ProfileOrdersScreenState extends State<ProfileOrdersScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  late Stream<QuerySnapshot> _allOrdersStream;
  late Stream<QuerySnapshot> _favoritesStream;
  final Set<String> _cancellingOrders = {};
  bool _isReordering = false;
  final String userId = FirebaseAuth.instance.currentUser!.uid;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 3, vsync: this);

    _allOrdersStream = FirebaseFirestore.instance
        .collection('orders')
        .where('userId', isEqualTo: userId)
        .snapshots();

    _favoritesStream = FirebaseFirestore.instance
        .collection('users')
        .doc(userId)
        .collection('favorites')
        .orderBy('addedAt', descending: true)
        .snapshots();
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: AppColors.background,
        elevation: 0,
        foregroundColor: AppColors.textPrimary,
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(48),
          child: Container(
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(color: AppColors.borders, width: 1),
              ),
            ),
            child: TabBar(
              controller: _tabController,
              labelColor: AppColors.primary,
              unselectedLabelColor: AppColors.textSecondary,
              indicatorColor: AppColors.primary,
              indicatorWeight: 3,
              labelStyle: AppText.body.copyWith(
                fontWeight: FontWeight.w600,
                fontSize: 14,
              ),
              unselectedLabelStyle: AppText.body.copyWith(
                fontWeight: FontWeight.w500,
                fontSize: 14,
              ),
              tabs: const [
                Tab(text: 'Activos'),
                Tab(text: 'Historial'),
                Tab(text: 'Favoritos'),
              ],
            ),
          ),
        ),
      ),
      body: StreamBuilder<QuerySnapshot>(
        stream: _allOrdersStream,
        builder: (context, snapshot) {
          final docs = snapshot.data?.docs.toList() ?? [];
          docs.sort((a, b) {
            int createdAt(QueryDocumentSnapshot doc) {
              final value = (doc.data() as Map<String, dynamic>)['createdAt'];
              return value is Timestamp ? value.microsecondsSinceEpoch : 0;
            }

            final byDate = createdAt(b).compareTo(createdAt(a));
            return byDate == 0 ? a.id.compareTo(b.id) : byDate;
          });

          return TabBarView(
            controller: _tabController,
            children: [
              _buildOrdersTab(snapshot, docs, history: false),
              _buildOrdersTab(snapshot, docs, history: true),
              _buildFavoritesTab(),
            ],
          );
        },
      ),
    );
  }

  Widget _buildOrdersTab(
    AsyncSnapshot<QuerySnapshot> snapshot,
    List<QueryDocumentSnapshot> docs, {
    required bool history,
  }) {
    if (snapshot.hasError) {
      return _buildErrorState(firestoreListError(snapshot.error));
    }
    if (!snapshot.hasData) {
      return _buildLoadingState(
        history ? 'Cargando historial...' : 'Cargando pedidos activos...',
      );
    }

    final statuses = history
        ? const {'completed', 'cancelled'}
        : const {'pending', 'preparing', 'ready'};
    final visibleDocs = docs.where((doc) {
      return statuses.contains((doc.data() as Map<String, dynamic>)['status']);
    }).toList();

    if (visibleDocs.isEmpty) {
      return _buildEmptyState(
        icon: history ? Icons.history_rounded : Icons.pending_actions_rounded,
        title: history
            ? 'No hay historial de pedidos'
            : 'No tienes pedidos activos',
        subtitle: history
            ? 'Tu historial de pedidos aparecerá aquí'
            : 'Los pedidos que hagas aparecerán aquí',
      );
    }

    return ListView.separated(
      key: PageStorageKey(history ? 'order-history' : 'active-orders'),
      padding: const EdgeInsets.all(16),
      separatorBuilder: (context, index) => SizedBox(height: history ? 12 : 16),
      itemCount: visibleDocs.length,
      itemBuilder: (context, index) => history
          ? _buildHistoryOrderCard(visibleDocs[index])
          : _buildActiveOrderCard(visibleDocs[index]),
    );
  }

  Future<void> _cancelOrder(QueryDocumentSnapshot doc) async {
    if ((doc.data() as Map<String, dynamic>)['status'] != 'pending') return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('¿Cancelar pedido?'),
        content: const Text(
          'Puedes cancelar mientras la cafetería no haya aceptado el pedido. '
          'Le avisaremos de la cancelación.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Conservar pedido'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Cancelar pedido'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true || _cancellingOrders.contains(doc.id)) {
      return;
    }

    setState(() => _cancellingOrders.add(doc.id));
    try {
      await doc.reference.update({
        'status': 'cancelled',
        'statusUpdatedAt': FieldValue.serverTimestamp(),
        'cancellationReason': 'Cancelado por el cliente',
        'cancelledBy': 'customer',
      });
    } on FirebaseException catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            error.code == 'permission-denied'
                ? 'El pedido ya no se puede cancelar desde tu cuenta. Revisa su estado; si está en preparación, contacta al negocio.'
                : 'No se pudo cancelar el pedido. Intenta de nuevo.',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _cancellingOrders.remove(doc.id));
    }
  }

  Widget _buildFavoritesTab() {
    return StreamBuilder<QuerySnapshot>(
      stream: _favoritesStream,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return _buildErrorState('Error al cargar favoritos');
        }

        if (snapshot.connectionState == ConnectionState.waiting) {
          return _buildLoadingState('Cargando favoritos...');
        }

        if (snapshot.data!.docs.isEmpty) {
          return _buildEmptyState(
            icon: Icons.favorite_border_rounded,
            title: 'No tienes favoritos',
            subtitle: 'Guarda tus productos favoritos para acceder rápido',
          );
        }

        return ListView.separated(
          padding: const EdgeInsets.all(16),
          separatorBuilder: (context, index) => const SizedBox(height: 12),
          itemCount: snapshot.data!.docs.length,
          itemBuilder: (context, index) {
            return _buildFavoriteCard(snapshot.data!.docs[index]);
          },
        );
      },
    );
  }

  Widget _buildActiveOrderCard(QueryDocumentSnapshot doc) {
    final order = doc.data()! as Map<String, dynamic>;
    final String status = order['status'] ?? 'unknown';
    final double totalPrice = (order['totalPrice'] as num?)?.toDouble() ?? 0.0;
    final List<dynamic> items = order['items'] ?? [];
    // Determinar paso actual del stepper
    int currentStep = 0;
    String statusText = 'Recibido';
    Color statusColor = AppColors.primary;

    if (status == 'preparing') {
      currentStep = 1;
      statusText = 'Preparando';
      statusColor = AppColors.tertiary;
    } else if (status == 'ready') {
      currentStep = 2;
      statusText = '¡Listo!';
      statusColor = AppColors.success;
    }

    // Datos del stepper
    List<StepperData> stepperData = [
      StepperData(
        title: StepperText(
          "Recibido",
          textStyle: TextStyle(
            fontWeight: currentStep >= 0 ? FontWeight.bold : FontWeight.normal,
            color: currentStep >= 0
                ? AppColors.primary
                : AppColors.textSecondary,
          ),
        ),
        iconWidget: Container(
          width: 32,
          height: 32,
          decoration: BoxDecoration(
            color: currentStep >= 0
                ? AppColors.primary
                : AppColors.componentBase,
            shape: BoxShape.circle,
          ),
          child: Icon(
            Icons.receipt_long_rounded,
            color: currentStep >= 0 ? Colors.white : AppColors.textSecondary,
            size: 16,
          ),
        ),
      ),
      StepperData(
        title: StepperText(
          "Preparando",
          textStyle: TextStyle(
            fontWeight: currentStep >= 1 ? FontWeight.bold : FontWeight.normal,
            color: currentStep >= 1
                ? AppColors.tertiary
                : AppColors.textSecondary,
          ),
        ),
        iconWidget: Container(
          width: 32,
          height: 32,
          decoration: BoxDecoration(
            color: currentStep >= 1
                ? AppColors.tertiary
                : AppColors.componentBase,
            shape: BoxShape.circle,
          ),
          child: Icon(
            Icons.restaurant_rounded,
            color: currentStep >= 1 ? Colors.white : AppColors.textSecondary,
            size: 16,
          ),
        ),
      ),
      StepperData(
        title: StepperText(
          "¡Listo!",
          textStyle: TextStyle(
            fontWeight: currentStep >= 2 ? FontWeight.bold : FontWeight.normal,
            color: currentStep >= 2
                ? AppColors.success
                : AppColors.textSecondary,
          ),
        ),
        iconWidget: Container(
          width: 32,
          height: 32,
          decoration: BoxDecoration(
            color: currentStep >= 2
                ? AppColors.success
                : AppColors.componentBase,
            shape: BoxShape.circle,
          ),
          child: Icon(
            Icons.check_circle_rounded,
            color: currentStep >= 2 ? Colors.white : AppColors.textSecondary,
            size: 16,
          ),
        ),
      ),
    ];

    return Material(
      color: AppColors.background,
      borderRadius: BorderRadius.circular(16),
      elevation: 2,
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // HEADER DEL PEDIDO
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: statusColor.withOpacity(0.1),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    statusText,
                    style: AppText.notes.copyWith(
                      color: statusColor,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                Text(
                  '\$${totalPrice.toStringAsFixed(2)}',
                  style: AppText.h3.copyWith(
                    color: AppColors.success,
                    fontSize: 18,
                  ),
                ),
              ],
            ),

            const SizedBox(height: 16),

            // RESUMEN DE PRODUCTOS
            OrderItemsSummary(key: ValueKey(doc.id), items: items),

            const SizedBox(height: 16),

            // STEPPER DE PROGRESO
            AnotherStepper(
              stepperList: stepperData,
              stepperDirection: Axis.horizontal,
              iconWidth: 32,
              iconHeight: 32,
              activeBarColor: AppColors.primary,
              inActiveBarColor: AppColors.borders,
              activeIndex: currentStep,
              barThickness: 3,
              scrollPhysics: const NeverScrollableScrollPhysics(),
            ),

            const SizedBox(height: 16),

            if (status == 'pending')
              Center(
                child: TextButton.icon(
                  onPressed: _cancellingOrders.contains(doc.id)
                      ? null
                      : () => _cancelOrder(doc),
                  icon: const Icon(Icons.cancel_outlined),
                  label: const Text('Cancelar pedido'),
                ),
              ),

            // BOTÓN DE QR (SOLO CUANDO ESTÉ LISTO)
            if (status == 'ready')
              Center(
                child: ElevatedButton(
                  onPressed: () {
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (ctx) => ShowQrScreen(orderId: doc.id),
                      ),
                    );
                  },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.success,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 24,
                      vertical: 12,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.qr_code_scanner_rounded, size: 18),
                      const SizedBox(width: 8),
                      Text(
                        'Mostrar QR para Recoger',
                        style: AppText.body.copyWith(
                          fontWeight: FontWeight.w600,
                          color: Colors.white,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildHistoryOrderCard(QueryDocumentSnapshot doc) {
    final order = doc.data()! as Map<String, dynamic>;
    final String status = order['status'] ?? 'unknown';
    final double totalPrice = (order['totalPrice'] as num?)?.toDouble() ?? 0.0;
    final List<dynamic> items = order['items'] ?? [];
    final Timestamp? createdAt = order['createdAt'] as Timestamp?;
    final String businessId = order['businessId'] ?? '';

    final bool isCompleted = status == 'completed';
    final Color statusColor = isCompleted ? AppColors.success : AppColors.error;
    final String statusText = isCompleted ? 'Completado' : 'Cancelado';
    final IconData statusIcon = isCompleted
        ? Icons.check_circle_rounded
        : Icons.cancel_rounded;

    return Material(
      color: AppColors.background,
      borderRadius: BorderRadius.circular(16),
      elevation: 1,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            // ICONO DE ESTADO
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: statusColor.withOpacity(0.1),
                shape: BoxShape.circle,
              ),
              child: Icon(statusIcon, color: statusColor, size: 24),
            ),

            const SizedBox(width: 16),

            // INFORMACIÓN DEL PEDIDO
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    statusText,
                    style: AppText.body.copyWith(
                      fontWeight: FontWeight.w700,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '\$${totalPrice.toStringAsFixed(2)}',
                    style: AppText.body.copyWith(
                      color: AppColors.textSecondary,
                    ),
                  ),
                  if (!isCompleted && order['cancellationReason'] is String)
                    Text('Motivo: ${order['cancellationReason']}'),
                  if (createdAt != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      _formatDate(createdAt.toDate()),
                      style: AppText.notes.copyWith(
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ],
              ),
            ),

            // BOTONES DE ACCIÓN
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                // BOTÓN DE REORDENAR (SOLO PARA COMPLETADOS)
                if (isCompleted)
                  IconButton(
                    icon: Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: AppColors.primary.withOpacity(0.1),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        Icons.replay_rounded,
                        color: AppColors.primary,
                        size: 20,
                      ),
                    ),
                    tooltip: 'Volver a Pedir',
                    onPressed: _isReordering
                        ? null
                        : () => _reorder(context, items),
                  ),

                // NUEVO: BOTÓN DE CALIFICAR (SOLO PARA COMPLETADOS)
                if (isCompleted)
                  IconButton(
                    icon: Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: AppColors.warning.withOpacity(0.1),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        Icons.star_rounded,
                        color: AppColors.warning,
                        size: 20,
                      ),
                    ),
                    tooltip: 'Calificar Pedido',
                    onPressed: () => _rateOrder(context, doc.id, businessId),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  // NUEVA FUNCIÓN: Navegar a pantalla de calificación
  void _rateOrder(BuildContext context, String orderId, String businessId) {
    // Obtener nombre del negocio para mostrar en la pantalla de calificación
    FirebaseFirestore.instance
        .collection('businesses')
        .doc(businessId)
        .get()
        .then((businessDoc) {
          final businessName = businessDoc.data()?['name'] ?? 'El Negocio';

          Navigator.of(context).push(
            MaterialPageRoute(
              builder: (context) => RateOrderScreen(
                orderId: orderId,
                businessId: businessId,
                businessName: businessName,
              ),
            ),
          );
        })
        .catchError((error) {
          // Si hay error al obtener el nombre, usar uno por defecto
          Navigator.of(context).push(
            MaterialPageRoute(
              builder: (context) => RateOrderScreen(
                orderId: orderId,
                businessId: businessId,
                businessName: 'El Negocio',
              ),
            ),
          );
        });
  }

  Widget _buildFavoriteCard(QueryDocumentSnapshot doc) {
    final fav = doc.data()! as Map<String, dynamic>;
    final String name = fav['name'] ?? 'Producto';
    final String notes = fav['notes'] ?? '';
    final String imageUrl = fav['imageUrl'] ?? '';
    final double price = fav['price'] ?? 0.0;

    return Material(
      color: AppColors.background,
      borderRadius: BorderRadius.circular(16),
      elevation: 1,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            // IMAGEN DEL PRODUCTO
            Container(
              width: 60,
              height: 60,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                color: AppColors.componentBase,
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: ProductPhoto(
                  productId: (fav['productId'] as String?) ?? doc.id,
                  hasPhoto: fav['hasPhoto'] == true,
                  legacyUrl: imageUrl,
                  width: 60,
                  height: 60,
                ),
              ),
            ),

            const SizedBox(width: 16),

            // INFORMACIÓN DEL FAVORITO
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    name,
                    style: AppText.body.copyWith(
                      fontWeight: FontWeight.w600,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.success.withOpacity(0.1),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      '\$${price.toStringAsFixed(2)}',
                      style: AppText.notes.copyWith(
                        color: AppColors.success,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  if (notes.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      notes,
                      style: AppText.notes.copyWith(
                        color: AppColors.textSecondary,
                        fontStyle: FontStyle.italic,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ],
              ),
            ),

            const SizedBox(width: 12),

            // BOTÓN DE AÑADIR AL CARRITO
            IconButton(
              icon: Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: AppColors.primary.withOpacity(0.1),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.add_shopping_cart_rounded,
                  color: AppColors.primary,
                  size: 20,
                ),
              ),
              tooltip: 'Añadir al Carrito',
              onPressed: () => _addFavoriteToCart(context, doc),
            ),
          ],
        ),
      ),
    );
  }

  // FUNCIONES DE REORDENAR Y AÑADIR FAVORITOS
  Future<void> _reorder(BuildContext context, List<dynamic> items) async {
    final userId = FirebaseAuth.instance.currentUser?.uid;
    if (userId == null || items.isEmpty || _isReordering) return;

    setState(() => _isReordering = true);
    try {
      final firestore = FirebaseFirestore.instance;
      final cartRef = firestore
          .collection('users')
          .doc(userId)
          .collection('cart');
      final productsRef = firestore.collection('products');
      final currentProducts = <String, Map<String, dynamic>?>{};

      for (final item in items) {
        if (item is! Map) continue;
        final id = item['productId'];
        if (id is! String ||
            id.trim().isEmpty ||
            id.contains('/') ||
            currentProducts.containsKey(id)) {
          continue;
        }
        try {
          // A historical price or an offline catalog copy must not be reused.
          final product = await productsRef
              .doc(id)
              .get(const GetOptions(source: Source.server));
          currentProducts[id] = product.data();
        } on FirebaseException catch (error) {
          if (error.code != 'permission-denied' && error.code != 'not-found') {
            rethrow;
          }
          // Rules hide deleted or unavailable products from student accounts.
          currentProducts[id] = null;
        }
      }

      if (!mounted ||
          !context.mounted ||
          FirebaseAuth.instance.currentUser?.uid != userId) {
        return;
      }
      final plan = buildReorderPlan(items, currentProducts);
      if (plan.cartItems.isNotEmpty) {
        final batch = firestore.batch();
        for (final item in plan.cartItems) {
          batch.set(cartRef.doc(item['productId'] as String), {
            ...item,
            'addedAt': FieldValue.serverTimestamp(),
          });
        }
        await batch.commit();
      }
      if (!mounted || !context.mounted) return;
      if (plan.omissions.isNotEmpty) {
        await showDialog<void>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: Text(
              plan.cartItems.isEmpty
                  ? 'No se pudo volver a pedir'
                  : 'Pedido añadido parcialmente',
            ),
            content: SingleChildScrollView(
              child: Text(
                [
                  if (plan.cartItems.isNotEmpty)
                    '${plan.cartItems.length} producto(s) añadidos con sus precios actuales.',
                  'Se omitieron estos productos:',
                  ...plan.omissions.map((reason) => '• $reason'),
                ].join('\n\n'),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('Entendido'),
              ),
            ],
          ),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '${plan.cartItems.length} producto(s) añadidos al carrito con sus precios actuales.',
            ),
            backgroundColor: AppColors.success,
            behavior: SnackBarBehavior.floating,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
        );
      }
    } catch (_) {
      if (!mounted || !context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text(
            'No se pudo consultar el catálogo actual. Revisa tu conexión e intenta de nuevo.',
          ),
          backgroundColor: AppColors.error,
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _isReordering = false);
    }
  }

  Future<void> _addFavoriteToCart(
    BuildContext context,
    DocumentSnapshot doc,
  ) async {
    final userId = FirebaseAuth.instance.currentUser?.uid;
    if (userId == null) return;

    final favData = doc.data()! as Map<String, dynamic>;
    final productId = favData['productId'];
    if (productId is! String ||
        productId.trim().isEmpty ||
        productId.contains('/')) {
      return;
    }

    try {
      final cartRef = FirebaseFirestore.instance
          .collection('users')
          .doc(userId)
          .collection('cart')
          .doc(productId);

      Map<String, dynamic>? productData;
      try {
        final productDoc = await FirebaseFirestore.instance
            .collection('products')
            .doc(productId)
            .get(const GetOptions(source: Source.server));
        productData = productDoc.data();
      } on FirebaseException catch (error) {
        if (error.code != 'permission-denied' && error.code != 'not-found') {
          rethrow;
        }
      }
      if (!mounted ||
          !context.mounted ||
          FirebaseAuth.instance.currentUser?.uid != userId) {
        return;
      }
      final plan = buildReorderPlan(
        [
          {
            'productId': productId,
            'name': favData['name'],
            'quantity': 1,
            'notes': favData['notes'],
          },
        ],
        {productId: productData},
      );

      if (plan.cartItems.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(plan.omissions.join('\n')),
            backgroundColor: AppColors.warning,
            behavior: SnackBarBehavior.floating,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
        );
        return;
      }
      final cartItem = plan.cartItems.single;
      await cartRef.set({...cartItem, 'addedAt': FieldValue.serverTimestamp()});

      if (!mounted || !context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '"${cartItem['name']}" añadido al carrito con su precio actual.',
          ),
          backgroundColor: AppColors.success,
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      );
    } catch (_) {
      if (!mounted || !context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text(
            'No se pudo añadir el producto. Revisa tu conexión e intenta de nuevo.',
          ),
          backgroundColor: AppColors.error,
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      );
    }
  }

  // FUNCIONES AUXILIARES
  Widget _buildErrorState(String message) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24.0),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.error_outline_rounded,
              size: 64,
              color: AppColors.error.withOpacity(0.7),
            ),
            const SizedBox(height: 16),
            Text(
              message,
              style: AppText.h3.copyWith(color: AppColors.textPrimary),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLoadingState(String message) {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          CircularProgressIndicator(color: AppColors.primary),
          const SizedBox(height: 16),
          Text(
            message,
            style: AppText.body.copyWith(color: AppColors.textSecondary),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyState({
    required IconData icon,
    required String title,
    required String subtitle,
  }) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32.0),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 100,
              height: 100,
              decoration: BoxDecoration(
                color: AppColors.componentBase,
                shape: BoxShape.circle,
              ),
              child: Icon(
                icon,
                size: 40,
                color: AppColors.textSecondary.withOpacity(0.5),
              ),
            ),
            const SizedBox(height: 24),
            Text(
              title,
              style: AppText.h3.copyWith(color: AppColors.textPrimary),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 12),
            Text(
              subtitle,
              style: AppText.body.copyWith(color: AppColors.textSecondary),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }

  String _formatDate(DateTime date) {
    return '${date.day}/${date.month}/${date.year} ${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}';
  }
}
