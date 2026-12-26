import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'app/app.dart';
import 'core/config/supabase_config.dart';
import 'features/authentication/services/auth_service.dart';
import 'features/authentication/services/supabase_auth_service.dart';
import 'features/cart/services/cart_service.dart';
import 'features/cart/services/supabase_cart_service.dart';
import 'features/checkout/services/checkout_service.dart';
import 'features/checkout/services/supabase_checkout_service.dart';
import 'features/products/services/product_service.dart';
import 'features/profile/services/profile_service.dart';
import 'features/recommendations/services/recommendation_service.dart';
import 'features/recommendations/services/supabase_recommendation_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Persists the session on the device, refreshes tokens, and handles the
  // com.luxegrocery.app:// deep links (Google callback + reset link) via PKCE.
  await Supabase.initialize(
      url: SupabaseConfig.url, publishableKey: SupabaseConfig.publishableKey);
  final client = Supabase.instance.client;
  final authService = SupabaseAuthService(client);
  final profileService = SupabaseProfileService(client);
  final productService = SupabaseProductService(client);
  final cartService = SupabaseCartService(client);
  final checkoutService = SupabaseCheckoutService(client);

  AuthServiceLocator.instance = authService;
  ProfileServiceLocator.instance = profileService;
  ProductServiceLocator.instance = productService;
  CartServiceLocator.instance = cartService;
  CheckoutServiceLocator.instance = checkoutService;
  RecommendationServiceLocator.instance = SupabaseRecommendationService(
    client,
    authService: authService,
    cartService: cartService,
    checkoutService: checkoutService,
    productService: productService,
  );
  runApp(const LuxeGroceryApp());
}
