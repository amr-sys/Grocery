/// Grocery product stored in `public."Products"`.
class Product {
  const Product({
    required this.id,
    required this.name,
    required this.price,
    required this.category,
    this.imageUrl,
    required this.quantity,
    this.createdAt,
  });

  final int id;
  final String name;
  final double price;
  final String category;
  final String? imageUrl;
  final int quantity;
  final DateTime? createdAt;

  bool get inStock => quantity > 0;

  String get formattedPrice => '\$${price.toStringAsFixed(2)}';

  Product copyWith({int? quantity}) {
    return Product(
      id: id,
      name: name,
      price: price,
      category: category,
      imageUrl: imageUrl,
      quantity: quantity ?? this.quantity,
      createdAt: createdAt,
    );
  }

  String get displayCategory {
    if (category.trim().isEmpty) return 'Groceries';
    final normalized = category.replaceAll(':', ' · ');
    return normalized
        .split(' ')
        .where((w) => w.isNotEmpty)
        .map((w) => w.length == 1
            ? w.toUpperCase()
            : '${w[0].toUpperCase()}${w.substring(1)}')
        .join(' ');
  }

  factory Product.fromJson(Map<String, dynamic> json) {
    return Product(
      id: _parseInt(json['id']),
      createdAt: _parseDate(json['created_at']),
      name: (json['Product_Name'] ?? 'Unnamed Product').toString(),
      price: _parseDouble(json['Price']),
      category: (json['Category'] ?? 'uncategorized').toString(),
      imageUrl: _cleanNullableString(json['Image_URL']),
      quantity: _parseInt(json['Quantity']),
    );
  }

  static int _parseInt(dynamic value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse(value?.toString() ?? '') ?? 0;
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
