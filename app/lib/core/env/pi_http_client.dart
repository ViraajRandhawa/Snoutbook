// The Pi's HTTP client with a connect timeout (ADR-0032 § (b)). dart:io has
// one and the browser does not, so web builds get the plain client and rely on
// the total timeout alone.
export 'pi_http_client_stub.dart' if (dart.library.io) 'pi_http_client_io.dart';
