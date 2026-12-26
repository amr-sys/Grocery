import 'package:flutter/material.dart';

import '../../../app/app_routes.dart';
import '../../../core/constants/app_strings.dart';
import '../../../core/utils/snackbar_utils.dart';
import '../../../core/validators/validators.dart';
import '../../../core/widgets/auth_scaffold.dart';
import '../services/auth_service.dart';
import '../widgets/auth_header.dart';
import '../widgets/custom_text_field.dart';
import '../widgets/password_requirements.dart';
import '../widgets/primary_button.dart';

/// Recovery step 3: opened from the email link; sets the new password.
class ResetPasswordPage extends StatefulWidget {
  const ResetPasswordPage({super.key});

  @override
  State<ResetPasswordPage> createState() => _ResetPasswordPageState();
}

class _ResetPasswordPageState extends State<ResetPasswordPage> {
  final _formKey = GlobalKey<FormState>();
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  final AuthService _auth = AuthServiceLocator.instance;
  bool _loading = false;

  bool get _isValid =>
      Validators.strongPassword(_password.text) == null &&
      Validators.confirmPassword(_confirm.text, _password.text) == null;

  @override
  void dispose() {
    _password.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    FocusScope.of(context).unfocus();
    setState(() => _loading = true);
    final result = await _auth.updatePassword(_password.text);
    if (!mounted) return;
    setState(() => _loading = false);
    showAppMessage(context, result.message ?? '');
    if (result.success) {
      Navigator.of(context).pushNamedAndRemoveUntil(AppRoutes.login, (_) => false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final valid = _auth.hasRecoverySession;
    return AuthScaffold(
      child: Form(
        key: _formKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AuthHeader(
              title: 'Set New Password',
              subtitle: valid
                  ? 'Choose a new password for your LUXE GROCERY account.'
                  : 'This reset link is invalid or has expired. Please request a new one.',
            ),
            const SizedBox(height: 28),
            if (valid) ...[
              CustomTextField(
                label: 'New Password',
                hint: AppStrings.createPasswordHint,
                icon: Icons.lock_outline,
                controller: _password,
                isPassword: true,
                autofillHints: const [AutofillHints.newPassword],
                validator: Validators.strongPassword,
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 10),
              PasswordRequirements(password: _password.text),
              const SizedBox(height: 16),
              CustomTextField(
                label: AppStrings.confirmPassword,
                hint: AppStrings.confirmPasswordHint,
                icon: Icons.lock_outline,
                controller: _confirm,
                isPassword: true,
                textInputAction: TextInputAction.done,
                validator: (v) => Validators.confirmPassword(v, _password.text),
                onChanged: (_) => setState(() {}),
                onFieldSubmitted: (_) => _isValid ? _submit() : null,
              ),
              const SizedBox(height: 24),
              PrimaryButton(
                label: 'Update Password',
                isLoading: _loading,
                onPressed: _isValid ? _submit : null,
              ),
            ] else
              PrimaryButton(
                label: 'Request New Link',
                onPressed: () =>
                    Navigator.of(context).pushReplacementNamed(AppRoutes.forgotPassword),
              ),
          ],
        ),
      ),
    );
  }
}
