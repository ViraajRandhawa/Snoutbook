import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

import '../../core/net/limited_client.dart';

/// The Supabase client of a `BACKEND=supabase` build (ADR-0049), set up in
/// main(). Never read in a Firebase build.
final supabaseClientProvider = Provider<sb.SupabaseClient>((ref) => sb.Supabase.instance.client);

/// The HTTP client of [supabaseClientProvider]: no request waits for ever.
http.Client supabaseHttp([http.Client? inner]) =>
    LimitedClient(inner ?? http.Client());
