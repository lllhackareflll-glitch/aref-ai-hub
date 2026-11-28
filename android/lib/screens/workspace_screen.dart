import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import '../models/account.dart';

const _providerUrls = {
  'muse': 'https://www.meta.ai/',
  'grok': 'https://grok.com/',
  'chatgpt': 'https://chatgpt.com/',
};

/// Real provider website inside a WebView, with a system-browser fallback
/// when the provider blocks embedding. Nothing here is a fake chat.
class WorkspaceScreen extends StatefulWidget {
  final AgentAccount account;
  const WorkspaceScreen({super.key, required this.account});
  @override
  State<WorkspaceScreen> createState() => _WorkspaceScreenState();
}

class _WorkspaceScreenState extends State<WorkspaceScreen> {
  late final WebViewController _controller;
  bool _blocked = false;

  @override
  void initState() {
    super.initState();
    final url = _providerUrls[widget.account.providerSlug] ?? '';
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(NavigationDelegate(
        onWebResourceError: (e) => setState(() => _blocked = true),
      ))
      ..loadRequest(Uri.parse(url));
  }

  @override
  Widget build(BuildContext context) {
    final url = _providerUrls[widget.account.providerSlug] ?? '';
    return Scaffold(
      appBar: AppBar(title: Text(widget.account.displayName)),
      body: _blocked
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('این سرویس نمایش درون‌برنامه‌ای را مسدود کرده است.'),
                  const SizedBox(height: 12),
                  ElevatedButton(
                    onPressed: () => launchUrl(Uri.parse(url),
                        mode: LaunchMode.externalApplication),
                    child: const Text('باز کردن در مرورگر سیستم'),
                  ),
                ],
              ),
            )
          : WebViewWidget(controller: _controller),
    );
  }
}
