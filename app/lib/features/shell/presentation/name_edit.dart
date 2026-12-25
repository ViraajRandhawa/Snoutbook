import 'package:flutter/cupertino.dart' show CupertinoActivityIndicator;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/format/text_limits.dart';
import '../../../core/motion/haptics.dart';
import '../../../core/theme/snout_tokens.dart';
import '../../../core/widgets/announced.dart';
import '../../../data/auth/app_user.dart';
import '../../../data/users/user_repository.dart';
import '../../auth/application/auth_controller.dart';
import '../application/display_name.dart';

/// Changing your name in place (spec 3.8, T1): the field, then `Done`, which
/// waits until the board has the new name. Used by the You header and the
/// Name row in Settings. [onClose] runs once the name is saved, or when it
/// didn't change.
class NameEditField extends ConsumerStatefulWidget {
  const NameEditField({
    super.key,
    required this.user,
    required this.onClose,
    this.style,
  });

  final AppUser user;
  final VoidCallback onClose;
  final TextStyle? style;

  @override
  ConsumerState<NameEditField> createState() => _NameEditFieldState();
}

class _NameEditFieldState extends ConsumerState<NameEditField> {
  late final _field = TextEditingController(text: widget.user.name ?? '');
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  Future<void> _done() async {
    if (_saving) return;
    final name = realName(_field.text);
    if (name != null && name == widget.user.name) {
      widget.onClose();
      return;
    }
    if (name == null) {
      Haptics.warning();
      setState(() => _error = 'Pick a name of your own.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      // Awaited (R12): the board has the new name before this closes.
      await ref.read(displayNamesProvider).save(widget.user.uid, name);
      if (!mounted) return;
      Haptics.success();
      ref.invalidate(authControllerProvider);
      widget.onClose();
    } on Object catch (e) {
      if (!mounted) return;
      Haptics.warning();
      setState(() {
        _saving = false;
        _error = e is ReservedNameException
            ? ReservedNameException.message
            : "Couldn't save. Check your connection and try again.";
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: TextField(
            key: const Key('name-edit-field'),
            controller: _field,
            autofocus: true,
            inputFormatters: const [RuneLimitFormatter(kMaxNameLength)],
            enabled: !_saving,
            style: widget.style,
            textCapitalization: TextCapitalization.words,
            autofillHints: const [AutofillHints.name],
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _done(),
            // Rebuilt on every change for the counter.
            onChanged: (_) => setState(() => _error = null),
            decoration: InputDecoration(
              isDense: true,
              counterText: runeCounterText(_field.text, kMaxNameLength),
              error: fieldError(_error),
            ),
          ),
        ),
        const SizedBox(width: 8),
        TextButton(
          key: const Key('name-edit-done'),
          onPressed: _saving ? null : _done,
          style: TextButton.styleFrom(
            minimumSize: const Size(44, 44),
            foregroundColor: t.ink,
          ),
          child: _saving
              ? const InProgress(child: CupertinoActivityIndicator(radius: 8))
              : const Text('Done'),
        ),
      ],
    );
  }
}
