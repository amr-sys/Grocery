import 'package:flutter_test/flutter_test.dart';
import 'package:luxe_grocery/features/products/models/product.dart';
import 'package:luxe_grocery/features/recommendations/config/recommendation_config.dart';
import 'package:luxe_grocery/features/recommendations/models/transaction_basket.dart';
import 'package:luxe_grocery/features/recommendations/services/apriori_engine.dart';

void main() {
  const coffeeId = 1;
  const milkId = 2;
  const sugarId = 3;
  const breadId = 4;
  const cheeseId = 5;
  const teaId = 6;

  final catalog = <int, Product>{
    coffeeId: const Product(
      id: coffeeId,
      name: 'Coffee',
      price: 7.99,
      category: 'beverages',
      quantity: 10,
    ),
    milkId: const Product(
      id: milkId,
      name: 'Milk',
      price: 3.49,
      category: 'dairy',
      quantity: 15,
    ),
    sugarId: const Product(
      id: sugarId,
      name: 'Sugar',
      price: 2.29,
      category: 'pantry',
      quantity: 20,
    ),
    breadId: const Product(
      id: breadId,
      name: 'Bread',
      price: 2.99,
      category: 'bakery',
      quantity: 8,
    ),
    cheeseId: const Product(
      id: cheeseId,
      name: 'Cheese',
      price: 5.49,
      category: 'dairy',
      quantity: 0, // out of stock
    ),
    teaId: const Product(
      id: teaId,
      name: 'Green Tea',
      price: 4.50,
      category: 'beverages',
      quantity: 12,
    ),
  };

  group('AprioriEngine synthetic basket tests', () {
    // Prompt Section 9 baskets:
    // Basket 1: Coffee, Milk, Sugar
    // Basket 2: Coffee, Milk
    // Basket 3: Coffee, Sugar
    // Basket 4: Milk, Sugar
    // Basket 5: Coffee, Milk, Sugar
    final fiveBaskets = <TransactionBasket>[
      TransactionBasket(orderId: 'o1', productIds: [coffeeId, milkId, sugarId]),
      TransactionBasket(orderId: 'o2', productIds: [coffeeId, milkId]),
      TransactionBasket(orderId: 'o3', productIds: [coffeeId, sugarId]),
      TransactionBasket(orderId: 'o4', productIds: [milkId, sugarId]),
      TransactionBasket(
        orderId: 'o5',
        // Duplicate productId inside same order must be deduplicated
        productIds: [coffeeId, milkId, sugarId, coffeeId],
      ),
    ];

    test('deduplicates product IDs within each basket and mines L1, L2, L3', () {
      const engine = AprioriEngine(
        config: RecommendationConfig(
          minSupport: 0.40,
          minConfidence: 0.50,
          minLift: 0.80,
        ),
      );
      final tx = engine.prepareTransactions(fiveBaskets);
      expect(tx.length, 5);
      expect(tx[4], [coffeeId, milkId, sugarId]);

      final mined = engine.mineFrequentItemsets(tx);
      expect(mined.totalTransactions, 5);

      // L1: Coffee=4, Milk=4, Sugar=4 (0.80 each)
      // L2: {Coffee,Milk}=3 (0.60), {Coffee,Sugar}=3 (0.60), {Milk,Sugar}=3 (0.60)
      // L3: {Coffee,Milk,Sugar}=2 (0.40)
      expect(mined.supportCountsByKey['1'], 4);
      expect(mined.supportCountsByKey['2'], 4);
      expect(mined.supportCountsByKey['3'], 4);
      expect(mined.supportCountsByKey['1,2'], 3);
      expect(mined.supportCountsByKey['1,3'], 3);
      expect(mined.supportCountsByKey['2,3'], 3);
      expect(mined.supportCountsByKey['1,2,3'], 2);
      expect(mined.frequentItemsets.length, 7);
    });

    test('computes exact Support, Confidence, and Lift', () {
      const engine = AprioriEngine(
        config: RecommendationConfig(
          minSupport: 0.40,
          minConfidence: 0.50,
          minLift: 0.80,
        ),
      );
      final tx = engine.prepareTransactions(fiveBaskets);
      final rules = engine.generateAssociationRules(tx);

      // Rule: {Coffee} -> {Milk}
      // support = 3/5 = 0.60, confidence = 3/4 = 0.75, lift = 0.75 / 0.80 = 0.9375
      final coffeeToMilk = rules.firstWhere(
        (r) =>
            r.antecedents.length == 1 &&
            r.antecedents.first == coffeeId &&
            r.consequent.length == 1 &&
            r.consequent.first == milkId,
      );
      expect(coffeeToMilk.support, closeTo(0.60, 1e-6));
      expect(coffeeToMilk.confidence, closeTo(0.75, 1e-6));
      expect(coffeeToMilk.lift, closeTo(0.9375, 1e-6));

      // Rule: {Coffee, Milk} -> {Sugar}
      // support = 2/5 = 0.40, confidence = 2/3 = 0.6667, lift = (2/3) / 0.80 = 0.8333
      final coffeeMilkToSugar = rules.firstWhere(
        (r) =>
            r.antecedents.length == 2 &&
            r.antecedents.contains(coffeeId) &&
            r.antecedents.contains(milkId) &&
            r.consequent.single == sugarId,
      );
      expect(coffeeMilkToSugar.support, closeTo(0.40, 1e-6));
      expect(coffeeMilkToSugar.confidence, closeTo(2 / 3, 1e-6));
      expect(coffeeMilkToSugar.lift, closeTo((2 / 3) / 0.8, 1e-6));
    });

    test('default minLift (>= 1.0) filters weak rules and surfaces strong lift > 1.0 rules', () {
      // Strong association dataset:
      // {Coffee, Milk} appear together in 3 orders; {Bread, Tea} in 3 orders; {Coffee, Bread} in 0.
      final strongBaskets = <TransactionBasket>[
        TransactionBasket(orderId: 's1', productIds: [coffeeId, milkId]),
        TransactionBasket(orderId: 's2', productIds: [coffeeId, milkId]),
        TransactionBasket(orderId: 's3', productIds: [coffeeId, milkId]),
        TransactionBasket(orderId: 's4', productIds: [breadId, teaId]),
        TransactionBasket(orderId: 's5', productIds: [breadId, teaId]),
        TransactionBasket(orderId: 's6', productIds: [breadId, teaId]),
      ];

      const engine = AprioriEngine();
      final tx = engine.prepareTransactions(strongBaskets);
      final rules = engine.generateAssociationRules(tx);

      // P(Coffee)=0.5, P(Milk)=0.5, P(Coffee,Milk)=0.5 -> Conf=1.0, Lift=2.0
      final coffeeToMilk = rules.firstWhere(
        (r) => r.antecedents.single == coffeeId && r.consequent.single == milkId,
      );
      expect(coffeeToMilk.support, closeTo(0.50, 1e-6));
      expect(coffeeToMilk.confidence, closeTo(1.0, 1e-6));
      expect(coffeeToMilk.lift, closeTo(2.0, 1e-6));

      // User purchased Coffee -> recommends Milk, excludes Coffee
      final recs = engine.recommendForUser(
        rules: rules,
        purchasedProductIds: {coffeeId},
        cartProductIds: {},
        catalogById: catalog,
      );
      expect(recs.map((r) => r.product.id).toList(), [milkId]);
    });

    test('deduplicates candidates, retains valid purchased/cart consumables, prioritizes novel items, and excludes out-of-stock', () {
      final baskets = <TransactionBasket>[
        TransactionBasket(orderId: 'b1', productIds: [coffeeId, milkId, sugarId, cheeseId]),
        TransactionBasket(orderId: 'b2', productIds: [coffeeId, milkId, sugarId, cheeseId]),
        TransactionBasket(orderId: 'b3', productIds: [coffeeId, milkId, cheeseId]),
        TransactionBasket(orderId: 'b4', productIds: [breadId, teaId]),
        TransactionBasket(orderId: 'b5', productIds: [breadId, teaId]),
        TransactionBasket(orderId: 'b6', productIds: [breadId, teaId]),
      ];

      const engine = AprioriEngine();
      final tx = engine.prepareTransactions(baskets);
      final rules = engine.generateAssociationRules(tx);

      // User already bought Coffee and has Milk in cart ->
      // Cheese (id 5) is out of stock (quantity 0) -> excluded
      // Coffee & Milk remain valid repeatable grocery recommendations
      // Sugar (unpurchased & uncarted) is also recommended and deduplicated
      final recs = engine.recommendForUser(
        rules: rules,
        purchasedProductIds: {coffeeId},
        cartProductIds: {milkId},
        catalogById: catalog,
      );

      expect(recs.map((r) => r.product.id).toSet(), {coffeeId, milkId, sugarId});
      expect(recs.length, 3);
    });

    test('live FreshCart 6-basket pattern recommends consumable groceries even when previously purchased', () {
      final liveCatalog = <int, Product>{
        1: const Product(id: 1, name: 'Apple', price: 2.5, category: 'fruits', quantity: 118),
        2: const Product(id: 2, name: 'Beef Steak', price: 14.0, category: 'meat', quantity: 146),
        4: const Product(id: 4, name: 'Bread', price: 3.0, category: 'bakery', quantity: 50),
        5: const Product(id: 5, name: 'Cooking Oil', price: 6.5, category: 'pantry', quantity: 126),
        9: const Product(id: 9, name: 'Milk', price: 3.5, category: 'dairy', quantity: 40),
        20: const Product(id: 20, name: 'Tea', price: 4.0, category: 'beverages', quantity: 30),
        22: const Product(id: 22, name: 'Juice', price: 4.5, category: 'beverages', quantity: 25),
      };

      final baskets = <TransactionBasket>[
        TransactionBasket(orderId: 'o1', productIds: [4, 9]),
        TransactionBasket(orderId: 'o2', productIds: [20, 22]),
        TransactionBasket(orderId: 'o3', productIds: [2, 5]),
        TransactionBasket(orderId: 'o4', productIds: [2, 5]),
        TransactionBasket(orderId: 'o5', productIds: [1, 2, 5]),
        TransactionBasket(orderId: 'o6', productIds: [1, 2, 5]),
      ];

      const engine = AprioriEngine();
      final tx = engine.prepareTransactions(baskets);
      final rules = engine.generateAssociationRules(tx);
      expect(rules.length, 12);

      // Account 1 purchased {1, 2, 4, 5, 9, 20, 22}; Account 2 purchased {1, 2, 5}
      final recsUser1 = engine.recommendForUserWithDiagnostics(
        rules: rules,
        purchasedProductIds: {1, 2, 4, 5, 9, 20, 22},
        cartProductIds: const {},
        catalogById: liveCatalog,
      );
      final recsUser2 = engine.recommendForUserWithDiagnostics(
        rules: rules,
        purchasedProductIds: {1, 2, 5},
        cartProductIds: const {},
        catalogById: liveCatalog,
      );

      expect(recsUser1.recommendations.map((r) => r.product.id).toSet(), {1, 2, 5});
      expect(recsUser2.recommendations.map((r) => r.product.id).toSet(), {1, 2, 5});
      expect(recsUser1.matchingRuleCount, 12);
    });

    test('handles empty transactions and insufficient transaction counts gracefully', () {
      const engine = AprioriEngine();
      expect(engine.generateAssociationRules(const []), isEmpty);

      final singleBasket = engine.prepareTransactions([
        TransactionBasket(orderId: 'only-one', productIds: [coffeeId, milkId]),
      ]);
      expect(engine.generateAssociationRules(singleBasket), isEmpty);
    });

    test('buildPopularFallback ranks by totalUnitsSold and excludes out-of-stock & cart items', () {
      const engine = AprioriEngine(
        config: RecommendationConfig(maxRecommendations: 2),
      );
      final stats = [
        const PopularProductStat(productId: cheeseId, totalUnitsSold: 50, orderCount: 10), // stock 0
        const PopularProductStat(productId: coffeeId, totalUnitsSold: 25, orderCount: 8),  // in cart
        const PopularProductStat(productId: sugarId, totalUnitsSold: 18, orderCount: 6),
        const PopularProductStat(productId: milkId, totalUnitsSold: 12, orderCount: 5),
        const PopularProductStat(productId: breadId, totalUnitsSold: 9, orderCount: 4),
      ];

      final fallback = engine.buildPopularFallback(
        stats: stats,
        catalogById: catalog,
        excludedProductIds: {coffeeId},
      );

      expect(fallback.map((r) => r.product.id).toList(), [sugarId, milkId]);
      expect(fallback.every((r) => r.isBestSellerFallback), isTrue);
    });
  });
}
