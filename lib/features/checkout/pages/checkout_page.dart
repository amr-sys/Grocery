import 'dart:async';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../app/app_colors.dart';
import '../../../app/app_routes.dart';
import '../../../core/constants/app_spacing.dart';
import '../../../core/utils/snackbar_utils.dart';
import '../../authentication/services/auth_service.dart';
import '../../authentication/widgets/primary_button.dart';
import '../../cart/models/cart_item.dart';
import '../../cart/services/cart_service.dart';
import '../../profile/services/profile_service.dart';
import '../../recommendations/services/recommendation_service.dart';
import '../models/order_model.dart';
import '../services/checkout_service.dart';
import '../widgets/checkout_delivery_form.dart';
import '../widgets/checkout_order_items_card.dart';
import '../widgets/order_summary_card.dart';
import '../widgets/payment_method_selector.dart';

class CheckoutPage extends StatefulWidget {
  const CheckoutPage({super.key});

  @override
  State<CheckoutPage> createState() => _CheckoutPageState();
}

class _CheckoutPageState extends State<CheckoutPage> {
  final AuthService _authService = AuthServiceLocator.instance;
  final ProfileService _profileService = ProfileServiceLocator.instance;
  final CartService _cartService = CartServiceLocator.instance;
  final CheckoutService _checkoutService = CheckoutServiceLocator.instance;

  final _formKey = GlobalKey<FormState>();
  final _fullNameController = TextEditingController();
  final _phoneController = TextEditingController();
  final _addressController = TextEditingController();
  final _cityAreaController = TextEditingController();
  final _instructionsController = TextEditingController();

  PaymentMethod _paymentMethod = PaymentMethod.cashOnDelivery;
  late String _idempotencyKey;
  String _lastCartSignature = '';
  bool _submitting = false;
  bool _initializing = true;

  @override
  void initState() {
    super.initState();
    _idempotencyKey = generateIdempotencyKey();
    _lastCartSignature = _computeCartSignature(_cartService.items);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _loadInitialData();
    });
  }

  @override
  void dispose() {
    _fullNameController.dispose();
    _phoneController.dispose();
    _addressController.dispose();
    _cityAreaController.dispose();
    _instructionsController.dispose();
    super.dispose();
  }

  String _computeCartSignature(List<CartItem> items) =>
      items.map((i) => '${i.productId}:${i.quantity}').join('|');

  void _rotateIdempotencyKeyIfCartChanged() {
    final nextSig = _computeCartSignature(_cartService.items);
    if (nextSig != _lastCartSignature) {
      _lastCartSignature = nextSig;
      _idempotencyKey = generateIdempotencyKey();
    }
  }

  Future<void> _loadInitialData() async {
    if (!_authService.isAuthenticated) {
      if (!mounted) return;
      Navigator.of(context)
          .pushNamedAndRemoveUntil(AppRoutes.login, (_) => false);
      return;
    }

    await Future.wait([
      _prefillFromProfile(),
      _cartService.loadCart(silent: _cartService.items.isNotEmpty),
    ]);

    if (!mounted) return;
    _rotateIdempotencyKeyIfCartChanged();
    setState(() => _initializing = false);
  }

  Future<void> _prefillFromProfile() async {
    try {
      final profile = await _profileService.fetchCurrentProfile();
      if (!mounted || profile == null) return;
      final name = profile.fullName?.trim() ?? '';
      if (_fullNameController.text.trim().isEmpty && name.isNotEmpty) {
        _fullNameController.text = name;
      }
    } catch (_) {
      // Customer can still enter their full name manually if profile fails.
    }
  }

  Future<void> _refreshCart() async {
    await _cartService.loadCart(silent: _cartService.items.isNotEmpty);
    if (mounted) _rotateIdempotencyKeyIfCartChanged();
  }

  Future<void> _placeOrder() async {
    if (_submitting) return;

    if (!_authService.isAuthenticated) {
      showAppMessage(
        context,
        'Your session has expired. Please sign in again to place your order.',
      );
      Navigator.of(context)
          .pushNamedAndRemoveUntil(AppRoutes.login, (_) => false);
      return;
    }

    if (_cartService.isLoading) {
      showAppMessage(context, 'Please wait while your cart finishes loading.');
      return;
    }

    if (_cartService.items.isEmpty) {
      showAppMessage(context, 'Your shopping cart is empty.');
      return;
    }

    FocusScope.of(context).unfocus();
    if (!(_formKey.currentState?.validate() ?? false)) {
      showAppMessage(
        context,
        'Please complete the highlighted delivery details.',
      );
      return;
    }

    _rotateIdempotencyKeyIfCartChanged();

    setState(() => _submitting = true);
    try {
      final order = await _checkoutService.placeOrder(
        delivery: DeliveryDetails(
          customerName: _fullNameController.text.trim(),
          phoneNumber: _phoneController.text.trim(),
          deliveryAddress: _addressController.text.trim(),
          cityArea: _cityAreaController.text.trim(),
          deliveryInstructions: _instructionsController.text.trim(),
        ),
        paymentMethod: _paymentMethod,
        idempotencyKey: _idempotencyKey,
      );

      if (!mounted) return;
      _cartService.clearLocalState();
      RecommendationServiceLocator.instance.markNeedsRefresh();
      unawaited(
        RecommendationServiceLocator.instance.refreshRecommendations(
          forceRefresh: true,
        ),
      );
      Navigator.of(context).pushNamedAndRemoveUntil(
        AppRoutes.orderConfirmation,
        (route) => route.settings.name == AppRoutes.home,
        arguments: order,
      );
    } on CheckoutException catch (e) {
      if (!mounted) return;
      showAppMessage(context, e.message);
      if (e.requiresSignIn) {
        Navigator.of(context)
            .pushNamedAndRemoveUntil(AppRoutes.login, (_) => false);
      } else if (e.shouldRefreshCart) {
        await _cartService.loadCart(silent: false);
        if (mounted) _rotateIdempotencyKeyIfCartChanged();
      }
      // When e.isUncertainNetwork is true, keep the same _idempotencyKey
      // so the next tap recovers or replays safely without duplicate orders.
    } catch (_) {
      if (!mounted) return;
      showAppMessage(
        context,
        'Unable to place your order right now. Please try again.',
      );
    } finally {
      if (mounted) {
        setState(() => _submitting = false);
      }
    }
  }

  void _backToCart() {
    final nav = Navigator.of(context);
    if (nav.canPop()) {
      nav.pop();
    } else {
      nav.pushReplacementNamed(AppRoutes.cart);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _cartService,
      builder: (context, _) {
        final items = _cartService.items;
        final subtotal = _cartService.totalPrice;
        final deliveryFee = CheckoutPricing.calculateDeliveryFee(subtotal);
        final totalAmount = CheckoutPricing.calculateTotal(subtotal);
        final canPlaceOrder = !_submitting &&
            !_initializing &&
            !_cartService.isLoading &&
            items.isNotEmpty &&
            _cartService.error == null;

        return Scaffold(
          backgroundColor: AppColors.warmIvory,
          appBar: AppBar(
            backgroundColor: AppColors.warmIvory,
            surfaceTintColor: Colors.transparent,
            elevation: 0,
            leading: IconButton(
              tooltip: 'Back to cart',
              icon: const Icon(
                Icons.arrow_back_ios_new_rounded,
                color: AppColors.forestGreen,
              ),
              onPressed: _submitting ? null : _backToCart,
            ),
            title: Text(
              'Checkout',
              style: GoogleFonts.poppins(
                fontSize: 18,
                fontWeight: FontWeight.w600,
                color: AppColors.forestGreen,
              ),
            ),
          ),
          body: SafeArea(
            child: _buildBody(
              context: context,
              items: items,
              subtotal: subtotal,
              deliveryFee: deliveryFee,
              totalAmount: totalAmount,
            ),
          ),
          bottomNavigationBar: items.isEmpty || _cartService.error != null
              ? null
              : _CheckoutBottomBar(
                  totalAmount: totalAmount,
                  isLoading: _submitting,
                  onPlaceOrder: canPlaceOrder ? _placeOrder : null,
                ),
        );
      },
    );
  }

  Widget _buildBody({
    required BuildContext context,
    required List<CartItem> items,
    required double subtotal,
    required double deliveryFee,
    required double totalAmount,
  }) {
    if ((_initializing || _cartService.isLoading) && items.isEmpty) {
      return const Center(
        child: CircularProgressIndicator(color: AppColors.forestGreen),
      );
    }

    if (_cartService.error != null && items.isEmpty) {
      return _CheckoutStateMessage(
        icon: Icons.cloud_off_rounded,
        title: 'Unable to load checkout',
        message: _cartService.error!,
        primaryLabel: 'Try Again',
        onPrimaryPressed: _refreshCart,
        secondaryLabel: 'Back to Cart',
        onSecondaryPressed: _backToCart,
      );
    }

    if (items.isEmpty) {
      return _CheckoutStateMessage(
        icon: Icons.shopping_cart_outlined,
        title: 'Your cart is empty',
        message:
            'Add fresh groceries to your cart before proceeding to checkout.',
        primaryLabel: 'Continue Shopping',
        onPrimaryPressed: () => Navigator.of(context)
            .pushNamedAndRemoveUntil(AppRoutes.home, (_) => false),
      );
    }

    return RefreshIndicator(
      color: AppColors.forestGreen,
      onRefresh: _refreshCart,
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.md,
          AppSpacing.sm,
          AppSpacing.md,
          AppSpacing.lg,
        ),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                CheckoutForm(
                  formKey: _formKey,
                  fullNameController: _fullNameController,
                  phoneController: _phoneController,
                  addressController: _addressController,
                  cityAreaController: _cityAreaController,
                  instructionsController: _instructionsController,
                  enabled: !_submitting,
                ),
                const SizedBox(height: AppSpacing.md),
                CheckoutOrderItemsCard(items: items),
                const SizedBox(height: AppSpacing.md),
                PaymentMethodSelector(
                  selectedMethod: _paymentMethod,
                  onChanged: (method) => setState(() => _paymentMethod = method),
                  enabled: !_submitting,
                ),
                const SizedBox(height: AppSpacing.md),
                OrderSummary(
                  subtotal: subtotal,
                  deliveryFee: deliveryFee,
                  totalAmount: totalAmount,
                  footnote:
                      'Final prices and totals are verified securely by the server when placing your order.',
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CheckoutBottomBar extends StatelessWidget {
  const _CheckoutBottomBar({
    required this.totalAmount,
    required this.isLoading,
    required this.onPlaceOrder,
  });

  final double totalAmount;
  final bool isLoading;
  final VoidCallback? onPlaceOrder;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.md,
        14,
        AppSpacing.md,
        AppSpacing.md,
      ),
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
        child: Center(
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Total Amount',
                      style: GoogleFonts.poppins(
                        fontSize: 15,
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
                const SizedBox(height: 12),
                PrimaryButton(
                  label: 'Place Order',
                  isLoading: isLoading,
                  onPressed: onPlaceOrder,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CheckoutStateMessage extends StatelessWidget {
  const _CheckoutStateMessage({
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
              PrimaryButton(
                label: primaryLabel,
                onPressed: onPrimaryPressed,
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
