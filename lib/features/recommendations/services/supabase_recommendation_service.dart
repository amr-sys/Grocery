import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../authentication/services/auth_service.dart';
import '../../authentication/services/network_error_helper.dart';
import '../../cart/services/cart_service.dart';
import '../../checkout/services/checkout_service.dart';
import '../../products/models/product.dart';
import '../../products/services/product_service.dart';
import '../models/association_rule.dart';
import '../models/recommendation_item.dart';
import '../models/transaction_basket.dart';
import 'apriori_engine.dart';
import 'recommendation_service.dart';

typedef RpcInvoker = Future<dynamic> Function(
  String functionName, {
  Map<String, dynamic>? params,
});

/// Supabase-backed dynamic personalized recommendation service.
///
/// Primary engine: server-side `public.get_personalized_recommendations` RPC
/// backed by `user_purchase_history`, `product_sales_stats`,
/// `product_co_occurrences`, and `association_rules` (strictly scoped to
/// `auth.uid()` via RLS + `SECURITY INVOKER`).
///
/// Priority:
/// 1. Personalized recommendations based on the authenticated user's completed
///    purchase history and Market Basket Analysis association rules.
/// 2. Cart-based recommendations based on items currently in the shopping cart.
/// 3. Popular products fallback ranked by actual completed sales quantities,
///    excluding out-of-stock products and items already in the cart.
///
/// Falls back gracefully to client-side Dart Apriori mining if the server-side
/// RPC is unavailable (`PGRST202`) or returns empty results.
///
/// All cached state is strictly scoped to the currently authenticated `userId`
/// and wiped on sign-out or account switch so a new session always starts fresh.
class SupabaseRecommendationService extends RecommendationService {
  SupabaseRecommendationService(
    this._client, {
    required AuthService authService,
    required CartService cartService,
    required CheckoutService checkoutService,
    required ProductService productService,
    AprioriEngine engine = const AprioriEngine(),
    RpcInvoker? rpcInvoker,
  })  : _authService = authService,
        _cartService = cartService,
        _checkoutService = checkoutService,
        _productService = productService,
        _engine = engine,
        _rpcInvoker = rpcInvoker {
    _cartService.addListener(_handleCartChanged);
  }

  final SupabaseClient _client;
  final AuthService _authService;
  final CartService _cartService;
  final CheckoutService _checkoutService;
  final ProductService _productService;
  final AprioriEngine _engine;
  final RpcInvoker? _rpcInvoker;

  static const Duration _rpcTimeout = Duration(seconds: 15);

  String? _activeUserId;
  bool _isNewUser = false;
  bool _loading = false;
  bool _refreshing = false;
  bool _needsRefresh = true;
  bool _hasLoadedForUser = false;
  bool _usingServerEngine = false;
  String _lastCartProductSignature = '';
  String? _error;
  RecommendationSource _source = RecommendationSource.none;

  List<RecommendationItem> _recommendations = const [];
  Set<int> _purchasedProductIds = <int>{};
  Map<int, Product> _catalogById = <int, Product>{};
  Future<RecommendationRefreshResult>? _inFlightRefresh;
  int _loadGeneration = 0;

  @override
  void dispose() {
    _cartService.removeListener(_handleCartChanged);
    super.dispose();
  }

  void _handleCartChanged() {
    if (!_usingServerEngine || !_hasLoadedForUser || _activeUserId == null) {
      return;
    }
    if (_authService.currentUserId != _activeUserId) {
      return;
    }
    final nextSig = _computeCartProductSignature(_currentCartProductIds());
    if (nextSig == _lastCartProductSignature) {
      return;
    }
    _lastCartProductSignature = nextSig;
    _needsRefresh = true;
    unawaited(
      refreshRecommendations(
        products: _catalogById.isNotEmpty
            ? _catalogById.values.toList(growable: false)
            : null,
        forceRefresh: true,
      ),
    );
  }

  String _computeCartProductSignature(Set<int> cartIds) {
    final sorted = cartIds.toList()..sort();
    return sorted.join(',');
  }

  @override
  List<RecommendationItem> get recommendations =>
      List.unmodifiable(_recommendations);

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

  @override
  void markNeedsRefresh() {
    _needsRefresh = true;
  }

  @override
  void clearLocalState() {
    final hadState = _activeUserId != null ||
        _recommendations.isNotEmpty ||
        _purchasedProductIds.isNotEmpty ||
        _error != null ||
        _loading ||
        _refreshing;
    _resetInternalState();
    if (hadState) {
      notifyListeners();
    }
  }

  void _resetInternalState() {
    _loadGeneration++;
    _inFlightRefresh = null;
    _activeUserId = null;
    _isNewUser = false;
    _loading = false;
    _refreshing = false;
    _needsRefresh = true;
    _hasLoadedForUser = false;
    _usingServerEngine = false;
    _lastCartProductSignature = '';
    _error = null;
    _source = RecommendationSource.none;
    _recommendations = const [];
    _purchasedProductIds = <int>{};
    _catalogById = <int, Product>{};
  }

  @override
  Future<void> loadRecommendations({
    List<Product>? products,
    bool forceRefresh = false,
  }) async {
    await refreshRecommendations(
      products: products,
      forceRefresh: forceRefresh,
    );
  }

  @override
  Future<RecommendationRefreshResult> refreshRecommendations({
    List<Product>? products,
    bool forceRefresh = true,
  }) {
    final currentUserId = _authService.currentUserId;
    if (currentUserId == null) {
      clearLocalState();
      return Future.value(
        const RecommendationRefreshResult(
          success: false,
          message: 'Please sign in to refresh recommendations.',
        ),
      );
    }

    if (_activeUserId != currentUserId) {
      _resetInternalState();
      _activeUserId = currentUserId;
      forceRefresh = true;
    }

    if (products != null && products.isNotEmpty) {
      _updateCatalogCache(products, preferLiveCartStock: true);
    }

    // Prevent concurrent refresh requests for the same active session.
    final existing = _inFlightRefresh;
    if (existing != null) {
      return existing;
    }

    if (!forceRefresh && !_needsRefresh && _hasLoadedForUser && _error == null) {
      return Future.value(
        RecommendationRefreshResult(
          success: true,
          message: 'Recommendations updated.',
          itemCount: _recommendations.length,
        ),
      );
    }

    final generation = ++_loadGeneration;
    final future = _performRefresh(
      userId: currentUserId,
      generation: generation,
      products: products,
    );
    _inFlightRefresh = future;
    return future.whenComplete(() {
      if (identical(_inFlightRefresh, future)) {
        _inFlightRefresh = null;
      }
    });
  }

  bool _isCurrentLoad(String userId, int generation) =>
      _authService.currentUserId == userId &&
      _activeUserId == userId &&
      _loadGeneration == generation;

  Future<RecommendationRefreshResult> _performRefresh({
    required String userId,
    required int generation,
    List<Product>? products,
  }) async {
    _loading = true;
    _refreshing = true;
    _error = null;
    notifyListeners();

    try {
      // 1. Fetch latest catalog when not supplied so availability/stock is fresh.
      final hasProvidedProducts = products != null && products.isNotEmpty;
      final catalogList = hasProvidedProducts
          ? products
          : await _productService.fetchProducts();
      if (!_isCurrentLoad(userId, generation)) {
        return const RecommendationRefreshResult(success: false);
      }
      _updateCatalogCache(
        catalogList,
        preferLiveCartStock: hasProvidedProducts,
      );
      if (!hasProvidedProducts) {
        _cartService.syncProductStocks(catalogList);
      }

      // 2. Fetch ONLY the authenticated user's own order history (RLS-enforced).
      final userOrders = await _checkoutService.fetchMyOrders();
      if (!_isCurrentLoad(userId, generation)) {
        return const RecommendationRefreshResult(success: false);
      }

      final eligibleOrders = userOrders
          .where((order) => order.orderStatus != 'cancelled')
          .toList(growable: false);

      final purchasedIds = <int>{};
      for (final order in eligibleOrders) {
        for (final item in order.items) {
          final pid = item.productId;
          if (pid != null && pid > 0) {
            purchasedIds.add(pid);
          }
        }
      }

      _purchasedProductIds = purchasedIds;
      _isNewUser = purchasedIds.isEmpty;

      final cartIds = _currentCartProductIds();
      _lastCartProductSignature = _computeCartProductSignature(cartIds);

      var basketCount = 0;
      var uniqueBasketProductCount = 0;
      var frequentItemsetCount = 0;
      var ruleCount = 0;
      var matchingRuleCount = 0;
      var candidateCount = 0;
      var fallbackTriggered = false;
      var nextRecommendations = const <RecommendationItem>[];
      var nextSource = RecommendationSource.none;
      var resolvedByServerEngine = false;

      // Primary path: server-side hybrid Market Basket Analysis RPC
      // (Priority 1: user purchase history, Priority 2: cart items, Priority 3: popular fallback).
      try {
        final sortedCartIds = cartIds.toList()..sort();
        final serverRows = await _callRpc(
          'get_personalized_recommendations',
          params: {
            'p_cart_product_ids': sortedCartIds,
            'p_limit': _engine.config.maxRecommendations,
          },
        ).timeout(_rpcTimeout);
        if (!_isCurrentLoad(userId, generation)) {
          return const RecommendationRefreshResult(success: false);
        }

        final parsed = _parseServerRecommendations(
          serverRows,
          cartProductIds: cartIds,
          catalogById: _catalogById,
        );
        if (parsed.items.isNotEmpty) {
          nextRecommendations = parsed.items;
          nextSource = parsed.source;
          fallbackTriggered = parsed.source == RecommendationSource.popularFallback;
          resolvedByServerEngine = true;
        }
      } on PostgrestException catch (e) {
        // Fall back to legacy Dart Apriori RPCs if Migration 006 is not installed yet.
        if (e.code != 'PGRST202') rethrow;
      }

      _usingServerEngine = resolvedByServerEngine;

      if (!resolvedByServerEngine) {
        if (!_isNewUser) {
          // Legacy Priority 1: Personalized Apriori recommendations from global eligible baskets.
          final basketRows = await _callRpc(
            'get_recommendation_baskets',
            params: {'p_max_orders': _engine.config.maxGlobalOrdersToAnalyze},
          ).timeout(_rpcTimeout);
          if (!_isCurrentLoad(userId, generation)) {
            return const RecommendationRefreshResult(success: false);
          }

          final baskets = _groupBaskets(basketRows);
          basketCount = baskets.length;
          final uniqueProducts = <int>{};
          for (final basket in baskets) {
            uniqueProducts.addAll(basket.productIds);
          }
          uniqueBasketProductCount = uniqueProducts.length;

          final transactions = _engine.prepareTransactions(baskets);
          final mined = _engine.mineFrequentItemsets(transactions);
          frequentItemsetCount = mined.frequentItemsets.length;

          final List<AssociationRule> rules =
              _engine.generateAssociationRulesFromMined(mined);
          ruleCount = rules.length;

          final diagOutput = _engine.recommendForUserWithDiagnostics(
            rules: rules,
            purchasedProductIds: _purchasedProductIds,
            cartProductIds: cartIds,
            catalogById: _catalogById,
          );
          matchingRuleCount = diagOutput.matchingRuleCount;
          candidateCount = diagOutput.candidateCount;

          if (diagOutput.recommendations.isNotEmpty) {
            nextRecommendations = diagOutput.recommendations;
            nextSource = RecommendationSource.associationRules;
          }
        }

        // Legacy Priority 2 & Priority 3: Best Sellers fallback when user has no purchase
        // history OR when Apriori produced no matching available recommendations.
        if (_isNewUser || nextSource != RecommendationSource.associationRules) {
          fallbackTriggered = true;
          final popularRows = await _callRpc(
            'get_popular_products',
            params: {'p_limit': _engine.config.maxRecommendations * 2},
          ).timeout(_rpcTimeout);
          if (!_isCurrentLoad(userId, generation)) {
            return const RecommendationRefreshResult(success: false);
          }

          final popularStats = _parsePopularStats(popularRows);
          final popularItems = _engine.buildPopularFallback(
            stats: popularStats,
            catalogById: _catalogById,
            excludedProductIds: cartIds,
          );

          if (popularItems.isNotEmpty) {
            nextRecommendations = popularItems;
            nextSource = RecommendationSource.popularFallback;
          }
        }
      }

      _recommendations = nextRecommendations;
      _source = nextSource;

      _hasLoadedForUser = true;
      _needsRefresh = false;
      _error = null;

      _logDiagnostics(
        userId: userId,
        catalogCount: catalogList.length,
        basketCount: basketCount,
        uniqueBasketProductCount: uniqueBasketProductCount,
        frequentItemsetCount: frequentItemsetCount,
        ruleCount: ruleCount,
        matchingRuleCount: matchingRuleCount,
        candidateCount: candidateCount,
        fallbackTriggered: fallbackTriggered,
      );

      return RecommendationRefreshResult(
        success: true,
        message: 'Recommendations updated.',
        itemCount: _recommendations.length,
      );
    } catch (e) {
      if (!_isCurrentLoad(userId, generation)) {
        return const RecommendationRefreshResult(success: false);
      }
      final friendly = _friendlyError(e);
      if (_recommendations.isNotEmpty) {
        _recommendations = _preserveAvailableRecommendations(_recommendations);
      }
      _error = friendly;
      return RecommendationRefreshResult(
        success: false,
        message: friendly,
        itemCount: _recommendations.length,
      );
    } finally {
      if (_isCurrentLoad(userId, generation)) {
        _loading = false;
        _refreshing = false;
        notifyListeners();
      }
    }
  }

  void _logDiagnostics({
    required String userId,
    required int catalogCount,
    required int basketCount,
    required int uniqueBasketProductCount,
    required int frequentItemsetCount,
    required int ruleCount,
    required int matchingRuleCount,
    required int candidateCount,
    required bool fallbackTriggered,
  }) {
    if (!kDebugMode) return;
    debugPrint(
      '[Recommendations] userId=$userId '
      'baskets=$basketCount uniqueBasketProducts=$uniqueBasketProductCount '
      'frequentItemsets=$frequentItemsetCount rules=$ruleCount '
      'matchingRules=$matchingRuleCount candidates=$candidateCount '
      'catalogProducts=$catalogCount availableFiltered=${_recommendations.length} '
      'bestSellersFallback=$fallbackTriggered source=${_source.name} '
      'finalCount=${_recommendations.length}',
    );
  }

  List<RecommendationItem> _preserveAvailableRecommendations(
    List<RecommendationItem> previous,
  ) {
    final preserved = <RecommendationItem>[];
    for (final item in previous) {
      final latest = _catalogById[item.product.id];
      if (latest == null || !latest.inStock) continue;
      preserved.add(
        RecommendationItem(
          product: latest,
          score: item.score,
          maxConfidence: item.maxConfidence,
          maxLift: item.maxLift,
          maxSupport: item.maxSupport,
          matchingRuleCount: item.matchingRuleCount,
          totalUnitsSold: item.totalUnitsSold,
          isBestSellerFallback: item.isBestSellerFallback,
          reason: item.reason,
        ),
      );
    }
    return List<RecommendationItem>.unmodifiable(preserved);
  }

  ({List<RecommendationItem> items, RecommendationSource source})
      _parseServerRecommendations(
    dynamic raw, {
    required Set<int> cartProductIds,
    required Map<int, Product> catalogById,
  }) {
    if (raw is! List || raw.isEmpty) {
      return (items: const [], source: RecommendationSource.none);
    }

    final seen = <int>{};
    final items = <RecommendationItem>[];
    var hasPersonalized = false;
    var hasCartAssociation = false;
    var hasPopularFallback = false;

    for (final row in raw) {
      if (row is! Map || !row.containsKey('recommendation_source')) continue;
      final productId = _parseInt(row['product_id']);
      if (productId <= 0 ||
          cartProductIds.contains(productId) ||
          !seen.add(productId)) {
        continue;
      }

      final product = catalogById[productId];
      if (product == null || !product.inStock) continue;

      final sourceText = (row['recommendation_source'] ?? '').toString();
      final isFallback = row['is_best_seller_fallback'] == true ||
          sourceText == 'popular_fallback';

      if (sourceText == 'personalized') {
        hasPersonalized = true;
      } else if (sourceText == 'cart_association') {
        hasCartAssociation = true;
      } else if (isFallback) {
        hasPopularFallback = true;
      }

      items.add(
        RecommendationItem(
          product: product,
          score: _parseDouble(row['score']),
          maxConfidence: _parseDouble(row['max_confidence']),
          maxLift: _parseDouble(row['max_lift']),
          maxSupport: _parseDouble(row['max_support']),
          matchingRuleCount: _parseInt(row['matching_rule_count']),
          totalUnitsSold: _parseInt(row['total_units_sold']),
          isBestSellerFallback: isFallback,
          reason: row['reason']?.toString(),
        ),
      );

      if (items.length >= _engine.config.maxRecommendations) break;
    }

    final source = hasPersonalized
        ? RecommendationSource.associationRules
        : hasCartAssociation
            ? RecommendationSource.cartAssociation
            : hasPopularFallback
                ? RecommendationSource.popularFallback
                : RecommendationSource.none;

    return (
      items: List<RecommendationItem>.unmodifiable(items),
      source: source,
    );
  }

  double _parseDouble(dynamic value) {
    if (value is double) return value;
    if (value is num) return value.toDouble();
    return double.tryParse(value?.toString() ?? '') ?? 0.0;
  }

  Future<dynamic> _callRpc(String functionName, {Map<String, dynamic>? params}) {
    final override = _rpcInvoker;
    if (override != null) {
      return override(functionName, params: params);
    }
    return _client.rpc(functionName, params: params);
  }

  Set<int> _currentCartProductIds() =>
      _cartService.items.map((item) => item.productId).toSet();

  void _updateCatalogCache(
    List<Product> products, {
    bool preferLiveCartStock = false,
  }) {
    final map = <int, Product>{};
    for (final product in products) {
      final liveStock =
          preferLiveCartStock ? _cartService.latestStockFor(product.id) : null;
      map[product.id] = liveStock != null
          ? product.copyWith(quantity: liveStock)
          : product;
    }
    _catalogById = map;
  }

  List<TransactionBasket> _groupBaskets(dynamic raw) {
    if (raw is! List) return const [];
    final grouped = <String, Set<int>>{};
    for (final item in raw) {
      if (item is! Map) continue;
      final basketId = (item['basket_id'] ?? '').toString().trim();
      final productId = _parseInt(item['product_id']);
      if (basketId.isEmpty || productId <= 0) continue;
      grouped.putIfAbsent(basketId, () => <int>{}).add(productId);
    }
    return grouped.entries
        .map(
          (entry) => TransactionBasket(
            orderId: entry.key,
            productIds: entry.value,
          ),
        )
        .toList(growable: false);
  }

  List<PopularProductStat> _parsePopularStats(dynamic raw) {
    if (raw is! List) return const [];
    final stats = <PopularProductStat>[];
    for (final item in raw) {
      if (item is Map<String, dynamic>) {
        stats.add(PopularProductStat.fromJson(item));
      } else if (item is Map) {
        stats.add(PopularProductStat.fromJson(Map<String, dynamic>.from(item)));
      }
    }
    return stats;
  }

  int _parseInt(dynamic value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse(value?.toString() ?? '') ?? 0;
  }

  String _friendlyError(Object e) {
    if (isSocketException(e) ||
        e is TimeoutException ||
        e is AuthRetryableFetchException) {
      return 'Unable to load recommendations right now. Check your connection and try again.';
    }
    if (e is CheckoutException) {
      return e.message;
    }
    if (e is PostgrestException) {
      if (e.message.contains('AUTH_REQUIRED') || e.code == '42501') {
        return 'Please sign in to view personalized recommendations.';
      }
      if (e.code == 'PGRST202') {
        return 'Recommendation functions are not installed on the server yet. Run SQL migration 005.';
      }
      if (e.message.isNotEmpty) return e.message;
    }
    return 'Unable to load recommendations right now.';
  }
}
