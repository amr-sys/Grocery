import '../../products/models/product.dart';
import '../config/recommendation_config.dart';
import '../models/association_rule.dart';
import '../models/recommendation_item.dart';
import '../models/transaction_basket.dart';

/// Pure Dart Apriori market-basket miner & rule-based recommendation scorer.
class AprioriEngine {
  const AprioriEngine({
    this.config = RecommendationConfig.defaults,
  });

  final RecommendationConfig config;

  /// Converts raw order baskets into sorted, deduplicated product-ID lists.
  /// Empty baskets are excluded.
  List<List<int>> prepareTransactions(List<TransactionBasket> baskets) {
    final transactions = <List<int>>[];
    for (final basket in baskets) {
      if (basket.productIds.isEmpty) continue;
      final sorted = basket.productIds.toList()..sort();
      transactions.add(List<int>.unmodifiable(sorted));
    }
    return transactions;
  }

  /// Runs iterative Apriori frequent itemset generation with candidate pruning.
  AprioriMiningResult mineFrequentItemsets(List<List<int>> transactions) {
    final total = transactions.length;
    if (total < config.minTransactionsForMining) {
      return const AprioriMiningResult(
        totalTransactions: 0,
        frequentItemsets: [],
        supportCountsByKey: {},
      );
    }

    final basketSets = transactions.map((t) => t.toSet()).toList(growable: false);
    final supportCountsByKey = <String, int>{};
    final allFrequent = <FrequentItemset>[];

    // 1. Frequent 1-itemsets (L1)
    final itemCounts = <int, int>{};
    for (final basket in basketSets) {
      for (final pid in basket) {
        itemCounts[pid] = (itemCounts[pid] ?? 0) + 1;
      }
    }

    final sortedSingletons = itemCounts.keys.toList()..sort();
    var currentLevel = <List<int>>[];
    for (final pid in sortedSingletons) {
      final count = itemCounts[pid]!;
      final support = count / total;
      if (support + 1e-12 >= config.minSupport) {
        final itemset = <int>[pid];
        currentLevel.add(itemset);
        supportCountsByKey[_keyOf(itemset)] = count;
        allFrequent.add(
          FrequentItemset(
            items: List<int>.unmodifiable(itemset),
            supportCount: count,
            support: support,
          ),
        );
      }
    }

    // 2. Iteratively generate & prune candidate k-itemsets (L2, L3, ...)
    var k = 2;
    while (currentLevel.isNotEmpty) {
      if (config.maxItemsetSize != null && k > config.maxItemsetSize!) {
        break;
      }

      final previousLevelKeys = currentLevel.map(_keyOf).toSet();
      final candidates = _generateCandidates(currentLevel, previousLevelKeys);
      if (candidates.isEmpty) break;

      final nextLevel = <List<int>>[];
      for (final candidate in candidates) {
        var count = 0;
        for (final basket in basketSets) {
          if (_containsAll(basket, candidate)) {
            count++;
          }
        }
        final support = count / total;
        if (support + 1e-12 >= config.minSupport) {
          nextLevel.add(candidate);
          supportCountsByKey[_keyOf(candidate)] = count;
          allFrequent.add(
            FrequentItemset(
              items: List<int>.unmodifiable(candidate),
              supportCount: count,
              support: support,
            ),
          );
        }
      }

      currentLevel = nextLevel;
      k++;
    }

    return AprioriMiningResult(
      totalTransactions: total,
      frequentItemsets: List<FrequentItemset>.unmodifiable(allFrequent),
      supportCountsByKey: Map<String, int>.unmodifiable(supportCountsByKey),
    );
  }

  /// Generates Apriori association rules (`antecedents -> consequent`) meeting
  /// [RecommendationConfig.minSupport], [minConfidence], and [minLift].
  List<AssociationRule> generateAssociationRules(List<List<int>> transactions) {
    final mined = mineFrequentItemsets(transactions);
    return generateAssociationRulesFromMined(mined);
  }

  /// Generates Apriori association rules from an existing [AprioriMiningResult].
  List<AssociationRule> generateAssociationRulesFromMined(
    AprioriMiningResult mined,
  ) {
    if (mined.totalTransactions < config.minTransactionsForMining) {
      return const [];
    }

    final total = mined.totalTransactions;
    final counts = mined.supportCountsByKey;
    final rules = <AssociationRule>[];

    for (final itemset in mined.frequentItemsets) {
      if (itemset.items.length < 2 || itemset.items.length > 30) continue;

      final items = itemset.items;
      final itemsetCount = itemset.supportCount;
      final support = itemsetCount / total;
      if (support + 1e-12 < config.minSupport) continue;

      // Enumerate all non-empty proper subsets A of `items`, with consequent B = items \ A.
      final subsetCount = (1 << items.length) - 1;
      for (var mask = 1; mask < subsetCount; mask++) {
        final antecedent = <int>[];
        final consequent = <int>[];
        for (var i = 0; i < items.length; i++) {
          if ((mask & (1 << i)) != 0) {
            antecedent.add(items[i]);
          } else {
            consequent.add(items[i]);
          }
        }

        final antecedentCount = counts[_keyOf(antecedent)];
        final consequentCount = counts[_keyOf(consequent)];
        if (antecedentCount == null ||
            antecedentCount == 0 ||
            consequentCount == null ||
            consequentCount == 0) {
          continue;
        }

        final confidence = itemsetCount / antecedentCount;
        final consequentSupport = consequentCount / total;
        final lift = confidence / consequentSupport;

        if (confidence + 1e-12 >= config.minConfidence &&
            lift + 1e-12 >= config.minLift) {
          rules.add(
            AssociationRule(
              antecedents: List<int>.unmodifiable(antecedent),
              consequent: List<int>.unmodifiable(consequent),
              supportCount: itemsetCount,
              support: support,
              confidence: confidence,
              lift: lift,
            ),
          );
        }
      }
    }

    rules.sort((a, b) {
      final confCmp = b.confidence.compareTo(a.confidence);
      if (confCmp != 0) return confCmp;
      final liftCmp = b.lift.compareTo(a.lift);
      if (liftCmp != 0) return liftCmp;
      final supCmp = b.support.compareTo(a.support);
      if (supCmp != 0) return supCmp;
      return _keyOf(a.consequent).compareTo(_keyOf(b.consequent));
    });

    return List<AssociationRule>.unmodifiable(rules);
  }

  /// Generates ranked, deduplicated product recommendations for a user based on
  /// their historical purchases and current cart contents.
  ///
  /// Because groceries are repeatable consumables, products in
  /// [purchasedProductIds] or [cartProductIds] remain eligible when supported by
  /// valid association rules; only deleted, unavailable, or out-of-stock
  /// products (`quantity <= 0`) are excluded.
  List<RecommendationItem> recommendForUser({
    required List<AssociationRule> rules,
    required Set<int> purchasedProductIds,
    required Set<int> cartProductIds,
    required Map<int, Product> catalogById,
  }) {
    return recommendForUserWithDiagnostics(
      rules: rules,
      purchasedProductIds: purchasedProductIds,
      cartProductIds: cartProductIds,
      catalogById: catalogById,
    ).recommendations;
  }

  /// Same as [recommendForUser], returning diagnostic counts for inspection.
  AprioriRecommendationOutput recommendForUserWithDiagnostics({
    required List<AssociationRule> rules,
    required Set<int> purchasedProductIds,
    required Set<int> cartProductIds,
    required Map<int, Product> catalogById,
  }) {
    final inputItems = <int>{...purchasedProductIds, ...cartProductIds};
    if (inputItems.isEmpty || rules.isEmpty) {
      return const AprioriRecommendationOutput(
        recommendations: [],
        matchingRuleCount: 0,
        candidateCount: 0,
      );
    }

    final accumulators = <int, _CandidateAccumulator>{};
    final candidateIds = <int>{};
    var matchingRuleCount = 0;

    for (final rule in rules) {
      if (!rule.antecedents.every(inputItems.contains)) continue;
      matchingRuleCount++;

      final touchesCart = rule.antecedents.any(cartProductIds.contains);
      // Slightly prioritize associations grounded in what the user is actively
      // buying right now while still ranking primarily by confidence & lift.
      final baseWeight = rule.confidence * rule.lift * (touchesCart ? 1.15 : 1.0);

      for (final targetId in rule.consequent) {
        candidateIds.add(targetId);
        final product = catalogById[targetId];
        if (product == null || !product.inStock) continue;

        final isNovelDiscovery = !purchasedProductIds.contains(targetId) &&
            !cartProductIds.contains(targetId);
        final ruleWeight = baseWeight * (isNovelDiscovery ? 1.15 : 1.0);

        final acc = accumulators.putIfAbsent(
          targetId,
          () => _CandidateAccumulator(product),
        );
        acc.addMatch(rule: rule, weight: ruleWeight);
      }
    }

    if (accumulators.isEmpty) {
      return AprioriRecommendationOutput(
        recommendations: const [],
        matchingRuleCount: matchingRuleCount,
        candidateCount: candidateIds.length,
      );
    }

    final ranked = accumulators.values
        .map((acc) => acc.toRecommendationItem())
        .toList(growable: false)
      ..sort((a, b) {
        final scoreCmp = b.score.compareTo(a.score);
        if (scoreCmp != 0) return scoreCmp;
        final confCmp = b.maxConfidence.compareTo(a.maxConfidence);
        if (confCmp != 0) return confCmp;
        final liftCmp = b.maxLift.compareTo(a.maxLift);
        if (liftCmp != 0) return liftCmp;
        return a.product.id.compareTo(b.product.id);
      });

    return AprioriRecommendationOutput(
      recommendations: ranked.take(config.maxRecommendations).toList(growable: false),
      matchingRuleCount: matchingRuleCount,
      candidateCount: candidateIds.length,
    );
  }

  /// Maps global best-selling product stats to available in-stock products
  /// for new users who have no eligible purchase history.
  List<RecommendationItem> buildPopularFallback({
    required List<PopularProductStat> stats,
    required Map<int, Product> catalogById,
    Set<int> excludedProductIds = const <int>{},
  }) {
    if (stats.isEmpty || catalogById.isEmpty) return const [];

    final seen = <int>{};
    final items = <RecommendationItem>[];

    final sortedStats = stats.toList()
      ..sort((a, b) {
        final unitsCmp = b.totalUnitsSold.compareTo(a.totalUnitsSold);
        if (unitsCmp != 0) return unitsCmp;
        final ordersCmp = b.orderCount.compareTo(a.orderCount);
        if (ordersCmp != 0) return ordersCmp;
        return a.productId.compareTo(b.productId);
      });

    for (final stat in sortedStats) {
      if (stat.totalUnitsSold <= 0) continue;
      if (excludedProductIds.contains(stat.productId)) continue;
      if (!seen.add(stat.productId)) continue;

      final product = catalogById[stat.productId];
      if (product == null || !product.inStock) continue;

      items.add(
        RecommendationItem(
          product: product,
          score: stat.totalUnitsSold.toDouble(),
          totalUnitsSold: stat.totalUnitsSold,
          isBestSellerFallback: true,
        ),
      );

      if (items.length >= config.maxRecommendations) break;
    }

    return List<RecommendationItem>.unmodifiable(items);
  }

  /// F_{k-1} x F_{k-1} join followed by Apriori downward-closure pruning.
  List<List<int>> _generateCandidates(
    List<List<int>> frequentPrev,
    Set<String> frequentPrevKeys,
  ) {
    final candidates = <List<int>>[];
    final seenCandidateKeys = <String>{};
    final kMinus1 = frequentPrev.first.length;

    for (var i = 0; i < frequentPrev.length; i++) {
      for (var j = i + 1; j < frequentPrev.length; j++) {
        final a = frequentPrev[i];
        final b = frequentPrev[j];

        var prefixMatches = true;
        for (var p = 0; p < kMinus1 - 1; p++) {
          if (a[p] != b[p]) {
            prefixMatches = false;
            break;
          }
        }
        if (!prefixMatches) continue;
        if (a.last == b.last) continue;

        final joined = <int>[
          ...a.sublist(0, kMinus1 - 1),
          a.last < b.last ? a.last : b.last,
          a.last < b.last ? b.last : a.last,
        ];

        final joinedKey = _keyOf(joined);
        if (seenCandidateKeys.contains(joinedKey)) continue;

        if (_hasAllFrequentSubsets(joined, frequentPrevKeys)) {
          seenCandidateKeys.add(joinedKey);
          candidates.add(joined);
        }
      }
    }

    return candidates;
  }

  /// Checks the Apriori property: every (k-1)-subset of `candidate` must be frequent.
  bool _hasAllFrequentSubsets(
    List<int> candidate,
    Set<String> frequentPrevKeys,
  ) {
    for (var skip = 0; skip < candidate.length; skip++) {
      final subset = <int>[
        for (var idx = 0; idx < candidate.length; idx++)
          if (idx != skip) candidate[idx],
      ];
      if (!frequentPrevKeys.contains(_keyOf(subset))) {
        return false;
      }
    }
    return true;
  }

  bool _containsAll(Set<int> basket, List<int> candidate) {
    for (final id in candidate) {
      if (!basket.contains(id)) return false;
    }
    return true;
  }

  String _keyOf(List<int> sortedItems) => sortedItems.join(',');
}

class AprioriMiningResult {
  const AprioriMiningResult({
    required this.totalTransactions,
    required this.frequentItemsets,
    required this.supportCountsByKey,
  });

  final int totalTransactions;
  final List<FrequentItemset> frequentItemsets;
  final Map<String, int> supportCountsByKey;
}

class AprioriRecommendationOutput {
  const AprioriRecommendationOutput({
    required this.recommendations,
    required this.matchingRuleCount,
    required this.candidateCount,
  });

  final List<RecommendationItem> recommendations;
  final int matchingRuleCount;
  final int candidateCount;
}

class _CandidateAccumulator {
  _CandidateAccumulator(this.product);

  final Product product;
  double _bestWeight = 0.0;
  double _sumWeight = 0.0;
  double _maxConfidence = 0.0;
  double _maxLift = 0.0;
  double _maxSupport = 0.0;
  int _matchCount = 0;

  void addMatch({required AssociationRule rule, required double weight}) {
    _matchCount++;
    _sumWeight += weight;
    if (weight > _bestWeight) _bestWeight = weight;
    if (rule.confidence > _maxConfidence) _maxConfidence = rule.confidence;
    if (rule.lift > _maxLift) _maxLift = rule.lift;
    if (rule.support > _maxSupport) _maxSupport = rule.support;
  }

  RecommendationItem toRecommendationItem() {
    // Combine strongest matching rule with a small bonus for multi-rule consensus.
    final aggregatedScore = _bestWeight + (_sumWeight - _bestWeight) * 0.25;
    return RecommendationItem(
      product: product,
      score: aggregatedScore,
      maxConfidence: _maxConfidence,
      maxLift: _maxLift,
      maxSupport: _maxSupport,
      matchingRuleCount: _matchCount,
    );
  }
}
