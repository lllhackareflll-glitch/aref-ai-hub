import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_all/webview_all.dart';

/// Right-click / long-press context menu for sections
/// (1.1.64, Aref order 2026-12-13 15:24): کپی متن، کپی لینک،
/// باز کردن در مرورگر داخلی، باز کردن در مرورگر خارجی.
///
/// A document-start script listens for `contextmenu`
/// (Windows right-click; Android WebView long-press also
/// fires it on most builds), captures the link/image/selection
/// under the pointer, suppresses the native menu, and posts
/// the payload over the TurkBotContext JS channel. Dart then
/// shows the menu. Platform limit: where the native WebView
/// swallows long-press before JS (some Android OEM builds),
/// the native selection toolbar still offers copy.
class WebContextMenu {
  static const channelName = 'TurkBotContext';

  static const String js = r'''
(function () {
  if (window.__turkbotCtxMenu) return;
  window.__turkbotCtxMenu = true;
  document.addEventListener('contextmenu', function (e) {
    try {
      var el = e.target;
      // 1.1.74: never suppress the native menu inside a
      // compose field — long-press there is paste/select
      // (clipboard + keyboard attach were dead).
      var editable = el && el.closest
        ? el.closest('[contenteditable="true"], textarea, input')
        : null;
      if (editable) return;
      var link = '';
      var img = '';
      var node = el;
      for (var i = 0; i < 8 && node; i++) {
        if (node.tagName === 'A' && node.href) { link = node.href; break; }
        node = node.parentElement;
      }
      if (el && el.tagName === 'IMG' && el.src) img = el.src;
      var sel = '';
      try { sel = String(window.getSelection() || ''); } catch (err) {}
      var text = sel || (el && el.innerText ? String(el.innerText).trim().slice(0, 500) : '');
      if (!link && !img && !text) return;
      e.preventDefault();
      if (window.TurkBotContext && window.TurkBotContext.postMessage) {
        window.TurkBotContext.postMessage(JSON.stringify({
          link: link, img: img, text: text, page: location.href
        }));
      }
    } catch (err) {}
  }, true);
})();
''';

  /// Attach channel; [openInternal] loads a URL inside TurkBot.
  static Future<void> attach(
    WebViewController controller, {
    required BuildContext Function() contextOf,
    required Future<void> Function(String url) openInternal,
  }) async {
    try {
      await controller.addJavaScriptChannel(
        channelName,
        onMessageReceived: (message) async {
          try {
            final decoded = jsonDecode(message.message);
            if (decoded is! Map) return;
            final link = (decoded['link'] ?? '').toString();
            final img = (decoded['img'] ?? '').toString();
            final text = (decoded['text'] ?? '').toString();
            final ctx = contextOf();
            if (!ctx.mounted) return;
            final choice = await showModalBottomSheet<String>(
              context: ctx,
              builder: (sheetCtx) => Directionality(
                textDirection: TextDirection.rtl,
                child: SafeArea(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (text.isNotEmpty)
                        ListTile(
                          leading: const Icon(Icons.copy),
                          title: const Text('کپی متن'),
                          onTap: () => Navigator.pop(sheetCtx, 'copy_text'),
                        ),
                      if (link.isNotEmpty) ...[
                        ListTile(
                          leading: const Icon(Icons.link),
                          title: const Text('کپی لینک'),
                          onTap: () => Navigator.pop(sheetCtx, 'copy_link'),
                        ),
                        ListTile(
                          leading: const Icon(Icons.open_in_browser),
                          title: const Text('باز کردن در مرورگر داخلی'),
                          onTap: () => Navigator.pop(sheetCtx, 'internal'),
                        ),
                        ListTile(
                          leading: const Icon(Icons.open_in_new),
                          title: const Text('باز کردن در مرورگر خارجی'),
                          onTap: () => Navigator.pop(sheetCtx, 'external'),
                        ),
                      ],
                      if (img.isNotEmpty)
                        ListTile(
                          leading: const Icon(Icons.image),
                          title: const Text('کپی لینک تصویر'),
                          onTap: () => Navigator.pop(sheetCtx, 'copy_img'),
                        ),
                    ],
                  ),
                ),
              ),
            );
            switch (choice) {
              case 'copy_text':
                await Clipboard.setData(ClipboardData(text: text));
                break;
              case 'copy_link':
                await Clipboard.setData(ClipboardData(text: link));
                break;
              case 'copy_img':
                await Clipboard.setData(ClipboardData(text: img));
                break;
              case 'internal':
                await openInternal(link);
                break;
              case 'external':
                final uri = Uri.tryParse(link);
                if (uri != null) {
                  await launchUrl(uri, mode: LaunchMode.externalApplication);
                }
                break;
            }
          } catch (_) {}
        },
      );
    } catch (_) {}
  }
}
