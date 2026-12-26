/// Result of an authentication attempt.
class AuthResult {
  const AuthResult._(this.success, this.message, {this.needsEmailConfirmation = false});
  const AuthResult.success([String? message]) : this._(true, message);
  const AuthResult.confirmEmail(String message)
      : this._(true, message, needsEmailConfirmation: true);
  const AuthResult.failure(String message) : this._(false, message);

  final bool success;
  final String? message;

  /// True after sign-up when Supabase requires the user to confirm their email
  /// before a session exists.
  final bool needsEmailConfirmation;
}

/// Events the app shell reacts to globally (e.g. a recovery link was opened).
enum AuthLinkEvent { passwordRecovery, signedIn, signedOut, invalidLink }

/// Contract the UI depends on. The real implementation is
/// [SupabaseAuthService]; tests inject their own.
abstract class AuthService {
  Future<AuthResult> signInWithEmail({required String email, required String password});
  Future<AuthResult> signUpWithEmail(
      {required String fullName, required String email, required String password});
  Future<AuthResult> signInWithGoogle();
  Future<AuthResult> sendPasswordReset(String email);
  Future<AuthResult> updatePassword(String newPassword);
  Future<AuthResult> signOut();

  /// True while a non-recovery authenticated session is active.
  bool get isAuthenticated;

  /// Authenticated user's ID when signed in, or `null` when signed out.
  String? get currentUserId;

  /// True while a password-recovery session from an email link is active.
  bool get hasRecoverySession;

  /// Deep-link and auth-state driven events.
  Stream<AuthLinkEvent> get linkEvents;

  /// Returns and clears any event emitted before the app shell subscribed.
  AuthLinkEvent? consumePendingLinkEvent();
}

/// Single place to choose the implementation. Set in `main()`.
class AuthServiceLocator {
  AuthServiceLocator._();
  static late AuthService instance;
}
