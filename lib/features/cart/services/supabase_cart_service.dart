import 'dart:async';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../../authentication/services/network_error_helper.dart';
import '../../products/models/product.dart';
import '../models/cart_item.dart';
import 'cart_service.dart';

/// Supabase-backed shopping cart service using atomic PostgreSQL RPC functions
/// for inventory reservation and `cart_items` queries scoped by `auth.uid()`.
class SupabaseCartService extends CartService {
  SupabaseCartService(this._client);

  final SupabaseClient _client;

  static const _selectColumns =
      'id, user_id, product_id, quantity, created_at, '
      'Products(id, created_at, Product_Name, Price, Category, Image_URL, Quantity)';

  final List<CartItem> _items = [];
  final Set<int> _busyProductIds = <int>{};
  final Map<int, int> _latestStocks = <int, int>{};

  bool _loading = false;
  String? _error;

  @override
  List<CartItem> get items => List.unmodifiable(_items);

  @override
  bool get isLoading => _loading;

  @override
  String? get error => _error;

  @override
  int get totalUnits =>
      _items.fold<int>(0, (sum, item) => sum + item.quantity);

  @override
  int get distinctProductCount => _items.length;

  @override
  double get totalPrice =>
      _items.fold<double>(0.0, (sum, item) => sum + item.subtotal);

  @override
  String get formattedTotalPrice => '\$${totalPrice.toStringAsFixed(2)}';

  @override
  bool isProductBusy(int productId) => _busyProductIds.contains(productId);

  @override
  int? latestStockFor(int productId) => _latestStocks[productId];

  @override
  int reservedQuantityFor(int productId) {
    for (final item in _items) {
      if (item.productId == productId) return item.quantity;
    }
    return 0;
  }

  @override
  void syncProductStocks(List<Product> products) {
    for (final product in products) {
      _latestStocks[product.id] = product.quantity;
    }
  }

  @override
  void clearLocalState() {
    _items.clear();
    _busyProductIds.clear();
    _latestStocks.clear();
    _loading = false;
    _error = null;
    notifyListeners();
  }

  @override
  Future<void> loadCart({bool silent = false}) async {
    final user = _client.auth.currentUser;
    if (user == null) {
      clearLocalState();
      return;
    }

    if (!silent) {
      _loading = true;
      _error = null;
      notifyListeners();
    }

    try {
      final rows = await _client
          .from('cart_items')
          .select(_selectColumns)
          .eq('user_id', user.id)
          .order('created_at', ascending: true);

      final parsed = rows
          .map((row) => CartItem.fromJson(row))
          .toList(growable: false);

      _items
        ..clear()
        ..addAll(parsed);
      for (final item in parsed) {
        _latestStocks[item.productId] = item.product.quantity;
      }
      _error = null;
    } catch (e) {
      _error = _friendlyError(e, 'Unable to load your shopping cart.');
    } finally {
      _loading = false;
      notifyListeners();
    }
  }

  @override
  Future<CartActionResult> addToCart(Product product) async {
    final user = _client.auth.currentUser;
    if (user == null) {
      return const CartActionResult.failure(
          'Please sign in to add items to your cart.');
    }

    final currentStock = _latestStocks[product.id] ?? product.quantity;
    if (currentStock <= 0) {
      return CartActionResult.failure(
          '${product.name} is currently out of stock.');
    }

    if (_busyProductIds.contains(product.id)) {
      return const CartActionResult.failure(
          'Please wait for the previous update to finish.');
    }

    _busyProductIds.add(product.id);
    notifyListeners();

    try {
      final response = await _client.rpc(
        'add_to_cart',
        params: {'product_id': product.id},
      );
      final parsed = _parseRpcMap(response);
      final newStock = _parseInt(parsed['product_stock']);
      final newQty = _parseInt(parsed['cart_quantity']);

      if (newStock != null) {
        _latestStocks[product.id] = newStock;
      }

      await _syncItemAfterAddOrUpdate(
        userId: user.id,
        product: product,
        newQty: newQty,
        newStock: newStock,
      );

      return CartActionResult.success(
        '${product.name} added to cart.',
        updatedStock: newStock,
        cartQuantity: newQty,
      );
    } catch (e) {
      return CartActionResult.failure(
        _friendlyError(e, 'Could not add ${product.name} to your cart.'),
      );
    } finally {
      _busyProductIds.remove(product.id);
      notifyListeners();
    }
  }

  @override
  Future<CartActionResult> increaseQuantity(int productId) async {
    final user = _client.auth.currentUser;
    if (user == null) {
      return const CartActionResult.failure(
          'Please sign in to update your cart.');
    }

    if (_busyProductIds.contains(productId)) {
      return const CartActionResult.failure(
          'Please wait for the previous update to finish.');
    }

    final item = _findItem(productId);
    if (item != null) {
      final knownStock = _latestStocks[productId] ?? item.product.quantity;
      if (knownStock <= 0) {
        return CartActionResult.failure(
          'No additional stock is available for ${item.product.name}.',
        );
      }
    }

    _busyProductIds.add(productId);
    notifyListeners();

    try {
      final response = await _client.rpc(
        'increase_cart_quantity',
        params: {'product_id': productId},
      );
      final parsed = _parseRpcMap(response);
      final newStock = _parseInt(parsed['product_stock']);
      final newQty = _parseInt(parsed['cart_quantity']);

      if (newStock != null) {
        _latestStocks[productId] = newStock;
      }

      _updateLocalItem(productId, newQty: newQty, newStock: newStock);
      return CartActionResult.success(
        'Quantity updated.',
        updatedStock: newStock,
        cartQuantity: newQty,
      );
    } catch (e) {
      return CartActionResult.failure(
        _friendlyError(e, 'Could not increase quantity. Please try again.'),
      );
    } finally {
      _busyProductIds.remove(productId);
      notifyListeners();
    }
  }

  @override
  Future<CartActionResult> decreaseQuantity(int productId) async {
    final user = _client.auth.currentUser;
    if (user == null) {
      return const CartActionResult.failure(
          'Please sign in to update your cart.');
    }

    final item = _findItem(productId);
    if (item != null && item.quantity <= 1) {
      return const CartActionResult.failure(
        'Minimum quantity is 1. Use Delete to remove this item.',
      );
    }

    if (_busyProductIds.contains(productId)) {
      return const CartActionResult.failure(
          'Please wait for the previous update to finish.');
    }

    _busyProductIds.add(productId);
    notifyListeners();

    try {
      final response = await _client.rpc(
        'decrease_cart_quantity',
        params: {'product_id': productId},
      );
      final parsed = _parseRpcMap(response);
      final newStock = _parseInt(parsed['product_stock']);
      final newQty = _parseInt(parsed['cart_quantity']);

      if (newStock != null) {
        _latestStocks[productId] = newStock;
      }

      _updateLocalItem(productId, newQty: newQty, newStock: newStock);
      return CartActionResult.success(
        'Quantity updated.',
        updatedStock: newStock,
        cartQuantity: newQty,
      );
    } catch (e) {
      return CartActionResult.failure(
        _friendlyError(e, 'Could not decrease quantity. Please try again.'),
      );
    } finally {
      _busyProductIds.remove(productId);
      notifyListeners();
    }
  }

  @override
  Future<CartActionResult> removeFromCart(int productId) async {
    final user = _client.auth.currentUser;
    if (user == null) {
      return const CartActionResult.failure(
          'Please sign in to update your cart.');
    }

    if (_busyProductIds.contains(productId)) {
      return const CartActionResult.failure(
          'Please wait for the previous update to finish.');
    }

    _busyProductIds.add(productId);
    notifyListeners();

    try {
      final response = await _client.rpc(
        'remove_from_cart',
        params: {'product_id': productId},
      );
      final parsed = _parseRpcMap(response);
      final newStock = _parseInt(parsed['product_stock']);
      if (newStock != null) {
        _latestStocks[productId] = newStock;
      }

      final removedName = _findItem(productId)?.product.name ?? 'Item';
      _items.removeWhere((item) => item.productId == productId);

      return CartActionResult.success(
        '$removedName removed from cart.',
        updatedStock: newStock,
        cartQuantity: 0,
      );
    } catch (e) {
      return CartActionResult.failure(
        _friendlyError(e, 'Could not remove item from cart.'),
      );
    } finally {
      _busyProductIds.remove(productId);
      notifyListeners();
    }
  }

  CartItem? _findItem(int productId) {
    for (final item in _items) {
      if (item.productId == productId) return item;
    }
    return null;
  }

  Future<void> _syncItemAfterAddOrUpdate({
    required String userId,
    required Product product,
    required int? newQty,
    required int? newStock,
  }) async {
    final existingIdx = _items.indexWhere((i) => i.productId == product.id);
    if (existingIdx != -1) {
      _updateLocalItem(product.id, newQty: newQty, newStock: newStock);
      return;
    }

    // Optimistically insert with authoritative RPC values, then fetch DB row id/timestamp.
    final updatedProduct = product.copyWith(quantity: newStock ?? product.quantity);
    _items.add(
      CartItem(
        id: 0,
        userId: userId,
        productId: product.id,
        quantity: newQty ?? 1,
        product: updatedProduct,
      ),
    );

    try {
      await loadCart(silent: true);
    } catch (_) {
      // Keep optimistic RPC-confirmed item if background refresh fails transiently.
    }
  }

  void _updateLocalItem(int productId, {int? newQty, int? newStock}) {
    final idx = _items.indexWhere((item) => item.productId == productId);
    if (idx == -1) return;
    final current = _items[idx];
    final updatedProduct = newStock != null
        ? current.product.copyWith(quantity: newStock)
        : current.product;
    _items[idx] = current.copyWith(
      quantity: newQty ?? current.quantity,
      product: updatedProduct,
    );
  }

  Map<String, dynamic> _parseRpcMap(dynamic value) {
    if (value is Map<String, dynamic>) return value;
    if (value is Map) return Map<String, dynamic>.from(value);
    return const <String, dynamic>{};
  }

  int? _parseInt(dynamic value) {
    if (value == null) return null;
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse(value.toString());
  }

  String _friendlyError(Object e, String fallback) {
    if (isSocketException(e) || e is TimeoutException) {
      return 'No internet connection or the server is unreachable. Please try again.';
    }
    if (e is PostgrestException) {
      final msg = e.message;
      if (msg.contains('AUTH_REQUIRED')) {
        return 'Please sign in to manage your cart.';
      }
      if (msg.contains('OUT_OF_STOCK')) {
        return 'No additional stock is available for this product.';
      }
      if (msg.contains('PRODUCT_NOT_FOUND')) {
        return 'This product is no longer available.';
      }
      if (msg.contains('CART_ITEM_NOT_FOUND')) {
        return 'This item is no longer in your cart.';
      }
      if (msg.contains('MIN_QUANTITY')) {
        return 'Minimum quantity is 1. Use Delete to remove this item.';
      }
      if (e.code == 'PGRST202') {
        return 'Cart functions are not installed on the server yet. Run SQL migration 003.';
      }
      if (e.code == '42501') {
        return 'You do not have permission to access this cart.';
      }
    }
    return fallback;
  }
}
