import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/config/supabase_config.dart';
import 'auth_service.dart';
import 'network_error_helper.dart';

/// Supabase Auth implementation. Uses only the public publishable key.
/// The full name is sent as `full_name` user metadata for the database
/// trigger - this class never writes profile rows itself.
class SupabaseAuthService with WidgetsBindingObserver implements AuthService {
  SupabaseAuthService(this._client) {
    _sub = _client.auth.onAuthStateChange.listen(
      (state) {
        switch (state.event) {
          case AuthChangeEvent.passwordRecovery:
            _recovery = true;
            _emitLinkEvent(AuthLinkEvent.passwordRecovery);
          case AuthChangeEvent.signedIn:
            if (_oauth != null) {
              _completeOAuth(const AuthResult.success('Signed in successfully!'));
            } else if (!_recovery && !_suppressSignedInEvent) {
              // Covers email-confirmation deep links opening the app.
              _emitLinkEvent(AuthLinkEvent.signedIn);
            }
          case AuthChangeEvent.signedOut:
            _recovery = false;
            if (_oauth != null) {
              _completeOAuth(const AuthResult.failure('Google sign-in was cancelled.'));
            }
            if (_suppressSignedOutEvent) {
              _suppressSignedOutEvent = false;
            } else {
              _emitLinkEvent(AuthLinkEvent.signedOut);
            }
          default:
            break;
        }
      },
      // Errors from opening a deep link (expired / already-used / invalid).
      onError: (Object e) {
        if (_oauth != null) {
          _completeOAuth(
              AuthResult.failure(_message(e, 'Google sign-in failed. Please try again.')));
        } else {
          _emitLinkEvent(AuthLinkEvent.invalidLink);
        }
      },
    );
    WidgetsBinding.instance.addObserver(this);
  }

  final SupabaseClient _client;
  late final StreamSubscription<AuthState> _sub;
  final _links = StreamController<AuthLinkEvent>.broadcast();
  AuthLinkEvent? _pendingLink;
  bool _recovery = false;
  bool _suppressSignedInEvent = false;
  bool _suppressSignedOutEvent = false;
  Completer<AuthResult>? _oauth;
  Timer? _cancelTimer;

  @override
  Stream<AuthLinkEvent> get linkEvents => _links.stream;

  @override
  AuthLinkEvent? consumePendingLinkEvent() {
    final pending = _pendingLink;
    _pendingLink = null;
    return pending;
  }

  void _emitLinkEvent(AuthLinkEvent event) {
    if (_links.isClosed) return;
    if (_links.hasListener) {
      _links.add(event);
    } else {
      _pendingLink = event;
    }
  }

  @override
  bool get isAuthenticated => !_recovery && _client.auth.currentSession != null;

  @override
  String? get currentUserId =>
      isAuthenticated ? _client.auth.currentUser?.id : null;

  @override
  bool get hasRecoverySession => _recovery && _client.auth.currentSession != null;

  // ---------- Email / password ----------

  @override
  Future<AuthResult> signInWithEmail({required String email, required String password}) async {
    _suppressSignedInEvent = true;
    try {
      final res = await _client.auth.signInWithPassword(email: email, password: password);
      if (res.session == null) {
        return const AuthResult.failure('Sign-in failed. Please try again.');
      }
      _recovery = false;
      return const AuthResult.success('Signed in successfully!');
    } catch (e) {
      return AuthResult.failure(_message(e, 'Sign-in failed. Please try again.'));
    } finally {
      _suppressSignedInEvent = false;
    }
  }

  @override
  Future<AuthResult> signUpWithEmail(
      {required String fullName, required String email, required String password}) async {
    _suppressSignedInEvent = true;
    try {
      final res = await _client.auth.signUp(
        email: email,
        password: password,
        data: {'full_name': fullName},
        emailRedirectTo: SupabaseConfig.effectiveOAuthRedirect,
      );
      final user = res.user;
      // With email confirmation on, Supabase hides existing accounts by
      // returning a user with no identities.
      if (user != null && (user.identities?.isEmpty ?? false)) {
        return const AuthResult.failure(
            'An account with this email already exists. Please sign in instead.');
      }
      if (res.session == null) {
        return const AuthResult.confirmEmail(
            'Account created successfully! Please check your email and confirm your address before signing in.');
      }
      return const AuthResult.success('Account created successfully!');
    } catch (e) {
      return AuthResult.failure(
          _message(e, 'We couldn\'t create your account. Please try again.'));
    } finally {
      _suppressSignedInEvent = false;
    }
  }

  // ---------- Password recovery ----------

  @override
  Future<AuthResult> sendPasswordReset(String email) async {
    try {
      await _client.auth.resetPasswordForEmail(
        email,
        redirectTo: SupabaseConfig.effectiveResetRedirect,
      );
      return const AuthResult.success(
          'If an account exists for this email, a reset link is on its way. Please check your inbox.');
    } catch (e) {
      return AuthResult.failure(
          _message(e, 'We couldn\'t send the reset email. Please try again.'));
    }
  }

  @override
  Future<AuthResult> updatePassword(String newPassword) async {
    if (_client.auth.currentSession == null) {
      return const AuthResult.failure(
          'This reset link is invalid or has expired. Please request a new one.');
    }
    try {
      await _client.auth.updateUser(UserAttributes(password: newPassword));
      _recovery = false;
      _suppressSignedOutEvent = true;
      try {
        await _client.auth.signOut();
      } catch (_) {
        _suppressSignedOutEvent = false;
      }
      return const AuthResult.success('Your password has been updated. You can now sign in.');
    } catch (e) {
      return AuthResult.failure(
          _message(e, 'We couldn\'t update your password. Please try again.'));
    }
  }

  @override
  Future<AuthResult> signOut() async {
    _suppressSignedOutEvent = true;
    try {
      await _client.auth.signOut();
      _recovery = false;
      return const AuthResult.success('Signed out successfully.');
    } catch (e) {
      _suppressSignedOutEvent = false;
      return AuthResult.failure(_message(e, 'Could not sign out. Please try again.'));
    }
  }

  // ---------- Google OAuth ----------

  @override
  Future<AuthResult> signInWithGoogle() async {
    _completeOAuth(const AuthResult.failure('Google sign-in was restarted.'));
    final completer = _oauth = Completer<AuthResult>();
    try {
      final launched = await _client.auth.signInWithOAuth(
        OAuthProvider.google,
        redirectTo: SupabaseConfig.effectiveOAuthRedirect,
        authScreenLaunchMode: LaunchMode.externalApplication,
      );
      if (!launched) {
        _completeOAuth(
            const AuthResult.failure('Couldn\'t open the browser for Google sign-in.'));
      }
    } catch (e) {
      _completeOAuth(AuthResult.failure(_message(e, 'Google sign-in failed. Please try again.')));
    }
    return completer.future;
  }

  /// When the user comes back from the browser without finishing, treat it as
  /// a cancellation after a grace period for the PKCE deep link exchange.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _oauth != null) {
      _cancelTimer?.cancel();
      _cancelTimer = Timer(const Duration(seconds: 6), () {
        if (_oauth == null) return;
        if (!_recovery && _client.auth.currentSession != null) {
          _completeOAuth(const AuthResult.success('Signed in successfully!'));
        } else {
          _completeOAuth(const AuthResult.failure('Google sign-in was cancelled.'));
        }
      });
    }
  }

  void _completeOAuth(AuthResult result) {
    _cancelTimer?.cancel();
    final c = _oauth;
    _oauth = null;
    if (c != null && !c.isCompleted) c.complete(result);
  }

  // ---------- Errors ----------

  String _message(Object e, String fallback) {
    if (isSocketException(e) || e is AuthRetryableFetchException || e is TimeoutException) {
      return 'No internet connection or the server is unreachable. Please try again.';
    }
    if (e is AuthException) {
      final m = e.message.toLowerCase();
      final code = e.code ?? '';
      if (code == 'invalid_credentials' || m.contains('invalid login credentials')) {
        return 'Incorrect email or password.';
      }
      if (code == 'email_not_confirmed' || m.contains('email not confirmed')) {
        return 'Please confirm your email address before signing in.';
      }
      if (code == 'user_already_exists' || m.contains('already registered')) {
        return 'An account with this email already exists. Please sign in instead.';
      }
      if (code == 'same_password' || m.contains('different from the old')) {
        return 'Your new password must be different from your old one.';
      }
      if (code == 'weak_password' || m.contains('password should')) return e.message;
      if (code.startsWith('over_') || m.contains('rate limit') || e.statusCode == '429') {
        return 'Too many attempts. Please wait a minute and try again.';
      }
      if (m.contains('expired') || (m.contains('invalid') && m.contains('link'))) {
        return 'This link is invalid or has expired. Please request a new one.';
      }
      if ((int.tryParse(e.statusCode ?? '') ?? 0) >= 500) {
        return 'Our server is having trouble right now. Please try again shortly.';
      }
      return e.message;
    }
    return fallback;
  }

  void dispose() {
    _cancelTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _sub.cancel();
    _links.close();
  }
}
