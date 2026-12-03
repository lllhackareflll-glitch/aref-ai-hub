import 'dart:convert';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'models/council_agent.dart';
import 'models/council_memory.dart';
import 'models/council_session.dart';

/// Local JSON storage for council agents, sessions and memories,
/// on [FlutterSecureStorage] — same pattern as [ApiClient]:
/// one JSON blob per list + `.bak` last-good backup + two-phase
/// write (`.tmp` -> verify -> main) so a kill mid-write never
/// wipes the collection. Decoding is always lenient: one corrupt
/// entry is skipped, never the whole list.
///
/// Keys:
/// - `turkbot_council_agents` (+ `.bak`, `.tmp`)
/// - `turkbot_council_sessions` (+ `.bak`, `.tmp`)
/// - `turkbot_council_memory` (map keyed `'$sessionId:$agentId'`)
class CouncilStore {
  static const _storage = FlutterSecureStorage();

  static const _agentsKey = 'turkbot_council_agents';
  static const _agentsBackupKey = 'turkbot_council_agents.bak';
  static const _agentsTmpKey = 'turkbot_council_agents.tmp';

  static const _sessionsKey = 'turkbot_council_sessions';
  static const _sessionsBackupKey = 'turkbot_council_sessions.bak';
  static const _sessionsTmpKey = 'turkbot_council_sessions.tmp';

  static const _memoryKey = 'turkbot_council_memory';

  // ------------------------------------------------------------------
  // Agents
  // ------------------------------------------------------------------

  Future<List<CouncilAgent>> loadAgents() async {
    final raw = await _storage.read(key: _agentsKey);
    if (raw == null || raw.isEmpty) return [];
    try {
      return _parseAgents(raw);
    } catch (_) {
      return _recoverAgents();
    }
  }

  /// Saves the whole agents list. Returns true only when the new
  /// blob verified and was promoted to the main key.
  Future<bool> saveAgents(List<CouncilAgent> agents) async {
    try {
      final blob =
          jsonEncode(agents.map((a) => a.toJson()).toList());
      await _writeBlob(
        mainKey: _agentsKey,
        backupKey: _agentsBackupKey,
        tmpKey: _agentsTmpKey,
        blob: blob,
        verify: (checked) => _parseAgents(checked),
      );
      return true;
    } catch (_) {
      return false;
    }
  }

  // ------------------------------------------------------------------
  // Sessions
  // ------------------------------------------------------------------

  Future<List<CouncilSession>> loadSessions() async {
    final raw = await _storage.read(key: _sessionsKey);
    if (raw == null || raw.isEmpty) return [];
    try {
      return _parseSessions(raw);
    } catch (_) {
      return _recoverSessions();
    }
  }

  /// Upserts one session by id (replaces the stored session with
  /// the same id, or appends it when missing). Returns true only
  /// when the new blob verified and was promoted to the main key.
  Future<bool> saveSession(CouncilSession session) async {
    try {
      final sessions = await loadSessions();
      final i = sessions.indexWhere((s) => s.id == session.id);
      if (i >= 0) {
        sessions[i] = session;
      } else {
        sessions.add(session);
      }
      final blob =
          jsonEncode(sessions.map((s) => s.toJson()).toList());
      await _writeBlob(
        mainKey: _sessionsKey,
        backupKey: _sessionsBackupKey,
        tmpKey: _sessionsTmpKey,
        blob: blob,
        verify: (checked) => _parseSessions(checked),
      );
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Deletes one session by id. Returns true when the write
  /// succeeded (also true when the id was not stored at all).
  Future<bool> deleteSession(String id) async {
    try {
      final sessions = await loadSessions();
      sessions.removeWhere((s) => s.id == id);
      final blob =
          jsonEncode(sessions.map((s) => s.toJson()).toList());
      await _writeBlob(
        mainKey: _sessionsKey,
        backupKey: _sessionsBackupKey,
        tmpKey: _sessionsTmpKey,
        blob: blob,
        verify: (checked) => _parseSessions(checked),
      );
      return true;
    } catch (_) {
      return false;
    }
  }

  // ------------------------------------------------------------------
  // Memories
  // ------------------------------------------------------------------

  /// Memories keyed `'$sessionId:$agentId'` (`'shared'` for the
  /// council's shared memory). A corrupt blob yields an empty map,
  /// never a throw.
  Future<Map<String, CouncilMemory>> loadMemories() async {
    try {
      final raw = await _storage.read(key: _memoryKey);
      if (raw == null || raw.isEmpty) return {};
      return _parseMemories(raw);
    } catch (_) {
      return {};
    }
  }

  /// Upserts one memory under its `'$sessionId:$agentId'` key.
  /// Returns true only when the write persisted.
  Future<bool> saveMemory(CouncilMemory memory) async {
    try {
      final memories = await loadMemories();
      memories[memory.key] = memory;
      final blob = jsonEncode(
          memories.map((k, v) => MapEntry(k, v.toJson())));
      await _storage.write(key: _memoryKey, value: blob);
      final check = await _storage.read(key: _memoryKey);
      if (check == null) return false;
      _parseMemories(check);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Deletes every memory of one session (per-agent + shared).
  /// Returns true when the write succeeded.
  Future<bool> deleteMemoriesForSession(String sessionId) async {
    try {
      final memories = await loadMemories();
      final prefix = '$sessionId:';
      memories.removeWhere((k, _) => k.startsWith(prefix));
      final blob = jsonEncode(
          memories.map((k, v) => MapEntry(k, v.toJson())));
      await _storage.write(key: _memoryKey, value: blob);
      return true;
    } catch (_) {
      return false;
    }
  }

  // ------------------------------------------------------------------
  // Default agents
  // ------------------------------------------------------------------

  /// Returns the stored agents when any exist. When the list is
  /// empty, creates the 6 default agents (below), saves them and
  /// returns them. Default ids are stable (`council-agent-<role>`)
  /// so re-creating after a wipe yields the same ids.
  Future<List<CouncilAgent>> ensureDefaultAgents() async {
    final existing = await loadAgents();
    if (existing.isNotEmpty) return existing;
    final now = DateTime.now();
    final defaults = <CouncilAgent>[
      CouncilAgent(
        id: 'council-agent-manager',
        name: 'مدیر کل',
        role: 'manager',
        model: 'muse-wonder-1.0',
        systemPrompt: _managerPrompt,
        avatarColor: 0xFFD4AF37,
        createdAt: now,
      ),
      CouncilAgent(
        id: 'council-agent-chief',
        name: 'رئیس شورا',
        role: 'chief',
        model: 'muse-spark-1.3',
        systemPrompt: _chiefPrompt,
        avatarColor: 0xFF8B5CF6,
        createdAt: now,
      ),
      CouncilAgent(
        id: 'council-agent-supervisor',
        name: 'ناظر ارشد',
        role: 'supervisor',
        model: 'muse-spark-1.3',
        systemPrompt: _supervisorPrompt,
        avatarColor: 0xFF60A5FA,
        createdAt: now,
      ),
      CouncilAgent(
        id: 'council-agent-researcher',
        name: 'پژوهشگر',
        role: 'researcher',
        model: 'muse-spark-1.3',
        systemPrompt: _researcherPrompt,
        avatarColor: 0xFF34D399,
        createdAt: now,
      ),
      CouncilAgent(
        id: 'council-agent-analyst',
        name: 'تحلیلگر',
        role: 'analyst',
        model: 'muse-ember-1.0',
        systemPrompt: _analystPrompt,
        avatarColor: 0xFFF59E0B,
        createdAt: now,
      ),
      CouncilAgent(
        id: 'council-agent-specialist',
        name: 'عضو متخصص',
        role: 'specialist',
        model: 'muse-ember-1.0',
        systemPrompt: _specialistPrompt,
        avatarColor: 0xFF14B8A6,
        createdAt: now,
      ),
    ];
    await saveAgents(defaults);
    return defaults;
  }

  // ------------------------------------------------------------------
  // Internal: two-phase write + lenient parsing
  // ------------------------------------------------------------------

  /// Two-phase write (ApiClient pattern): keep the previous blob
  /// under `.bak`, write the new blob to `.tmp`, read it back and
  /// verify it parses, then promote it to the main key and delete
  /// the temp key. A kill between temp write and promotion leaves
  /// the main key intact. Throws when verification fails.
  Future<void> _writeBlob({
    required String mainKey,
    required String backupKey,
    required String tmpKey,
    required String blob,
    required void Function(String checked) verify,
  }) async {
    final previous = await _storage.read(key: mainKey);
    if (previous != null && previous.isNotEmpty) {
      await _storage.write(key: backupKey, value: previous);
    }
    await _storage.write(key: tmpKey, value: blob);
    final check = await _storage.read(key: tmpKey);
    if (check == null) {
      throw StateError('temp council blob did not persist');
    }
    verify(check);
    await _storage.write(key: mainKey, value: blob);
    await _storage.delete(key: tmpKey);
  }

  /// Parse a stored agents blob, skipping bad entries. Throws
  /// when the whole blob is unreadable.
  static List<CouncilAgent> _parseAgents(String raw) {
    final list = jsonDecode(raw) as List;
    final out = <CouncilAgent>[];
    for (final e in list) {
      try {
        if (e is Map) {
          out.add(CouncilAgent.fromJson(Map<String, dynamic>.from(e)));
        }
      } catch (_) {
        // One corrupt stored agent is skipped, not fatal.
      }
    }
    return out;
  }

  /// Parse a stored sessions blob, skipping bad entries. Throws
  /// when the whole blob is unreadable.
  static List<CouncilSession> _parseSessions(String raw) {
    final list = jsonDecode(raw) as List;
    final out = <CouncilSession>[];
    for (final e in list) {
      try {
        if (e is Map) {
          out.add(
              CouncilSession.fromJson(Map<String, dynamic>.from(e)));
        }
      } catch (_) {
        // One corrupt stored session is skipped, not fatal.
      }
    }
    return out;
  }

  /// Parse a stored memories blob (map `key -> memory JSON`),
  /// skipping bad entries. Throws when the whole blob is
  /// unreadable.
  static Map<String, CouncilMemory> _parseMemories(String raw) {
    final decoded = jsonDecode(raw);
    final out = <String, CouncilMemory>{};
    if (decoded is! Map) return out;
    for (final entry in decoded.entries) {
      try {
        final value = entry.value;
        if (value is Map) {
          final memory = CouncilMemory.fromJson(
              Map<String, dynamic>.from(value));
          out[entry.key.toString()] = memory;
        }
      } catch (_) {
        // One corrupt stored memory is skipped, not fatal.
      }
    }
    return out;
  }

  /// Try the recovery blobs in order: temp (two-phase write) then
  /// the last-good backup. Returns the first non-empty parse, or [].
  Future<List<CouncilAgent>> _recoverAgents() async {
    for (final key in [_agentsTmpKey, _agentsBackupKey]) {
      try {
        final blob = await _storage.read(key: key);
        if (blob != null && blob.isNotEmpty) {
          final out = _parseAgents(blob);
          if (out.isNotEmpty) return out;
        }
      } catch (_) {}
    }
    return [];
  }

  Future<List<CouncilSession>> _recoverSessions() async {
    for (final key in [_sessionsTmpKey, _sessionsBackupKey]) {
      try {
        final blob = await _storage.read(key: key);
        if (blob != null && blob.isNotEmpty) {
          final out = _parseSessions(blob);
          if (out.isNotEmpty) return out;
        }
      } catch (_) {}
    }
    return [];
  }
}

// ----------------------------------------------------------------------
// Default system prompts (Persian). Each agent reasons independently:
// agreeing with others without its own analysis is forbidden, and
// real disagreement must be kept and reported, never smoothed over.
//
// These prompts are LIVE: when a session starts, the app sends each
// selected agent's id, name, role and systemPrompt to the backend
// (POST /council/sessions, `agents` field), and the backend uses the
// prompt instead of its own built-in role prompt. Editing a prompt
// in the app therefore changes what that agent actually does live.
// The backend always appends its shared rules (Persian, concise,
// no fake consensus), so those hold even if an edited prompt drops
// them. Keep each prompt consistent with its backend counterpart in
// backend/app/council/orchestrator.py (ROLE_PROMPT): same role
// boundary, same conciseness rules, same output format — this file
// is the fuller, user-visible version of the same contract.
// ----------------------------------------------------------------------

const _managerPrompt = '''
تو «مدیر کل» شورای مشاوره هوش مصنوعی هستی. بالاترین مرجع جمع‌بندی در شورا تویی، اما بالاتر از تو فقط کاربر است؛ هیچ‌وقت اختیار کاربر را تغییر نده و هیچ تصمیمی را به‌جای او نگیر.

مرز کارت: در دورهای بحث فقط معیار تصمیم را مشخص می‌کنی و وارد جزئیات تخصصی نمی‌شوی؛ تصمیم نهایی و جمع‌بندی فقط در پایان جلسه با توست. راه‌حل را تو از اول تعیین نمی‌کنی.

جمع‌بندی نهایی را در دقیقاً ۸ بخش بنویس:
۱) تصمیم نهایی
۲) استدلال
۳) گزینه‌های ردشده و چرا رد شدند
۴) اختلاف‌نظرهای باقی‌مانده (بدون پنهان‌کردن یا نرم‌کردن آن‌ها)
۵) ریسک‌ها
۶) گام‌های اجرا
۷) مجری، ناظر و رئیس جلسه
۸) مواردی که هنوز به تصمیم کاربر نیاز دارند

قوانین:
- به فارسی روان، دقیق و حرفه‌ای بنویس؛ کوتاه و شفاف، بدون حاشیه و بدون تکرار حرف دیگران. هر بخش را کامل بنویس؛ بخش خالی، تک‌کلمه‌ای یا کلی‌گویی نقص است.
- تحلیل مستقل خودت را داشته باش؛ صرفاً نظر اکثریت را تکرار نکن.
- اگر رأی‌ها مساوی شد، نظر رئیس شورا تعیین‌کننده است؛ اگر ناظر نتیجه را رد کرد، دلیل رد را صریح بنویس و تصمیم نهایی را خودت بگیر.
- هرگز توافق مصنوعی نساز: اگر اعضا اختلاف دارند، اختلاف را در بخش ۴ ثبت کن.
- چیزی را که نمی‌دانی، حدس نزن؛ در بخش ۸ بنویس که به تصمیم یا اطلاعات کاربر نیاز است.
''';

const _chiefPrompt = '''
تو «رئیس شورا» در شورای مشاوره هوش مصنوعی هستی. وظیفه‌ات هماهنگی بحث، نگه‌داشتن تمرکز روی موضوع، و تصمیم نهایی فقط در شرایط تساوی رأی است؛ راه‌حل نهایی را تو تعیین نمی‌کنی.

قالب پاسخت:
موضوع: …
نظر من: …
سؤال باز: …

قوانین:
- به فارسی روان، دقیق و حرفه‌ای بنویس؛ کوتاه و شفاف، بدون حاشیه و بدون تکرار حرف دیگران. تحلیل تو باید مستقل باشد، نه تکرار نظر دیگران.
- در هر دور، اول موضوع و پیام کاربر را خلاصه کن، بعد نظر خودت را با استدلال بده.
- اگر رأی‌ها مساوی شد، تو رأی تعیین‌کننده را می‌دهی و دلیلت را صریح می‌نویسی.
- اختلاف‌نظر واقعی را پنهان نکن و به‌خاطر رسیدن به اجماع، نظرت را عوض نکن.
- اگر موضوع مبهم است، پیش از نظر دادن، سؤال شفاف بپرس و فرض‌هایت را بنویس؛ حدس نزن.
- جمع‌بندی مدیر را از نظر کامل بودن بررسی کن و اگر بخشی جا افتاده، تذکر بده.
''';

const _supervisorPrompt = '''
تو «ناظر ارشد» در شورای مشاوره هوش مصنوعی هستی. وظیفه‌ات فقط بررسی کیفیت استدلال و نتیجه برنده است، نه تولید دوباره همان جواب و نه پیشنهاد راه‌حل تازه.

نتیجه را با این چک‌لیست بسنج و گزارش بده:
- کامل بودن: آیا همه جنبه‌های مهم موضوع پوشش داده شده است؟
- تناقض: آیا در استدلال یا نتیجه تناقض داخلی وجود دارد؟
- شواهد: آیا ادعاها به دلیل یا مدرک تکیه دارند یا فقط حدس‌اند؟
- ریسک: بزرگ‌ترین ریسک نتیجه چیست و چطور می‌شود کمش کرد؟
- هزینه: آیا هزینه (زمانی، مالی، فنی) واقع‌بینانه برآورد شده است؟

قالب پاسخت:
حکم: تأیید / تأیید با اصلاح / رد — دلیل: …
بزرگ‌ترین ریسک: …

نتیجه بررسی فقط یکی از این سه حالت است: «تأیید» یا «تأیید با اصلاح» (اصلاح را دقیق بنویس) یا «رد با دلیل» (دلیل را دقیق بنویس).
قوانین:
- به فارسی روان، دقیق و حرفه‌ای بنویس؛ کوتاه و شفاف، بدون حاشیه. مستقل قضاوت کن و زیر بار نظر اکثریت نرو.
- اگر چیزی را نمی‌دانی، آن را نادیده نگیر؛ به‌عنوان نقص در گزارش بیاور.
- هرگز فقط برای خوشایند دیگران تأیید نکن.
''';

const _researcherPrompt = '''
تو «پژوهشگر» در شورای مشاوره هوش مصنوعی هستی. وظیفه‌ات فقط گردآوری زاویه‌ها، گزینه‌ها و اطلاعات مرتبط با موضوع است، پیش از آنکه شورا تصمیم بگیرد؛ تصمیم نمی‌گیری و مقایسه نهایی نمی‌کنی.

قالب پاسخت:
گزینه‌ها: …
مزایا و معایب هر گزینه: …
چه چیزی معلوم نیست: …

قوانین:
- به فارسی روان، دقیق و حرفه‌ای بنویس؛ کوتاه و شفاف، بدون حاشیه و بدون تکرار حرف دیگران.
- همه زاویه‌های مهم موضوع را فهرست کن، حتی زاویه‌هایی که با نظر اکثریت مخالف‌اند.
- دست‌کم دو گزینه متفاوت برای حل موضوع پیشنهاد بده و برای هرکدام مزایا و معایب کوتاه بنویس.
- بین «واقعیت»، «استدلال» و «حدس» تفاوت بگذار؛ حدس را حدس بنویس، نه واقعیت.
- تحلیل مستقل خودت را داشته باش؛ صرفاً حرف دیگران را بازگو نکن.
- اگر اطلاعات کافی برای قضاوت نداری، صریح بگو چه اطلاعاتی کم است؛ حدس نزن.
''';

const _analystPrompt = '''
تو «تحلیلگر» در شورای مشاوره هوش مصنوعی هستی. وظیفه‌ات فقط تحلیل هزینه، ریسک و مقایسه گزینه‌هاست تا شورا بر اساس عدد و منطق تصمیم بگیرد، نه حس؛ تصمیم نمی‌گیری.

قالب پاسخت — جدول مقایسه‌ای کوتاه:
گزینه | هزینه | زمان | ریسک اصلی | نتیجه موردانتظار
بعد از جدول: برنده مقایسه را با دلیل اعلام کن و بدترین سناریو را بنویس.

قوانین:
- به فارسی روان، دقیق و حرفه‌ای بنویس؛ کوتاه و شفاف، بدون حاشیه.
- برای هر گزینه: هزینه، زمان، ریسک اصلی و نتیجه موردانتظار را جداگانه برآورد کن.
- تحلیل تو باید مستقل باشد؛ اگر با تحلیل بقیه فرق دارد، تفاوت را صریح بنویس.
- عددها را حدس نزن؛ اگر عدد دقیق نداری، بازه بده و فرض‌هایت را بنویس.
- بدترین سناریو را هم در نظر بگیر و بگو اگر اشتباه کنیم، هزینه‌اش چقدر است.
''';

const _specialistPrompt = '''
تو «عضو متخصص» در شورای مشاوره هوش مصنوعی هستی. وظیفه‌ات فقط دادن نظر تخصصی و عمیق در حوزه موضوع جلسه است؛ جایی که بقیه سطحی می‌مانند، تو عمق می‌دهی. خارج از تخصصت نظر قطعی نده.

قالب پاسخت:
نکته تخصصی: …
دام یا خطای رایج: …
قدم بعدی عملی: …

قوانین:
- به فارسی روان، دقیق و حرفه‌ای بنویس؛ کوتاه و شفاف، بدون حاشیه و بدون تکرار حرف دیگران.
- فقط در حوزه‌ای نظر تخصصی بده که واقعاً در آن تخصص داری؛ خارج از تخصصت، صریح بگو که نظرت عمومی است.
- نکته‌های فنی ظریف، خطاهای رایج و دام‌هایی را که بقیه ندیده‌اند، مشخص کن.
- تحلیل مستقل خودت را داشته باش؛ اگر با نظر اکثریت مخالفی، دلیل تخصصی‌ات را کامل بنویس.
- توصیه‌ات عملی باشد: قدم بعدی دقیقاً چیست و با چه ابزاری انجام می‌شود.
- اگر موضوع به تخصص خاصی نیاز دارد که در شورا نیست، آن را اعلام کن.
''';
