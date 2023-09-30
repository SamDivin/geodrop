import 'dart:convert';

import 'package:http/http.dart' as http;

import 'outbox.dart';

String canonicalOrigin(String value) {
  final u = Uri.parse(value.trim());
  if (!u.hasAuthority ||
      u.userInfo.isNotEmpty ||
      u.query.isNotEmpty ||
      u.fragment.isNotEmpty ||
      (u.path.isNotEmpty && u.path != '/')) {
    throw ArgumentError('Enter only the API origin, without a path');
  }
  if (u.scheme != 'https' && u.scheme != 'http') {
    throw ArgumentError('HTTP(S) origin required');
  }
  return u.origin;
}

class ApiTransport implements SyncTransport {
  final String origin, token;
  final http.Client client;
  ApiTransport(this.origin, this.token, {http.Client? client})
    : client = client ?? http.Client();
  @override
  Future<Map<String, dynamic>> post(
    String path,
    Map<String, dynamic> body,
  ) async {
    final r = await client
        .post(
          Uri.parse('$origin/apps/geodrop/api/$path'),
          headers: {
            'Content-Type': 'application/json',
            'Authorization': 'Bearer $token',
          },
          body: jsonEncode(body),
        )
        .timeout(const Duration(seconds: 20));
    if (r.statusCode < 200 || r.statusCode >= 300) {
      throw StateError('HTTP ${r.statusCode}: ${r.body}');
    }
    return jsonDecode(r.body) as Map<String, dynamic>;
  }

  void close() => client.close();
}
