import 'dart:convert';
import 'package:http/http.dart' as http;
import '../models/account.dart';

/// Backend client. Base URL is configurable; the app never embeds secrets.
class ApiClient {
  final String baseUrl;
  ApiClient({this.baseUrl = 'http://10.0.2.2:8000'});

  Future<List<AgentAccount>> listAccounts() async {
    final r = await http.get(Uri.parse('$baseUrl/accounts'));
    if (r.statusCode != 200) throw Exception('accounts failed: ${r.statusCode}');
    final list = jsonDecode(r.body) as List;
    return list.map((e) => AgentAccount.fromJson(e)).toList();
  }

  Future<AgentAccount> createAccount(String provider, String name) async {
    final r = await http.post(
      Uri.parse('$baseUrl/accounts'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({'provider_slug': provider, 'display_name': name}),
    );
    if (r.statusCode != 201) throw Exception('create account failed: ${r.statusCode}');
    return AgentAccount.fromJson(jsonDecode(r.body));
  }
}
