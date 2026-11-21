import 'package:http/http.dart' as http;

/// Web: no connect timeout to set; the caller's total timeout still applies.
http.Client newPiHttpClient(Duration connectTimeout) => http.Client();
