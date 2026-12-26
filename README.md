# LUXE GROCERY — Flutter App (Phase 1: Login & Sign Up)

Premium grocery shopping app. Phase 1 contains only the **Login** (`/login`) and **Sign Up** (`/signup`) screens, the brand theme, and an authentication service ready to connect to Supabase later.

Checked with Flutter 3.41: `flutter analyze` → no issues, `flutter test` → all 8 tests pass.

## 1. Requirements
- Flutter SDK (latest stable) — https://docs.flutter.dev/get-started/install
- Android Studio (for the Android SDK + emulator)
- VS Code with the **Flutter** and **Dart** extensions

Check your setup: `flutter doctor`

## 2. Open in VS Code
1. Unzip `luxe_grocery.zip`.
2. VS Code → **File → Open Folder…** → choose the `luxe_grocery` folder.
3. Open a terminal (**Terminal → New Terminal**) and run:
   ```bash
   flutter pub get
   ```

## 3. Run on an Android emulator
1. Android Studio → **Device Manager** → create a device (e.g. Pixel 7) and start it.
   Or in VS Code: `Ctrl+Shift+P` → **Flutter: Launch Emulator**.
2. Pick the device in the VS Code status bar (bottom right).
3. Press **F5**, or run:
   ```bash
   flutter run
   ```

## 4. Check & test
```bash
flutter analyze
flutter test
```

## 5. Project structure
```
lib/
  main.dart                      # Entry point
  app/
    app.dart                     # MaterialApp
    app_colors.dart              # Official color palette (AppColors)
    app_theme.dart               # Material 3 theme, Poppins + Inter
    app_routes.dart              # /login, /signup
  core/
    constants/app_strings.dart   # All UI text (ready for Arabic later)
    constants/app_spacing.dart   # Spacing, radius, sizes
    validators/validators.dart   # Email / name / password rules
    utils/snackbar_utils.dart    # Friendly messages
    widgets/auth_scaffold.dart   # Ivory background + white card layout
  features/authentication/
    pages/login_page.dart
    pages/signup_page.dart
    services/auth_service.dart   # AuthService interface (backend not connected)
    widgets/
      brand_logo.dart            # Leaf + bag logo (CustomPainter)
      custom_text_field.dart
      primary_button.dart
      google_signin_button.dart
      auth_divider.dart
      auth_header.dart
      auth_footer_link.dart
      password_requirements.dart
assets/images/, assets/icons/    # Local assets (empty for now)
test/
  validators_test.dart
  widget_test.dart
android/ ios/ web/               # Platform folders
```

## 6. Authentication status
No backend is connected yet. `UnconfiguredAuthService` **never** pretends to log in: Sign In, Create Account, Google and Forgot Password all show
"Sign-in isn't available yet. Our account service still needs to be connected."

### Connecting Supabase later
1. Add `supabase_flutter` to `pubspec.yaml`.
2. Create `SupabaseAuthService implements AuthService` in `features/authentication/services/`.
3. Initialize Supabase in `main.dart`, then set
   `AuthServiceLocator.instance = SupabaseAuthService();`
The pages don't need to change. Google sign-in also needs OAuth credentials in Google Cloud + Supabase.

## 7. Next phases (not built yet)
Supabase Auth → profiles → existing Products table → categories → cart → checkout → orders.

---

## Phase 2 – Authentication (Supabase)

Implemented with `supabase_flutter`:

- **Sign Up** – `auth.signUp` with the full name sent as user metadata `full_name`.
  The app never writes profile rows; your database trigger is expected to do that.
  With email confirmation ON, the app tells the user to confirm their email first.
- **Sign In** – `auth.signInWithPassword`; shows "Signed in successfully!" and stays on the Login screen.
- **Forgot Password** – Forgot Password screen → `resetPasswordForEmail` →
  the email link opens the app → **Set New Password** screen → `updateUser(password)`.
  Expired / used links show a friendly message and a "Request New Link" button.
- **Google** – `signInWithOAuth(OAuthProvider.google)` in the external browser,
  returning to the app through a deep link. Cancelling shows "Google sign-in was cancelled."
- **Sessions** – stored on the device and refreshed automatically by `supabase_flutter`.

### Configuration you must do once (Supabase dashboard)

Authentication → URL Configuration → **Redirect URLs** → add both:

```
com.luxegrocery.app://login-callback
com.luxegrocery.app://reset-password
```

Leave the Google Cloud "Authorized redirect URI" as your Supabase callback
(`https://cspvtysjctzywukbbowb.supabase.co/auth/v1/callback`). Do not change it.

### Keys

`lib/core/config/supabase_config.dart` contains only the public project URL and
publishable key (safe for apps). Never add the service_role / secret key.
To use other values without editing code:

```
flutter run --dart-define=SUPABASE_URL=https://xxx.supabase.co --dart-define=SUPABASE_PUBLISHABLE_KEY=sb_publishable_xxx
```

### Testing on the emulator

1. `flutter pub get`, start the emulator, press F5 in VS Code.
2. Sign up → open the confirmation email **on the emulator** (or on a computer; then sign in in the app).
3. Forgot Password → open the reset email **inside the emulator** (e.g. Gmail app or Chrome on the emulator) so the link can open the app.
4. You can also fire the deep link manually:
   `adb shell am start -a android.intent.action.VIEW -d "com.luxegrocery.app://reset-password"`
