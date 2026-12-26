import 'dart:async';

import 'package:flutter/material.dart';

import '../core/constants/app_strings.dart';
import '../features/authentication/services/auth_service.dart';
import '../features/cart/services/cart_service.dart';
import '../features/recommendations/services/recommendation_service.dart';
import 'app_routes.dart';
import 'app_theme.dart';

class LuxeGroceryApp extends StatefulWidget {
  const LuxeGroceryApp({super.key});

  @override
  State<LuxeGroceryApp> createState() => _LuxeGroceryAppState();
}

class _LuxeGroceryAppState extends State<LuxeGroceryApp> {
  final _navigatorKey = GlobalKey<NavigatorState>();
  final _messengerKey = GlobalKey<ScaffoldMessengerState>();
  StreamSubscription<AuthLinkEvent>? _sub;
  late final String _initialRoute;

  @override
  void initState() {
    super.initState();
    final auth = AuthServiceLocator.instance;
    _initialRoute = auth.isAuthenticated ? AppRoutes.home : AppRoutes.login;
    _sub = auth.linkEvents.listen(_handleLinkEvent);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final pending = auth.consumePendingLinkEvent();
      if (pending != null) _handleLinkEvent(pending);
    });
  }

  void _handleLinkEvent(AuthLinkEvent event) {
    switch (event) {
      case AuthLinkEvent.passwordRecovery:
        _navigatorKey.currentState?.pushNamedAndRemoveUntil(
          AppRoutes.resetPassword,
          (route) => route.settings.name == AppRoutes.login,
        );
      case AuthLinkEvent.signedIn:
        CartServiceLocator.instance.loadCart();
        RecommendationServiceLocator.instance.clearLocalState();
        _navigatorKey.currentState?.pushNamedAndRemoveUntil(AppRoutes.home, (_) => false);
      case AuthLinkEvent.signedOut:
        CartServiceLocator.instance.clearLocalState();
        RecommendationServiceLocator.instance.clearLocalState();
        _navigatorKey.currentState?.pushNamedAndRemoveUntil(AppRoutes.login, (_) => false);
      case AuthLinkEvent.invalidLink:
        _messengerKey.currentState
          ?..hideCurrentSnackBar()
          ..showSnackBar(const SnackBar(
              content: Text(
                  'This link is invalid, expired or already used. Please request a new one.')));
    }
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: AppStrings.appName,
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light,
      navigatorKey: _navigatorKey,
      scaffoldMessengerKey: _messengerKey,
      initialRoute: _initialRoute,
      onGenerateRoute: AppRoutes.onGenerateRoute,
    );
  }
}
