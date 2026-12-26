import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../app/app_colors.dart';
import '../../../app/app_routes.dart';
import '../../../core/constants/app_spacing.dart';
import '../../../core/constants/app_strings.dart';
import '../../../core/utils/snackbar_utils.dart';
import '../../../core/validators/validators.dart';
import '../../authentication/services/auth_service.dart';
import '../../authentication/widgets/brand_logo.dart';
import '../../cart/services/cart_service.dart';
import '../../products/models/product.dart';
import '../../products/services/product_service.dart';
import '../../profile/models/user_profile.dart';
import '../../profile/services/profile_service.dart';
import '../../recommendations/services/recommendation_service.dart';
import '../../recommendations/widgets/recommendation_section.dart';
import '../widgets/product_card.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final AuthService _auth = AuthServiceLocator.instance;
  final ProfileService _profileService = ProfileServiceLocator.instance;
  final ProductService _productService = ProductServiceLocator.instance;
  final CartService _cartService = CartServiceLocator.instance;
  final RecommendationService _recommendationService =
      RecommendationServiceLocator.instance;
  final TextEditingController _searchController = TextEditingController();

  UserProfile? _profile;
  List<Product> _products = const [];
  String? _selectedCategory;
  String _searchQuery = '';
  bool _loading = true;
  bool _signingOut = false;
  String? _productsError;
  String? _profileError;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _loadData();
    });
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadData({bool forceRefreshRecommendations = false}) async {
    setState(() {
      _loading = true;
      _productsError = null;
      _profileError = null;
    });

    final profileFuture = _loadProfile();
    final productsFuture = _loadProducts();
    final cartFuture = _cartService.loadCart(silent: _cartService.items.isNotEmpty);
    await Future.wait([profileFuture, productsFuture, cartFuture]);

    if (!mounted) return;
    setState(() => _loading = false);

    await _recommendationService.loadRecommendations(
      products: _products,
      forceRefresh: forceRefreshRecommendations,
    );
  }

  Future<void> _loadProfile() async {
    try {
      final profile = await _profileService.fetchCurrentProfile();
      if (!mounted) return;
      setState(() {
        _profile = profile;
        _profileError = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _profileError = e.toString());
    }
  }

  Future<void> _loadProducts() async {
    try {
      final products = await _productService.fetchProducts();
      if (!mounted) return;
      _cartService.syncProductStocks(products);
      setState(() {
        _products = products;
        _productsError = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _productsError = e.toString());
    }
  }

  List<String> get _categories {
    final seen = <String>{};
    for (final p in _products) {
      if (p.category.trim().isNotEmpty) seen.add(p.category);
    }
    final list = seen.toList()..sort();
    return list;
  }

  List<Product> get _filteredProducts {
    final q = _searchQuery.trim().toLowerCase();
    return _products.where((p) {
      final matchesCategory =
          _selectedCategory == null || p.category == _selectedCategory;
      final matchesQuery = q.isEmpty ||
          p.name.toLowerCase().contains(q) ||
          p.category.toLowerCase().contains(q);
      return matchesCategory && matchesQuery;
    }).toList(growable: false);
  }

  Future<void> _editFullName() async {
    final controller = TextEditingController(text: _profile?.fullName ?? '');
    final formKey = GlobalKey<FormState>();

    final savedName = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Update Full Name'),
        content: Form(
          key: formKey,
          child: TextFormField(
            controller: controller,
            autofocus: true,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(
              labelText: AppStrings.fullName,
              hintText: AppStrings.fullNameHint,
            ),
            validator: Validators.fullName,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              if (formKey.currentState?.validate() ?? false) {
                Navigator.of(ctx).pop(controller.text.trim());
              }
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
    controller.dispose();

    if (savedName == null || !mounted) return;

    try {
      final updated = await _profileService.updateFullName(savedName);
      if (!mounted) return;
      setState(() => _profile = updated);
      showAppMessage(context, 'Profile updated successfully.');
    } catch (e) {
      if (!mounted) return;
      showAppMessage(context, e.toString());
    }
  }

  Future<void> _signOut() async {
    if (_signingOut) return;
    setState(() => _signingOut = true);
    final result = await _auth.signOut();
    if (!mounted) return;
    setState(() => _signingOut = false);
    if (!result.success) {
      showAppMessage(context, result.message ?? 'Could not sign out.');
      return;
    }
    _cartService.clearLocalState();
    _recommendationService.clearLocalState();
    Navigator.of(context).pushNamedAndRemoveUntil(AppRoutes.login, (_) => false);
  }

  Future<void> _openCart() async {
    await Navigator.of(context).pushNamed(AppRoutes.cart);
  }

  Future<void> _handleAddToCart(Product product) async {
    if (!product.inStock) {
      showAppMessage(context, '${product.name} is currently out of stock.');
      return;
    }
    final result = await _cartService.addToCart(product);
    if (!mounted) return;
    showAppMessage(context, result.message);
  }

  Future<void> _handleRefreshRecommendations() async {
    if (_recommendationService.isRefreshing) return;
    final result = await _recommendationService.refreshRecommendations(
      forceRefresh: true,
    );
    if (!mounted) return;
    final message = result.message;
    if (message != null && message.isNotEmpty) {
      showAppMessage(context, message);
    }
  }

  String _formatCategoryLabel(String raw) {
    final normalized = raw.replaceAll(':', ' · ');
    return normalized
        .split(' ')
        .where((w) => w.isNotEmpty)
        .map((w) => w.length == 1
            ? w.toUpperCase()
            : '${w[0].toUpperCase()}${w.substring(1)}')
        .join(' ');
  }

  @override
  Widget build(BuildContext context) {
    final categories = _categories;
    final visibleProducts = _filteredProducts;

    return Scaffold(
      backgroundColor: AppColors.warmIvory,
      appBar: AppBar(
        backgroundColor: AppColors.warmIvory,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        titleSpacing: AppSpacing.md,
        title: Row(
          children: [
            const BrandLogo(iconSize: 30, showWordmark: false),
            const SizedBox(width: 10),
            Text(
              AppStrings.appName,
              style: GoogleFonts.poppins(
                fontSize: 18,
                fontWeight: FontWeight.w600,
                letterSpacing: 1.4,
                color: AppColors.forestGreen,
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Edit profile name',
            onPressed: _editFullName,
            icon: const Icon(Icons.person_outline, color: AppColors.forestGreen),
          ),
          IconButton(
            tooltip: 'Sign Out',
            onPressed: _signingOut ? null : _signOut,
            icon: _signingOut
                ? const SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: AppColors.forestGreen,
                    ),
                  )
                : const Icon(Icons.logout_rounded, color: AppColors.forestGreen),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: SafeArea(
        child: ListenableBuilder(
          listenable: Listenable.merge([_cartService, _recommendationService]),
          builder: (context, _) {
            final totalUnits = _cartService.totalUnits;
            return RefreshIndicator(
              color: AppColors.forestGreen,
              onRefresh: () => _loadData(forceRefreshRecommendations: true),
              child: CustomScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                slivers: [
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(
                          AppSpacing.md, AppSpacing.sm, AppSpacing.md, AppSpacing.md),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _ProfileBanner(
                            profile: _profile,
                            profileError: _profileError,
                            cartUnits: totalUnits,
                            isRefreshingRecommendations:
                                _recommendationService.isRefreshing,
                            onEditName: _editFullName,
                            onRefreshRecommendations:
                                _handleRefreshRecommendations,
                            onOpenCart: _openCart,
                          ),
                      const SizedBox(height: AppSpacing.md),
                      RecommendationSection(
                        recommendationService: _recommendationService,
                        cartService: _cartService,
                        isParentLoading: _loading,
                        onAddToCart: _handleAddToCart,
                        onRetry: () => _recommendationService.loadRecommendations(
                          products: _products,
                          forceRefresh: true,
                        ),
                      ),
                      const SizedBox(height: AppSpacing.md),
                      TextField(
                        controller: _searchController,
                        onChanged: (value) => setState(() => _searchQuery = value),
                        decoration: InputDecoration(
                          hintText: 'Search fresh groceries...',
                          prefixIcon: const Icon(Icons.search_rounded),
                          suffixIcon: _searchQuery.isNotEmpty
                              ? IconButton(
                                  tooltip: 'Clear search',
                                  icon: const Icon(Icons.close_rounded),
                                  onPressed: () {
                                    _searchController.clear();
                                    setState(() => _searchQuery = '');
                                  },
                                )
                              : null,
                        ),
                      ),
                      if (categories.isNotEmpty) ...[
                        const SizedBox(height: 12),
                        SizedBox(
                          height: 38,
                          child: ListView.separated(
                            scrollDirection: Axis.horizontal,
                            itemCount: categories.length + 1,
                            separatorBuilder: (_, __) => const SizedBox(width: 8),
                            itemBuilder: (context, index) {
                              final isAll = index == 0;
                              final rawCategory = isAll ? null : categories[index - 1];
                              final selected = _selectedCategory == rawCategory;
                              return ChoiceChip(
                                label: Text(
                                  isAll ? 'All' : _formatCategoryLabel(rawCategory!),
                                  style: GoogleFonts.inter(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w600,
                                    color: selected
                                        ? AppColors.pureWhite
                                        : AppColors.forestGreen,
                                  ),
                                ),
                                selected: selected,
                                selectedColor: AppColors.forestGreen,
                                backgroundColor: AppColors.pureWhite,
                                side: BorderSide(
                                  color: selected
                                      ? AppColors.forestGreen
                                      : AppColors.borderGray,
                                ),
                                showCheckmark: false,
                                onSelected: (_) =>
                                    setState(() => _selectedCategory = rawCategory),
                              );
                            },
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              if (_loading && _products.isEmpty)
                const SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(
                    child: CircularProgressIndicator(color: AppColors.forestGreen),
                  ),
                )
              else if (_productsError != null && _products.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: _StateMessage(
                    icon: Icons.cloud_off_rounded,
                    title: 'Unable to load groceries',
                    message: _productsError!,
                    actionLabel: 'Try Again',
                    onAction: _loadData,
                  ),
                )
              else if (visibleProducts.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: _StateMessage(
                    icon: Icons.shopping_basket_outlined,
                    title: 'No products found',
                    message: _searchQuery.isNotEmpty || _selectedCategory != null
                        ? 'Try clearing your search or category filter.'
                        : 'No groceries are available right now.',
                    actionLabel: (_searchQuery.isNotEmpty || _selectedCategory != null)
                        ? 'Reset Filters'
                        : 'Refresh',
                    onAction: () {
                      if (_searchQuery.isNotEmpty || _selectedCategory != null) {
                        _searchController.clear();
                        setState(() {
                          _searchQuery = '';
                          _selectedCategory = null;
                        });
                      } else {
                        _loadData();
                      }
                    },
                  ),
                )
              else
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(
                      AppSpacing.md, 0, AppSpacing.md, AppSpacing.lg),
                  sliver: SliverGrid(
                    gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                      maxCrossAxisExtent: 220,
                      mainAxisSpacing: 12,
                      crossAxisSpacing: 12,
                      childAspectRatio: 0.66,
                    ),
                    delegate: SliverChildBuilderDelegate(
                      (context, index) {
                        final raw = visibleProducts[index];
                        final liveProduct = raw.copyWith(
                          quantity: _cartService.latestStockFor(raw.id) ?? raw.quantity,
                        );
                        return ProductCard(
                          product: liveProduct,
                          isAdding: _cartService.isProductBusy(liveProduct.id),
                          cartQuantity: _cartService.reservedQuantityFor(liveProduct.id),
                          onAddToCart: () => _handleAddToCart(liveProduct),
                        );
                      },
                      childCount: visibleProducts.length,
                    ),
                  ),
                ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

class _ProfileBanner extends StatelessWidget {
  const _ProfileBanner({
    required this.profile,
    required this.profileError,
    required this.cartUnits,
    required this.isRefreshingRecommendations,
    required this.onEditName,
    required this.onRefreshRecommendations,
    required this.onOpenCart,
  });

  final UserProfile? profile;
  final String? profileError;
  final int cartUnits;
  final bool isRefreshingRecommendations;
  final VoidCallback onEditName;
  final VoidCallback onRefreshRecommendations;
  final VoidCallback onOpenCart;

  @override
  Widget build(BuildContext context) {
    final greetingName = profile?.displayName ?? 'LUXE Member';
    final email = profile?.email;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: AppColors.forestGreen,
        borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
      ),
      child: Row(
        children: [
          CircleAvatar(
            radius: 22,
            backgroundColor: AppColors.sageGreen.withValues(alpha: 0.25),
            child: const Icon(Icons.person_rounded, color: AppColors.warmIvory),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Welcome, $greetingName',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.poppins(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: AppColors.pureWhite,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  profileError ?? email ?? 'Fresh organic groceries curated for you',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.inter(
                    fontSize: 12.5,
                    color: AppColors.lightSage,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Edit Name',
            onPressed: onEditName,
            constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
            padding: const EdgeInsets.all(6),
            icon: const Icon(Icons.edit_outlined, size: 18, color: AppColors.softGold),
          ),
          _RefreshRecommendationsButton(
            isRefreshing: isRefreshingRecommendations,
            onPressed: onRefreshRecommendations,
          ),
          _CartBadgeButton(
            totalUnits: cartUnits,
            onPressed: onOpenCart,
          ),
        ],
      ),
    );
  }
}

class _RefreshRecommendationsButton extends StatelessWidget {
  const _RefreshRecommendationsButton({
    required this.isRefreshing,
    required this.onPressed,
  });

  final bool isRefreshing;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: 'Refresh recommendations',
      child: IconButton(
        tooltip: 'Refresh recommendations',
        onPressed: isRefreshing ? null : onPressed,
        constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
        padding: const EdgeInsets.all(6),
        icon: isRefreshing
            ? const SizedBox.square(
                dimension: 16,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: AppColors.softGold,
                ),
              )
            : const Icon(
                Icons.refresh_rounded,
                color: AppColors.warmIvory,
                size: 20,
              ),
      ),
    );
  }
}

class _CartBadgeButton extends StatelessWidget {
  const _CartBadgeButton({
    required this.totalUnits,
    required this.onPressed,
  });

  final int totalUnits;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: 'Shopping Cart, $totalUnits items',
      child: IconButton(
        tooltip: 'Shopping Cart',
        onPressed: onPressed,
        icon: Badge(
          isLabelVisible: totalUnits > 0,
          backgroundColor: AppColors.softGold,
          textColor: AppColors.forestGreen,
          label: Text(
            totalUnits > 99 ? '99+' : '$totalUnits',
            style: GoogleFonts.inter(
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
              color: AppColors.forestGreen,
            ),
          ),
          child: const Icon(
            Icons.shopping_cart_outlined,
            color: AppColors.pureWhite,
            size: 23,
          ),
        ),
      ),
    );
  }
}

class _StateMessage extends StatelessWidget {
  const _StateMessage({
    required this.icon,
    required this.title,
    required this.message,
    required this.actionLabel,
    required this.onAction,
  });

  final IconData icon;
  final String title;
  final String message;
  final String actionLabel;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, size: 48, color: AppColors.mutedGray),
          const SizedBox(height: 12),
          Text(
            title,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 6),
          Text(
            message,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodyMedium,
          ),
          const SizedBox(height: 16),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.forestGreen,
              foregroundColor: AppColors.pureWhite,
            ),
            onPressed: onAction,
            child: Text(actionLabel),
          ),
        ],
      ),
    );
  }
}
