import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

/// The Supabase client of a `BACKEND=supabase` build (ADR-0049), set up in
/// main(). Never read in a Firebase build.
final supabaseClientProvider = Provider<sb.SupabaseClient>((ref) => sb.Supabase.instance.client);
