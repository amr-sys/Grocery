import 'package:flutter/foundation.dart';

/// Supabase connection settings.
///
/// Only the PUBLIC project URL and publishable (anon) key belong here. They are
/// safe to ship in a mobile app because tables are protected by Row Level
/// Security. NEVER put the service_role / secret key in this app.
///
/// Values can be overridden at build time without editing code:
///   flutter run --dart-define=SUPABASE_URL=... --dart-define=SUPABASE_PUBLISHABLE_KEY=...
class SupabaseConfig {
  SupabaseConfig._();

  static const String url = String.fromEnvironment(
    'SUPABASE_URL',
    defaultValue: 'https://cspvtysjctzywukbbowb.supabase.co',
  );

  static const String publishableKey = String.fromEnvironment(
    'SUPABASE_PUBLISHABLE_KEY',
    defaultValue: 'sb_publishable_QbvJmVFuWlG9fQlXOcOmQw_hGOMcnYV',
  );

  /// Custom URL scheme registered in android/app/src/main/AndroidManifest.xml
  /// and ios/Runner/Info.plist.
  static const String scheme = 'com.luxegrocery.app';

  /// Where Google sign-in (and email confirmation) returns to the app.
  /// Must be listed in Supabase -> Authentication -> URL Configuration -> Redirect URLs.
  static const String oauthRedirect = '$scheme://login-callback';

  /// Where the password-reset email link returns to the app.
  /// Must be listed in Supabase -> Authentication -> URL Configuration -> Redirect URLs.
  static const String resetRedirect = '$scheme://reset-password';

  /// Mobile uses custom deep-link schemes; Web falls back to the active origin.
  static String? get effectiveOAuthRedirect => kIsWeb ? null : oauthRedirect;
  static String? get effectiveResetRedirect => kIsWeb ? null : resetRedirect;
}
