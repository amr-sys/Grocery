import 'package:flutter/material.dart';

import '../../../core/constants/app_strings.dart';
import '../../../core/utils/snackbar_utils.dart';
import '../../../core/validators/validators.dart';
import '../../../core/widgets/auth_scaffold.dart';
import '../services/auth_service.dart';
import '../widgets/auth_footer_link.dart';
import '../widgets/auth_header.dart';
import '../widgets/custom_text_field.dart';
import '../widgets/primary_button.dart';

/// Recovery step 1: request the reset email.
class ForgotPasswordPage extends StatefulWidget {
  const ForgotPasswordPage({super.key, this.initialEmail});
  final String? initialEmail;

  @override
  State<ForgotPasswordPage> createState() => _ForgotPasswordPageState();
}

class _ForgotPasswordPageState extends State<ForgotPasswordPage> {
  final _formKey = GlobalKey<FormState>();
  late final _email = TextEditingController(text: widget.initialEmail ?? '');
  final AuthService _auth = AuthServiceLocator.instance;
  bool _loading = false;
  bool _sent = false;

  @override
  void dispose() {
    _email.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    FocusScope.of(context).unfocus();
    setState(() => _loading = true);
    final result = await _auth.sendPasswordReset(_email.text.trim());
    if (!mounted) return;
    setState(() {
      _loading = false;
      _sent = result.success;
    });
    showAppMessage(context, result.message ?? '');
  }

  @override
  Widget build(BuildContext context) {
    return AuthScaffold(
      child: Form(
        key: _formKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AuthHeader(
              title: 'Reset Password',
              subtitle: _sent
                  ? 'Check your email and open the reset link on this phone to choose a new password.'
                  : 'Enter your registered email and we\'ll send you a link to reset your password.',
            ),
            const SizedBox(height: 28),
            CustomTextField(
              label: AppStrings.email,
              hint: AppStrings.emailHint,
              icon: Icons.mail_outline,
              controller: _email,
              keyboardType: TextInputType.emailAddress,
              textInputAction: TextInputAction.done,
              autofillHints: const [AutofillHints.email],
              validator: Validators.email,
              onChanged: (_) => setState(() {}),
              onFieldSubmitted: (_) => _submit(),
            ),
            const SizedBox(height: 24),
            PrimaryButton(
              label: _sent ? 'Resend Link' : 'Send Reset Link',
              isLoading: _loading,
              onPressed: Validators.email(_email.text) == null ? _submit : null,
            ),
            const SizedBox(height: 16),
            AuthFooterLink(
              prompt: 'Remembered it? ',
              action: AppStrings.signIn,
              onTap: () => Navigator.of(context).maybePop(),
            ),
          ],
        ),
      ),
    );
  }
}
