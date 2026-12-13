import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../about/about.dart';
import '../api/api_exception.dart';
import '../auth/providers.dart';
import 'change_password.dart';

/// "Forgot password?" on the sign-in screen. Staff ask a manager, who resets
/// it on the Staff page. The owner gets a one-time reset code from NK Flow and
/// chooses a new password here; on success they're signed in.
Future<void> showForgotPassword(BuildContext context) =>
    showDialog<void>(context: context, builder: (_) => const ForgotPasswordDialog());

class ForgotPasswordDialog extends ConsumerStatefulWidget {
  const ForgotPasswordDialog({super.key});

  @override
  ConsumerState<ForgotPasswordDialog> createState() => _ForgotPasswordDialogState();
}

class _ForgotPasswordDialogState extends ConsumerState<ForgotPasswordDialog> {
  final _email = TextEditingController();
  final _code = TextEditingController();
  final _new = TextEditingController();
  final _again = TextEditingController();
  var _busy = false;
  String? _emailError;
  String? _codeError;
  String? _newError;
  String? _againError;
  String? _error;

  @override
  void dispose() {
    _email.dispose();
    _code.dispose();
    _new.dispose();
    _again.dispose();
    super.dispose();
  }

  Future<void> _reset() async {
    setState(() {
      _emailError = _email.text.contains('@') ? null : 'Enter your email';
      _codeError = _code.text.trim().isEmpty ? 'Enter the reset code from NK Flow' : null;
      _newError = _new.text.length < minPasswordLength ? 'Use at least $minPasswordLength characters' : null;
      _againError = _again.text != _new.text ? 'The passwords don’t match' : null;
      _error = null;
    });
    if (_emailError != null || _codeError != null || _newError != null || _againError != null) return;
    final navigator = Navigator.of(context);
    setState(() => _busy = true);
    try {
      await ref
          .read(authControllerProvider.notifier)
          .ownerReset(email: _email.text, code: _code.text, newPassword: _new.text);
      navigator.pop();
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        switch (e.code) {
          case 'invalid_code' || 'code_expired':
            _codeError = e.message;
          case 'not_owner':
            _emailError = e.message;
          default:
            _error = e.message;
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    return AlertDialog(
      icon: const Icon(Icons.lock_reset, size: 32),
      title: const Text('Forgot your password?'),
      content: SizedBox(
        width: 400,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Staff and managers', style: theme.textTheme.titleSmall),
              const SizedBox(height: 4),
              Text(
                'Ask your manager or the shop’s owner. They reset it in Inventory, on the Staff page.',
                style: muted,
              ),
              const SizedBox(height: 16),
              Text('The shop’s owner', style: theme.textTheme.titleSmall),
              const SizedBox(height: 4),
              Text(
                'Call or WhatsApp NK Flow ($supportPhones) for a reset code, then enter it here with a new password.',
                style: muted,
              ),
              const SizedBox(height: 16),
              AutofillGroup(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextField(
                      controller: _email,
                      keyboardType: TextInputType.emailAddress,
                      autofillHints: const [AutofillHints.email],
                      decoration: InputDecoration(
                        labelText: 'Your email',
                        errorText: _emailError,
                        errorMaxLines: 3,
                        border: const OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 16),
                    TextField(
                      controller: _code,
                      textCapitalization: TextCapitalization.characters,
                      autocorrect: false,
                      decoration: InputDecoration(
                        labelText: 'Reset code',
                        hintText: 'K7QM-4XPT-9HDW',
                        errorText: _codeError,
                        errorMaxLines: 3,
                        border: const OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 16),
                    PasswordField(
                      controller: _new,
                      label: 'New password',
                      hint: 'At least $minPasswordLength characters',
                      errorText: _newError,
                      newPassword: true,
                    ),
                    const SizedBox(height: 16),
                    PasswordField(
                      controller: _again,
                      label: 'New password again',
                      errorText: _againError,
                      newPassword: true,
                      onSubmitted: (_) {
                        if (!_busy) _reset();
                      },
                    ),
                  ],
                ),
              ),
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: _busy ? null : _reset, child: Text(_busy ? 'Checking…' : 'Reset and sign in')),
      ],
    );
  }
}
