import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:etf_loans/core/constants/api_constants.dart';
import 'package:etf_loans/core/errors/app_errors.dart' as errors;

class NetworkService {
  final http.Client _client;

  NetworkService({http.Client? client}) : _client = client ?? http.Client();

  Future<Map<String, dynamic>> post(String endpoint, {Map<String, dynamic>? body, String? authToken, String? idempotencyKey}) async {
    final uri = Uri.parse('${Constants.baseUrl}$endpoint');
    final headers = <String, String>{
      'Content-Type': 'application/json',
      if (idempotencyKey != null) 'Idempotency-Key': idempotencyKey,
    };
    if (authToken != null && authToken.isNotEmpty) {
      headers['Authorization'] = 'Bearer $authToken';
    }
    final response = await _send(() => _client.post(
          uri,
          headers: headers,
          body: body == null ? null : json.encode(body),
        ));

    return _handleResponse(response);
  }

  Future<Map<String, dynamic>> get(
    String endpoint, {
    String? authToken,
    bool requireFresh = false,
  }) async {
    final uri = Uri.parse('${Constants.baseUrl}$endpoint');
    final headers = <String, String>{
      'Content-Type': 'application/json',
      if (requireFresh) 'Cache-Control': 'no-cache, no-store',
    };
    if (authToken != null && authToken.isNotEmpty) {
      headers['Authorization'] = 'Bearer $authToken';
    }
    final response = await _send(() => _client.get(
          uri,
          headers: headers,
        ));

    return _handleResponse(response);
  }

  Future<http.Response> getPdf(String endpoint, String token) => _send(
    () => _client.get(
      Uri.parse('${Constants.baseUrl}$endpoint'),
      headers: {
        'Accept': 'application/pdf',
        'Authorization': 'Bearer $token',
        'Cache-Control': 'no-cache, no-store',
      },
    ),
  );

  Future<Map<String, dynamic>> patch(
    String endpoint, {
    required Map<String, dynamic> body,
    required String authToken,
  }) async {
    final uri = Uri.parse('${Constants.baseUrl}$endpoint');
    final response = await _send(
      () => _client.patch(
        uri,
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $authToken',
        },
        body: json.encode(body),
      ),
    );
    return _handleResponse(response);
  }

  Future<Map<String, dynamic>> put(String endpoint, {Map<String, dynamic>? body, String? authToken}) async {
    final uri = Uri.parse('${Constants.baseUrl}$endpoint');
    final headers = <String, String>{
      'Content-Type': 'application/json',
    };
    if (authToken != null && authToken.isNotEmpty) {
      headers['Authorization'] = 'Bearer $authToken';
    }
    final response = await _send(() => _client.put(
          uri,
          headers: headers,
          body: body == null ? null : json.encode(body),
        ));

    return _handleResponse(response);
  }

  Future<Map<String, dynamic>> delete(String endpoint, {String? authToken}) async {
    final uri = Uri.parse('${Constants.baseUrl}$endpoint');
    final headers = <String, String>{
      'Content-Type': 'application/json',
    };
    if (authToken != null && authToken.isNotEmpty) {
      headers['Authorization'] = 'Bearer $authToken';
    }
    final response = await _send(() => _client.delete(
          uri,
          headers: headers,
        ));

    return _handleResponse(response);
  }

  Future<http.Response> _send(Future<http.Response> Function() request) async {
    try {
      return await request().timeout(Constants.connectionTimeout);
    } on TimeoutException {
      throw errors.TimeoutException('Request timed out. Please try again.');
    } on http.ClientException {
      throw errors.NetworkException(
          'Could not reach the server. Check your connection and try again.');
    }
  }

  Map<String, dynamic> _handleResponse(http.Response response) {
    final responseBody = {
      'statusCode': response.statusCode,
      'body': response.body,
      for (final header in response.headers.entries)
        if (header.key.toLowerCase() == 'location') 'location': header.value,
    };

    if (response.statusCode >= 200 && response.statusCode < 300) {
      try {
        responseBody['data'] = json.decode(response.body);
      } catch (_) {
        responseBody['data'] = response.body;
      }
    } else {
      int? retryAfter;
      if (response.statusCode == 429) {
        for (final header in response.headers.entries) {
          if (header.key.toLowerCase() == 'retry-after') {
            retryAfter = int.tryParse(header.value.trim());
            break;
          }
        }
      }
      responseBody['error'] = response.statusCode == 429 &&
              retryAfter != null &&
              retryAfter > 0
          ? 'Too many requests. Try again in $retryAfter seconds.'
          : _parseError(response.body);
      responseBody['statusCode'] = response.statusCode;
    }

    return responseBody;
  }

  dynamic _parseError(String body) {
    try {
      final parsed = json.decode(body);
      return parsed['message'] ?? parsed['error'] ?? 'Unknown error';
    } catch (_) {
      return body.isNotEmpty ? body : 'Unknown error';
    }
  }

  void close() {
    _client.close();
  }
}
