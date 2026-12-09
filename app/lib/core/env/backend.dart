/// Which backend this build talks to (ADR-0049). A build-time switch:
/// `--dart-define=BACKEND=supabase` plus `SUPABASE_URL` and
/// `SUPABASE_ANON_KEY` (the publishable key; safe in an app). Anything else
/// is the Firebase build, which stays the default until the cutover.
library;

const String kBackend = String.fromEnvironment('BACKEND', defaultValue: 'firebase');
const bool kSupabase = kBackend == 'supabase';
const String kSupabaseUrl = String.fromEnvironment('SUPABASE_URL');
const String kSupabaseAnonKey = String.fromEnvironment('SUPABASE_ANON_KEY');

/// The cutover build claims this phone's old Firebase account
/// (`lib/data/supabase/legacy_claim.dart`, ADR-0049 § 8). The build after it
/// passes `--dart-define=CLAIM_FIREBASE=false`, then drops Firebase.
const bool kClaimFirebase = bool.fromEnvironment('CLAIM_FIREBASE', defaultValue: true);

/// The public URL of a photo in the `dog-photos` bucket. [storagePath] is the
/// app's Firestore-era path `dogs/<dog>/photos/<photo>.jpg` or the bucket's
/// own `<dog>/<photo>.jpg`; null for anything else.
String? dogPhotoUrl(String storagePath, {String base = kSupabaseUrl}) {
  final parts = storagePath.split('/');
  final String name;
  if (parts.length == 4 && parts[0] == 'dogs' && parts[2] == 'photos') {
    name = '${parts[1]}/${parts[3]}';
  } else if (parts.length == 2) {
    name = storagePath;
  } else {
    return null;
  }
  if (name.split('/').any((p) => p.isEmpty || p == '..')) return null;
  return '$base/storage/v1/object/public/dog-photos/$name';
}
