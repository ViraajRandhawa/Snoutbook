import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/users/avatar_repository.dart';
import '../application/avatar_controller.dart';

/// A person's profile photo in a circle of [size], or [fallback] (their
/// initial) when they have none, while it loads, or if it fails. For the
/// signed-in person the photo they just set shows at once; with [showBusy]
/// a spinner sits on it while it is being stored or removed.
class UserAvatar extends ConsumerWidget {
  const UserAvatar({
    super.key,
    required this.uid,
    required this.size,
    required this.fallback,
    this.showBusy = false,
  });

  final String? uid;
  final double size;
  final Widget fallback;
  final bool showBusy;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final id = uid;
    if (id == null || id.isEmpty || !ref.watch(avatarRepositoryProvider).supported) {
      return fallback;
    }
    final edit = ref.watch(avatarEditProvider);
    final mine = edit.uid == id;
    final px = (size * MediaQuery.devicePixelRatioOf(context)).round();
    Widget face;
    if (mine && edit.removed) {
      face = fallback;
    } else if (mine && edit.bytes != null) {
      face = _circle(Image.memory(edit.bytes!,
          key: const Key('avatar-local'),
          width: size,
          height: size,
          fit: BoxFit.cover,
          cacheWidth: px,
          gaplessPlayback: true));
    } else {
      final path = ref.watch(avatarPathProvider(id)).value;
      final url = path == null ? null : avatarUrl(path);
      face = url == null
          ? fallback
          : _circle(Image.network(url,
              key: Key('avatar-$id'),
              width: size,
              height: size,
              fit: BoxFit.cover,
              cacheWidth: px,
              gaplessPlayback: true,
              frameBuilder: (context, child, frame, sync) =>
                  frame == null && !sync ? fallback : child,
              errorBuilder: (context, error, stack) => fallback));
    }
    if (!(showBusy && mine && edit.busy)) return face;
    return SizedBox.square(
      dimension: size,
      child: Stack(
        fit: StackFit.expand,
        children: [
          face,
          DecoratedBox(
            key: const Key('avatar-busy'),
            decoration: const BoxDecoration(shape: BoxShape.circle, color: Colors.black45),
            child: Center(
              child: SizedBox.square(
                dimension: size * 0.45,
                child: const CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _circle(Widget image) =>
      ClipOval(child: SizedBox.square(dimension: size, child: image));
}
