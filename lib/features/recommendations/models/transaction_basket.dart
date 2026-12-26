/// Represents one customer's order basket as a set of distinct product IDs.
class TransactionBasket {
  TransactionBasket({
    required this.orderId,
    required Iterable<int> productIds,
  }) : productIds = Set<int>.unmodifiable(
          productIds.where((id) => id > 0),
        );

  final String orderId;
  final Set<int> productIds;
}

/// Aggregated global sales stats returned by `public.get_popular_products`.
class PopularProductStat {
  const PopularProductStat({
    required this.productId,
    required this.totalUnitsSold,
    required this.orderCount,
  });

  final int productId;
  final int totalUnitsSold;
  final int orderCount;

  factory PopularProductStat.fromJson(Map<String, dynamic> json) {
    return PopularProductStat(
      productId: _parseInt(json['product_id']),
      totalUnitsSold: _parseInt(json['total_units_sold']),
      orderCount: _parseInt(json['order_count']),
    );
  }

  static int _parseInt(dynamic value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse(value?.toString() ?? '') ?? 0;
  }
}
