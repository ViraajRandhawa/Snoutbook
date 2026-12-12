import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

/// An [http.Client] that gives up on a connection after [connectTimeout], so
/// an unreachable Pi costs two seconds, not the OS's minute.
http.Client newPiHttpClient(Duration connectTimeout) =>
    IOClient(HttpClient()..connectionTimeout = connectTimeout);
