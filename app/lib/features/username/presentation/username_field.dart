import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/snout_tokens.dart';
import '../../../core/widgets/announced.dart';
import '../../../core/widgets/field_name.dart';
import '../../../data/users/username_repository.dart';
import '../application/usernames.dart';

/// How long typing must pause before the field asks the server.
const kUsernameCheckDelay = Duration(milliseconds: 400);

/// The "@" field with a live check (sb39). Letters are lowered as they are
/// typed and anything outside a–z 0–9 _ . is dropped, so look-alike letters
/// can't get in. [onReady] gets the name once the server says it is free (or
/// already theirs), and null whenever it isn't.
class UsernameField extends ConsumerStatefulWidget {
  const UsernameField({
    super.key,
    required this.controller,
    required this.onReady,
    this.onEdited,
    this.onSubmitted,
    this.autofocus = false,
    this.enabled = true,
  });

  final TextEditingController controller;
  final ValueChanged<String?> onReady;

  /// The person typed in it (not a suggestion filled in for them).
  final VoidCallback? onEdited;
  final VoidCallback? onSubmitted;
  final bool autofocus;
  final bool enabled;

  @override
  ConsumerState<UsernameField> createState() => UsernameFieldState();
}

class UsernameFieldState extends ConsumerState<UsernameField> {
  Timer? _wait;
  int _asked = 0;
  String _checked = '';
  bool _checking = false;
  UsernameStatus? _status;
  bool _offline = false;

  /// Shown under the field after a refused save (say, a name taken meanwhile).
  void showStatus(UsernameStatus s) {
    setState(() {
      _status = s;
      _checking = false;
      _offline = false;
    });
    widget.onReady(null);
  }

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_changed);
    if (widget.controller.text.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _changed());
    }
  }

  @override
  void dispose() {
    _wait?.cancel();
    widget.controller.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    final v = widget.controller.text.trim();
    // The same text again (a tap moves the cursor): no new check, unless the
    // last one couldn't reach the server.
    if (v == _checked && (_checking || _status != null)) return;
    _wait?.cancel();
    _checked = v;
    final ask = ++_asked;
    setState(() {
      _status = null;
      _offline = false;
      _checking = v.isNotEmpty && usernameShapeHint(v) == null;
    });
    widget.onReady(null);
    if (!_checking) return;
    _wait = Timer(kUsernameCheckDelay, () => _check(v, ask));
  }

  Future<void> _check(String v, int ask) async {
    UsernameStatus? s;
    try {
      s = await ref.read(usernameRepositoryProvider).status(v);
    } on Object {
      s = null;
    }
    if (!mounted || ask != _asked) return; // typed on since
    setState(() {
      _checking = false;
      _status = s;
      _offline = s == null;
    });
    final ok = s == UsernameStatus.available || s == UsernameStatus.yours;
    widget.onReady(ok ? v.toLowerCase() : null);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final v = widget.controller.text.trim();
    final shape = usernameShapeHint(v);
    final s = _status;
    final good = s == UsernameStatus.available || s == UsernameStatus.yours;
    final String? error = shape ??
        (_offline
            ? "Couldn't check. Check your connection."
            : s != null && !good
                ? usernameStatusText(s)
                : null);
    final String? helper = _checking
        ? 'Checking…'
        : good
            ? usernameStatusText(s!)
            : v.isEmpty
                ? 'a–z, 0–9, _ and . · only yours'
                : null;
    final style = Theme.of(context)
        .textTheme
        .bodySmall
        ?.copyWith(color: good ? t.mintInk : t.inkMuted);
    return FieldName('Username', child: TextField(
      key: const Key('username-field'),
      controller: widget.controller,
      enabled: widget.enabled,
      autofocus: widget.autofocus,
      autocorrect: false,
      enableSuggestions: false,
      textCapitalization: TextCapitalization.none,
      keyboardType: TextInputType.visiblePassword, // no autocorrect, no emoji row
      textInputAction: TextInputAction.done,
      inputFormatters: [
        // Dropped before lowering, so the Kelvin sign never turns into "k".
        FilteringTextInputFormatter.allow(RegExp('[A-Za-z0-9_.]')),
        _Lower(),
        LengthLimitingTextInputFormatter(kMaxUsernameLength),
      ],
      onChanged: (_) => widget.onEdited?.call(),
      onSubmitted: (_) => widget.onSubmitted?.call(),
      decoration: InputDecoration(
        prefixText: '@',
        hintText: 'e.g. priya_k',
        // At large text sizes it doesn't fit on one line.
        hintMaxLines: 2,
        maintainHintSize: false,
        error: fieldError(error),
        helper: helper == null
            ? null
            : good
                ? Announced(Text(helper, style: style))
                : Text(helper, style: style),
        suffixIcon: good ? Icon(Icons.check, color: t.mintInk, key: const Key('username-free')) : null,
      ),
    ));
  }
}

class _Lower extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) =>
      newValue.copyWith(text: newValue.text.toLowerCase());
}
