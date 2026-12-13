import 'dart:convert';
import '../widgets/loading_page.dart';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../services/templates.dart';
import 'purple_style.dart';

/// Published apps (MausBot-style): the templates this user has
/// shared as files. TurkBot has no app store and no server, so
/// "publishing" honestly means exporting a template as a
/// shareable JSON file; the list below is the real local record
/// of what was exported, kept on this device only.
class PublishedAppsScreen extends StatefulWidget {
  const PublishedAppsScreen({super.key});

  @override
  State<PublishedAppsScreen> createState() => _PublishedAppsScreenState();
}

class _PublishedAppsScreenState extends State<PublishedAppsScreen> {
  static const _storage = FlutterSecureStorage();
  static const _key = 'turkbot_published';

  List<Map<String, dynamic>> _published = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final items = await _readPublished();
    if (mounted) {
      setState(() {
        _published = items;
        _loading = false;
      });
    }
  }

  static Future<List<Map<String, dynamic>>> _readPublished() async {
    try {
      final raw = await _storage.read(key: _key);
      if (raw == null || raw.isEmpty) return [];
      final list = jsonDecode(raw) as List;
      return list
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> _savePublished(
      List<Map<String, dynamic>> items) async {
    await _storage.write(key: _key, value: jsonEncode(items));
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  String _formatDate(String? iso) {
    if (iso == null || iso.isEmpty) return '';
    final t = DateTime.tryParse(iso);
    if (t == null) return '';
    final m = t.month.toString().padLeft(2, '0');
    final d = t.day.toString().padLeft(2, '0');
    return '${t.year}/$m/$d';
  }

  String _kindLabel(String kind) =>
      kind == 'conference' ? 'قالب کنفرانس' : 'قالب ایجنت';

  Future<void> _removePublished(int index) async {
    final items = await _readPublished();
    if (index < 0 || index >= items.length) return;
    final name = items[index]['name']?.toString() ?? '';
    items.removeAt(index);
    await _savePublished(items);
    await _load();
    _snack('«$name» از فهرست منتشرشده‌ها برداشته شد.');
  }

  Future<void> _publishAgent(AgentTemplate t) async {
    final fileName = '${t.id}.json';
    final data = {
      'turkbot_template': 1,
      'kind': 'agent',
      'template': {
        'id': t.id,
        'name': t.name,
        'description': t.description,
        'provider': t.provider,
        'model': t.model,
        'instructions': t.instructions,
      },
    };
    await _publish(fileName, data, t.name, 'agent');
  }

  Future<void> _publishConference(ConferenceTemplate t) async {
    final fileName = '${t.id}.json';
    final data = {
      'turkbot_template': 1,
      'kind': 'conference',
      'template': {
        'id': t.id,
        'name': t.name,
        'description': t.description,
        'brief': t.brief,
        'suggested_providers': t.suggestedProviders,
      },
    };
    await _publish(fileName, data, t.name, 'conference');
  }

  Future<void> _publish(
    String fileName,
    Map<String, dynamic> data,
    String name,
    String kind,
  ) async {
    final bytes =
        utf8.encode(const JsonEncoder.withIndent('  ').convert(data));
    final path = await FilePicker.platform.saveFile(
      dialogTitle: 'انتشار قالب',
      fileName: fileName,
      bytes: bytes,
    );
    if (path == null) return; // The user cancelled the save dialog.
    // Verify the file really exists before claiming success
    // (extra (c)): saveFile(bytes:) does the writing, so a
    // non-null path alone is weak evidence. On platforms where
    // the path is not directly readable, the existence check is
    // skipped and a successful _savePublished is the evidence.
    var written = false;
    try {
      written = await File(path).exists() &&
          (await File(path).length()) > 0;
    } catch (_) {
      written = false;
    }
    if (!written) {
      _snack('ذخیره فایل انجام نشد — منتشر نشد.');
      return;
    }
    try {
      final items = await _readPublished();
      items.removeWhere((e) => e['fileName'] == fileName);
      items.insert(0, {
        'name': name,
        'kind': kind,
        'date': DateTime.now().toIso8601String(),
        'fileName': fileName,
      });
      await _savePublished(items);
    } catch (_) {
      _snack('ذخیره فایل انجام شد ولی ثبت آن ناموفق بود.');
      return;
    }
    await _load();
    _snack('قالب ذخیره شد: $fileName (فقط روی همین دستگاه — جایی منتشر نشده است.)');
  }

  Widget _publishedRow(Map<String, dynamic> item, int index) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: PurpleStyle.glass(radius: 14),
      child: ListTile(
        leading: Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            color: PurpleStyle.okGreen.withOpacity(0.2),
            shape: BoxShape.circle,
          ),
          child: const Icon(
            Icons.check_circle_outline,
            color: PurpleStyle.okGreen,
            size: 20,
          ),
        ),
        title: Text(
          item['name']?.toString() ?? '',
          style: const TextStyle(
            color: PurpleStyle.titleText,
            fontWeight: FontWeight.bold,
          ),
        ),
        subtitle: Text(
          '${_kindLabel(item['kind']?.toString() ?? 'agent')}'
          '${_formatDate(item['date']?.toString()).isEmpty ? '' : ' • ${_formatDate(item['date']?.toString())}'}'
          ' • ${item['fileName']?.toString() ?? ''}',
          style: const TextStyle(color: PurpleStyle.labelText),
        ),
        trailing: IconButton(
          icon: const Icon(Icons.delete_outline,
              color: PurpleStyle.labelText),
          tooltip: 'برداشتن از فهرست منتشرشده‌ها',
          onPressed: () => _removePublished(index),
        ),
      ),
    );
  }

  Widget _templateRow({
    required IconData icon,
    required int color,
    required String name,
    required String description,
    required String kindLabel,
    required VoidCallback onPublish,
  }) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: PurpleStyle.glass(radius: 14),
      child: ListTile(
        leading: Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            color: Color(color).withOpacity(0.25),
            shape: BoxShape.circle,
          ),
          child: Icon(icon, color: Color(color), size: 20),
        ),
        title: Text(
          name,
          style: const TextStyle(
            color: PurpleStyle.titleText,
            fontWeight: FontWeight.bold,
          ),
        ),
        subtitle: Text(
          '$kindLabel • $description',
          style: const TextStyle(color: PurpleStyle.labelText),
        ),
        trailing: FilledButton(
          onPressed: onPublish,
          style: FilledButton.styleFrom(
            backgroundColor: PurpleStyle.accent,
            foregroundColor: Colors.white,
            padding:
                const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          ),
          child: const Text('انتشار'),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(
          backgroundColor: PurpleStyle.bgTop,
          foregroundColor: Colors.white,
          elevation: 0,
          leading: IconButton(
            icon: const Icon(Icons.arrow_back),
            tooltip: 'بازگشت',
            onPressed: () => Navigator.pop(context),
          ),
          title: const Text('اپ‌های منتشرشده'),
        ),
        body: Container(
          decoration: const BoxDecoration(
            gradient: PurpleStyle.pageGradient,
          ),
          child: _loading
              ? const Center(child: TurkLoading())
              : ListView(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                  children: [
                    const Text(
                      'انتشار یعنی صادر کردن یک قالب به‌صورت فایل JSON تا بتوانید آن را با دیگران به اشتراک بگذارید. فروشگاهی در کار نیست.',
                      style: TextStyle(
                        color: PurpleStyle.labelText,
                        fontSize: 13,
                      ),
                    ),
                    const SizedBox(height: 16),
                    PurpleStyle.sectionHeader('منتشر شده'),
                    const SizedBox(height: 12),
                    if (_published.isEmpty)
                      Container(
                        padding: const EdgeInsets.symmetric(
                            vertical: 32, horizontal: 20),
                        decoration: PurpleStyle.glass(),
                        child: const Center(
                          child: Text(
                            'هنوز چیزی منتشر نشده است.',
                            style:
                                TextStyle(color: PurpleStyle.labelText),
                            textAlign: TextAlign.center,
                          ),
                        ),
                      )
                    else
                      for (var i = 0; i < _published.length; i++)
                        _publishedRow(_published[i], i),
                    const SizedBox(height: 20),
                    PurpleStyle.sectionHeader('قابل انتشار'),
                    const SizedBox(height: 12),
                    for (final t in agentTemplates)
                      _templateRow(
                        icon: t.icon,
                        color: t.color,
                        name: t.name,
                        description: t.description,
                        kindLabel: 'قالب ایجنت',
                        onPublish: () => _publishAgent(t),
                      ),
                    for (final t in conferenceTemplates)
                      _templateRow(
                        icon: t.icon,
                        color: t.color,
                        name: t.name,
                        description: t.description,
                        kindLabel: 'قالب کنفرانس',
                        onPublish: () => _publishConference(t),
                      ),
                    PurpleStyle.developerCredit(),
                  ],
                ),
        ),
      ),
    );
  }
}
