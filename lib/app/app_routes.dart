import 'package:flutter/material.dart';

import '../features/authentication/pages/forgot_password_page.dart';
import '../features/authentication/pages/login_page.dart';
import '../features/authentication/pages/reset_password_page.dart';
import '../features/authentication/pages/signup_page.dart';
import '../features/authentication/services/auth_service.dart';
import '../features/cart/pages/cart_page.dart';
import '../features/checkout/models/order_model.dart';
import '../features/checkout/pages/checkout_page.dart';
import '../features/checkout/pages/order_confirmation_page.dart';
import '../features/home/pages/home_page.dart';

/// Named routes for the app.
class AppRoutes {
  AppRoutes._();

  static const String login = '/login';
  static const String signup = '/signup';
  static const String forgotPassword = '/forgot-password';
  static const String resetPassword = '/reset-password';
  static const String home = '/home';
  static const String cart = '/cart';
  static const String checkout = '/checkout';
  static const String orderConfirmation = '/order-confirmation';
  static String get initial =>
      AuthServiceLocator.instance.isAuthenticated ? home : login;

  static Route<dynamic> onGenerateRoute(RouteSettings settings) {
    final Widget page;
    switch (settings.name) {
      case home:
        page = AuthServiceLocator.instance.isAuthenticated
            ? const HomePage()
            : const LoginPage();
        break;
      case cart:
        page = AuthServiceLocator.instance.isAuthenticated
            ? const CartPage()
            : const LoginPage();
        break;
      case checkout:
        page = AuthServiceLocator.instance.isAuthenticated
            ? const CheckoutPage()
            : const LoginPage();
        break;
      case orderConfirmation:
        if (!AuthServiceLocator.instance.isAuthenticated) {
          page = const LoginPage();
        } else {
          final order = settings.arguments;
          page = order is OrderModel
              ? OrderConfirmationPage(order: order)
              : const HomePage();
        }
        break;
      case signup:
        page = const SignUpPage();
        break;
      case forgotPassword:
        page = ForgotPasswordPage(initialEmail: settings.arguments as String?);
        break;
      case resetPassword:
        page = const ResetPasswordPage();
        break;
      case login:
      default:
        page = const LoginPage();
    }
    return PageRouteBuilder(
      settings: settings,
      transitionDuration: const Duration(milliseconds: 280),
      pageBuilder: (_, __, ___) => page,
      transitionsBuilder: (_, anim, __, child) {
        final curved =
            CurvedAnimation(parent: anim, curve: Curves.easeOutCubic);
        return FadeTransition(
          opacity: curved,
          child: SlideTransition(
            position: Tween(begin: const Offset(0, 0.03), end: Offset.zero)
                .animate(curved),
            child: child,
          ),
        );
      },
    );
  }
}
