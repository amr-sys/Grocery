import '../../products/models/product.dart';

/// How the recommendation list for the current user was produced.
enum RecommendationSource {
  /// Personalized recommendations derived from the user's purchase history
  /// and Market Basket Analysis association rules.
  associationRules,

  /// Recommendations derived from items currently in the shopping cart.
  cartAssociation,

  /// Global best-selling products fallback for users with no purchase history.
  popularFallback,

  /// No recommendations available (e.g., no matching rules or no sales data).
  none,
}

/// Ranked product recommendation ready for display on the Home Page.
class RecommendationItem {
  const RecommendationItem({
    required this.product,
    required this.score,
    this.maxConfidence = 0.0,
    this.maxLift = 0.0,
    this.maxSupport = 0.0,
    this.matchingRuleCount = 0,
    this.totalUnitsSold = 0,
    this.isBestSellerFallback = false,
    this.reason,
  });

  final Product product;
  final double score;
  final double maxConfidence;
  final double maxLift;
  final double maxSupport;
  final int matchingRuleCount;
  final int totalUnitsSold;
  final bool isBestSellerFallback;
  final String? reason;
}
