import 'package:flutter/foundation.dart';

import '../../products/models/product.dart';
import '../models/cart_item.dart';

/// Result of a cart inventory mutation.
class CartActionResult {
  const CartActionResult._({
    required this.success,
    required this.message,
    this.updatedStock,
    this.cartQuantity,
  });

  const CartActionResult.success(
    String message, {
    int? updatedStock,
    int? cartQuantity,
  }) : this._(
          success: true,
          message: message,
          updatedStock: updatedStock,
          cartQuantity: cartQuantity,
        );

  const CartActionResult.failure(String message)
      : this._(success: false, message: message);

  final bool success;
  final String message;
  final int? updatedStock;
  final int? cartQuantity;
}

/// Centralized shared state contract for shopping cart & inventory reservations.
abstract class CartService extends ChangeNotifier {
  List<CartItem> get items;
  bool get isLoading;
  String? get error;

  int get totalUnits;
  int get distinctProductCount;
  double get totalPrice;
  String get formattedTotalPrice;

  bool isProductBusy(int productId);
  int? latestStockFor(int productId);
  int reservedQuantityFor(int productId);

  Future<void> loadCart({bool silent = false});
  Future<CartActionResult> addToCart(Product product);
  Future<CartActionResult> increaseQuantity(int productId);
  Future<CartActionResult> decreaseQuantity(int productId);
  Future<CartActionResult> removeFromCart(int productId);

  void syncProductStocks(List<Product> products);

  /// Clears in-memory state only (e.g. on sign-out). Never deletes DB rows.
  void clearLocalState();
}

/// Single place to choose the cart service implementation. Set in `main()`.
class CartServiceLocator {
  CartServiceLocator._();
  static late CartService instance;
}
