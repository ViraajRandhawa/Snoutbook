import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/motion/haptics.dart';
import '../../../core/theme/snout_tokens.dart';
import '../../../core/widgets/announced.dart';
import '../../../core/widgets/heading.dart';
import '../../../core/widgets/notebook/notebook_paper.dart';
import '../../../core/widgets/spring_sheet.dart';
import '../../../data/auth/app_user.dart';
import '../../../data/users/age_confirmation_repository.dart';
import '../../../data/users/username_repository.dart';
import '../../auth/application/auth_controller.dart';
import '../../shell/application/one_question.dart';
import '../application/usernames.dart';
import 'username_field.dart';

const kUsernameSheetTitle = 'Pick a username';
const kUsernameSheetNote =
    "Your name can be the same as someone else's. Your username is only yours, "
    'and shows as @name next to it.';

/// Set once [UsernameGate] has asked [uid]: it asks once, not every launch.
String usernameAskedKey(String uid) => 'usernameAsked.$uid';

/// Claims a username and refreshes what shows it. Returns the server's answer;
/// throws when it can't be reached. Takes the app's container, not a sheet's
/// ref: the sheet may be closed before the answer.
Future<UsernameStatus> claimUsername(
    ProviderContainer app, String uid, String name) async {
  final s = await app.read(usernameRepositoryProvider).claim(name);
  if (s == UsernameStatus.ok) {
    app.invalidate(myUsernameProvider);
    app.invalidate(usernameOfProvider(uid));
  }
  return s;
}

/// The sheet to pick or change a username. [optional] adds "Not now" (the
/// one-time ask after sign-in); true once saved.
Future<bool> showUsernameSheet(
  BuildContext context, {
  required String uid,
  String prefill = '',
  bool optional = false,
  MyUsername? current,
}) async {
  final saved = await showModalBottomSheet<bool>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (_) => NotebookPaper(
      radius: sheetRadius,
      child: UsernameSheet(uid: uid, prefill: prefill, optional: optional, current: current),
    ),
  );
  return saved ?? false;
}

class UsernameSheet extends ConsumerStatefulWidget {
  const UsernameSheet({
    super.key,
    required this.uid,
    this.prefill = '',
    this.optional = false,
    this.current,
  });

  final String uid;
  final String prefill;
  final bool optional;
  final MyUsername? current;

  @override
  ConsumerState<UsernameSheet> createState() => _UsernameSheetState();
}

class _UsernameSheetState extends ConsumerState<UsernameSheet> {
  late final _field = TextEditingController(text: widget.current?.username ?? widget.prefill);
  final _fieldKey = GlobalKey<UsernameFieldState>();
  String? _ready;
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  bool get _isChange => widget.current?.username != null;

  Future<void> _save() async {
    final name = _ready;
    if (name == null || _saving) return;
    if (name == widget.current?.username) {
      Navigator.of(context).pop(false);
      return;
    }
    final app = ProviderScope.containerOf(context, listen: false);
    setState(() {
      _saving = true;
      _error = null;
    });
    UsernameStatus s;
    try {
      s = await claimUsername(app, widget.uid, name);
    } on Object {
      Haptics.warning();
      if (mounted) {
        setState(() {
          _saving = false;
          _error = "Couldn't save. Check your connection and try again.";
        });
      }
      return;
    }
    if (!mounted) return;
    if (s == UsernameStatus.ok) {
      Haptics.success();
      Navigator.of(context).pop(true);
      return;
    }
    Haptics.warning();
    setState(() => _saving = false);
    if (s == UsernameStatus.tooSoon || s == UsernameStatus.rateLimited || s == UsernameStatus.unknown) {
      setState(() => _error = usernameStatusText(s, nextChange: widget.current?.nextChange));
    } else {
      _fieldKey.currentState?.showStatus(s); // e.g. taken a moment ago
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final text = Theme.of(context).textTheme;
    final wait = widget.current?.nextChange;
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(20, 24, 20, 20 + MediaQuery.viewInsetsOf(context).bottom),
      child: ReadApart(child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Heading(Text(_isChange ? 'Change your username' : kUsernameSheetTitle,
              style: text.headlineSmall, key: const Key('username-sheet-title'))),
          const SizedBox(height: 8),
          Text(
            wait != null
                ? usernameStatusText(UsernameStatus.tooSoon, nextChange: wait)
                : _isChange
                    ? 'You can change it once every 30 days. Your old one becomes free for others.'
                    : kUsernameSheetNote,
            key: const Key('username-sheet-note'),
            style: text.bodySmall?.copyWith(color: t.inkMuted),
          ),
          const SizedBox(height: 16),
          UsernameField(
            key: _fieldKey,
            controller: _field,
            autofocus: wait == null,
            enabled: wait == null && !_saving,
            onReady: (v) => setState(() {
              _ready = v;
              _error = null;
            }),
            onSubmitted: _save,
          ),
          if (_error case final e?) ...[
            const SizedBox(height: 8),
            Announced(Text(e, key: const Key('username-sheet-error'),
                style: text.bodySmall?.copyWith(color: t.tomatoInk))),
          ],
          const SizedBox(height: 12),
          ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 50),
            child: FilledButton(
              key: const Key('username-sheet-save'),
              onPressed: _ready != null && !_saving && wait == null ? _save : null,
              child: _saving
                  ? SizedBox.square(
                      dimension: 20,
                      child: InProgress(child: CircularProgressIndicator(strokeWidth: 2, color: t.onHighlighter)),
                    )
                  : const Text('Save'),
            ),
          ),
          if (widget.optional)
            TextButton(
              key: const Key('username-sheet-later'),
              onPressed: _saving ? null : () => Navigator.of(context).pop(false),
              child: const Text('Not now'),
            ),
        ],
      )),
    );
  }
}

/// After sign-in, asks once for a username when someone with a name has none
/// yet (people from before usernames). Someone without a name picks both in
/// the name sheet instead. Offline, it tries again next launch. "Not now"
/// leaves the "Pick a username" link on You.
class UsernameGate extends ConsumerStatefulWidget {
  const UsernameGate({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<UsernameGate> createState() => _UsernameGateState();
}

class _UsernameGateState extends ConsumerState<UsernameGate> {
  String? _checked;

  @override
  Widget build(BuildContext context) {
    final user = ref.watch(currentUserProvider);
    // Not before the 18+ step: signing in from the account sheet keeps this
    // shell mounted while the sheet asks for the age (sb40's tour).
    final adult = user != null &&
        ref.watch(ageConfirmedProvider(user.uid)).value == true;
    if (user != null && user.name != null && adult && user.uid != _checked) {
      _checked = user.uid;
      WidgetsBinding.instance.addPostFrameCallback((_) => _check(user));
    }
    return widget.child;
  }

  Future<void> _check(AppUser user) async {
    final repo = ref.read(usernameRepositoryProvider);
    if (!repo.supported) return;
    final asked = usernameAskedKey(user.uid);
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool(asked) == true) return;
      final mine = await repo.mine(user.uid);
      // No name on the profile: the name sheet is open and asks for both.
      if (!mine.named) return;
      if (mine.username != null) {
        await prefs.setBool(asked, true);
        return;
      }
      if (!mounted) return;
      await ref.read(oneQuestionProvider).ask(() async {
        final now = mounted ? ref.read(currentUserProvider) : null;
        if (now?.uid != user.uid || prefs.getBool(asked) == true) return;
        await prefs.setBool(asked, true);
        if (!mounted) return;
        // Not user.name: the name sheet may have been before this one.
        await showUsernameSheet(context, uid: user.uid, prefill: suggestUsername(now?.name), optional: true);
      });
    } on Object catch (e) {
      debugPrint('username check: $e'); // offline: ask next launch
    }
  }
}
