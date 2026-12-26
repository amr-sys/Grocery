import '../../products/models/product.dart';

/// Reserved item stored in `public.cart_items`, joined with `public."Products"`.
class CartItem {
  const CartItem({
    required this.id,
    required this.userId,
    required this.productId,
    required this.quantity,
    required this.product,
    this.createdAt,
  });

  final int id;
  final String userId;
  final int productId;
  final int quantity;
  final Product product;
  final DateTime? createdAt;

  double get subtotal => product.price * quantity;

  String get formattedSubtotal => '\$${subtotal.toStringAsFixed(2)}';

  CartItem copyWith({
    int? quantity,
    Product? product,
  }) {
    return CartItem(
      id: id,
      userId: userId,
      productId: productId,
      quantity: quantity ?? this.quantity,
      product: product ?? this.product,
      createdAt: createdAt,
    );
  }

  factory CartItem.fromJson(Map<String, dynamic> json) {
    final productId = _parseInt(json['product_id']);
    final rawProduct = json['Products'] ?? json['products'];
    final product = rawProduct is Map<String, dynamic>
        ? Product.fromJson(rawProduct)
        : rawProduct is Map
            ? Product.fromJson(Map<String, dynamic>.from(rawProduct))
            : Product(
                id: productId,
                name: 'Product #$productId',
                price: 0,
                category: 'groceries',
                quantity: 0,
              );

    return CartItem(
      id: _parseInt(json['id']),
      userId: (json['user_id'] ?? '').toString(),
      productId: productId,
      quantity: _parseInt(json['quantity'], fallback: 1),
      createdAt: _parseDate(json['created_at']),
      product: product,
    );
  }

  static int _parseInt(dynamic value, {int fallback = 0}) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse(value?.toString() ?? '') ?? fallback;
  }

  static DateTime? _parseDate(dynamic value) {
    if (value == null) return null;
    if (value is DateTime) return value;
    return DateTime.tryParse(value.toString());
  }
}
