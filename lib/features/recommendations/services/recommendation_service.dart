import 'package:flutter/foundation.dart';

import '../../products/models/product.dart';
import '../models/recommendation_item.dart';

/// Outcome of a recommendation refresh operation.
class RecommendationRefreshResult {
  const RecommendationRefreshResult({
    required this.success,
    this.message,
    this.itemCount = 0,
  });

  final bool success;
  final String? message;
  final int itemCount;
}

/// Contract for account-specific dynamic Apriori recommendations and
/// new-user best-selling fallback.
abstract class RecommendationService extends ChangeNotifier {
  List<RecommendationItem> get recommendations;
  RecommendationSource get source;
  bool get isLoading;
  bool get isRefreshing;
  String? get error;
  String? get activeUserId;
  bool get isNewUser;

  /// Centralized refresh method used by login, account switching, order
  /// placement, and manual refresh from the Profile Panel.
  Future<RecommendationRefreshResult> refreshRecommendations({
    List<Product>? products,
    bool forceRefresh = true,
  });

  /// Loads recommendations for the active authenticated user, reusing session
  /// state unless [forceRefresh] is true or the authenticated session is stale.
  Future<void> loadRecommendations({
    List<Product>? products,
    bool forceRefresh = false,
  });

  /// Marks cached user purchase history and global rules stale (e.g. after order placement).
  void markNeedsRefresh();

  /// Clears all user-scoped recommendation state and cached rules on sign-out.
  void clearLocalState();
}

/// Single place to choose the recommendation service implementation. Set in `main()`.
class RecommendationServiceLocator {
  RecommendationServiceLocator._();
  static late RecommendationService instance;
}
