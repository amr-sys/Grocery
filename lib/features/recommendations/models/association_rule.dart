/// A frequent itemset discovered by Apriori with its transaction count & support.
class FrequentItemset {
  const FrequentItemset({
    required this.items,
    required this.supportCount,
    required this.support,
  });

  /// Sorted distinct product IDs in this itemset.
  final List<int> items;
  final int supportCount;
  final double support;
}

/// Discovered Apriori association rule: `antecedents -> consequent`.
class AssociationRule {
  const AssociationRule({
    required this.antecedents,
    required this.consequent,
    required this.supportCount,
    required this.support,
    required this.confidence,
    required this.lift,
  });

  /// Sorted product IDs on the left-hand side of the rule.
  final List<int> antecedents;

  /// Sorted product IDs on the right-hand side of the rule.
  final List<int> consequent;

  final int supportCount;
  final double support;
  final double confidence;
  final double lift;
}
