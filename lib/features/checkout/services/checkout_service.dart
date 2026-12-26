import 'dart:math';

import '../models/order_model.dart';

/// Exception thrown by [CheckoutService] with user-friendly messaging.
class CheckoutException implements Exception {
  const CheckoutException(
    this.message, {
    this.requiresSignIn = false,
    this.shouldRefreshCart = false,
    this.isUncertainNetwork = false,
  });

  final String message;
  final bool requiresSignIn;
  final bool shouldRefreshCart;
  final bool isUncertainNetwork;

  @override
  String toString() => message;
}

/// Contract for checkout, order placement, and future order history/details.
abstract class CheckoutService {
  Future<OrderModel> placeOrder({
    required DeliveryDetails delivery,
    required PaymentMethod paymentMethod,
    required String idempotencyKey,
  });

  /// Looks up an order by [idempotencyKey] for the current user (used after
  /// uncertain network timeouts and for safe retries).
  Future<OrderModel?> findOrderByIdempotencyKey(String idempotencyKey);

  /// Lists the authenticated user's orders newest-first (prepared for My Orders).
  Future<List<OrderModel>> fetchMyOrders();

  /// Fetches a single order with its snapshot items (prepared for Order Details).
  Future<OrderModel?> fetchOrderDetails(String orderId);
}

/// Generates an RFC 4122 v4 UUID without extra package dependencies.
String generateIdempotencyKey() {
  final random = Random.secure();
  final bytes = List<int>.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;

  String hex(int value) => value.toRadixString(16).padLeft(2, '0');
  final buffer = StringBuffer();
  for (var i = 0; i < 16; i++) {
    if (i == 4 || i == 6 || i == 8 || i == 10) buffer.write('-');
    buffer.write(hex(bytes[i]));
  }
  return buffer.toString();
}

/// Single place to choose the checkout service implementation. Set in `main()`.
class CheckoutServiceLocator {
  CheckoutServiceLocator._();
  static late CheckoutService instance;
}
