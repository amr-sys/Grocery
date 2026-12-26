import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:luxe_grocery/app/app.dart';
import 'package:luxe_grocery/features/authentication/services/auth_service.dart';
import 'package:luxe_grocery/features/cart/services/cart_service.dart';
import 'package:luxe_grocery/features/checkout/services/checkout_service.dart';
import 'package:luxe_grocery/features/products/models/product.dart';
import 'package:luxe_grocery/features/products/services/product_service.dart';
import 'package:luxe_grocery/features/profile/services/profile_service.dart';
import 'package:luxe_grocery/features/recommendations/services/recommendation_service.dart';

import 'fake_auth_service.dart';

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);
  late FakeAuthService fake;
  late FakeProfileService fakeProfile;
  late FakeProductService fakeProducts;
  late FakeCartService fakeCart;
  late FakeCheckoutService fakeCheckout;
  late FakeRecommendationService fakeRecommendations;

  setUp(() {
    fake = FakeAuthService();
    fakeProfile = FakeProfileService();
    fakeProducts = FakeProductService();
    fakeCart = FakeCartService(productService: fakeProducts);
    fakeCheckout = FakeCheckoutService(cartService: fakeCart);
    fakeRecommendations = FakeRecommendationService();
    AuthServiceLocator.instance = fake;
    ProfileServiceLocator.instance = fakeProfile;
    ProductServiceLocator.instance = fakeProducts;
    CartServiceLocator.instance = fakeCart;
    CheckoutServiceLocator.instance = fakeCheckout;
    RecommendationServiceLocator.instance = fakeRecommendations;
  });

  testWidgets('Login opens by default and navigates to Sign Up and back', (tester) async {
    await tester.pumpWidget(const LuxeGroceryApp());
    await tester.pumpAndSettle();
    expect(find.text('Welcome Back!'), findsOneWidget);

    await tester.ensureVisible(find.text('Create Account'));
    await tester.tap(find.text('Create Account'));
    await tester.pumpAndSettle();
    expect(find.text('Create Your Account'), findsOneWidget);

    await tester.ensureVisible(find.text('Sign In'));
    await tester.tap(find.text('Sign In'));
    await tester.pumpAndSettle();
    expect(find.text('Welcome Back!'), findsOneWidget);
  });

  testWidgets('Password visibility toggles', (tester) async {
    await tester.pumpWidget(const LuxeGroceryApp());
    await tester.pumpAndSettle();
    expect(find.byTooltip('Show password'), findsOneWidget);
    await tester.tap(find.byTooltip('Show password'));
    await tester.pump();
    expect(find.byTooltip('Hide password'), findsOneWidget);
  });

  testWidgets('Small screen has no overflow', (tester) async {
    tester.view.physicalSize = const Size(320 * 2, 568 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const LuxeGroceryApp());
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byType(Scaffold), findsOneWidget);
  });

  Future<void> type(WidgetTester t, int index, String text) async {
    final f = find.byType(TextFormField).at(index);
    await t.ensureVisible(f);
    await t.enterText(f, text);
    await t.pump();
  }

  testWidgets('Sign In calls auth, shows success, and navigates to Home', (tester) async {
    await tester.pumpWidget(const LuxeGroceryApp());
    await tester.pumpAndSettle();
    await type(tester, 0, 'a@b.com');
    await type(tester, 1, 'secret');
    final btn = find.widgetWithText(FilledButton, 'Sign In');
    await tester.ensureVisible(btn);
    await tester.tap(btn);
    await tester.pumpAndSettle();
    expect(fake.calls, ['signIn:a@b.com']);
    expect(find.text('Welcome, Amr Tester'), findsOneWidget);
    expect(find.text('Apple'), findsOneWidget);
  });

  testWidgets('Invalid credentials message is shown and stays on Login', (tester) async {
    fake.next = const AuthResult.failure('Incorrect email or password.');
    await tester.pumpWidget(const LuxeGroceryApp());
    await tester.pumpAndSettle();
    await type(tester, 0, 'a@b.com');
    await type(tester, 1, 'wrong');
    final btn = find.widgetWithText(FilledButton, 'Sign In');
    await tester.ensureVisible(btn);
    await tester.tap(btn);
    await tester.pump();
    expect(find.text('Incorrect email or password.'), findsOneWidget);
    expect(find.text('Welcome Back!'), findsOneWidget);
  });

  testWidgets('Sign Up sends full_name and asks to confirm email', (tester) async {
    fake.next = const AuthResult.confirmEmail('x');
    await tester.pumpWidget(const LuxeGroceryApp());
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Create Account'));
    await tester.tap(find.text('Create Account'));
    await tester.pumpAndSettle();
    await type(tester, 0, 'Lala Test');
    await type(tester, 1, 'lala@test.com');
    await type(tester, 2, 'Abcdefg1');
    await type(tester, 3, 'Abcdefg1');
    final btn = find.widgetWithText(FilledButton, 'Create Account');
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    await tester.ensureVisible(btn);
    await tester.pumpAndSettle();
    await tester.tap(btn);
    await tester.pumpAndSettle();
    expect(fake.lastSignUp, {'full_name': 'Lala Test', 'email': 'lala@test.com'});
    expect(find.text('Account created successfully!'), findsOneWidget);
    expect(find.textContaining('confirm your address before signing in'), findsOneWidget);
  });

  testWidgets('Forgot Password opens reset request and sends email', (tester) async {
    fake.next = const AuthResult.success('Check your inbox.');
    await tester.pumpWidget(const LuxeGroceryApp());
    await tester.pumpAndSettle();
    await type(tester, 0, 'a@b.com');
    await tester.tap(find.text('Forgot Password?'));
    await tester.pumpAndSettle();
    expect(find.text('Reset Password'), findsOneWidget);
    await tester.tap(find.text('Send Reset Link'));
    await tester.pump();
    expect(fake.calls, ['reset:a@b.com']);
    expect(find.text('Check your inbox.'), findsOneWidget);
  });

  testWidgets('Recovery link opens Set New Password; expired link offers a new one',
      (tester) async {
    await tester.pumpWidget(const LuxeGroceryApp());
    await tester.pumpAndSettle();
    fake.recovery = true;
    fake.links.add(AuthLinkEvent.passwordRecovery);
    await tester.pumpAndSettle();
    expect(find.text('Set New Password'), findsOneWidget);
    expect(find.text('Update Password'), findsOneWidget);
    fake.recovery = false;
    fake.links.add(AuthLinkEvent.passwordRecovery);
    await tester.pumpAndSettle();
    expect(find.text('Request New Link'), findsOneWidget);
  });

  testWidgets('Google button calls Google sign-in on Login and navigates to Home',
      (tester) async {
    await tester.pumpWidget(const LuxeGroceryApp());
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Continue with Google'));
    await tester.tap(find.text('Continue with Google'));
    await tester.pumpAndSettle();
    expect(fake.calls, ['google']);
    expect(find.text('Welcome, Amr Tester'), findsOneWidget);
  });

  testWidgets('Restored session opens Home directly and Sign Out returns to Login',
      (tester) async {
    fake.authenticated = true;
    await tester.pumpWidget(const LuxeGroceryApp());
    await tester.pumpAndSettle();
    expect(find.text('Welcome, Amr Tester'), findsOneWidget);
    expect(find.text('Apple'), findsOneWidget);

    await tester.tap(find.byTooltip('Sign Out'));
    await tester.pumpAndSettle();
    expect(fake.calls, contains('signOut'));
    expect(find.text('Welcome Back!'), findsOneWidget);
  });

  testWidgets('Home handles product load error and recovers on retry', (tester) async {
    fake.authenticated = true;
    fakeProducts.error = const ProductException('Could not load products.');
    await tester.pumpWidget(const LuxeGroceryApp());
    await tester.pumpAndSettle();
    expect(find.text('Unable to load groceries'), findsOneWidget);
    expect(find.text('Could not load products.'), findsOneWidget);

    fakeProducts.error = null;
    await tester.tap(find.text('Try Again'));
    await tester.pumpAndSettle();
    expect(find.text('Apple'), findsOneWidget);
  });

  testWidgets(
      'Add to Cart updates badge and stock, CartPage +/-/delete/out-of-stock work, and cart persists across logout/login',
      (tester) async {
    fakeProducts.products = [
      const Product(id: 1, name: 'Apple', price: 2.00, category: 'fruits', quantity: 2),
      const Product(id: 2, name: 'Milk', price: 3.50, category: 'dairy', quantity: 10),
      const Product(id: 3, name: 'Cucumber', price: 1.50, category: 'vegetables', quantity: 0),
    ];
    fake.authenticated = true;

    await tester.pumpWidget(const LuxeGroceryApp());
    await tester.pumpAndSettle();

    // Out of stock item prevents operation and shows message
    await tester.ensureVisible(find.text('Out of Stock'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Out of Stock'));
    await tester.pump();
    expect(find.text('Cucumber is currently out of stock.'), findsOneWidget);
    expect(fakeCart.totalUnits, 0);
    ScaffoldMessenger.of(tester.element(find.byType(Scaffold).first))
        .hideCurrentSnackBar();
    await tester.pumpAndSettle();

    // Add Apple twice (stock 2 -> 1 -> 0) and Milk once (stock 10 -> 9)
    await tester.ensureVisible(find.text('Add to Cart').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add to Cart').first);
    await tester.pumpAndSettle();
    expect(find.text('Qty: 1'), findsOneWidget);

    ScaffoldMessenger.of(tester.element(find.byType(Scaffold).first))
        .hideCurrentSnackBar();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add More (1)'));
    await tester.pumpAndSettle();
    expect(fakeCart.reservedQuantityFor(1), 2);
    expect(fakeCart.latestStockFor(1), 0);

    ScaffoldMessenger.of(tester.element(find.byType(Scaffold).first))
        .hideCurrentSnackBar();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add to Cart').first);
    await tester.pumpAndSettle();
    expect(fakeCart.totalUnits, 3);
    expect(find.text('3'), findsOneWidget); // badge shows total units = 3

    // Logout clears local memory only; logging back in restores reserved cart
    await tester.tap(find.byTooltip('Sign Out'));
    await tester.pumpAndSettle();
    expect(find.text('Welcome Back!'), findsOneWidget);

    await type(tester, 0, 'a@b.com');
    await type(tester, 1, 'secret');
    await tester.ensureVisible(find.widgetWithText(FilledButton, 'Sign In'));
    await tester.tap(find.widgetWithText(FilledButton, 'Sign In'));
    await tester.pumpAndSettle();
    expect(fakeCart.totalUnits, 3);

    // Navigate to CartPage
    await tester.ensureVisible(find.byTooltip('Shopping Cart'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Shopping Cart'));
    await tester.pumpAndSettle();
    expect(find.text('Shopping Cart'), findsOneWidget);
    expect(find.text("Amr Tester's reserved basket"), findsOneWidget);
    expect(find.text(r'$7.50'), findsOneWidget); // Subtotal: 2*2.00 + 1*3.50
    expect(find.text(r'$4.99'), findsOneWidget); // Delivery Fee
    expect(find.text(r'$12.49'), findsOneWidget); // Total Amount
    expect(find.text('Proceed to Checkout'), findsOneWidget);

    // Trying to increase Apple when stock is 0 shows insufficient stock message
    await tester.tap(find.byTooltip('Increase quantity').first);
    await tester.pumpAndSettle();
    expect(find.text('No additional stock is available for Apple.'), findsOneWidget);

    // Decrease Apple (2 -> 1), stock becomes 1
    await tester.tap(find.byTooltip('Decrease quantity').first);
    await tester.pumpAndSettle();
    expect(fakeCart.reservedQuantityFor(1), 1);
    expect(fakeCart.latestStockFor(1), 1);

    // Delete Apple and Milk with confirmation dialog
    await tester.tap(find.byTooltip('Remove Apple'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Remove Apple (1 unit)'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
    await tester.pumpAndSettle();
    expect(fakeCart.latestStockFor(1), 2);

    await tester.tap(find.byTooltip('Remove Milk'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
    await tester.pumpAndSettle();
    expect(fakeCart.latestStockFor(2), 10);

    // Empty cart UI shows Continue Shopping
    expect(find.text('Your cart is empty'), findsOneWidget);
    await tester.tap(find.text('Continue Shopping'));
    await tester.pumpAndSettle();
    expect(find.text('Welcome, Amr Tester'), findsOneWidget);
  });

  testWidgets(
      'Complete Checkout flow: Cart -> Checkout validation -> Place Order -> Confirmation -> Continue Shopping',
      (tester) async {
    fakeProducts.products = [
      const Product(id: 1, name: 'Apple', price: 2.00, category: 'fruits', quantity: 5),
      const Product(id: 2, name: 'Milk', price: 3.50, category: 'dairy', quantity: 5),
    ];
    fake.authenticated = true;

    await tester.pumpWidget(const LuxeGroceryApp());
    await tester.pumpAndSettle();

    // Add 1 Apple ($2.00) and 1 Milk ($3.50) -> Subtotal $5.50
    await tester.ensureVisible(find.text('Add to Cart').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add to Cart').first);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add to Cart').first);
    await tester.pumpAndSettle();

    // Open Cart and verify summary + Proceed to Checkout
    await tester.ensureVisible(find.byTooltip('Shopping Cart'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Shopping Cart'));
    await tester.pumpAndSettle();
    expect(find.text(r'$5.50'), findsOneWidget);
    expect(find.text(r'$4.99'), findsOneWidget);
    expect(find.text(r'$10.49'), findsOneWidget);

    await tester.tap(find.text('Proceed to Checkout'));
    await tester.pumpAndSettle();

    // Verify Checkout page sections, prefilled profile name, COD, and prices
    expect(find.text('Checkout'), findsOneWidget);
    expect(find.text('Delivery Address'), findsAtLeastNWidgets(1));
    expect(find.text('Amr Tester'), findsOneWidget);
    expect(find.text('Cash on Delivery'), findsOneWidget);
    expect(find.text(r'$5.50'), findsOneWidget);
    expect(find.text(r'$4.99'), findsOneWidget);
    expect(find.text(r'$10.49'), findsAtLeastNWidgets(1));

    // Submitting with empty phone/address shows validation messages and does not place order
    await tester.tap(find.text('Place Order'));
    await tester.pumpAndSettle();
    expect(find.text('Please enter your phone number.'), findsOneWidget);
    expect(find.text('Please enter your delivery address.'), findsOneWidget);
    expect(find.text('Please enter your city or area.'), findsOneWidget);
    expect(fakeCheckout.orders, isEmpty);

    // Invalid phone rejected
    await type(tester, 1, '123');
    await type(tester, 2, '12 Nile Street, Apt 4');
    await type(tester, 3, 'Zamalek, Cairo');
    await tester.tap(find.text('Place Order'));
    await tester.pumpAndSettle();
    expect(
      find.text('Please enter a valid phone number (7–15 digits).'),
      findsOneWidget,
    );
    expect(fakeCheckout.orders, isEmpty);

    // Valid phone (optional instructions left empty) -> fails first on simulated network error
    await type(tester, 1, '+20 100 555 0199');
    fakeCheckout.forcedError = const CheckoutException(
      'Connection timed out or was interrupted.',
      isUncertainNetwork: true,
    );
    await tester.tap(find.text('Place Order'));
    await tester.pumpAndSettle();
    expect(find.text('Connection timed out or was interrupted.'), findsOneWidget);
    expect(fakeCart.totalUnits, 2); // Cart MUST NOT be cleared on failure

    // Retry with same idempotency key succeeds
    fakeCheckout.forcedError = null;
    await tester.tap(find.text('Place Order'));
    await tester.pumpAndSettle();

    // Order Confirmation Page displays server-returned details
    expect(find.text('Order Placed Successfully!'), findsOneWidget);
    expect(find.text('order-1'), findsOneWidget);
    expect(find.text('Cash on Delivery'), findsOneWidget);
    expect(find.text('Pending'), findsOneWidget);
    expect(find.text('Unpaid'), findsOneWidget);
    expect(find.text(r'$10.49'), findsOneWidget);
    expect(fakeCart.totalUnits, 0);
    expect(fakeCheckout.placedKeys.length, 1);

    // Continue Shopping returns to HomePage
    await tester.tap(find.text('Continue Shopping'));
    await tester.pumpAndSettle();
    expect(find.text('Welcome, Amr Tester'), findsOneWidget);
  });

  testWidgets('Repeated Place Order taps do not submit duplicate orders',
      (tester) async {
    fakeProducts.products = [
      const Product(id: 1, name: 'Apple', price: 2.00, category: 'fruits', quantity: 5),
    ];
    fake.authenticated = true;

    await tester.pumpWidget(const LuxeGroceryApp());
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Add to Cart').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add to Cart').first);
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.byTooltip('Shopping Cart'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Shopping Cart'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Proceed to Checkout'));
    await tester.pumpAndSettle();

    await type(tester, 1, '+20 100 555 0199');
    await type(tester, 2, '12 Nile Street, Apt 4');
    await type(tester, 3, 'New Cairo');
    fakeCheckout.delay = const Duration(milliseconds: 250);

    await tester.tap(find.text('Place Order'));
    await tester.pump(const Duration(milliseconds: 50));
    // Tapping again while loading should be ignored (button is disabled)
    await tester.tap(find.byType(FilledButton).last, warnIfMissed: false);
    await tester.pumpAndSettle();

    expect(fakeCheckout.orders.length, 1);
    expect(find.text('Order Placed Successfully!'), findsOneWidget);
  });
}
