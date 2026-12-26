import 'dart:async';

import 'package:luxe_grocery/features/authentication/services/auth_service.dart';
import 'package:luxe_grocery/features/cart/models/cart_item.dart';
import 'package:luxe_grocery/features/cart/services/cart_service.dart';
import 'package:luxe_grocery/features/checkout/models/order_model.dart';
import 'package:luxe_grocery/features/checkout/services/checkout_service.dart';
import 'package:luxe_grocery/features/products/models/product.dart';
import 'package:luxe_grocery/features/products/services/product_service.dart';
import 'package:luxe_grocery/features/profile/models/user_profile.dart';
import 'package:luxe_grocery/features/profile/services/profile_service.dart';
import 'package:luxe_grocery/features/recommendations/models/recommendation_item.dart';
import 'package:luxe_grocery/features/recommendations/services/recommendation_service.dart';

/// Test double used only in widget tests: records calls, returns scripted results.
class FakeAuthService implements AuthService {
  AuthResult next = const AuthResult.success('Signed in successfully!');
  bool authenticated = false;
  bool recovery = false;
  String userId = 'user-1';
  AuthLinkEvent? pendingLink;
  final links = StreamController<AuthLinkEvent>.broadcast();
  final calls = <String>[];
  Map<String, String>? lastSignUp;

  @override
  Future<AuthResult> signInWithEmail({required String email, required String password}) async {
    calls.add('signIn:$email');
    if (next.success) authenticated = true;
    return next;
  }

  @override
  Future<AuthResult> signUpWithEmail(
      {required String fullName, required String email, required String password}) async {
    calls.add('signUp:$email');
    lastSignUp = {'full_name': fullName, 'email': email};
    if (next.success && !next.needsEmailConfirmation) authenticated = true;
    return next;
  }

  @override
  Future<AuthResult> signInWithGoogle() async {
    calls.add('google');
    if (next.success) authenticated = true;
    return next;
  }

  @override
  Future<AuthResult> sendPasswordReset(String email) async {
    calls.add('reset:$email');
    return next;
  }

  @override
  Future<AuthResult> updatePassword(String newPassword) async {
    calls.add('update');
    if (next.success) {
      recovery = false;
      authenticated = false;
    }
    return next;
  }

  @override
  Future<AuthResult> signOut() async {
    calls.add('signOut');
    if (next.success) {
      authenticated = false;
      recovery = false;
    }
    return next;
  }

  @override
  bool get isAuthenticated => authenticated && !recovery;

  @override
  String? get currentUserId => isAuthenticated ? userId : null;

  @override
  bool get hasRecoverySession => recovery;

  @override
  Stream<AuthLinkEvent> get linkEvents => links.stream;

  @override
  AuthLinkEvent? consumePendingLinkEvent() {
    final e = pendingLink;
    pendingLink = null;
    return e;
  }
}

class FakeProfileService implements ProfileService {
  UserProfile? profile = const UserProfile(
    id: 'user-1',
    email: 'amr@example.com',
    fullName: 'Amr Tester',
  );
  Object? error;
  final calls = <String>[];

  @override
  Future<UserProfile?> fetchCurrentProfile() async {
    calls.add('fetchProfile');
    if (error != null) throw error!;
    return profile;
  }

  @override
  Future<UserProfile> updateFullName(String fullName) async {
    calls.add('updateFullName:$fullName');
    if (error != null) throw error!;
    profile = (profile ?? const UserProfile(id: 'user-1')).copyWith(fullName: fullName);
    return profile!;
  }
}

class FakeProductService implements ProductService {
  List<Product> products = [
    const Product(id: 1, name: 'Apple', price: 1.99, category: 'fruits', quantity: 120),
    const Product(id: 2, name: 'Milk', price: 3.49, category: 'dairy', quantity: 45),
    const Product(id: 3, name: 'Cucumber', price: 1.49, category: 'vegetables', quantity: 0),
  ];
  Object? error;
  final calls = <String>[];

  @override
  Future<List<Product>> fetchProducts({String? category}) async {
    calls.add('fetchProducts:${category ?? 'all'}');
    if (error != null) throw error!;
    if (category == null || category.isEmpty) return products;
    return products.where((p) => p.category == category).toList(growable: false);
  }
}

class FakeCartService extends CartService {
  FakeCartService({this.productService});

  final FakeProductService? productService;
  final List<CartItem> _persistedBackendItems = [];
  final List<CartItem> _items = [];
  final Map<int, int> _stocks = {};
  final Set<int> _busy = {};
  bool _loading = false;
  String? _error;
  String? forcedFailureMessage;

  @override
  List<CartItem> get items => List.unmodifiable(_items);

  @override
  bool get isLoading => _loading;

  @override
  String? get error => _error;

  @override
  int get totalUnits => _items.fold(0, (s, i) => s + i.quantity);

  @override
  int get distinctProductCount => _items.length;

  @override
  double get totalPrice => _items.fold(0.0, (s, i) => s + i.subtotal);

  @override
  String get formattedTotalPrice => '\$${totalPrice.toStringAsFixed(2)}';

  @override
  bool isProductBusy(int productId) => _busy.contains(productId);

  @override
  int? latestStockFor(int productId) => _stocks[productId];

  @override
  int reservedQuantityFor(int productId) {
    for (final item in _items) {
      if (item.productId == productId) return item.quantity;
    }
    return 0;
  }

  @override
  void syncProductStocks(List<Product> products) {
    for (final p in products) {
      _stocks[p.id] = p.quantity;
    }
  }

  void clearBackendCart() {
    _persistedBackendItems.clear();
  }

  @override
  void clearLocalState() {
    _items.clear();
    _stocks.clear();
    _busy.clear();
    _error = null;
    _loading = false;
    notifyListeners();
  }

  @override
  Future<void> loadCart({bool silent = false}) async {
    if (!silent) {
      _loading = true;
      notifyListeners();
    }
    _items
      ..clear()
      ..addAll(_persistedBackendItems);
    for (final item in _items) {
      _stocks[item.productId] = _stocks[item.productId] ?? item.product.quantity;
    }
    _loading = false;
    notifyListeners();
  }

  @override
  Future<CartActionResult> addToCart(Product product) async {
    if (forcedFailureMessage != null) {
      return CartActionResult.failure(forcedFailureMessage!);
    }
    final stock = _stocks[product.id] ?? product.quantity;
    if (stock <= 0) {
      return CartActionResult.failure('${product.name} is currently out of stock.');
    }
    final newStock = stock - 1;
    _stocks[product.id] = newStock;
    _syncProductListStock(product.id, newStock);

    final idx = _items.indexWhere((i) => i.productId == product.id);
    if (idx != -1) {
      final updated = _items[idx].copyWith(
        quantity: _items[idx].quantity + 1,
        product: _items[idx].product.copyWith(quantity: newStock),
      );
      _items[idx] = updated;
      _syncPersisted();
      notifyListeners();
      return CartActionResult.success('${product.name} added to cart.',
          updatedStock: newStock, cartQuantity: updated.quantity);
    }

    final created = CartItem(
      id: product.id * 100,
      userId: 'user-1',
      productId: product.id,
      quantity: 1,
      product: product.copyWith(quantity: newStock),
    );
    _items.add(created);
    _syncPersisted();
    notifyListeners();
    return CartActionResult.success('${product.name} added to cart.',
        updatedStock: newStock, cartQuantity: 1);
  }

  @override
  Future<CartActionResult> increaseQuantity(int productId) async {
    if (forcedFailureMessage != null) {
      return CartActionResult.failure(forcedFailureMessage!);
    }
    final idx = _items.indexWhere((i) => i.productId == productId);
    if (idx == -1) return const CartActionResult.failure('Item not in cart.');
    final item = _items[idx];
    final stock = _stocks[productId] ?? item.product.quantity;
    if (stock <= 0) {
      return CartActionResult.failure(
          'No additional stock is available for ${item.product.name}.');
    }
    final newStock = stock - 1;
    _stocks[productId] = newStock;
    _syncProductListStock(productId, newStock);
    _items[idx] = item.copyWith(
      quantity: item.quantity + 1,
      product: item.product.copyWith(quantity: newStock),
    );
    _syncPersisted();
    notifyListeners();
    return CartActionResult.success('Quantity updated.',
        updatedStock: newStock, cartQuantity: _items[idx].quantity);
  }

  @override
  Future<CartActionResult> decreaseQuantity(int productId) async {
    final idx = _items.indexWhere((i) => i.productId == productId);
    if (idx == -1) return const CartActionResult.failure('Item not in cart.');
    final item = _items[idx];
    if (item.quantity <= 1) {
      return const CartActionResult.failure(
          'Minimum quantity is 1. Use Delete to remove this item.');
    }
    final stock = _stocks[productId] ?? item.product.quantity;
    final newStock = stock + 1;
    _stocks[productId] = newStock;
    _syncProductListStock(productId, newStock);
    _items[idx] = item.copyWith(
      quantity: item.quantity - 1,
      product: item.product.copyWith(quantity: newStock),
    );
    _syncPersisted();
    notifyListeners();
    return CartActionResult.success('Quantity updated.',
        updatedStock: newStock, cartQuantity: _items[idx].quantity);
  }

  @override
  Future<CartActionResult> removeFromCart(int productId) async {
    final idx = _items.indexWhere((i) => i.productId == productId);
    if (idx == -1) return const CartActionResult.failure('Item not in cart.');
    final item = _items[idx];
    final stock = _stocks[productId] ?? item.product.quantity;
    final newStock = stock + item.quantity;
    _stocks[productId] = newStock;
    _syncProductListStock(productId, newStock);
    _items.removeAt(idx);
    _syncPersisted();
    notifyListeners();
    return CartActionResult.success('${item.product.name} removed from cart.',
        updatedStock: newStock, cartQuantity: 0);
  }

  void _syncPersisted() {
    _persistedBackendItems
      ..clear()
      ..addAll(_items);
  }

  void _syncProductListStock(int productId, int newStock) {
    final ps = productService;
    if (ps == null) return;
    ps.products = ps.products
        .map((p) => p.id == productId ? p.copyWith(quantity: newStock) : p)
        .toList();
  }
}

class FakeCheckoutService implements CheckoutService {
  FakeCheckoutService({this.cartService});

  final FakeCartService? cartService;
  final List<OrderModel> orders = [];
  final List<String> placedKeys = [];
  CheckoutException? forcedError;
  Duration delay = Duration.zero;

  @override
  Future<OrderModel> placeOrder({
    required DeliveryDetails delivery,
    required PaymentMethod paymentMethod,
    required String idempotencyKey,
  }) async {
    if (delay > Duration.zero) {
      await Future<void>.delayed(delay);
    }

    final existing = await findOrderByIdempotencyKey(idempotencyKey);
    if (existing != null) return existing;

    if (forcedError != null) {
      throw forcedError!;
    }

    final cartItems = cartService?.items ?? const <CartItem>[];
    if (cartItems.isEmpty) {
      throw const CheckoutException(
        'Your shopping cart is empty. Add fresh items before checking out.',
        shouldRefreshCart: true,
      );
    }

    final orderId = 'order-${orders.length + 1}';
    final subtotal = CheckoutPricing.roundMoney(
      cartItems.fold<double>(0.0, (sum, item) => sum + item.subtotal),
    );
    final deliveryFee = CheckoutPricing.calculateDeliveryFee(subtotal);
    final totalAmount = CheckoutPricing.calculateTotal(subtotal);

    final orderItems = cartItems
        .map(
          (item) => OrderItemModel(
            id: '$orderId-item-${item.productId}',
            orderId: orderId,
            productId: item.productId,
            productName: item.product.name,
            productImage: item.product.imageUrl,
            unitPrice: item.product.price,
            quantity: item.quantity,
            itemTotal: CheckoutPricing.roundMoney(item.subtotal),
            createdAt: DateTime(2026, 12, 9, 12, 0),
          ),
        )
        .toList(growable: false);

    final order = OrderModel(
      id: orderId,
      userId: 'user-1',
      customerName: delivery.customerName,
      phoneNumber: delivery.phoneNumber,
      deliveryAddress: delivery.deliveryAddress,
      cityArea: delivery.cityArea,
      deliveryInstructions:
          (delivery.deliveryInstructions?.trim().isEmpty ?? true)
              ? null
              : delivery.deliveryInstructions!.trim(),
      subtotal: subtotal,
      deliveryFee: deliveryFee,
      totalAmount: totalAmount,
      paymentMethod: paymentMethod.code,
      paymentStatus: 'unpaid',
      orderStatus: 'pending',
      idempotencyKey: idempotencyKey,
      createdAt: DateTime(2026, 12, 9, 12, 0),
      items: orderItems,
    );

    orders.insert(0, order);
    placedKeys.add(idempotencyKey);
    cartService?.clearBackendCart();
    return order;
  }

  @override
  Future<OrderModel?> findOrderByIdempotencyKey(String idempotencyKey) async {
    for (final order in orders) {
      if (order.idempotencyKey == idempotencyKey) return order;
    }
    return null;
  }

  @override
  Future<List<OrderModel>> fetchMyOrders() async => List.unmodifiable(orders);

  @override
  Future<OrderModel?> fetchOrderDetails(String orderId) async {
    for (final order in orders) {
      if (order.id == orderId) return order;
    }
    return null;
  }
}

class FakeRecommendationService extends RecommendationService {
  List<RecommendationItem> _items = const [];
  RecommendationSource _source = RecommendationSource.none;
  bool _loading = false;
  bool _refreshing = false;
  String? _error;
  String? _activeUserId;
  bool _isNewUser = true;
  int clearCount = 0;

  @override
  List<RecommendationItem> get recommendations => List.unmodifiable(_items);

  @override
  RecommendationSource get source => _source;

  @override
  bool get isLoading => _loading;

  @override
  bool get isRefreshing => _refreshing;

  @override
  String? get error => _error;

  @override
  String? get activeUserId => _activeUserId;

  @override
  bool get isNewUser => _isNewUser;

  void setScripted({
    List<RecommendationItem> items = const [],
    RecommendationSource source = RecommendationSource.none,
    bool isNewUser = true,
    String? error,
    String? userId,
  }) {
    _items = items;
    _source = source;
    _isNewUser = isNewUser;
    _error = error;
    _activeUserId = userId;
    notifyListeners();
  }

  @override
  Future<RecommendationRefreshResult> refreshRecommendations({
    List<Product>? products,
    bool forceRefresh = true,
  }) async {
    return RecommendationRefreshResult(
      success: _error == null,
      message: _error ?? 'Recommendations updated.',
      itemCount: _items.length,
    );
  }

  @override
  Future<void> loadRecommendations({
    List<Product>? products,
    bool forceRefresh = false,
  }) async {}

  @override
  void markNeedsRefresh() {}

  @override
  void clearLocalState() {
    clearCount++;
    _items = const [];
    _source = RecommendationSource.none;
    _activeUserId = null;
    _error = null;
    _loading = false;
    _refreshing = false;
    notifyListeners();
  }
}
