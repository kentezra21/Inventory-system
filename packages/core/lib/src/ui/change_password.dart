import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/api_exception.dart';
import '../auth/providers.dart';

/// Shortest password the server accepts.
const minPasswordLength = 8;

/// A password box with a show/hide button.
class PasswordField extends StatefulWidget {
  const PasswordField({
    super.key,
    required this.controller,
    required this.label,
    this.hint,
    this.errorText,
    this.newPassword = false,
    this.autofocus = false,
    this.onChanged,
    this.onSubmitted,
  });

  final TextEditingController controller;
  final String label;
  final String? hint;
  final String? errorText;

  /// Whether this is a password being chosen (for autofill and password managers).
  final bool newPassword;
  final bool autofocus;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;

  @override
  State<PasswordField> createState() => _PasswordFieldState();
}

class _PasswordFieldState extends State<PasswordField> {
  var _obscure = true;

  @override
  Widget build(BuildContext context) => TextField(
    controller: widget.controller,
    obscureText: _obscure,
    autofocus: widget.autofocus,
    autofillHints: [widget.newPassword ? AutofillHints.newPassword : AutofillHints.password],
    onChanged: widget.onChanged,
    onSubmitted: widget.onSubmitted,
    decoration: InputDecoration(
      labelText: widget.label,
      hintText: widget.hint,
      errorText: widget.errorText,
      border: const OutlineInputBorder(),
      suffixIcon: IconButton(
        tooltip: _obscure ? 'Show password' : 'Hide password',
        icon: Icon(_obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined, size: 20),
        onPressed: () => setState(() => _obscure = !_obscure),
      ),
    ),
  );
}

/// The account-menu item that opens [showChangePassword].
PopupMenuItem<void> changePasswordMenuItem(BuildContext context) => PopupMenuItem(
  onTap: () => showChangePassword(context),
  child: const Row(
    children: [
      Icon(Icons.password_outlined, size: 18),
      SizedBox(width: 12),
      Flexible(child: Text('Change password')),
    ],
  ),
);

/// Asks for the current password and a new one, and changes it. This device
/// stays signed in; every other device the person uses is signed out.
Future<void> showChangePassword(BuildContext context) =>
    showDialog<void>(context: context, builder: (_) => const ChangePasswordDialog());

class ChangePasswordDialog extends ConsumerStatefulWidget {
  const ChangePasswordDialog({super.key});

  @override
  ConsumerState<ChangePasswordDialog> createState() => _ChangePasswordDialogState();
}

class _ChangePasswordDialogState extends ConsumerState<ChangePasswordDialog> {
  final _current = TextEditingController();
  final _new = TextEditingController();
  final _again = TextEditingController();
  var _busy = false;
  String? _currentError;
  String? _newError;
  String? _againError;
  String? _error;

  @override
  void dispose() {
    _current.dispose();
    _new.dispose();
    _again.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() {
      _currentError = _current.text.isEmpty ? 'Enter your current password' : null;
      _newError = _new.text.length < minPasswordLength ? 'Use at least $minPasswordLength characters' : null;
      _againError = _again.text != _new.text ? 'The passwords don’t match' : null;
      _error = null;
    });
    if (_currentError != null || _newError != null || _againError != null) return;
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    setState(() => _busy = true);
    try {
      await ref.read(authControllerProvider.notifier).changePassword(current: _current.text, newPassword: _new.text);
      navigator.pop();
      messenger.showSnackBar(
        const SnackBar(content: Text('Password changed. Your other devices have been signed out.')),
      );
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        if (e.code == 'wrong_password') {
          _currentError = e.message;
        } else {
          _error = e.isNetworkError ? 'Changing your password needs the shop’s server. ${e.message}' : e.message;
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    icon: const Icon(Icons.password_outlined, size: 32),
    title: const Text('Change password'),
    content: SizedBox(
      width: 380,
      child: AutofillGroup(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            PasswordField(controller: _current, label: 'Current password', errorText: _currentError, autofocus: true),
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
                if (!_busy) _save();
              },
            ),
            const SizedBox(height: 12),
            Text(
              'You stay signed in here. Other phones and computers you use are signed out.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ],
          ],
        ),
      ),
    ),
    actions: [
      TextButton(onPressed: _busy ? null : () => Navigator.pop(context), child: const Text('Cancel')),
      FilledButton(onPressed: _busy ? null : _save, child: Text(_busy ? 'Saving…' : 'Change password')),
    ],
  );
}
