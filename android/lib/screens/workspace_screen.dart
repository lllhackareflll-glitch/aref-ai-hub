import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import '../models/account.dart';
import '../services/browser_launcher.dart';
import '../services/provider_urls.dart';

/// A normal Chrome user-agent WITHOUT the WebView ("wv") marker.
///
/// Many services refuse embedded browsers and show an "unsupported
/// browser" error when they detect one. Pretending to be a regular
/// browser tab is what lets the login page load inside the app at all
/// (same trick as community WebView shells for muse.ai).
String _browserUserAgent() {
  if (defaultTargetPlatform == TargetPlatform.windows) {
    return 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
        '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';
  }
  return 'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36';
}

/// Real provider website inside the app's own browser, with a
/// system-browser fallback only when the provider blocks loading.
/// Nothing here is a fake chat. Back navigation always works: the
/// system back button first goes back inside the page, then leaves
/// the workspace — the user is never stuck on one screen.
///
/// ERR_CACHE_MISS note: Android WebView shows net::ERR_CACHE_MISS
/// when it tries to replay a POST navigation (login redirects, or a
/// plain reload() after a failed load) from an empty/stale cache.
/// So this screen NEVER uses reload(): every (re)load is a fresh GET
/// after clearing the cache, and a cache-miss is auto-retried once
/// instead of showing the error screen.
class WorkspaceScreen extends StatefulWidget {
  final AgentAccount account;
  const WorkspaceScreen({super.key, required this.account});
  @override
  State<WorkspaceScreen> createState() => _WorkspaceScreenState();
}

class _WorkspaceScreenState extends State<WorkspaceScreen> {
  WebViewController? _controller;
  bool _blocked = false;
  String _errorText = '';
  bool _loading = true;
  bool _cacheMissRetried = false;

  String get _url => providerUrlFor(widget.account);

  @override
  void initState() {
    super.initState();
    _initWebView();
  }

  Future<void> _initWebView() async {
    try {
      final controller = WebViewController()
        ..setJavaScriptMode(JavaScriptMode.unrestricted)
        ..setUserAgent(_browserUserAgent())
        ..setNavigationDelegate(NavigationDelegate(
          onPageStarted: (_) {
            if (mounted) setState(() => _loading = true);
          },
          onPageFinished: (_) {
            _cacheMissRetried = false;
            if (mounted) setState(() => _loading = false);
          },
          // Only a MAIN-FRAME error means the site itself failed to load.
          // Sub-resource errors (a tracking pixel, a font) must NOT kick
          // the user out of the in-app browser: login happens here,
          // inside the app, not in the system browser.
          onWebResourceError: (e) {
            if (e.isForMainFrame != true || !mounted) return;
            if (e.description.contains('ERR_CACHE_MISS') &&
                !_cacheMissRetried) {
              // Stale/empty cache after a POST navigation: retry once
              // with a fresh GET instead of showing the error screen.
              _cacheMissRetried = true;
              _freshLoad();
              return;
            }
            setState(() {
              _blocked = true;
              _loading = false;
              _errorText = e.description;
            });
          },
        ));
      _controller = controller;
      // Drop stale cache entries left by older builds (cookies, and
      // therefore logins, are untouched by clearCache).
      await controller.clearCache();
      await controller.loadRequest(Uri.parse(_url));
    } catch (e) {
      // e.g. WebView2 runtime missing on Windows: show a readable
      // message instead of a blank white window.
      if (mounted) {
        setState(() {
          _blocked = true;
          _loading = false;
          _errorText = e.toString();
        });
      }
    }
  }

  /// A clean GET after clearing the cache — never reload(), which
  /// replays the last navigation and causes ERR_CACHE_MISS on POST
  /// pages such as login redirects.
  Future<void> _freshLoad() async {
    final controller = _controller;
    if (controller == null) return;
    setState(() {
      _blocked = false;
      _errorText = '';
      _loading = true;
    });
    try {
      await controller.clearCache();
      await controller.loadRequest(Uri.parse(_url));
    } catch (e) {
      if (mounted) {
        setState(() {
          _blocked = true;
          _loading = false;
          _errorText = e.toString();
        });
      }
    }
  }

  Future<void> _goBack() async {
    final controller = _controller;
    if (controller != null && await controller.canGoBack()) {
      await controller.goBack();
      return;
    }
    if (mounted) Navigator.pop(context);
  }

  void _retry() {
    _cacheMissRetried = false;
    _freshLoad();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvoked: (didPop) {
        if (!didPop) _goBack();
      },
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            icon: const Icon(Icons.arrow_back),
            tooltip: 'بازگشت',
            onPressed: _goBack,
          ),
          title: Text(widget.account.displayName),
          actions: [
            IconButton(
              icon: const Icon(Icons.open_in_browser),
              tooltip: 'باز کردن در کروم',
              onPressed: () => openInChrome(_url),
            ),
            IconButton(
              icon: const Icon(Icons.refresh),
              tooltip: 'بارگذاری دوباره',
              onPressed: _retry,
            ),
          ],
        ),
        body: _blocked
            ? _BlockedView(
                errorText: _errorText,
                url: _url,
                onRetry: _retry,
              )
            : Stack(
                children: [
                  if (_controller != null)
                    WebViewWidget(controller: _controller!),
                  if (_loading)
                    const Center(child: CircularProgressIndicator()),
                ],
              ),
      ),
    );
  }
}

class _BlockedView extends StatelessWidget {
  final String errorText;
  final String url;
  final VoidCallback onRetry;
  const _BlockedView({
    required this.errorText,
    required this.url,
    required this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    final isCacheMiss = errorText.contains('ERR_CACHE_MISS');
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              isCacheMiss
                  ? 'صفحه از حافظه موقت باز نشد. اینترنت و VPN را بررسی کنید و دوباره تلاش کنید.'
                  : 'این سرویس نمایش درون‌برنامه‌ای را مسدود کرده است.',
              textAlign: TextAlign.center,
            ),
            if (errorText.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(
                errorText,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.grey),
              ),
            ],
            const SizedBox(height: 16),
            ElevatedButton(
              onPressed: onRetry,
              child: const Text('تلاش دوباره'),
            ),
            const SizedBox(height: 12),
            ElevatedButton(
              onPressed: () => openInChrome(url),
              child: const Text('باز کردن در کروم'),
            ),
            const SizedBox(height: 12),
            ElevatedButton(
              onPressed: () =>
                  launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication),
              child: const Text('باز کردن در مرورگر سیستم'),
            ),
          ],
        ),
      ),
    );
  }
}
