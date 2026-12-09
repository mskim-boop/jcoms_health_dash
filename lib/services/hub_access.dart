import 'dart:io';

import 'package:crypto/crypto.dart';

/// How a dashboard on another PC reaches the MedicalRadar hub: HTTPS to the
/// hub's own (self-signed) certificate, pinned by its SHA-256 fingerprint,
/// with the hub's access token in every request.
///
/// The hub writes both in one line, the access code
/// `<token>.<certificate SHA-256 hex>`, to
/// `data\api-tls\dashboard-access-code.txt` on the hub PC (hub_crypto.py).
/// The dashboard on the hub PC itself uses http://127.0.0.1:8770 and needs no
/// code.
class HubAccess {
  const HubAccess._(this.token, this.fingerprint);

  final String token;

  /// Lower-case hex SHA-256 of the hub certificate's DER.
  final String fingerprint;

  static final _code = RegExp(r'^([A-Za-z0-9_-]{20,100})\.([0-9a-fA-F]{64})$');

  static bool isValidCode(String code) => _code.hasMatch(code.trim());

  /// Null for an empty or malformed code.
  static HubAccess? parse(String? code) {
    final match = _code.firstMatch((code ?? '').trim());
    if (match == null) return null;
    return HubAccess._(match.group(1)!, match.group(2)!.toLowerCase());
  }

  /// Whether [certificate] is the hub's: the only check, as no public
  /// certificate authority is trusted for the hub.
  bool accepts(X509Certificate certificate) =>
      sha256.convert(certificate.der).toString() == fingerprint;

  /// An HTTP client for [baseUrl]: pinned HTTPS with [access] for https://
  /// addresses, a plain client otherwise.
  static HttpClient clientFor(String baseUrl, HubAccess? access) {
    if (!baseUrl.startsWith('https://')) {
      return HttpClient()..connectionTimeout = const Duration(seconds: 2);
    }
    final client = HttpClient(context: SecurityContext(withTrustedRoots: false))
      ..connectionTimeout = const Duration(seconds: 3);
    client.badCertificateCallback = (certificate, host, port) =>
        access != null && access.accepts(certificate);
    return client;
  }

  void authorize(HttpClientRequest request) =>
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
}
