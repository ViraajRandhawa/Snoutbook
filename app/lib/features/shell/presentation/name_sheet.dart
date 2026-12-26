import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/format/text_limits.dart';
import '../../../core/motion/haptics.dart';
import '../../../core/theme/snout_tokens.dart';
import '../../../core/widgets/announced.dart';
import '../../../core/widgets/field_name.dart';
import '../../../core/widgets/heading.dart';
import '../../../core/widgets/notebook/notebook_paper.dart';
import '../../../core/widgets/spring_sheet.dart';
import '../../../data/auth/app_user.dart';
import '../../../data/auth/auth_repository.dart';
import '../../../data/board/board_repository.dart';
import '../../../data/users/age_confirmation_repository.dart';
import '../../../data/users/user_repository.dart';
import '../../../data/users/username_repository.dart';
import '../../auth/application/auth_controller.dart';
import '../../username/application/usernames.dart';
import '../../username/presentation/username_field.dart';
import '../../username/presentation/username_sheet.dart';
import '../application/display_name.dart';
import '../application/one_question.dart';

const kNameSheetTitle = 'What should people call you?';

/// For someone who had hidden their name before round 7 (`hadHiddenName`),
/// once: the board shows everyone's name now (General's round 7 safeguard).
const kNameSheetShownNote =
    'Your name now shows on the leaderboard. Keep it, or pick the one '
    'people should see.';

String nameSheetSeenKey(String uid) => 'nameSheetSeen.$uid';

/// Makes sure the signed-in person has a real name before they add or pick a
/// dog (round 8, R12): true at once when they have one, else after they save
/// one in the sheet. False when signed out.
Future<bool> ensureDisplayName(BuildContext context, WidgetRef ref) =>
    ensureDisplayNameIn(
        context, ProviderScope.containerOf(context, listen: false));

/// [ensureDisplayName] for code without a [WidgetRef].
Future<bool> ensureDisplayNameIn(
  BuildContext context,
  ProviderContainer container,
) async {
  final user = container.read(currentUserProvider);
  if (user == null) return false;
  if (user.name != null) return true;
  final status = await container.read(displayNamesProvider).check(user);
  if (status == NameStatus.named) {
    container.invalidate(authControllerProvider);
    return true;
  }
  // Offline: the name can't be read, and a sheet whose Save can't reach the
  // server would hold them (M29). The next check asks.
  if (status == NameStatus.unknown) return true;
  if (!context.mounted) return false;
  return showNameSheet(context, uid: user.uid, askUsername: true);
}

/// The medium sheet that asks for a name. No skip: the only way out is Save
/// (Vortex, round 8 Q4). Returns true once saved.
Future<bool> showNameSheet(
  BuildContext context, {
  required String uid,
  String prefill = '',
  String? note,
  bool askUsername = false,
}) async {
  final saved = await showModalBottomSheet<bool>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    isDismissible: false,
    enableDrag: false,
    useSafeArea: true,
    // Grid paper, like every sheet (R9-1).
    backgroundColor: Colors.transparent,
    builder: (_) => NotebookPaper(
      radius: sheetRadius,
      child: NameSheet(uid: uid, prefill: prefill, note: note, askUsername: askUsername),
    ),
  );
  return saved ?? false;
}

class NameSheet extends ConsumerStatefulWidget {
  const NameSheet({
    super.key,
    required this.uid,
    this.prefill = '',
    this.note,
    this.askUsername = false,
  });

  final String uid;
  final String prefill;
  final String? note;

  /// A new person picks their username here too, in the same step (sb39),
  /// when they have none yet.
  final bool askUsername;

  @override
  ConsumerState<NameSheet> createState() => _NameSheetState();
}

class _NameSheetState extends ConsumerState<NameSheet> {
  late final _field = TextEditingController(text: widget.prefill);
  bool _saving = false;
  String? _error;

  /// Shown once the server says they have no username yet.
  bool _withUsername = false;
  late final _username = TextEditingController(text: suggestUsername(widget.prefill));
  final _usernameKey = GlobalKey<UsernameFieldState>();
  bool _usernameEdited = false;

  @override
  void initState() {
    super.initState();
    if (widget.askUsername) _lookUpUsername();
  }

  Future<void> _lookUpUsername() async {
    final repo = ref.read(usernameRepositoryProvider);
    if (!repo.supported) return;
    try {
      final mine = await repo.mine(widget.uid);
      if (mounted && mine.username == null) setState(() => _withUsername = true);
    } on Object catch (e) {
      debugPrint('name sheet: username unread: $e'); // the gate asks later
    }
  }

  @override
  void dispose() {
    _field.dispose();
    _username.dispose();
    super.dispose();
  }

  // The username never holds up the name: left empty, or unchecked offline,
  // the name saves alone and the gate or You asks for a username later.
  bool get _canSave => _name != null && !_saving;

  String? get _name => realName(_field.text);

  Future<void> _save() async {
    final name = _name;
    if (name == null || !_canSave) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final wanted = _username.text.trim().toLowerCase();
      if (_withUsername && wanted.isNotEmpty) {
        UsernameStatus s;
        try {
          s = await claimUsername(
              ProviderScope.containerOf(context, listen: false),
              widget.uid,
              wanted);
        } on Object catch (e) {
          debugPrint('name sheet: username not claimed: $e');
          s = UsernameStatus.unknown;
        }
        if (s == UsernameStatus.taken ||
            s == UsernameStatus.reserved ||
            s == UsernameStatus.invalid) {
          Haptics.warning();
          if (!mounted) return;
          setState(() => _saving = false);
          _usernameKey.currentState?.showStatus(s); // e.g. taken meanwhile
          return;
        }
        // Theirs now. If the name save below fails, the next Save mustn't claim
        // again: an edited name would move the username and get "too soon".
        // Anything else (offline, too many tries): the name saves now, and the
        // gate or You asks for the username later.
        if (s == UsernameStatus.ok && mounted) setState(() => _withUsername = false);
      }
      await ref.read(displayNamesProvider).save(widget.uid, name);
      Haptics.success();
      ref.invalidate(authControllerProvider);
      if (mounted) Navigator.of(context).pop(true);
    } on Object catch (e) {
      Haptics.warning();
      if (mounted) {
        setState(() {
          _saving = false;
          _error = e is ReservedNameException
              ? ReservedNameException.message
              : "Couldn't save. Check your connection and try again.";
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final text = Theme.of(context).textTheme;
    final typed = _field.text.trim().isNotEmpty;
    final hint = typed && _name == null ? 'Pick a name of your own.' : null;
    return PopScope(
      canPop: false,
      // Scrolls when a small phone, the keyboard and large text leave less room
      // than it needs: this sheet can't be closed, so Save must be reachable.
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          20,
          24,
          20,
          20 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: ReadApart(child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Heading(Text(kNameSheetTitle,
                style: text.headlineSmall, key: const Key('name-sheet-title'))),
            if (widget.note case final note?) ...[
              const SizedBox(height: 8),
              Text(note, style: text.bodySmall?.copyWith(color: t.inkMuted)),
            ],
            const SizedBox(height: 20),
            FieldName('Your name', child: TextField(
              key: const Key('name-sheet-field'),
              controller: _field,
              autofocus: true,
              // Runes, as the database counts them (H10).
              inputFormatters: const [RuneLimitFormatter(kMaxNameLength)],
              textCapitalization: TextCapitalization.words,
              textInputAction: TextInputAction.done,
              autofillHints: const [AutofillHints.name],
              onChanged: (v) => setState(() {
                _error = null;
                // The username follows the name until they type their own.
                if (_withUsername && !_usernameEdited) _username.text = suggestUsername(v);
              }),
              onSubmitted: (_) => _save(),
              decoration: InputDecoration(
                hintText: 'e.g. Priya',
                counterText: runeCounterText(_field.text, kMaxNameLength),
                error: fieldError(_error ?? hint),
              ),
            )),
            if (_withUsername) ...[
              const SizedBox(height: 4),
              UsernameField(
                key: _usernameKey,
                controller: _username,
                enabled: !_saving,
                onEdited: () => _usernameEdited = true,
                onReady: (_) {},
                onSubmitted: _save,
              ),
            ],
            const SizedBox(height: 12),
            ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 50),
              child: FilledButton(
                key: const Key('name-sheet-save'),
                onPressed: _canSave ? _save : null,
                child: _saving
                    ? SizedBox.square(
                        dimension: 20,
                        child: InProgress(child: CircularProgressIndicator(
                            strokeWidth: 2, color: t.onHighlighter)),
                      )
                    : const Text('Save'),
              ),
            ),
          ],
        )),
      ),
    );
  }
}

/// Runs the name check once per person per launch, under the main shell:
/// lines their profiles up, finishes a board copy that failed, and asks for
/// a name when there is none (or, once, tells someone who had hidden it
/// that it shows now).
class NameGate extends ConsumerStatefulWidget {
  const NameGate({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<NameGate> createState() => _NameGateState();
}

class _NameGateState extends ConsumerState<NameGate> {
  String? _checked;

  /// Whose name question is open, or waits for its turn.
  final _asking = <String>{};

  @override
  Widget build(BuildContext context) {
    final user = ref.watch(currentUserProvider);
    // Not before the 18+ step: signing in from the account sheet keeps this
    // shell mounted while the sheet asks for the age (an Apple sign-in with no
    // name would otherwise get this sheet on top of it).
    final adult = user != null &&
        ref.watch(ageConfirmedProvider(user.uid)).value == true;
    if (user != null && adult && user.uid != _checked) {
      _checked = user.uid;
      WidgetsBinding.instance.addPostFrameCallback((_) => _check(user));
    }
    if (user != null && adult) {
      ref.listen(
        myScoreProvider(user.uid).select((s) => s.value?.hadHiddenName),
        (_, had) {
          if (had == true) _tellShown(user.uid);
        },
      );
    }
    return widget.child;
  }

  Future<void> _check(AppUser user) async {
    final NameStatus status;
    try {
      status = await ref.read(displayNamesProvider).check(user);
    } on Object catch (e) {
      debugPrint('name check failed: $e');
      return;
    }
    if (!mounted) return;
    if (status == NameStatus.named) {
      // It came from the profile, or was changed on another phone.
      var changed = user.name == null;
      try {
        final now = await ref.read(authRepositoryProvider).currentUser();
        changed |= now?.name != user.name;
      } on Object catch (e) {
        debugPrint('name check: $e');
      }
      if (!mounted) return;
      if (changed) ref.invalidate(authControllerProvider);
    }
    if (status == NameStatus.missing) await _ask(user.uid, askUsername: true);
  }

  Future<void> _tellShown(String uid) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool(nameSheetSeenKey(uid)) == true) return;
      await _ask(uid, note: kNameSheetShownNote,
          first: () => prefs.setBool(nameSheetSeenKey(uid), true));
    } on Object {
      return; // seeing it never is better than seeing it every launch
    }
  }

  /// [first] runs when its turn has come, just before the sheet opens.
  Future<void> _ask(String uid,
      {String? note, bool askUsername = false, Future<void> Function()? first}) async {
    if (!mounted || !_asking.add(uid)) return;
    try {
      await ref.read(oneQuestionProvider).ask(() async {
        if (!mounted || ref.read(currentUserProvider)?.uid != uid) return;
        await first?.call();
        if (!mounted) return;
        // With a note, it is about the name they have.
        final name = note == null ? null : ref.read(currentUserProvider)?.name;
        final saved = await showNameSheet(context,
            uid: uid, prefill: name ?? '', note: note, askUsername: askUsername);
        // The next question may use the new name: not before the app has it.
        if (saved && mounted) {
          await ref.read(authControllerProvider.future).then((_) {}, onError: (_) {});
        }
      });
    } finally {
      _asking.remove(uid);
    }
  }
}
