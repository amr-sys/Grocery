import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../app/app_colors.dart';
import '../../../core/constants/app_spacing.dart';
import '../../cart/services/cart_service.dart';
import '../../home/widgets/product_card.dart';
import '../../products/models/product.dart';
import '../models/recommendation_item.dart';
import '../services/recommendation_service.dart';

/// Home Page "Recommended for You" section reusing the existing [ProductCard].
class RecommendationSection extends StatelessWidget {
  const RecommendationSection({
    super.key,
    required this.recommendationService,
    required this.cartService,
    required this.onAddToCart,
    required this.onRetry,
    this.isParentLoading = false,
  });

  final RecommendationService recommendationService;
  final CartService cartService;
  final ValueChanged<Product> onAddToCart;
  final VoidCallback onRetry;
  final bool isParentLoading;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([recommendationService, cartService]),
      builder: (context, _) {
        final items = recommendationService.recommendations;
        final isLoading =
            recommendationService.isLoading || (isParentLoading && items.isEmpty);
        final error = recommendationService.error;
        final source = recommendationService.source;
        final isNewUser = recommendationService.isNewUser;

        final subtitle = switch (source) {
          RecommendationSource.associationRules =>
            'Based on your purchases and basket',
          RecommendationSource.cartAssociation =>
            'Frequently bought with items in your cart',
          RecommendationSource.popularFallback => isNewUser
              ? 'Best-selling groceries to get you started'
              : 'Popular groceries from store best sellers',
          RecommendationSource.none => isLoading
              ? 'Analyzing purchase associations...'
              : 'Personalized picks from store purchase patterns',
        };

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Recommended for You',
                        style: GoogleFonts.poppins(
                          fontSize: 17,
                          fontWeight: FontWeight.w600,
                          color: AppColors.forestGreen,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        style: GoogleFonts.inter(
                          fontSize: 12.5,
                          color: AppColors.mutedGray,
                        ),
                      ),
                    ],
                  ),
                ),
                if (source != RecommendationSource.none)
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: AppColors.lightSage,
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(
                      source == RecommendationSource.popularFallback
                          ? 'Top Picks'
                          : 'For You',
                      style: GoogleFonts.inter(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: AppColors.forestGreen,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            if (isLoading && items.isEmpty)
              const _RecommendationStatusCard(
                icon: null,
                title: 'Loading recommendations...',
                message: 'Finding groceries tailored to your account.',
              )
            else if (error != null && items.isEmpty)
              _RecommendationStatusCard(
                icon: Icons.cloud_off_rounded,
                title: 'Recommendations unavailable',
                message: error,
                actionLabel: 'Try Again',
                onAction: onRetry,
              )
            else if (items.isEmpty)
              const _RecommendationStatusCard(
                icon: Icons.auto_awesome_outlined,
                title: 'No recommendations available',
                message:
                    'No eligible recommendations or store best sellers are available right now.',
              )
            else
              SizedBox(
                height: 258,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: items.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 12),
                  itemBuilder: (context, index) {
                    final raw = items[index].product;
                    final liveProduct = raw.copyWith(
                      quantity:
                          cartService.latestStockFor(raw.id) ?? raw.quantity,
                    );
                    return SizedBox(
                      width: 168,
                      child: ProductCard(
                        product: liveProduct,
                        isAdding: cartService.isProductBusy(liveProduct.id),
                        cartQuantity:
                            cartService.reservedQuantityFor(liveProduct.id),
                        onAddToCart: () => onAddToCart(liveProduct),
                      ),
                    );
                  },
                ),
              ),
          ],
        );
      },
    );
  }
}

class _RecommendationStatusCard extends StatelessWidget {
  const _RecommendationStatusCard({
    required this.icon,
    required this.title,
    required this.message,
    this.actionLabel,
    this.onAction,
  });

  final IconData? icon;
  final String title;
  final String message;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: AppColors.pureWhite,
        borderRadius: BorderRadius.circular(AppSpacing.cardRadius - 4),
        border: Border.all(color: AppColors.borderGray),
      ),
      child: Row(
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: const BoxDecoration(
              color: AppColors.lightSage,
              shape: BoxShape.circle,
            ),
            child: icon == null
                ? const Padding(
                    padding: EdgeInsets.all(10),
                    child: CircularProgressIndicator(
                      strokeWidth: 2.2,
                      color: AppColors.forestGreen,
                    ),
                  )
                : Icon(icon, size: 22, color: AppColors.forestGreen),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: GoogleFonts.poppins(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: AppColors.darkCharcoal,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  message,
                  style: GoogleFonts.inter(
                    fontSize: 12,
                    color: AppColors.mutedGray,
                    height: 1.35,
                  ),
                ),
              ],
            ),
          ),
          if (actionLabel != null && onAction != null) ...[
            const SizedBox(width: 8),
            TextButton(
              onPressed: onAction,
              child: Text(actionLabel!),
            ),
          ],
        ],
      ),
    );
  }
}
