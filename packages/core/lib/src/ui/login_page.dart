import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/api_exception.dart';
import '../api/server_address.dart';
import '../auth/providers.dart';
import '../config.dart';
import 'forgot_password.dart';
import 'join_page.dart';
import 'server_picker.dart';
import 'shop_switcher.dart';
import 'widgets.dart';

/// Email/password sign-in shared by both apps. On success the auth
/// controller's state changes and the app's router redirects.
class LoginPage extends ConsumerStatefulWidget {
  const LoginPage({
    super.key,
    required this.appName,
    this.icon = Icons.inventory_2_rounded,
    this.tagline = 'Stock, sales and scanning in one place.',
    this.highlights = const [],
  });

  final String appName;
  final IconData icon;
  final String tagline;

  /// Short selling points shown on the brand panel on wide screens.
  final List<(IconData, String)> highlights;

  @override
  ConsumerState<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends ConsumerState<LoginPage> {
  final _formKey = GlobalKey<FormState>();
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _busy = false;
  bool _obscure = true;
  String? _error;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(authControllerProvider.notifier).login(_email.text, _password.text);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 900;
    final form = Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 380),
          child: _form(context, showLogo: !wide),
        ),
      ),
    );
    return Scaffold(
      body: wide
          ? Row(
              children: [
                Expanded(child: _BrandPanel(widget: widget)),
                Expanded(child: form),
              ],
            )
          : SafeArea(child: form),
    );
  }

  Widget _form(BuildContext context, {required bool showLogo}) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return AutofillGroup(
      child: Form(
        key: _formKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (showLogo) ...[
              Align(alignment: Alignment.centerLeft, child: AppLogo(size: 44)),
              const SizedBox(height: 24),
            ],
            Text('Sign in to ${widget.appName}', style: theme.textTheme.headlineSmall),
            const SizedBox(height: 6),
            Text(
              'Welcome back. Enter your details to continue.',
              style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 28),
            if (ApiConfig.demoMode) ...[
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(color: scheme.primaryContainer, borderRadius: BorderRadius.circular(10)),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.science_outlined, size: 18, color: scheme.onPrimaryContainer),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Demo mode: any email and password work. '
                        'Try cashier@…, clerk@… or manager@… to see other roles.',
                        style: theme.textTheme.bodySmall?.copyWith(color: scheme.onPrimaryContainer),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),
            ],
            if (ServerAddress.changeable) ...[const ServerPicker(), const SizedBox(height: 20)],
            const SavedShopChips(),
            _FieldLabel('Email'),
            TextFormField(
              controller: _email,
              keyboardType: TextInputType.emailAddress,
              textInputAction: TextInputAction.next,
              autofillHints: const [AutofillHints.email],
              decoration: const InputDecoration(hintText: 'you@company.com'),
              validator: (v) => (v == null || !v.contains('@')) ? 'Enter your email' : null,
            ),
            const SizedBox(height: 16),
            _FieldLabel('Password'),
            TextFormField(
              controller: _password,
              obscureText: _obscure,
              autofillHints: const [AutofillHints.password],
              decoration: InputDecoration(
                hintText: 'Your password',
                suffixIcon: IconButton(
                  tooltip: _obscure ? 'Show password' : 'Hide password',
                  icon: Icon(_obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined, size: 20),
                  onPressed: () => setState(() => _obscure = !_obscure),
                ),
              ),
              validator: (v) => (v == null || v.isEmpty) ? 'Enter your password' : null,
              onFieldSubmitted: (_) => _submit(),
            ),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: _busy ? null : () => showForgotPassword(context),
                child: const Text('Forgot password?'),
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 16),
              Row(
                children: [
                  Icon(Icons.error_outline, size: 18, color: scheme.error),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(_error!, style: TextStyle(color: scheme.error)),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 24),
            FilledButton(
              onPressed: _busy ? null : _submit,
              child: _busy
                  ? const SizedBox(height: 20, width: 20, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Text('Sign in'),
            ),
            if (!ApiConfig.demoMode) ...[
              const SizedBox(height: 16),
              TextButton(
                onPressed: _busy
                    ? null
                    : () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => JoinPage(appName: widget.appName, icon: widget.icon),
                        ),
                      ),
                child: const Text('New staff? Join with a code'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _FieldLabel extends StatelessWidget {
  const _FieldLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Text(text, style: Theme.of(context).textTheme.labelLarge),
    );
  }
}

/// Left half of the wide login layout: brand, tagline and highlights.
class _BrandPanel extends StatelessWidget {
  const _BrandPanel({required this.widget});

  final LoginPage widget;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    const fg = Colors.white;
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF115E59), Color(0xFF0F766E), Color(0xFF0D9488)],
        ),
      ),
      padding: const EdgeInsets.all(48),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              AppLogo(size: 40, color: fg.withValues(alpha: 0.15), markColor: fg),
              const SizedBox(width: 12),
              Text(widget.appName, style: theme.textTheme.titleLarge?.copyWith(color: fg)),
            ],
          ),
          const Spacer(),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Text(
              widget.tagline,
              style: theme.textTheme.displaySmall?.copyWith(color: fg, fontWeight: FontWeight.w600, height: 1.15),
            ),
          ),
          const SizedBox(height: 32),
          for (final (icon, text) in widget.highlights)
            Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: Row(
                children: [
                  Icon(icon, color: fg.withValues(alpha: 0.85), size: 20),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(text, style: theme.textTheme.bodyLarge?.copyWith(color: fg.withValues(alpha: 0.9))),
                  ),
                ],
              ),
            ),
          const Spacer(),
          Text(
            '© ${DateTime.now().year} ${widget.appName}',
            style: theme.textTheme.bodySmall?.copyWith(color: fg.withValues(alpha: 0.6)),
          ),
        ],
      ),
    );
  }
}
