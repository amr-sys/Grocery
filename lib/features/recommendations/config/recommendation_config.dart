/// Central configuration for Apriori association rule mining and fallback sizing.
class RecommendationConfig {
  const RecommendationConfig({
    this.minSupport = 0.20,
    this.minConfidence = 0.50,
    this.minLift = 1.0,
    this.maxRecommendations = 10,
    this.minTransactionsForMining = 2,
    this.maxGlobalOrdersToAnalyze = 1000,
    this.maxItemsetSize,
  })  : assert(minSupport > 0 && minSupport <= 1.0),
        assert(minConfidence > 0 && minConfidence <= 1.0),
        assert(minLift >= 0),
        assert(maxRecommendations > 0),
        assert(minTransactionsForMining >= 1),
        assert(maxGlobalOrdersToAnalyze >= 1);

  /// Minimum fraction of historical transactions containing an itemset (20%).
  final double minSupport;

  /// Minimum conditional probability P(consequent | antecedent) (50%).
  final double minConfidence;

  /// Minimum lift = confidence / P(consequent) (>= 1.0 avoids weak rules).
  final double minLift;

  /// Maximum number of recommended products returned to the UI.
  final int maxRecommendations;

  /// Minimum number of non-empty baskets required before mining rules.
  final int minTransactionsForMining;

  /// Maximum number of recent eligible orders requested from the RPC.
  final int maxGlobalOrdersToAnalyze;

  /// Optional upper bound on frequent itemset cardinality (null = unbounded).
  final int? maxItemsetSize;

  static const RecommendationConfig defaults = RecommendationConfig();
}
