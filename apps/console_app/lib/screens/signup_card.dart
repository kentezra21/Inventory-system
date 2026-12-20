import 'package:core/core.dart' show ApiException;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/console_api.dart';
import '../api/models.dart';
import '../providers.dart';
import '../ui/cards.dart';
import '../ui/format.dart';
import '../ui/motion.dart';
import 'shops_page.dart' show SignupCodeReveal;

/// Makes a new sign-up code for [shop] and shows it. For an activated shop it
/// first warns that its current server is disconnected once the code is used.
Future<void> issueSignupCode(BuildContext context, WidgetRef ref, Installation shop) async {
  if (shop.activated) {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('New sign-up code?'),
        content: Text(
          'For moving ${shop.name} to a new computer, or cutting off a copy. When the new code is used, '
          'the server the shop runs on now stops working and locks until activated again.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Make code')),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
  }
  NewSignupCode code;
  try {
    code = await ref.read(consoleApiProvider).newSignupCode(shop.id);
  } on ApiException catch (e) {
    if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    return;
  }
  refreshAll(ref);
  if (!context.mounted) return;
  await showDialog<void>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text('Sign-up code for ${shop.name}'),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: SignupCodeReveal(code: code, shopName: shop.name),
        ),
      ),
      actions: [FilledButton(onPressed: () => Navigator.pop(c), child: const Text('Done'))],
    ),
  );
}

/// The message to send a shop's owner with their password reset code.
String ownerResetMessage(String shopName, NewSignupCode code) =>
    'NK Flow: your password reset code for $shopName is ${code.code}\n'
    'On the NK Flow sign-in screen, tap “Forgot password?” and enter your email, this code and a new password.\n'
    'It works once, until ${when(code.expiresAt.toLocal())}. Don’t share it with anyone.';

/// Makes a one-time code that lets [shop]'s owner, who forgot their password,
/// choose a new one on the sign-in screen, and shows it once. Staff passwords
/// are reset by a manager in the shop; only the owner's needs this.
Future<void> issueOwnerReset(BuildContext context, WidgetRef ref, Installation shop) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text('Reset ${shop.name}’s owner password?'),
      content: const SizedBox(
        width: 460,
        child: Text(
          'For an owner who forgot their password. You get a one-time code to send them; on the sign-in screen '
          'they tap “Forgot password?” and choose a new password. Whoever has the code can take over the owner’s '
          'account for 24 hours, so send it only to the owner, on a number you know is theirs.',
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Make reset code')),
      ],
    ),
  );
  if (ok != true || !context.mounted) return;
  NewSignupCode code;
  try {
    code = await ref.read(consoleApiProvider).newOwnerReset(shop.id);
  } on ApiException catch (e) {
    if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    return;
  }
  if (!context.mounted) return;
  await showDialog<void>(
    context: context,
    builder: (c) {
      final theme = Theme.of(c);
      void copy(String text, String what) {
        Clipboard.setData(ClipboardData(text: text));
        ScaffoldMessenger.maybeOf(c)?.showSnackBar(SnackBar(content: Text('$what copied')));
      }

      return AlertDialog(
        title: Text('Owner reset code for ${shop.name}'),
        content: SizedBox(
          width: 460,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 12),
                decoration: BoxDecoration(
                  color: theme.colorScheme.primaryContainer,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: SelectableText(
                    code.code,
                    style: theme.textTheme.headlineMedium?.copyWith(
                      color: theme.colorScheme.onPrimaryContainer,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 3,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Works once, until ${when(code.expiresAt.toLocal())}, and only for this shop. It won’t be shown '
                'again; you get an alert when it’s used.',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
              const SizedBox(height: 16),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: [
                  FilledButton.tonalIcon(
                    onPressed: () => copy(code.code, 'Code'),
                    icon: const Icon(Icons.copy, size: 18),
                    label: const Text('Copy code'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => copy(ownerResetMessage(shop.name, code), 'Message'),
                    icon: const Icon(Icons.chat_outlined, size: 18),
                    label: const Text('Copy message for WhatsApp'),
                  ),
                ],
              ),
            ],
          ),
        ),
        actions: [FilledButton(onPressed: () => Navigator.pop(c), child: const Text('Done'))],
      );
    },
  );
}

/// How the shop was set up: waiting for its sign-up code, or activated; and
/// a warning when its licence seems to be running on two servers.
class SignupCard extends ConsumerWidget {
  const SignupCard({super.key, required this.shop});

  final Installation shop;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final muted = theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant);
    final code = shop.signupCode;
    final now = DateTime.now();

    final (IconData icon, Color tone, String title, String detail) = switch (shop) {
      Installation(activated: true) => (
        Icons.verified_outlined,
        StatusColors.up(context),
        'Activated',
        [
          if (shop.activatedAt != null) 'on ${when(shop.activatedAt!.toLocal())}',
          if (shop.activatedFrom.isNotEmpty) 'from ${shop.activatedFrom}',
          if (shop.remoteUrl.isNotEmpty) '· opens from anywhere at ${shop.remoteUrl}',
        ].join(' '),
      ),
      _ when code == null => (
        Icons.hourglass_empty_rounded,
        StatusColors.warn(context),
        'Waiting for sign-up',
        'No sign-up code yet. Make one and send it to the shop’s owner.',
      ),
      _ when code.expiredAt(now) => (
        Icons.timer_off_outlined,
        scheme.error,
        'Sign-up code expired',
        'The code ending ${code.hint} expired on ${day(code.expiresAt.toLocal())}. Make a new one.',
      ),
      _ => (
        Icons.hourglass_top_rounded,
        StatusColors.warn(context),
        'Waiting for sign-up',
        'Code ending ${code.hint} sent; it works until ${day(code.expiresAt.toLocal())}.',
      ),
    };

    return SectionCard(
      title: 'Sign-up',
      subtitle: 'How this shop’s server is connected to you',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (shop.cloneSuspectedAt != null) ...[
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: scheme.errorContainer, borderRadius: BorderRadius.circular(10)),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.warning_amber_rounded, color: scheme.onErrorContainer),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Running on two servers?',
                          style: theme.textTheme.titleSmall?.copyWith(color: scheme.onErrorContainer),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Since ${when(shop.cloneSuspectedAt!.toLocal())}, two servers have been reporting in with '
                          'this shop’s licence. If the shop didn’t just move computers, its copy may be shared. '
                          'A new sign-up code disconnects the other server; or pause the shop under Plan & billing.',
                          style: theme.textTheme.bodySmall?.copyWith(color: scheme.onErrorContainer),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          children: [
                            FilledButton.tonal(
                              onPressed: () => issueSignupCode(context, ref, shop),
                              child: const Text('New sign-up code'),
                            ),
                            TextButton(
                              onPressed: () async {
                                try {
                                  await ref.read(consoleApiProvider).dismissCopyWarning(shop.id);
                                  refreshAll(ref);
                                } on ApiException catch (e) {
                                  if (context.mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
                                  }
                                }
                              },
                              child: const Text('It’s fine, dismiss'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
          ],
          Row(
            children: [
              Icon(icon, color: tone),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: theme.textTheme.titleSmall),
                    if (detail.isNotEmpty) Text(detail, style: muted),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              shop.activated
                  ? OutlinedButton(
                      onPressed: () => issueSignupCode(context, ref, shop),
                      child: const Text('New sign-up code'),
                    )
                  : FilledButton(
                      onPressed: () => issueSignupCode(context, ref, shop),
                      child: Text(code == null ? 'Make sign-up code' : 'New sign-up code'),
                    ),
            ],
          ),
          if (shop.activated) ...[
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () => issueOwnerReset(context, ref, shop),
                icon: const Icon(Icons.key_outlined, size: 18),
                label: const Text('Owner password reset'),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
