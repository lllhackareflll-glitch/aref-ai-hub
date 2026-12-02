import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

/// ProviderManager — Meta Model API (واقعی) + MockProvider (فقط تست).
///
/// قرارداد: `docs/COUNCIL_ARCHITECTURE.md` §۶ (قرارداد Provider)،
/// §۷ (قرارداد API کامل) و §۱۳ تصمیم ۳ و ۴.
///
/// نکات امنیتی و مرزی:
/// - فقط استنتاج مدل از طریق HTTP به `https://api.meta.ai/v1`.
///   هیچ اتصالی به ایجنت/حافظه/کنفرانس داخلی Muse و هیچ خودکارسازی‌ای
///   روی `muse.ai` انجام نمی‌شود.
/// - کلید API هرگز در کد، کامنت، لاگ یا پیام خطا نمی‌ماند؛ کلید فقط
///   از طریق `apiKeyReader` (در عمل: CouncilKeyStore روی
///   FlutterSecureStorage) خوانده می‌شود و فقط در هدر Authorization
///   فرستاده می‌شود.
/// - همه پیام‌های خطا فارسی و کلی‌اند؛ جزئیات خام (بدنه پاسخ،
///   کد خطای داخلی، کلید) هرگز به کاربر نشان داده نمی‌شود.
/// - پیش‌فرض replay stateless است: `store: false` و بدون
///   `previous_response_id` (تصمیم ۴ معماری).
///
/// رشته‌های مدل — راستی‌آزمایی‌شده در ۲۰۲۶-۱۲-۰۲ از مستندات عمومی
/// `dev.meta.ai` (صفحه «Choose a model»):
/// `muse-wonder-1.0` | `muse-spark-1.3` (recommended) | `muse-ember-1.0`.
/// هر سه رشته دقیق‌اند. با این حال اگر سرور برای مدلی ۴۰۴ برگرداند،
/// خطای فارسی «مدل در دسترس نیست» داده می‌شود (نه سقوط).

/// خطای قابل نمایش به کاربر: فقط پیام فارسی کلی، بدون جزئیات خام.
class CouncilApiException implements Exception {
  final String persianMessage;

  const CouncilApiException(this.persianMessage);

  @override
  String toString() => persianMessage;
}

/// نتیجه یک فراخوانی تکمیل (completion) از Provider.
class CouncilCompletion {
  final String text;
  final int? inputTokens;
  final int? outputTokens;
  final String? responseId;

  const CouncilCompletion({
    required this.text,
    this.inputTokens,
    this.outputTokens,
    this.responseId,
  });
}

/// قرارداد Provider شورا (داخلی) — معماری §۶.
abstract class CouncilProvider {
  String get label;
  bool get isMock;

  Future<CouncilCompletion> complete({
    required String model,
    required String instructions,
    required String input,
    int maxTokens = 2048,
    Duration timeout = const Duration(seconds: 60),
  });
}

/// Provider واقعی: Meta Model API — فقط استنتاج، از طریق HTTP.
class MetaProvider implements CouncilProvider {
  static const String _baseUrl = 'https://api.meta.ai/v1';

  final String apiKey;

  MetaProvider(this.apiKey);

  @override
  String get label => 'Meta Model API';

  @override
  bool get isMock => false;

  Map<String, String> get _headers => <String, String>{
        'Authorization': 'Bearer $apiKey',
        'Content-Type': 'application/json',
      };

  @override
  Future<CouncilCompletion> complete({
    required String model,
    required String instructions,
    required String input,
    int maxTokens = 2048,
    Duration timeout = const Duration(seconds: 60),
  }) async {
    if (apiKey.trim().isEmpty) {
      throw const CouncilApiException('کلید ثبت نشده');
    }

    // مسیر اصلی: Responses API.
    final http.Response responsesRes = await _postJson(
      Uri.parse('$_baseUrl/responses'),
      <String, Object?>{
        'model': model,
        'instructions': instructions,
        'input': input,
        'store': false,
        'max_output_tokens': maxTokens,
      },
      timeout,
    );

    if (responsesRes.statusCode == 200) {
      return _parseResponsesBody(responsesRes.body);
    }
    if (responsesRes.statusCode == 401) {
      throw const CouncilApiException('کلید معتبر نیست');
    }
    if (responsesRes.statusCode == 429) {
      throw const CouncilApiException('سهمیه تمام شد، بعداً تلاش کنید');
    }
    if (responsesRes.statusCode == 404 || responsesRes.statusCode == 400) {
      // فقط در این دو حالت fallback به Chat Completions.
      return _completeViaChat(
        model: model,
        instructions: instructions,
        input: input,
        maxTokens: maxTokens,
        timeout: timeout,
      );
    }
    // سایر کدها (مثلاً 403 یا 422): پیام کلی، بدون جزئیات خام.
    throw const CouncilApiException('خطایی رخ داد، دوباره تلاش کنید');
  }

  /// Fallback — Chat Completions (سازگار با OpenAI).
  Future<CouncilCompletion> _completeViaChat({
    required String model,
    required String instructions,
    required String input,
    required int maxTokens,
    required Duration timeout,
  }) async {
    final http.Response res = await _postJson(
      Uri.parse('$_baseUrl/chat/completions'),
      <String, Object?>{
        'model': model,
        'messages': <Map<String, String>>[
          <String, String>{'role': 'system', 'content': instructions},
          <String, String>{'role': 'user', 'content': input},
        ],
        'max_tokens': maxTokens,
      },
      timeout,
    );

    if (res.statusCode == 200) {
      return _parseChatBody(res.body);
    }
    if (res.statusCode == 401) {
      throw const CouncilApiException('کلید معتبر نیست');
    }
    if (res.statusCode == 429) {
      throw const CouncilApiException('سهمیه تمام شد، بعداً تلاش کنید');
    }
    if (res.statusCode == 404 || res.statusCode == 400) {
      throw const CouncilApiException('مدل در دسترس نیست');
    }
    throw const CouncilApiException('خطایی رخ داد، دوباره تلاش کنید');
  }

  /// یک POST با JSON و retry فقط برای خطای شبکه/تایم‌اوت/5xx.
  /// حداکثر ۲ بار retry با backoff نمایی (۱ ثانیه، بعد ۲ ثانیه).
  /// پاسخ‌های 4xx هرگز retry نمی‌خورند و همان‌طور برگردانده می‌شوند
  /// تا فراخواننده تصمیم بگیرد (fallback یا خطای فارسی).
  Future<http.Response> _postJson(
    Uri uri,
    Map<String, Object?> body,
    Duration timeout,
  ) async {
    const int maxRetries = 2;
    for (int attempt = 0; attempt <= maxRetries; attempt++) {
      try {
        final http.Response res = await http
            .post(uri, headers: _headers, body: jsonEncode(body))
            .timeout(timeout);
        if (res.statusCode >= 500 && attempt < maxRetries) {
          await Future<void>.delayed(Duration(seconds: 1 << attempt));
          continue;
        }
        if (res.statusCode >= 500) {
          throw const CouncilApiException('ارتباط برقرار نشد');
        }
        return res;
      } on CouncilApiException {
        rethrow;
      } on TimeoutException {
        if (attempt < maxRetries) {
          await Future<void>.delayed(Duration(seconds: 1 << attempt));
          continue;
        }
        throw const CouncilApiException('ارتباط برقرار نشد');
      } on http.ClientException {
        if (attempt < maxRetries) {
          await Future<void>.delayed(Duration(seconds: 1 << attempt));
          continue;
        }
        throw const CouncilApiException('ارتباط برقرار نشد');
      } on SocketException {
        if (attempt < maxRetries) {
          await Future<void>.delayed(Duration(seconds: 1 << attempt));
          continue;
        }
        throw const CouncilApiException('ارتباط برقرار نشد');
      }
    }
    // از نظر منطقی دست‌نیافتنی است (حلقه همیشه return یا throw می‌کند).
    throw const CouncilApiException('ارتباط برقرار نشد');
  }

  /// پارس پاسخ Responses API — lenient: چند شکل `output_text` /
  /// `text` / `content` امتحان می‌شود. اگر هیچ متنی نبود خطا می‌دهد.
  CouncilCompletion _parseResponsesBody(String rawBody) {
    final Object? data = _decodeJson(rawBody);
    if (data is! Map<String, dynamic>) {
      throw const CouncilApiException('پاسخی دریافت نشد');
    }
    final String? text = _extractResponsesText(data);
    if (text == null || text.trim().isEmpty) {
      throw const CouncilApiException('پاسخی دریافت نشد');
    }
    final Map<String, dynamic>? usage = _asMap(data['usage']);
    return CouncilCompletion(
      text: text,
      inputTokens: _asInt(usage?['input_tokens']),
      outputTokens: _asInt(usage?['output_tokens']),
      responseId: _asString(data['id']),
    );
  }

  /// پارس پاسخ Chat Completions — `choices[0].message.content`.
  CouncilCompletion _parseChatBody(String rawBody) {
    final Object? data = _decodeJson(rawBody);
    if (data is! Map<String, dynamic>) {
      throw const CouncilApiException('پاسخی دریافت نشد');
    }
    String? text;
    final List<Object?>? choices = _asList(data['choices']);
    if (choices != null && choices.isNotEmpty) {
      final Map<String, dynamic>? first = _asMap(choices.first);
      final Map<String, dynamic>? message = _asMap(first?['message']);
      text = _extractContentText(message?['content']);
    }
    if (text == null || text.trim().isEmpty) {
      throw const CouncilApiException('پاسخی دریافت نشد');
    }
    final Map<String, dynamic>? usage = _asMap(data['usage']);
    return CouncilCompletion(
      text: text,
      inputTokens: _asInt(usage?['prompt_tokens']),
      outputTokens: _asInt(usage?['completion_tokens']),
      responseId: _asString(data['id']),
    );
  }

  /// استخراج متن از پاسخ Responses API.
  ///
  /// شکل استاندارد (طبق report.md و مستندات متا):
  /// `output: [{type: 'message', content: [{type: 'output_text',
  /// text: '...'}]}]`
  /// شکل‌های جایگزین هم lenient پوشش داده می‌شوند: `output_text`
  /// یا `text` مستقیم روی آیتم، `content` رشته‌ای، یا `output_text`
  /// در سطح ریشه.
  String? _extractResponsesText(Map<String, dynamic> data) {
    final String? rootText = _asString(data['output_text']) ?? _asString(data['text']);
    if (rootText != null && rootText.trim().isNotEmpty) {
      return rootText;
    }
    final List<Object?>? output = _asList(data['output']);
    if (output == null) return null;
    final StringBuffer buffer = StringBuffer();
    for (final Object? item in output) {
      final String? part = _extractOutputItemText(item);
      if (part != null && part.trim().isNotEmpty) {
        if (buffer.isNotEmpty) buffer.write('\n');
        buffer.write(part);
      }
    }
    final String joined = buffer.toString();
    return joined.trim().isEmpty ? null : joined;
  }

  String? _extractOutputItemText(Object? item) {
    if (item is String) {
      return item.trim().isEmpty ? null : item;
    }
    if (item is! Map<String, dynamic>) return null;
    final String? direct =
        _asString(item['output_text']) ?? _asString(item['text']);
    if (direct != null && direct.trim().isNotEmpty) {
      return direct;
    }
    // content می‌تواند رشته یا لیستی از بخش‌ها باشد.
    final String? fromContent = _extractContentText(item['content']);
    if (fromContent != null && fromContent.trim().isNotEmpty) {
      return fromContent;
    }
    return null;
  }

  /// استخراج متن از فیلد `content`: رشته، یا لیست بخش‌های
  /// `{type: 'output_text'|'text', text: '...'}`.
  String? _extractContentText(Object? content) {
    if (content is String) {
      return content.trim().isEmpty ? null : content;
    }
    if (content is List) {
      final StringBuffer buffer = StringBuffer();
      for (final Object? part in content) {
        if (part is String) {
          if (part.trim().isNotEmpty) {
            if (buffer.isNotEmpty) buffer.write('\n');
            buffer.write(part);
          }
        } else if (part is Map<String, dynamic>) {
          final String? text =
              _asString(part['text']) ?? _asString(part['output_text']);
          if (text != null && text.trim().isNotEmpty) {
            if (buffer.isNotEmpty) buffer.write('\n');
            buffer.write(text);
          }
        }
      }
      final String joined = buffer.toString();
      return joined.trim().isEmpty ? null : joined;
    }
    return null;
  }

  Object? _decodeJson(String raw) {
    try {
      return jsonDecode(raw);
    } catch (_) {
      return null;
    }
  }

  Map<String, dynamic>? _asMap(Object? value) {
    if (value is Map<String, dynamic>) return value;
    if (value is Map) {
      return value.map((Object? k, Object? v) => MapEntry(k.toString(), v));
    }
    return null;
  }

  List<Object?>? _asList(Object? value) {
    if (value is List<Object?>) return value;
    if (value is List) return value.cast<Object?>();
    return null;
  }

  String? _asString(Object? value) {
    if (value is String) return value;
    if (value == null) return null;
    return value.toString();
  }

  int? _asInt(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value.trim());
    return null;
  }
}

/// ارائه‌دهنده generic سازگار با OpenAI — فقط برای «حالت مستقیم ابری».
///
/// این Provider فقط وقتی ساخته می‌شود که کاربر صریح و با دیدن برچسب
/// «حالت مستقیم ابری» آن را در تنظیمات شورا روشن کرده باشد؛ هرگز
/// پیش‌فرض نیست و هرگز پنهانی فعال نمی‌شود. کلید فقط از طریق
/// `CouncilKeyStore.readGenericKey` (FlutterSecureStorage، کلید
/// `turkbot_council_generic_api_key`) خوانده می‌شود و هرگز در کد،
/// کامنت، لاگ یا پیام خطا نمی‌ماند.
///
/// - فهرست مدل‌ها در کد قفل نشده است: `fetchModels()` در زمان اجرا
///   `GET {baseUrl}/models` را می‌خواند.
/// - سقف نرخ سمت کلاینت: `maxRequestsPerMinute` (پیش‌فرض ۲۰)؛ با رد
///   شدن، خطای فارسی «سقف نرخ رد شد، کمی صبر کنید» می‌دهد.
/// - فقط Chat Completions سازگار با OpenAI
///   (`POST {baseUrl}/chat/completions`)؛ هیچ endpoint دیگری صدا
///   نمی‌زند.
class GenericOpenAiCompatibleProvider implements CouncilProvider {
  final String baseUrl;
  final String apiKey;
  final int maxRequestsPerMinute;
  final List<DateTime> _requestTimes = <DateTime>[];

  GenericOpenAiCompatibleProvider({
    required String baseUrl,
    required this.apiKey,
    this.maxRequestsPerMinute = 20,
  }) : baseUrl = baseUrl.endsWith('/')
            ? baseUrl.substring(0, baseUrl.length - 1)
            : baseUrl;

  @override
  String get label => 'سرویس ابری مستقیم (OpenAI-compatible)';

  @override
  bool get isMock => false;

  Map<String, String> get _headers => <String, String>{
        'Authorization': 'Bearer $apiKey',
        'Content-Type': 'application/json',
      };

  /// فهرست مدل‌ها — در زمان اجرا از `{baseUrl}/models` خوانده می‌شود،
  /// نه از فهرست قفل‌شده در کد. سرویس بی‌مدل → لیست خالی.
  Future<List<String>> fetchModels({
    Duration timeout = const Duration(seconds: 30),
  }) async {
    _checkRateLimit();
    try {
      final http.Response res = await http
          .get(Uri.parse('$baseUrl/models'), headers: _headers)
          .timeout(timeout);
      if (res.statusCode == 200) {
        final Object? data = _decodeJson(res.body);
        final List<Object?>? items =
            _asList(data is Map<String, dynamic> ? data['data'] : null);
        if (items == null) return <String>[];
        final List<String> models = <String>[];
        for (final Object? item in items) {
          final Map<String, dynamic>? model = _asMap(item);
          final String? id = _asString(model?['id']);
          if (id != null && id.trim().isNotEmpty) models.add(id.trim());
        }
        return models;
      }
      if (res.statusCode == 401) {
        throw const CouncilApiException('کلید معتبر نیست');
      }
      throw const CouncilApiException('ارتباط برقرار نشد');
    } on CouncilApiException {
      rethrow;
    } on TimeoutException {
      throw const CouncilApiException('ارتباط برقرار نشد');
    } on http.ClientException {
      throw const CouncilApiException('ارتباط برقرار نشد');
    } on SocketException {
      throw const CouncilApiException('ارتباط برقرار نشد');
    }
  }

  @override
  Future<CouncilCompletion> complete({
    required String model,
    required String instructions,
    required String input,
    int maxTokens = 2048,
    Duration timeout = const Duration(seconds: 60),
  }) async {
    if (apiKey.trim().isEmpty) {
      throw const CouncilApiException('کلید ثبت نشده');
    }
    _checkRateLimit();
    final http.Response res = await _postJson(
      Uri.parse('$baseUrl/chat/completions'),
      <String, Object?>{
        'model': model,
        'messages': <Map<String, String>>[
          <String, String>{'role': 'system', 'content': instructions},
          <String, String>{'role': 'user', 'content': input},
        ],
        'max_tokens': maxTokens,
      },
      timeout,
    );

    if (res.statusCode == 200) {
      return _parseChatBody(res.body);
    }
    if (res.statusCode == 401) {
      throw const CouncilApiException('کلید معتبر نیست');
    }
    if (res.statusCode == 429) {
      throw const CouncilApiException('سهمیه تمام شد، بعداً تلاش کنید');
    }
    if (res.statusCode == 404 || res.statusCode == 400) {
      throw const CouncilApiException('مدل در دسترس نیست');
    }
    throw const CouncilApiException('خطایی رخ داد، دوباره تلاش کنید');
  }

  /// سقف نرخ سمت کلاینت: حداکثر `maxRequestsPerMinute` درخواست در
  /// هر پنجره یک‌دقیقه‌ای (لغزنده). با رد شدن، درخواست اصلاً فرستاده
  /// نمی‌شود و خطای فارسی داده می‌شود.
  void _checkRateLimit() {
    final DateTime now = DateTime.now();
    _requestTimes.removeWhere(
      (DateTime t) => now.difference(t) > const Duration(minutes: 1),
    );
    if (_requestTimes.length >= maxRequestsPerMinute) {
      throw const CouncilApiException('سقف نرخ رد شد، کمی صبر کنید');
    }
    _requestTimes.add(now);
  }

  /// یک POST با JSON و retry فقط برای خطای شبکه/تایم‌اوت/5xx.
  /// حداکثر ۲ بار retry با backoff نمایی (۱ ثانیه، بعد ۲ ثانیه).
  /// پاسخ‌های 4xx هرگز retry نمی‌خورند.
  Future<http.Response> _postJson(
    Uri uri,
    Map<String, Object?> body,
    Duration timeout,
  ) async {
    const int maxRetries = 2;
    for (int attempt = 0; attempt <= maxRetries; attempt++) {
      try {
        final http.Response res = await http
            .post(uri, headers: _headers, body: jsonEncode(body))
            .timeout(timeout);
        if (res.statusCode >= 500 && attempt < maxRetries) {
          await Future<void>.delayed(Duration(seconds: 1 << attempt));
          continue;
        }
        if (res.statusCode >= 500) {
          throw const CouncilApiException('ارتباط برقرار نشد');
        }
        return res;
      } on CouncilApiException {
        rethrow;
      } on TimeoutException {
        if (attempt < maxRetries) {
          await Future<void>.delayed(Duration(seconds: 1 << attempt));
          continue;
        }
        throw const CouncilApiException('ارتباط برقرار نشد');
      } on http.ClientException {
        if (attempt < maxRetries) {
          await Future<void>.delayed(Duration(seconds: 1 << attempt));
          continue;
        }
        throw const CouncilApiException('ارتباط برقرار نشد');
      } on SocketException {
        if (attempt < maxRetries) {
          await Future<void>.delayed(Duration(seconds: 1 << attempt));
          continue;
        }
        throw const CouncilApiException('ارتباط برقرار نشد');
      }
    }
    // از نظر منطقی دست‌نیافتنی است (حلقه همیشه return یا throw می‌کند).
    throw const CouncilApiException('ارتباط برقرار نشد');
  }

  /// پارس پاسخ Chat Completions — `choices[0].message.content`.
  CouncilCompletion _parseChatBody(String rawBody) {
    final Object? data = _decodeJson(rawBody);
    if (data is! Map<String, dynamic>) {
      throw const CouncilApiException('پاسخی دریافت نشد');
    }
    String? text;
    final List<Object?>? choices = _asList(data['choices']);
    if (choices != null && choices.isNotEmpty) {
      final Map<String, dynamic>? first = _asMap(choices.first);
      final Map<String, dynamic>? message = _asMap(first?['message']);
      text = _extractContentText(message?['content']);
    }
    if (text == null || text.trim().isEmpty) {
      throw const CouncilApiException('پاسخی دریافت نشد');
    }
    final Map<String, dynamic>? usage = _asMap(data['usage']);
    return CouncilCompletion(
      text: text,
      inputTokens: _asInt(usage?['prompt_tokens']),
      outputTokens: _asInt(usage?['completion_tokens']),
      responseId: _asString(data['id']),
    );
  }

  /// استخراج متن از فیلد `content`: رشته، یا لیست بخش‌های
  /// `{type: 'text', text: '...'}`.
  String? _extractContentText(Object? content) {
    if (content is String) {
      return content.trim().isEmpty ? null : content;
    }
    if (content is List) {
      final StringBuffer buffer = StringBuffer();
      for (final Object? part in content) {
        if (part is String) {
          if (part.trim().isNotEmpty) {
            if (buffer.isNotEmpty) buffer.write('\n');
            buffer.write(part);
          }
        } else if (part is Map<String, dynamic>) {
          final String? text =
              _asString(part['text']) ?? _asString(part['output_text']);
          if (text != null && text.trim().isNotEmpty) {
            if (buffer.isNotEmpty) buffer.write('\n');
            buffer.write(text);
          }
        }
      }
      final String joined = buffer.toString();
      return joined.trim().isEmpty ? null : joined;
    }
    return null;
  }

  Object? _decodeJson(String raw) {
    try {
      return jsonDecode(raw);
    } catch (_) {
      return null;
    }
  }

  Map<String, dynamic>? _asMap(Object? value) {
    if (value is Map<String, dynamic>) return value;
    if (value is Map) {
      return value.map((Object? k, Object? v) => MapEntry(k.toString(), v));
    }
    return null;
  }

  List<Object?>? _asList(Object? value) {
    if (value is List<Object?>) return value;
    if (value is List) return value.cast<Object?>();
    return null;
  }

  String? _asString(Object? value) {
    if (value is String) return value;
    if (value == null) return null;
    return value.toString();
  }

  int? _asInt(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value.trim());
    return null;
  }
}

/// Provider تست: پاسخ‌های قطعی و متفاوت بر اساس نقش (تشخیص از روی
/// `instructions`)، به فارسی و کوتاه، با تأخیر مصنوعی ~۳۰۰ میلی‌ثانیه.
///
/// هرگز شبکه صدا نمی‌زند و هرگز وانمود نمی‌کند پاسخ واقعی است:
/// `label` آن صریح است و `isMock` همیشه true است.
class MockProvider implements CouncilProvider {
  MockProvider();

  @override
  String get label => 'Mock (تست) — پاسخ واقعی نیست';

  @override
  bool get isMock => true;

  @override
  Future<CouncilCompletion> complete({
    required String model,
    required String instructions,
    required String input,
    int maxTokens = 2048,
    Duration timeout = const Duration(seconds: 60),
  }) async {
    // تأخیر مصنوعی ~۳۰۰ میلی‌ثانیه (تست چرخه جلسه، نه شبکه).
    await Future<void>.delayed(const Duration(milliseconds: 300));
    final String topic = _shortTopic(input);
    final String prompt = instructions;
    if (prompt.contains('مدیر')) {
      return CouncilCompletion(
        text:
            'جمع‌بندی مدیر (تست): تصمیم نهایی این است که گزینه پیشنهادی اجرا شود. '
            'استدلال: ساده‌ترین و کم‌ریسک‌ترین مسیر است. '
            'موضوع: $topic',
      );
    }
    if (prompt.contains('ناظر')) {
      return CouncilCompletion(
        text:
            'بررسی ناظر (تست): نتیجه کامل است و تناقض آشکاری ندارد. '
            'تأیید با اصلاح جزئی: پیش از اجرا یک بار دیگر هزینه بررسی شود. '
            'موضوع: $topic',
      );
    }
    if (prompt.contains('پژوهشگر')) {
      return CouncilCompletion(
        text:
            'پژوهشگر (تست): سه گزینه دیده می‌شود — گزینه اول کم‌هزینه، '
            'گزینه دوم سریع، گزینه سوم دقیق‌تر. '
            'موضوع: $topic',
      );
    }
    if (prompt.contains('تحلیلگر')) {
      return CouncilCompletion(
        text:
            'تحلیلگر (تست): گزینه اول کمترین ریسک و هزینه را دارد؛ '
            'گزینه دوم بازده بیشتر ولی ریسک بالاتری دارد. '
            'موضوع: $topic',
      );
    }
    if (prompt.contains('رئیس')) {
      return CouncilCompletion(
        text:
            'رئیس شورا (تست): با توجه به نظر اعضا، گزینه اول انتخاب می‌شود '
            'و جمع‌بندی مدیر تأیید می‌شود. '
            'موضوع: $topic',
      );
    }
    if (prompt.contains('متخصص')) {
      return CouncilCompletion(
        text:
            'نظر متخصص (تست): از نظر تخصصی، گزینه اول شدنی است و '
            'نیاز به ابزار اضافه ندارد. '
            'موضوع: $topic',
      );
    }
    return CouncilCompletion(
      text: 'پاسخ تست عضو شورا: موضوع «$topic» بررسی شد و نظر موافق داده شد.',
    );
  }

  String _shortTopic(String input) {
    final String trimmed = input.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (trimmed.length <= 80) return trimmed;
    return '${trimmed.substring(0, 80)}…';
  }
}

/// انتخاب Provider فعال و تست اتصال.
///
/// - اگر `useMock` روشن باشد → همیشه MockProvider (فقط تست).
/// - در غیر این صورت کلید از `apiKeyReader` خوانده می‌شود
///   (در عمل: `CouncilKeyStore` روی SecureStorage)؛ اگر کلید
///   خالی/ثبت‌نشده باشد، `activeProvider()` خطای فارسی
///   «کلید ثبت نشده» می‌دهد و هیچ فراخوانی‌ای انجام نمی‌شود.
/// - `testConnection()` فقط وقتی true برمی‌گرداند که یک فراخوانی
///   واقعی با ۲۰۰ برگشته و متن غیرخالی داده باشد؛ هر خطایی → false.
///   هرگز true جعلی برنمی‌گرداند (در حالت Mock هم false است، چون
///   پاسخ Mock واقعی نیست).
/// - «حالت مستقیم ابری» (`GenericOpenAiCompatibleProvider`) فقط وقتی
///   فعال است که `useGenericDirect` صریح true باشد — پیش‌فرض false و
///   هرگز پنهانی فعال نمی‌شود. کلید آن از `genericApiKeyReader`
///   (در عمل: `CouncilKeyStore.readGenericKey`) و آدرس از
///   `genericBaseUrl` می‌آید؛ فهرست مدل‌ها در زمان اجرا از
///   `{baseUrl}/models` خوانده می‌شود.
class ProviderManager {
  static const List<String> availableModels = <String>[
    'muse-spark-1.3',
    'muse-wonder-1.0',
    'muse-ember-1.0',
  ];

  static const String defaultModel = 'muse-spark-1.3';

  final Future<String?> Function() apiKeyReader;
  final bool useMock;

  /// «حالت مستقیم ابری» — فقط با انتخاب صریح و قابل مشاهده کاربر.
  final Future<String?> Function()? genericApiKeyReader;
  final String? genericBaseUrl;
  final bool useGenericDirect;
  final int genericMaxRequestsPerMinute;

  ProviderManager({
    required this.apiKeyReader,
    bool useMock = false,
    this.genericApiKeyReader,
    this.genericBaseUrl,
    bool useGenericDirect = false,
    this.genericMaxRequestsPerMinute = 20,
  })  : useMock = useMock,
        useGenericDirect = useGenericDirect;

  Future<CouncilProvider> activeProvider() async {
    if (useMock) {
      return MockProvider();
    }
    final String? key = await apiKeyReader();
    if (key == null || key.trim().isEmpty) {
      throw const CouncilApiException('کلید ثبت نشده');
    }
    return MetaProvider(key.trim());
  }

  /// ارائه‌دهنده generic — فقط وقتی `useGenericDirect` صریح روشن باشد.
  /// در غیر این صورت خطای «حالت مستقیم ابری فعال نیست» می‌دهد و هیچ
  /// فراخوانی‌ای انجام نمی‌شود.
  Future<GenericOpenAiCompatibleProvider> activeGenericProvider() async {
    if (!useGenericDirect) {
      throw const CouncilApiException('حالت مستقیم ابری فعال نیست');
    }
    final String? baseUrl = genericBaseUrl;
    if (baseUrl == null || baseUrl.trim().isEmpty) {
      throw const CouncilApiException('آدرس سرویس ثبت نشده');
    }
    final Future<String?> Function()? reader = genericApiKeyReader;
    if (reader == null) {
      throw const CouncilApiException('کلید ثبت نشده');
    }
    final String? key = await reader();
    if (key == null || key.trim().isEmpty) {
      throw const CouncilApiException('کلید ثبت نشده');
    }
    return GenericOpenAiCompatibleProvider(
      baseUrl: baseUrl.trim(),
      apiKey: key.trim(),
      maxRequestsPerMinute: genericMaxRequestsPerMinute,
    );
  }

  /// فهرست مدل‌های سرویس generic — در زمان اجرا از `{baseUrl}/models`.
  Future<List<String>> fetchGenericModels() async {
    final GenericOpenAiCompatibleProvider provider =
        await activeGenericProvider();
    return provider.fetchModels();
  }

  /// تست اتصال generic: مدل‌ها خوانده می‌شوند و با اولین مدل (یا مدل
  /// داده‌شده) یک فراخوانی واقعی کوچک انجام می‌شود؛ فقط ۲۰۰ + متن
  /// غیرخالی → true. هر خطایی → false؛ هرگز true جعلی نیست.
  Future<bool> testGenericConnection({String? model}) async {
    try {
      final GenericOpenAiCompatibleProvider provider =
          await activeGenericProvider();
      final String targetModel;
      if (model != null && model.trim().isNotEmpty) {
        targetModel = model.trim();
      } else {
        final List<String> models = await provider.fetchModels();
        if (models.isEmpty) return false;
        targetModel = models.first;
      }
      final CouncilCompletion result = await provider.complete(
        model: targetModel,
        instructions:
            'تو یک دستیار تست اتصال هستی. فقط با یک جمله کوتاه فارسی جواب بده.',
        input: 'سلام',
        maxTokens: 128,
        timeout: const Duration(seconds: 30),
      );
      return result.text.trim().isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  Future<bool> testConnection() async {
    // حالت تست پاسخ واقعی نمی‌دهد؛ true جعلی ممنوع است.
    if (useMock) return false;
    try {
      final CouncilProvider provider = await activeProvider();
      final CouncilCompletion result = await provider.complete(
        model: defaultModel,
        instructions: 'تو یک دستیار تست اتصال هستی. فقط با یک جمله کوتاه فارسی جواب بده.',
        input: 'سلام',
        maxTokens: 128,
        timeout: const Duration(seconds: 30),
      );
      return result.text.trim().isNotEmpty;
    } catch (_) {
      return false;
    }
  }
}
