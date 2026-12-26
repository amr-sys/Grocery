import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:luxe_grocery/app/app.dart';
import 'package:luxe_grocery/features/authentication/services/auth_service.dart';
import 'package:luxe_grocery/features/cart/services/cart_service.dart';
import 'package:luxe_grocery/features/checkout/models/order_model.dart';
import 'package:luxe_grocery/features/checkout/services/checkout_service.dart';
import 'package:luxe_grocery/features/products/models/product.dart';
import 'package:luxe_grocery/features/products/services/product_service.dart';
import 'package:luxe_grocery/features/profile/services/profile_service.dart';
import 'package:luxe_grocery/features/recommendations/config/recommendation_config.dart';
import 'package:luxe_grocery/features/recommendations/models/recommendation_item.dart';
import 'package:luxe_grocery/features/recommendations/services/apriori_engine.dart';
import 'package:luxe_grocery/features/recommendations/services/recommendation_service.dart';
import 'package:luxe_grocery/features/recommendations/services/supabase_recommendation_service.dart';
import 'package:luxe_grocery/features/recommendations/widgets/recommendation_section.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'fake_auth_service.dart';

class _MultiAccountCheckoutService extends FakeCheckoutService {
  _MultiAccountCheckoutService({
    required this.auth,
    super.cartService,
  });

  final FakeAuthService auth;
  final Map<String, List<OrderModel>> ordersByUser = {};
  int fetchMyOrdersCount = 0;

  @override
  Future<List<OrderModel>> fetchMyOrders() async {
    fetchMyOrdersCount++;
    final uid = auth.currentUserId;
    if (uid == null) return const [];
    return List.unmodifiable(ordersByUser[uid] ?? const []);
  }

  @override
  Future<OrderModel> placeOrder({
    required DeliveryDetails delivery,
    required PaymentMethod paymentMethod,
    required String idempotencyKey,
  }) async {
    final order = await super.placeOrder(
      delivery: delivery,
      paymentMethod: paymentMethod,
      idempotencyKey: idempotencyKey,
    );
    final uid = auth.currentUserId ?? 'user-1';
    final list = ordersByUser.putIfAbsent(uid, () => []);
    if (!list.any((o) => o.id == order.id)) {
      list.insert(0, order);
    }
    return order;
  }
}

OrderModel _makeOrder({
  required String id,
  required String userId,
  required List<int> productIds,
  String status = 'pending',
}) {
  return OrderModel(
    id: id,
    userId: userId,
    customerName: 'Test Customer',
    phoneNumber: '+201005550199',
    deliveryAddress: '12 Nile St',
    cityArea: 'Cairo',
    subtotal: 10,
    deliveryFee: 4.99,
    totalAmount: 14.99,
    paymentMethod: 'cash_on_delivery',
    paymentStatus: 'unpaid',
    orderStatus: status,
    idempotencyKey: 'key-$id',
    createdAt: DateTime(2026, 12, 10),
    items: productIds
        .map(
          (pid) => OrderItemModel(
            id: '$id-$pid',
            orderId: id,
            productId: pid,
            productName: 'Product $pid',
            unitPrice: 5.0,
            quantity: 1,
            itemTotal: 5.0,
          ),
        )
        .toList(),
  );
}

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  final catalogProducts = <Product>[
    const Product(id: 1, name: 'Coffee', price: 7.99, category: 'beverages', quantity: 10),
    const Product(id: 2, name: 'Milk', price: 3.49, category: 'dairy', quantity: 12),
    const Product(id: 3, name: 'Sugar', price: 2.29, category: 'pantry', quantity: 8),
    const Product(id: 4, name: 'Bread', price: 2.99, category: 'bakery', quantity: 15),
    const Product(id: 5, name: 'Juice', price: 4.49, category: 'beverages', quantity: 9),
    const Product(id: 6, name: 'Cheese', price: 5.49, category: 'dairy', quantity: 0),
    const Product(id: 7, name: 'Honey', price: 6.99, category: 'pantry', quantity: 5),
  ];

  final initialBasketRows = <Map<String, dynamic>>[
    {'basket_id': 'b1', 'product_id': 1},
    {'basket_id': 'b1', 'product_id': 2},
    {'basket_id': 'b1', 'product_id': 3},
    {'basket_id': 'b1', 'product_id': 6},
    {'basket_id': 'b2', 'product_id': 1},
    {'basket_id': 'b2', 'product_id': 2},
    {'basket_id': 'b2', 'product_id': 6},
    {'basket_id': 'b3', 'product_id': 1},
    {'basket_id': 'b3', 'product_id': 2},
    {'basket_id': 'b3', 'product_id': 3},
    {'basket_id': 'b4', 'product_id': 4},
    {'basket_id': 'b4', 'product_id': 5},
    {'basket_id': 'b5', 'product_id': 4},
    {'basket_id': 'b5', 'product_id': 5},
    {'basket_id': 'b6', 'product_id': 4},
    {'basket_id': 'b6', 'product_id': 5},
  ];

  final initialPopularRows = <Map<String, dynamic>>[
    {'product_id': 6, 'total_units_sold': 99, 'order_count': 20}, // stock 0 -> excluded
    {'product_id': 4, 'total_units_sold': 40, 'order_count': 12},
    {'product_id': 1, 'total_units_sold': 30, 'order_count': 10},
    {'product_id': 5, 'total_units_sold': 20, 'order_count': 8},
  ];

  late FakeAuthService auth;
  late FakeProfileService profile;
  late FakeProductService products;
  late FakeCartService cart;
  late _MultiAccountCheckoutService checkout;
  late SupabaseRecommendationService recService;
  late SupabaseClient dummyClient;
  late List<Map<String, dynamic>> activeBasketRows;
  late List<Map<String, dynamic>> activePopularRows;
  late int basketRpcCalls;
  late int popularRpcCalls;
  Future<dynamic> Function(String fn, {Map<String, dynamic>? params})? customRpcHandler;

  setUp(() {
    auth = FakeAuthService();
    profile = FakeProfileService();
    products = FakeProductService()..products = List.of(catalogProducts);
    cart = FakeCartService(productService: products);
    checkout = _MultiAccountCheckoutService(auth: auth, cartService: cart);
    dummyClient = SupabaseClient('https://example.supabase.co', 'public-test-key');
    activeBasketRows = List<Map<String, dynamic>>.from(initialBasketRows);
    activePopularRows = List<Map<String, dynamic>>.from(initialPopularRows);
    basketRpcCalls = 0;
    popularRpcCalls = 0;
    customRpcHandler = null;

    checkout.ordersByUser['user-a'] = [
      _makeOrder(id: 'oa-1', userId: 'user-a', productIds: [1]),
    ];
    checkout.ordersByUser['user-b'] = [
      _makeOrder(id: 'ob-1', userId: 'user-b', productIds: [4]),
    ];
    checkout.ordersByUser['user-c'] = [
      _makeOrder(id: 'oc-1', userId: 'user-c', productIds: [7]),
    ];
    checkout.ordersByUser['user-new'] = [
      _makeOrder(id: 'on-cancelled', userId: 'user-new', productIds: [1], status: 'cancelled'),
    ];

    recService = SupabaseRecommendationService(
      dummyClient,
      authService: auth,
      cartService: cart,
      checkoutService: checkout,
      productService: products,
      engine: const AprioriEngine(
        config: RecommendationConfig(
          minSupport: 0.25,
          minConfidence: 0.60,
          minLift: 1.0,
          maxRecommendations: 5,
        ),
      ),
      rpcInvoker: (fn, {params}) async {
        if (customRpcHandler != null) {
          return customRpcHandler!(fn, params: params);
        }
        if (fn == 'get_recommendation_baskets') {
          basketRpcCalls++;
          return activeBasketRows;
        }
        if (fn == 'get_popular_products') {
          popularRpcCalls++;
          return activePopularRows;
        }
        return const [];
      },
    );

    AuthServiceLocator.instance = auth;
    ProfileServiceLocator.instance = profile;
    ProductServiceLocator.instance = products;
    CartServiceLocator.instance = cart;
    CheckoutServiceLocator.instance = checkout;
    RecommendationServiceLocator.instance = recService;
  });

  tearDown(() async {
    recService.dispose();
    await dummyClient.dispose();
  });

  test('New user with no eligible purchase history receives best-selling in-stock products', () async {
    auth.authenticated = true;
    auth.userId = 'user-new';

    await recService.loadRecommendations();

    expect(recService.isNewUser, isTrue);
    expect(recService.source, RecommendationSource.popularFallback);
    expect(
      recService.recommendations.map((r) => r.product.id).toList(),
      [4, 1, 5],
    );
  });

  test('Adding or changing cart quantities does NOT remove recommended products or trigger Apriori recalculation', () async {
    auth.authenticated = true;
    auth.userId = 'user-a';
    await recService.loadRecommendations();

    expect(basketRpcCalls, 1);
    expect(recService.recommendations.map((r) => r.product.id).toSet(), {2, 3});

    // Add Milk (id 2) to cart & increase quantity -> Milk stays recommended and RPC is not re-run
    await cart.addToCart(catalogProducts[1]);
    await cart.increaseQuantity(2);
    expect(basketRpcCalls, 1);
    expect(recService.recommendations.map((r) => r.product.id).toSet(), {2, 3});

    // Remove Milk from cart -> still no automatic Apriori recalculation
    await cart.removeFromCart(2);
    expect(basketRpcCalls, 1);
    expect(recService.recommendations.map((r) => r.product.id).toSet(), {2, 3});
  });

  test('Different users receive account-specific recommendations and logout resets state', () async {
    auth.authenticated = true;
    auth.userId = 'user-a';
    await recService.loadRecommendations();
    expect(recService.recommendations.map((r) => r.product.id).toSet(), {2, 3});

    // Logout clears state
    auth.authenticated = false;
    recService.clearLocalState();
    cart.clearLocalState();
    expect(recService.activeUserId, isNull);
    expect(recService.recommendations, isEmpty);
    expect(recService.source, RecommendationSource.none);

    // Account switch to User B
    auth.authenticated = true;
    auth.userId = 'user-b';
    await recService.loadRecommendations();
    expect(recService.activeUserId, 'user-b');
    expect(recService.recommendations.map((r) => r.product.id).toList(), [5]);
  });

  test('Signing out and logging back into the SAME account triggers a fresh recalculation', () async {
    auth.authenticated = true;
    auth.userId = 'user-a';
    await recService.loadRecommendations();
    expect(basketRpcCalls, 1);
    expect(recService.recommendations.map((r) => r.product.id).toSet(), {2, 3});

    // Sign out
    auth.authenticated = false;
    recService.clearLocalState();
    expect(recService.recommendations, isEmpty);

    // Underlying baskets evolve while signed out: add strong Coffee -> Honey (7) association
    // b1..b6 (6 baskets) + 5 baskets {1, 7} => N=11, P(1)=8/11, P(7)=5/11, P(1,7)=5/11
    // Conf(1->7) = 5/8 = 0.625 >= 0.60, Lift = 11/8 = 1.375 >= 1.0
    activeBasketRows.addAll([
      {'basket_id': 'b7', 'product_id': 1},
      {'basket_id': 'b7', 'product_id': 7},
      {'basket_id': 'b8', 'product_id': 1},
      {'basket_id': 'b8', 'product_id': 7},
      {'basket_id': 'b9', 'product_id': 1},
      {'basket_id': 'b9', 'product_id': 7},
      {'basket_id': 'b10', 'product_id': 1},
      {'basket_id': 'b10', 'product_id': 7},
      {'basket_id': 'b11', 'product_id': 1},
      {'basket_id': 'b11', 'product_id': 7},
    ]);

    // Sign back into the SAME user-a account -> must recalculate fresh from Supabase
    auth.authenticated = true;
    auth.userId = 'user-a';
    await recService.loadRecommendations();

    expect(basketRpcCalls, 2);
    expect(recService.recommendations.map((r) => r.product.id).toSet(), contains(7));
  });

  test('Refresh failure preserves last valid recommendations for current session', () async {
    auth.authenticated = true;
    auth.userId = 'user-a';
    await recService.loadRecommendations();
    final initialIds = recService.recommendations.map((r) => r.product.id).toList();
    expect(initialIds, isNotEmpty);

    customRpcHandler = (fn, {params}) async {
      throw Exception('Network error');
    };

    final result = await recService.refreshRecommendations(forceRefresh: true);
    expect(result.success, isFalse);
    expect(recService.recommendations.map((r) => r.product.id).toList(), initialIds);
  });

  test('Identical calculation results produce identical deterministic order without artificial changes', () async {
    auth.authenticated = true;
    auth.userId = 'user-a';
    await recService.loadRecommendations();
    final firstOrder = recService.recommendations.map((r) => r.product.id).toList();

    final result = await recService.refreshRecommendations(forceRefresh: true);
    expect(result.success, isTrue);
    expect(recService.recommendations.map((r) => r.product.id).toList(), firstOrder);
    expect(basketRpcCalls, 2);
  });

  test('Multiple rapid refresh calls coalesce into a single concurrent request', () async {
    final completer = Completer<dynamic>();
    var rpcCalls = 0;
    customRpcHandler = (fn, {params}) {
      rpcCalls++;
      return completer.future;
    };

    auth.authenticated = true;
    auth.userId = 'user-a';

    final f1 = recService.refreshRecommendations(forceRefresh: true);
    final f2 = recService.refreshRecommendations(forceRefresh: true);
    final f3 = recService.refreshRecommendations(forceRefresh: true);
    expect(recService.isRefreshing, isTrue);

    completer.complete(initialBasketRows);
    await Future.wait([f1, f2, f3]);

    expect(rpcCalls, 1);
    expect(recService.isRefreshing, isFalse);
  });

  test('Delayed response from previous account never leaks into newly logged-in account', () async {
    final completer = Completer<dynamic>();
    customRpcHandler = (fn, {params}) async {
      if (auth.currentUserId == 'user-a' && fn == 'get_recommendation_baskets') {
        return completer.future;
      }
      if (fn == 'get_recommendation_baskets') return initialBasketRows;
      if (fn == 'get_popular_products') return initialPopularRows;
      return const [];
    };

    auth.authenticated = true;
    auth.userId = 'user-a';
    final userALoad = recService.loadRecommendations();
    await Future<void>.delayed(Duration.zero);

    auth.authenticated = false;
    recService.clearLocalState();
    auth.authenticated = true;
    auth.userId = 'user-b';
    await recService.loadRecommendations();

    completer.complete(initialBasketRows);
    await userALoad;

    expect(recService.activeUserId, 'user-b');
    expect(recService.recommendations.map((r) => r.product.id).toList(), [5]);
  });

  test('Existing user without matching Apriori rules falls back to Best Sellers (Priority 2)', () async {
    auth.authenticated = true;
    auth.userId = 'user-c'; // purchased Honey (7), which has no rules in initialBasketRows

    await recService.loadRecommendations();

    expect(recService.isNewUser, isFalse);
    expect(recService.source, RecommendationSource.popularFallback);
    expect(recService.recommendations.map((r) => r.product.id).toList(), [4, 1, 5]);
    expect(popularRpcCalls, 1);
  });

  test('Existing user falls back to Best Sellers when refreshed baskets yield no Apriori rules', () async {
    auth.authenticated = true;
    auth.userId = 'user-a';
    await recService.loadRecommendations();
    expect(recService.source, RecommendationSource.associationRules);
    expect(recService.recommendations.map((r) => r.product.id).toSet(), {2, 3});

    // Next refresh returns sparse baskets yielding 0 Apriori rules -> triggers Priority 2 fallback
    activeBasketRows = [
      {'basket_id': 'single', 'product_id': 1},
    ];
    final result = await recService.refreshRecommendations(forceRefresh: true);
    expect(result.success, isTrue);
    expect(recService.source, RecommendationSource.popularFallback);
    expect(recService.recommendations.map((r) => r.product.id).toList(), [4, 1, 5]);
  });

  test('Purchased products remain eligible when matching Apriori rules include them', () async {
    auth.authenticated = true;
    auth.userId = 'user-a';
    checkout.ordersByUser['user-a'] = [
      _makeOrder(id: 'oa-all', userId: 'user-a', productIds: [1, 2, 3]),
    ];

    await recService.loadRecommendations();

    expect(recService.source, RecommendationSource.associationRules);
    expect(recService.recommendations.map((r) => r.product.id).toSet(), {1, 2, 3});
  });

  testWidgets('Empty database results show "No recommendations available" only when both sources are empty', (tester) async {
    activeBasketRows = const [];
    activePopularRows = const [];
    auth.authenticated = true;
    auth.userId = 'user-new';

    await tester.pumpWidget(const LuxeGroceryApp());
    await tester.pumpAndSettle();

    expect(recService.source, RecommendationSource.none);
    expect(recService.recommendations, isEmpty);
    expect(find.text('No recommendations available'), findsOneWidget);
  });

  testWidgets('Refresh button is in Profile Panel (not Recommended for You), shows loading state, blocks rapid clicks, and recalculates', (tester) async {
    auth.authenticated = true;
    auth.userId = 'user-a';

    await tester.pumpWidget(const LuxeGroceryApp());
    await tester.pumpAndSettle();

    // 1. Refresh button exists inside Profile Panel
    final refreshFinder = find.byTooltip('Refresh recommendations');
    expect(refreshFinder, findsOneWidget);

    // 2. Refresh button is NOT inside RecommendationSection
    expect(
      find.descendant(
        of: find.byType(RecommendationSection),
        matching: refreshFinder,
      ),
      findsNothing,
    );

    // 3. Recommended for You sits above search/products
    final recY = tester.getTopLeft(find.text('Recommended for You')).dy;
    final searchY = tester.getTopLeft(find.byType(TextField)).dy;
    expect(recY, lessThan(searchY));

    // 4 & 5. Manual refresh shows loading indicator, preserves visible recommendations,
    // prevents concurrent taps, and applies recalculated Apriori results
    final completer = Completer<dynamic>();
    var manualRpcCount = 0;
    customRpcHandler = (fn, {params}) {
      manualRpcCount++;
      return completer.future;
    };

    // Add strong Coffee -> Honey (7) rule to be returned on manual refresh
    final updatedBaskets = [
      ...initialBasketRows,
      {'basket_id': 'b7', 'product_id': 1},
      {'basket_id': 'b7', 'product_id': 7},
      {'basket_id': 'b8', 'product_id': 1},
      {'basket_id': 'b8', 'product_id': 7},
      {'basket_id': 'b9', 'product_id': 1},
      {'basket_id': 'b9', 'product_id': 7},
      {'basket_id': 'b10', 'product_id': 1},
      {'basket_id': 'b10', 'product_id': 7},
      {'basket_id': 'b11', 'product_id': 1},
      {'basket_id': 'b11', 'product_id': 7},
    ];

    await tester.tap(refreshFinder);
    await tester.pump();

    // Loading state visible on button & existing recommendations still visible
    expect(recService.isRefreshing, isTrue);
    expect(find.text('Milk'), findsAtLeastNWidgets(1));

    // Rapid second tap while refreshing does not create another RPC request
    await tester.tap(refreshFinder, warnIfMissed: false);
    await tester.pump();
    expect(manualRpcCount, 1);

    completer.complete(updatedBaskets);
    await tester.pumpAndSettle();

    expect(recService.isRefreshing, isFalse);
    expect(find.text('Recommendations updated.'), findsOneWidget);
    expect(recService.recommendations.map((r) => r.product.id).toSet(), contains(7));
  });

  testWidgets('Logout clears state and logging back in (same or different account) runs fresh calculation', (tester) async {
    auth.authenticated = true;
    auth.userId = 'user-a';

    await tester.pumpWidget(const LuxeGroceryApp());
    await tester.pumpAndSettle();
    expect(basketRpcCalls, 1);
    expect(find.text('For You'), findsOneWidget);

    // Logout clears recommendations
    await tester.tap(find.byTooltip('Sign Out'));
    await tester.pumpAndSettle();
    expect(recService.recommendations, isEmpty);
    expect(find.text('Welcome Back!'), findsOneWidget);

    // Re-login with SAME account (user-a) triggers fresh recalculation
    await tester.ensureVisible(find.byType(TextFormField).at(0));
    await tester.enterText(find.byType(TextFormField).at(0), 'a@example.com');
    await tester.pump();
    await tester.ensureVisible(find.byType(TextFormField).at(1));
    await tester.enterText(find.byType(TextFormField).at(1), 'secret');
    await tester.pump();
    await tester.ensureVisible(find.widgetWithText(FilledButton, 'Sign In'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Sign In'));
    await tester.pumpAndSettle();

    expect(basketRpcCalls, 2);
    expect(find.text('For You'), findsOneWidget);

    // Logout and login with NEW user (user-new) switches cleanly to Top Picks
    await tester.tap(find.byTooltip('Sign Out'));
    await tester.pumpAndSettle();
    auth.userId = 'user-new';
    await tester.ensureVisible(find.byType(TextFormField).at(0));
    await tester.enterText(find.byType(TextFormField).at(0), 'new@example.com');
    await tester.pump();
    await tester.ensureVisible(find.byType(TextFormField).at(1));
    await tester.enterText(find.byType(TextFormField).at(1), 'secret');
    await tester.pump();
    await tester.ensureVisible(find.widgetWithText(FilledButton, 'Sign In'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Sign In'));
    await tester.pumpAndSettle();

    expect(find.text('Top Picks'), findsOneWidget);
    expect(popularRpcCalls, 1);
  });

  testWidgets('Successful Place Order triggers automatic refresh while failed checkout does NOT', (tester) async {
    auth.authenticated = true;
    auth.userId = 'user-new';

    await tester.pumpWidget(const LuxeGroceryApp());
    await tester.pumpAndSettle();

    expect(recService.isNewUser, isTrue);
    expect(popularRpcCalls, 1);
    expect(basketRpcCalls, 0);

    // Add first Top Pick (Bread = 4) to cart
    await tester.ensureVisible(find.text('Add to Cart').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add to Cart').first);
    await tester.pumpAndSettle();

    ScaffoldMessenger.of(tester.element(find.byType(Scaffold).first))
        .hideCurrentSnackBar();
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.byTooltip('Shopping Cart'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Shopping Cart'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Proceed to Checkout'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextFormField).at(0), 'New Buyer');
    await tester.enterText(find.byType(TextFormField).at(1), '+20 100 555 0199');
    await tester.enterText(find.byType(TextFormField).at(2), '12 Nile Street');
    await tester.enterText(find.byType(TextFormField).at(3), 'Zamalek');
    await tester.pumpAndSettle();

    // Failed checkout must NOT trigger purchase-based Apriori refresh
    checkout.forcedError = const CheckoutException('Server error');
    await tester.tap(find.text('Place Order'));
    await tester.pumpAndSettle();
    expect(find.text('Server error'), findsOneWidget);
    expect(basketRpcCalls, 0);
    expect(recService.isNewUser, isTrue);

    // Successful Place Order triggers automatic refresh & updates recommendations
    checkout.forcedError = null;
    await tester.tap(find.text('Place Order'));
    await tester.pumpAndSettle();
    expect(find.text('Order Placed Successfully!'), findsOneWidget);
    expect(basketRpcCalls, 1);
    expect(recService.isNewUser, isFalse);
    expect(recService.recommendations.map((r) => r.product.id).toList(), [5]);

    await tester.tap(find.text('Continue Shopping'));
    await tester.pumpAndSettle();

    expect(find.text('For You'), findsOneWidget);
    expect(recService.recommendations.map((r) => r.product.id).toList(), [5]);
  });
}
