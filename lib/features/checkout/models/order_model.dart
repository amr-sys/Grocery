/// Shared pricing and currency formatting rules matching server-side `place_order`.
class CheckoutPricing {
  CheckoutPricing._();

  /// Configurable flat delivery fee mirrored by `public.place_order` (`4.99`).
  static const double deliveryFee = 4.99;

  static double roundMoney(double value) =>
      (value * 100).roundToDouble() / 100.0;

  static double calculateDeliveryFee(double subtotal) =>
      subtotal > 0 ? deliveryFee : 0.0;

  static double calculateTotal(double subtotal) =>
      roundMoney(subtotal + calculateDeliveryFee(subtotal));

  static String formatCurrency(double amount) =>
      '\$${amount.toStringAsFixed(2)}';
}

/// Supported payment methods (extensible for future online payment gateways).
enum PaymentMethod {
  cashOnDelivery(
    code: 'cash_on_delivery',
    label: 'Cash on Delivery',
    description: 'Pay in cash when your fresh groceries arrive at your door.',
  );

  const PaymentMethod({
    required this.code,
    required this.label,
    required this.description,
  });

  final String code;
  final String label;
  final String description;

  static PaymentMethod fromCode(String? code) {
    for (final method in values) {
      if (method.code == code) return method;
    }
    return PaymentMethod.cashOnDelivery;
  }
}

/// Customer delivery details collected on the Checkout page.
class DeliveryDetails {
  const DeliveryDetails({
    required this.customerName,
    required this.phoneNumber,
    required this.deliveryAddress,
    required this.cityArea,
    this.deliveryInstructions,
  });

  final String customerName;
  final String phoneNumber;
  final String deliveryAddress;
  final String cityArea;
  final String? deliveryInstructions;
}

/// Historical snapshot of an ordered product stored in `public.order_items`.
class OrderItemModel {
  const OrderItemModel({
    required this.id,
    required this.orderId,
    this.productId,
    required this.productName,
    this.productImage,
    required this.unitPrice,
    required this.quantity,
    required this.itemTotal,
    this.createdAt,
  });

  final String id;
  final String orderId;
  final int? productId;
  final String productName;
  final String? productImage;
  final double unitPrice;
  final int quantity;
  final double itemTotal;
  final DateTime? createdAt;

  String get formattedUnitPrice => CheckoutPricing.formatCurrency(unitPrice);
  String get formattedItemTotal => CheckoutPricing.formatCurrency(itemTotal);

  factory OrderItemModel.fromJson(Map<String, dynamic> json) {
    return OrderItemModel(
      id: (json['id'] ?? '').toString(),
      orderId: (json['order_id'] ?? '').toString(),
      productId: _parseNullableInt(json['product_id']),
      productName: (json['product_name'] ?? 'Grocery Item').toString(),
      productImage: _cleanNullableString(json['product_image']),
      unitPrice: _parseDouble(json['unit_price']),
      quantity: _parseInt(json['quantity'], fallback: 1),
      itemTotal: _parseDouble(json['item_total']),
      createdAt: _parseDate(json['created_at']),
    );
  }

  static int? _parseNullableInt(dynamic value) {
    if (value == null) return null;
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse(value.toString());
  }

  static int _parseInt(dynamic value, {int fallback = 0}) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse(value?.toString() ?? '') ?? fallback;
  }

  static double _parseDouble(dynamic value) {
    if (value is double) return value;
    if (value is num) return value.toDouble();
    return double.tryParse(value?.toString() ?? '') ?? 0.0;
  }

  static DateTime? _parseDate(dynamic value) {
    if (value == null) return null;
    if (value is DateTime) return value;
    return DateTime.tryParse(value.toString());
  }

  static String? _cleanNullableString(dynamic value) {
    final text = value?.toString().trim() ?? '';
    return text.isEmpty ? null : text;
  }
}

/// Customer order stored in `public.orders` with associated `order_items`.
class OrderModel {
  const OrderModel({
    required this.id,
    required this.userId,
    required this.customerName,
    required this.phoneNumber,
    required this.deliveryAddress,
    required this.cityArea,
    this.deliveryInstructions,
    required this.subtotal,
    required this.deliveryFee,
    required this.totalAmount,
    required this.paymentMethod,
    required this.paymentStatus,
    required this.orderStatus,
    required this.idempotencyKey,
    required this.createdAt,
    this.updatedAt,
    this.items = const [],
  });

  final String id;
  final String userId;
  final String customerName;
  final String phoneNumber;
  final String deliveryAddress;
  final String cityArea;
  final String? deliveryInstructions;
  final double subtotal;
  final double deliveryFee;
  final double totalAmount;
  final String paymentMethod;
  final String paymentStatus;
  final String orderStatus;
  final String idempotencyKey;
  final DateTime createdAt;
  final DateTime? updatedAt;
  final List<OrderItemModel> items;

  String get formattedSubtotal => CheckoutPricing.formatCurrency(subtotal);
  String get formattedDeliveryFee => CheckoutPricing.formatCurrency(deliveryFee);
  String get formattedTotalAmount => CheckoutPricing.formatCurrency(totalAmount);

  String get displayPaymentMethod => PaymentMethod.fromCode(paymentMethod).label;

  String get displayOrderStatus => _formatStatus(orderStatus);

  String get displayPaymentStatus => _formatStatus(paymentStatus);

  int get totalUnits => items.fold<int>(0, (sum, item) => sum + item.quantity);

  factory OrderModel.fromJson(Map<String, dynamic> json) {
    final rawItems = json['order_items'];
    final parsedItems = <OrderItemModel>[];
    if (rawItems is List) {
      for (final entry in rawItems) {
        if (entry is Map<String, dynamic>) {
          parsedItems.add(OrderItemModel.fromJson(entry));
        } else if (entry is Map) {
          parsedItems.add(
            OrderItemModel.fromJson(Map<String, dynamic>.from(entry)),
          );
        }
      }
    }

    return OrderModel(
      id: (json['id'] ?? '').toString(),
      userId: (json['user_id'] ?? '').toString(),
      customerName: (json['customer_name'] ?? '').toString(),
      phoneNumber: (json['phone_number'] ?? '').toString(),
      deliveryAddress: (json['delivery_address'] ?? '').toString(),
      cityArea: (json['city_area'] ?? '').toString(),
      deliveryInstructions: OrderItemModel._cleanNullableString(
        json['delivery_instructions'],
      ),
      subtotal: OrderItemModel._parseDouble(json['subtotal']),
      deliveryFee: OrderItemModel._parseDouble(json['delivery_fee']),
      totalAmount: OrderItemModel._parseDouble(json['total_amount']),
      paymentMethod: (json['payment_method'] ?? 'cash_on_delivery').toString(),
      paymentStatus: (json['payment_status'] ?? 'unpaid').toString(),
      orderStatus: (json['order_status'] ?? 'pending').toString(),
      idempotencyKey: (json['idempotency_key'] ?? '').toString(),
      createdAt:
          OrderItemModel._parseDate(json['created_at']) ?? DateTime.now(),
      updatedAt: OrderItemModel._parseDate(json['updated_at']),
      items: List.unmodifiable(parsedItems),
    );
  }

  static String _formatStatus(String raw) {
    final parts = raw.trim().split('_').where((p) => p.isNotEmpty);
    if (parts.isEmpty) return 'Pending';
    return parts
        .map(
          (w) => w.length == 1
              ? w.toUpperCase()
              : '${w[0].toUpperCase()}${w.substring(1).toLowerCase()}',
        )
        .join(' ');
  }
}
