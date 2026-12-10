import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../../../core/env/backend.dart';
import '../../../core/images/image_pipeline.dart';
import '../../../data/ai_client/ai_client.dart';
import '../../../data/supabase/client.dart';
import '../../../data/users/avatar_repository.dart';
import '../../auth/application/auth_controller.dart';

/// [uid]'s profile photo path, or null (also while it loads, and on the
/// Firebase backend).
final avatarPathProvider = FutureProvider.family<String?, String>(
  (ref, uid) => uid.isEmpty
      ? Future.value(null)
      : ref.watch(avatarRepositoryProvider).pathOf(uid),
);

/// What the signed-in person's photo looks like while they change it: the
/// new photo shows at once, with a spinner until berry has it; a failure puts
/// the old one back (sb31 items 3 and 5).
class AvatarEditState {
  const AvatarEditState({
    this.uid,
    this.bytes,
    this.removed = false,
    this.busy = false,
    this.retry,
  });

  /// Whose; the state is dropped when someone else signs in.
  final String? uid;

  /// The photo shown in place of the stored one: the one just set.
  final Uint8List? bytes;

  /// Known to have no photo now (just removed).
  final bool removed;
  final bool busy;

  /// A photo that didn't upload and may be tried again.
  final Uint8List? retry;

  AvatarEditState idle() =>
      AvatarEditState(uid: uid, bytes: bytes, removed: removed);
}

const kAvatarRefused = "That photo can't be used on Snoutbook. Try another.";
const kAvatarFailed = "Your photo didn't upload. Try again.";
const kAvatarNotOpened = "That photo couldn't be opened. Try another.";
const kAvatarRemoveFailed = "Your photo wasn't removed. Try again.";

class AvatarEdit extends Notifier<AvatarEditState> {
  @override
  AvatarEditState build() {
    final uid = ref.watch(currentUserProvider.select((u) => u?.uid));
    return AvatarEditState(uid: uid);
  }

  /// Sets the photo from [source] (picked bytes, or the Google photo): made
  /// square, shown at once, then uploaded. Returns null when it is stored,
  /// else what to tell the person.
  Future<String?> set(Future<Uint8List> Function() source) async {
    final before = state;
    final uid = before.uid;
    if (uid == null || before.busy) return null;
    state = AvatarEditState(
        uid: uid, bytes: before.bytes, removed: before.removed, busy: true);
    final Uint8List square;
    try {
      square = await ref.read(avatarMakerProvider)(await source());
    } on Object {
      if (state.uid == uid) state = before.idle();
      return kAvatarNotOpened;
    }
    return _upload(uid, before, square);
  }

  /// Tries the photo that didn't upload again.
  Future<String?> retry() async {
    final square = state.retry;
    final uid = state.uid;
    if (square == null || uid == null || state.busy) return null;
    return _upload(uid, state.idle(), square);
  }

  Future<String?> _upload(String uid, AvatarEditState before, Uint8List square) async {
    state = AvatarEditState(uid: uid, bytes: square, busy: true);
    try {
      await ref.read(avatarRepositoryProvider).upload(square);
    } on PhotoNotAllowedException {
      if (state.uid == uid) state = before.idle();
      return kAvatarRefused;
    } on Object {
      if (state.uid == uid) {
        state = AvatarEditState(
            uid: uid, bytes: before.bytes, removed: before.removed, retry: square);
      }
      return kAvatarFailed;
    }
    if (state.uid != uid) return null;
    state = AvatarEditState(uid: uid, bytes: square);
    ref.invalidate(avatarPathProvider(uid));
    return null;
  }

  /// Takes the photo away: it dims with a spinner, then goes; a failure
  /// leaves it. Returns null when it is gone, else what to tell the person.
  Future<String?> remove() async {
    final before = state;
    final uid = before.uid;
    if (uid == null || before.busy) return null;
    state = AvatarEditState(
        uid: uid, bytes: before.bytes, removed: before.removed, busy: true);
    try {
      await ref.read(avatarRepositoryProvider).remove();
    } on Object {
      if (state.uid == uid) state = before.idle();
      return kAvatarRemoveFailed;
    }
    if (state.uid != uid) return null;
    state = AvatarEditState(uid: uid, removed: true);
    ref.invalidate(avatarPathProvider(uid));
    return null;
  }
}

final avatarEditProvider =
    NotifierProvider<AvatarEdit, AvatarEditState>(AvatarEdit.new);

/// True when [uid] has a profile photo, as far as the app knows now.
final hasAvatarProvider = Provider.family<bool, String>((ref, uid) {
  if (!ref.watch(avatarRepositoryProvider).supported) return false;
  final edit = ref.watch(avatarEditProvider);
  if (edit.uid == uid && edit.removed) return false;
  if (edit.uid == uid && edit.bytes != null) return true;
  return ref.watch(avatarPathProvider(uid)).value != null;
});

/// The signed-in person's Google photo, when Google is linked and gave one:
/// offered ("Use Google photo"), never set without asking, and copied into
/// our storage, never linked to.
final googlePhotoUrlProvider = Provider<String?>((ref) {
  if (!kSupabase || ref.watch(currentUserProvider) == null) return null;
  final user = ref.watch(supabaseClientProvider).auth.currentUser;
  if (user == null) return null;
  if (!(user.identities ?? const []).any((i) => i.provider == 'google')) return null;
  final meta = user.userMetadata ?? const <String, dynamic>{};
  final url = meta['avatar_url'] ?? meta['picture'];
  return url is String ? googlePhotoAt512(url) : null;
});

/// [url] asking Google for a 512 px square, or null if it isn't a Google
/// photo URL.
String? googlePhotoAt512(String url) {
  final uri = Uri.tryParse(url);
  if (uri == null || uri.scheme != 'https' || !uri.host.endsWith('.googleusercontent.com')) {
    return null;
  }
  final base = url.replaceFirst(RegExp(r'=[sw]\d+[^/=]*$'), '');
  return '$base=s512-c';
}

/// Fetches the Google photo's bytes; injectable for tests.
final googlePhotoFetchProvider = Provider<Future<Uint8List> Function(String url)>(
  (ref) => (url) async {
    final r = await http.get(Uri.parse(url)).timeout(const Duration(seconds: 20));
    if (r.statusCode != 200) throw http.ClientException('Google photo: ${r.statusCode}');
    return r.bodyBytes;
  },
);
