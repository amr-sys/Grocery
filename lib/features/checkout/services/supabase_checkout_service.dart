import 'dart:async';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../../authentication/services/network_error_helper.dart';
import '../models/order_model.dart';
import 'checkout_service.dart';

/// Supabase-backed checkout and order management service.
///
/// Order placement runs atomically inside `public.place_order` where prices,
/// delivery fee, stock validation, and cart clearing are strictly server-side.
class SupabaseCheckoutService implements CheckoutService {
  SupabaseCheckoutService(this._client);

  final SupabaseClient _client;

  static const Duration _requestTimeout = Duration(seconds: 20);
  static const String _orderSelectColumns =
      'id, user_id, customer_name, phone_number, delivery_address, city_area, '
      'delivery_instructions, subtotal, delivery_fee, total_amount, '
      'payment_method, payment_status, order_status, idempotency_key, '
      'created_at, updated_at, '
      'order_items(id, order_id, product_id, product_name, product_image, '
      'unit_price, quantity, item_total, created_at)';

  void _requireAuthenticatedUser() {
    final session = _client.auth.currentSession;
    final user = _client.auth.currentUser;
    if (session == null || user == null) {
      throw const CheckoutException(
        'Your session has expired. Please sign in again to place your order.',
        requiresSignIn: true,
      );
    }
  }

  @override
  Future<OrderModel> placeOrder({
    required DeliveryDetails delivery,
    required PaymentMethod paymentMethod,
    required String idempotencyKey,
  }) async {
    _requireAuthenticatedUser();

    final instructions = delivery.deliveryInstructions?.trim() ?? '';

    try {
      final response = await _client.rpc(
        'place_order',
        params: {
          'customer_name': delivery.customerName.trim(),
          'phone_number': delivery.phoneNumber.trim(),
          'delivery_address': delivery.deliveryAddress.trim(),
          'city_area': delivery.cityArea.trim(),
          'delivery_instructions': instructions.isEmpty ? null : instructions,
          'payment_method': paymentMethod.code,
          'idempotency_key': idempotencyKey,
        },
      ).timeout(_requestTimeout);

      final parsed = _parseOrderMap(response);
      if (parsed == null || (parsed['id'] ?? '').toString().isEmpty) {
        throw const CheckoutException(
          'We received an unexpected response while creating your order. Please try again.',
        );
      }
      return OrderModel.fromJson(parsed);
    } on CheckoutException {
      rethrow;
    } catch (e) {
      if (_isNetworkOrTimeout(e)) {
        // Uncertain network outcome: verify whether the server already created
        // the order for this idempotency key before reporting failure.
        final recovered = await _tryRecoverOrder(idempotencyKey);
        if (recovered != null) {
          return recovered;
        }
        throw const CheckoutException(
          'Connection timed out or was interrupted. Please tap Place Order again safely — you will not be charged or duplicated.',
          isUncertainNetwork: true,
        );
      }
      throw _mapError(e);
    }
  }

  Future<OrderModel?> _tryRecoverOrder(String idempotencyKey) async {
    try {
      return await findOrderByIdempotencyKey(idempotencyKey)
          .timeout(const Duration(seconds: 6));
    } catch (_) {
      return null;
    }
  }

  @override
  Future<OrderModel?> findOrderByIdempotencyKey(String idempotencyKey) async {
    final user = _client.auth.currentUser;
    if (user == null) return null;

    final row = await _client
        .from('orders')
        .select(_orderSelectColumns)
        .eq('user_id', user.id)
        .eq('idempotency_key', idempotencyKey)
        .maybeSingle()
        .timeout(_requestTimeout);

    if (row == null) return null;
    return OrderModel.fromJson(row);
  }

  @override
  Future<List<OrderModel>> fetchMyOrders() async {
    _requireAuthenticatedUser();
    final user = _client.auth.currentUser!;

    try {
      final rows = await _client
          .from('orders')
          .select(_orderSelectColumns)
          .eq('user_id', user.id)
          .order('created_at', ascending: false)
          .timeout(_requestTimeout);

      return rows
          .map((row) => OrderModel.fromJson(row))
          .toList(growable: false);
    } catch (e) {
      if (_isNetworkOrTimeout(e)) {
        throw const CheckoutException(
          'No internet connection or the server is unreachable. Please try again.',
          isUncertainNetwork: true,
        );
      }
      throw _mapError(e);
    }
  }

  @override
  Future<OrderModel?> fetchOrderDetails(String orderId) async {
    _requireAuthenticatedUser();
    final user = _client.auth.currentUser!;

    try {
      final row = await _client
          .from('orders')
          .select(_orderSelectColumns)
          .eq('id', orderId)
          .eq('user_id', user.id)
          .maybeSingle()
          .timeout(_requestTimeout);

      if (row == null) return null;
      return OrderModel.fromJson(row);
    } catch (e) {
      if (_isNetworkOrTimeout(e)) {
        throw const CheckoutException(
          'No internet connection or the server is unreachable. Please try again.',
          isUncertainNetwork: true,
        );
      }
      throw _mapError(e);
    }
  }

  bool _isNetworkOrTimeout(Object e) =>
      isSocketException(e) ||
      e is TimeoutException ||
      e is AuthRetryableFetchException;

  Map<String, dynamic>? _parseOrderMap(dynamic value) {
    if (value is Map<String, dynamic>) return value;
    if (value is Map) return Map<String, dynamic>.from(value);
    return null;
  }

  CheckoutException _mapError(Object e) {
    if (e is AuthException) {
      return const CheckoutException(
        'Your session has expired. Please sign in again to place your order.',
        requiresSignIn: true,
      );
    }

    if (e is PostgrestException) {
      final msg = e.message;
      if (msg.contains('AUTH_REQUIRED') || e.code == '42501') {
        if (msg.contains('AUTH_REQUIRED')) {
          return const CheckoutException(
            'Your session has expired. Please sign in again to place your order.',
            requiresSignIn: true,
          );
        }
        return const CheckoutException(
          'You do not have permission to complete this order. Please sign in again.',
          requiresSignIn: true,
        );
      }
      if (msg.contains('EMPTY_CART')) {
        return const CheckoutException(
          'Your shopping cart is empty. Add fresh items before checking out.',
          shouldRefreshCart: true,
        );
      }
      if (msg.contains('OUT_OF_STOCK')) {
        return const CheckoutException(
          'One or more items in your cart no longer have enough stock. Please review your cart.',
          shouldRefreshCart: true,
        );
      }
      if (msg.contains('PRODUCT_NOT_FOUND') ||
          msg.contains('INVALID_PRODUCT_PRICE') ||
          msg.contains('INVALID_CART_QUANTITY')) {
        return const CheckoutException(
          'Product availability or pricing changed in your cart. Please review your cart and try again.',
          shouldRefreshCart: true,
        );
      }
      if (msg.contains('INVALID_PHONE')) {
        return const CheckoutException(
          'Please enter a valid phone number (7–15 digits).',
        );
      }
      if (msg.contains('INVALID_INPUT')) {
        return const CheckoutException(
          'Please complete all required delivery details.',
        );
      }
      if (msg.contains('INVALID_PAYMENT_METHOD')) {
        return const CheckoutException(
          'The selected payment method is not supported.',
        );
      }
      if (e.code == 'PGRST202') {
        return const CheckoutException(
          'Checkout functions are not installed on the server yet. Run SQL migration 004.',
        );
      }
      if (msg.isNotEmpty) {
        return CheckoutException(msg);
      }
    }

    return const CheckoutException(
      'Unable to place your order right now. Please try again.',
    );
  }
}
