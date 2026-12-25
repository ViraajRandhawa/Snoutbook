import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../core/widgets/notebook/notebook_message.dart';

/// Shown when an email sign-in / sign-up link is expired or already used
/// (T11), or, with [offline], when it could not be checked.
class EmailLinkErrorScreen extends StatelessWidget {
  const EmailLinkErrorScreen({super.key, this.offline = false});

  final bool offline;

  @override
  Widget build(BuildContext context) {
    final signIn = TextButton(
      key: const Key('email-link-sign-in'),
      onPressed: () => context.go('/signin'),
      child: const Text('Go to sign in'),
    );
    return Scaffold(
      appBar: AppBar(title: Text(offline ? 'No connection' : 'Link expired')),
      body: SingleChildScrollView(
        child: offline
            ? NotebookMessage(
                key: const Key('email-link-offline'),
                error: true,
                title: 'We couldn’t check this link',
                subtitle: 'Your link may still work. Check your connection, '
                    'then open it from your email again.',
                action: signIn,
              )
            : NotebookMessage(
                key: const Key('email-link-expired'),
                error: true,
                title: 'This link has expired',
                subtitle: 'Email links work once and expire after an hour.',
                action: Column(
                  children: [
                    FilledButton(
                      key: const Key('email-link-resend'),
                      onPressed: () => unawaited(context.push('/signup')),
                      child: const Text('Send a new link'),
                    ),
                    const SizedBox(height: 8),
                    signIn,
                  ],
                ),
              ),
      ),
    );
  }
}
