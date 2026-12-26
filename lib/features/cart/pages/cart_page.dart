import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../app/app_colors.dart';
import '../../../app/app_routes.dart';
import '../../../core/constants/app_spacing.dart';
import '../../../core/utils/snackbar_utils.dart';
import '../../authentication/services/auth_service.dart';
import '../../authentication/widgets/primary_button.dart';
import '../../checkout/models/order_model.dart';
import '../../profile/models/user_profile.dart';
import '../../profile/services/profile_service.dart';
import '../models/cart_item.dart';
import '../services/cart_service.dart';
import '../widgets/cart_item_card.dart';

class CartPage extends StatefulWidget {
  const CartPage({super.key});

  @override
  State<CartPage> createState() => _CartPageState();
}

class _CartPageState extends State<CartPage> {
  final CartService _cartService = CartServiceLocator.instance;
  final ProfileService _profileService = ProfileServiceLocator.instance;

  UserProfile? _profile;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _loadInitial();
    });
  }

  Future<void> _loadInitial() async {
    await Future.wait([
      _loadProfile(),
      _cartService.loadCart(silent: _cartService.items.isNotEmpty),
    ]);
  }

  Future<void> _loadProfile() async {
    try {
      final profile = await _profileService.fetchCurrentProfile();
      if (!mounted) return;
      setState(() => _profile = profile);
    } catch (_) {
      // Fall back gracefully if profile banner metadata fails.
    }
  }

  Future<void> _proceedToCheckout() async {
    if (!AuthServiceLocator.instance.isAuthenticated) {
      showAppMessage(context, 'Please sign in to proceed to checkout.');
      Navigator.of(context)
          .pushNamedAndRemoveUntil(AppRoutes.login, (_) => false);
      return;
    }

    if (_cartService.isLoading || _cartService.items.isEmpty) return;

    await _cartService.loadCart(silent: true);
    if (!mounted) return;
    if (_cartService.items.isEmpty) {
      showAppMessage(context, 'Your cart is empty.');
      return;
    }
    if (_cartService.error != null) {
      showAppMessage(context, _cartService.error!);
      return;
    }

    await Navigator.of(context).pushNamed(AppRoutes.checkout);
  }

  void _continueShopping() {
    final nav = Navigator.of(context);
    if (nav.canPop()) {
      nav.pop();
    } else {
      nav.pushReplacementNamed(AppRoutes.home);
    }
  }

  Future<void> _increase(CartItem item) async {
    final result = await _cartService.increaseQuantity(item.productId);
    if (!mounted) return;
    if (!result.success) {
      showAppMessage(context, result.message);
    }
  }

  Future<void> _decrease(CartItem item) async {
    final result = await _cartService.decreaseQuantity(item.productId);
    if (!mounted) return;
    if (!result.success) {
      showAppMessage(context, result.message);
    }
  }

  Future<void> _confirmRemove(CartItem item) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Remove Item'),
        content: Text(
          'Remove ${item.product.name} (${item.quantity} ${item.quantity == 1 ? 'unit' : 'units'}) from your cart? '
          'Its reserved stock will be returned to the store.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.error,
              foregroundColor: AppColors.pureWhite,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    final result = await _cartService.removeFromCart(item.productId);
    if (!mounted) return;
    showAppMessage(context, result.message);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _cartService,
      builder: (context, _) {
        final items = _cartService.items;
        final totalUnits = _cartService.totalUnits;
        final userName = _profile?.displayName;

        return Scaffold(
          backgroundColor: AppColors.warmIvory,
          appBar: AppBar(
            backgroundColor: AppColors.warmIvory,
            surfaceTintColor: Colors.transparent,
            elevation: 0,
            leading: IconButton(
              tooltip: 'Back to store',
              icon: const Icon(Icons.arrow_back_ios_new_rounded,
                  color: AppColors.forestGreen),
              onPressed: _continueShopping,
            ),
            title: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Shopping Cart',
                  style: GoogleFonts.poppins(
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
                    color: AppColors.forestGreen,
                  ),
                ),
                if (userName != null)
                  Text(
                    "$userName's reserved basket",
                    style: GoogleFonts.inter(
                      fontSize: 12,
                      color: AppColors.mutedGray,
                    ),
                  ),
              ],
            ),
            actions: [
              if (totalUnits > 0)
                Padding(
                  padding: const EdgeInsets.only(right: AppSpacing.md),
                  child: Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(
                        color: AppColors.lightSage,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        '$totalUnits ${totalUnits == 1 ? 'unit' : 'units'}',
                        style: GoogleFonts.inter(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: AppColors.forestGreen,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
          body: SafeArea(
            child: _buildBody(context, items),
          ),
          bottomNavigationBar: items.isEmpty
              ? null
              : _CartSummaryBar(
                  subtotal: _cartService.totalPrice,
                  deliveryFee: CheckoutPricing.calculateDeliveryFee(
                    _cartService.totalPrice,
                  ),
                  totalAmount: CheckoutPricing.calculateTotal(
                    _cartService.totalPrice,
                  ),
                  isLoading: _cartService.isLoading,
                  onProceedToCheckout:
                      _cartService.isLoading || items.isEmpty
                          ? null
                          : _proceedToCheckout,
                ),
        );
      },
    );
  }

  Widget _buildBody(BuildContext context, List<CartItem> items) {
    if (_cartService.isLoading && items.isEmpty) {
      return const Center(
        child: CircularProgressIndicator(color: AppColors.forestGreen),
      );
    }

    if (_cartService.error != null && items.isEmpty) {
      return _CartFeedbackState(
        icon: Icons.cloud_off_rounded,
        title: 'Unable to load your cart',
        message: _cartService.error!,
        primaryLabel: 'Try Again',
        onPrimaryPressed: () => _cartService.loadCart(),
        secondaryLabel: 'Continue Shopping',
        onSecondaryPressed: _continueShopping,
      );
    }

    if (items.isEmpty) {
      return _CartFeedbackState(
        icon: Icons.shopping_cart_outlined,
        title: 'Your cart is empty',
        message:
            'Explore fresh groceries on the Home screen and tap Add to Cart to reserve items here.',
        primaryLabel: 'Continue Shopping',
        onPrimaryPressed: _continueShopping,
      );
    }

    return RefreshIndicator(
      color: AppColors.forestGreen,
      onRefresh: () => _cartService.loadCart(),
      child: ListView.separated(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(
            AppSpacing.md, AppSpacing.sm, AppSpacing.md, AppSpacing.lg),
        itemCount: items.length,
        separatorBuilder: (_, __) => const SizedBox(height: 12),
        itemBuilder: (context, index) {
          final item = items[index];
          return CartItemCard(
            item: item,
            isBusy: _cartService.isProductBusy(item.productId),
            onIncrease: () => _increase(item),
            onDecrease: () => _decrease(item),
            onRemove: () => _confirmRemove(item),
          );
        },
      ),
    );
  }
}

class _CartSummaryBar extends StatelessWidget {
  const _CartSummaryBar({
    required this.subtotal,
    required this.deliveryFee,
    required this.totalAmount,
    required this.isLoading,
    required this.onProceedToCheckout,
  });

  final double subtotal;
  final double deliveryFee;
  final double totalAmount;
  final bool isLoading;
  final VoidCallback? onProceedToCheckout;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(
          AppSpacing.md, AppSpacing.md, AppSpacing.md, AppSpacing.lg),
      decoration: BoxDecoration(
        color: AppColors.pureWhite,
        borderRadius: const BorderRadius.vertical(
          top: Radius.circular(AppSpacing.cardRadius),
        ),
        border: const Border(top: BorderSide(color: AppColors.borderGray)),
        boxShadow: [
          BoxShadow(
            color: AppColors.forestGreen.withValues(alpha: 0.08),
            blurRadius: 20,
            offset: const Offset(0, -6),
          ),
        ],
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Subtotal',
                  style: GoogleFonts.inter(
                      fontSize: 13.5, color: AppColors.mutedGray),
                ),
                Text(
                  CheckoutPricing.formatCurrency(subtotal),
                  style: GoogleFonts.inter(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: AppColors.darkCharcoal,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Delivery Fee',
                  style: GoogleFonts.inter(
                      fontSize: 13.5, color: AppColors.mutedGray),
                ),
                Text(
                  CheckoutPricing.formatCurrency(deliveryFee),
                  style: GoogleFonts.inter(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: AppColors.darkCharcoal,
                  ),
                ),
              ],
            ),
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 10),
              child: Divider(height: 1, color: AppColors.borderGray),
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Total Amount',
                  style: GoogleFonts.poppins(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: AppColors.darkCharcoal,
                  ),
                ),
                Text(
                  CheckoutPricing.formatCurrency(totalAmount),
                  style: GoogleFonts.poppins(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                    color: AppColors.forestGreen,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            PrimaryButton(
              label: 'Proceed to Checkout',
              isLoading: isLoading,
              onPressed: onProceedToCheckout,
            ),
          ],
        ),
      ),
    );
  }
}

class _CartFeedbackState extends StatelessWidget {
  const _CartFeedbackState({
    required this.icon,
    required this.title,
    required this.message,
    required this.primaryLabel,
    required this.onPrimaryPressed,
    this.secondaryLabel,
    this.onSecondaryPressed,
  });

  final IconData icon;
  final String title;
  final String message;
  final String primaryLabel;
  final VoidCallback onPrimaryPressed;
  final String? secondaryLabel;
  final VoidCallback? onSecondaryPressed;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(AppSpacing.xl),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 400),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                width: 88,
                height: 88,
                decoration: const BoxDecoration(
                  color: AppColors.lightSage,
                  shape: BoxShape.circle,
                ),
                child: Icon(icon, size: 42, color: AppColors.forestGreen),
              ),
              const SizedBox(height: 18),
              Text(
                title,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.headlineMedium,
              ),
              const SizedBox(height: 8),
              Text(
                message,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodyMedium,
              ),
              const SizedBox(height: 24),
              SizedBox(
                width: double.infinity,
                height: AppSpacing.buttonHeight,
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.forestGreen,
                    foregroundColor: AppColors.pureWhite,
                    shape: RoundedRectangleBorder(
                      borderRadius:
                          BorderRadius.circular(AppSpacing.buttonRadius),
                    ),
                  ),
                  onPressed: onPrimaryPressed,
                  child: Text(primaryLabel),
                ),
              ),
              if (secondaryLabel != null && onSecondaryPressed != null) ...[
                const SizedBox(height: 10),
                TextButton(
                  onPressed: onSecondaryPressed,
                  child: Text(secondaryLabel!),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
