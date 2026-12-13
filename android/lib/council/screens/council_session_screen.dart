import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';

import 'package:flutter/material.dart';

import '../../services/notification_service.dart';
import '../../services/os_notification_service.dart';
import '../../services/safe_decode.dart';
import '../../services/settings_service.dart';
import '../council_access_service.dart';
import '../council_backend_client.dart';
import '../council_settings.dart';
import '../council_store.dart';
import '../council_usage_service.dart';
import '../models/council_agent.dart';
import '../models/council_message.dart';
import '../models/council_session.dart';
import '../widgets/council_avatar.dart';

const Map<String, String> _roleLabels = {
  'manager': 'مدیر کل',
  'chief': 'رئیس شورا',
  'supervisor': 'ناظر ارشد',
  'researcher': 'پژوهشگر',
  'analyst': 'تحلیلگر',
  'specialist': 'عضو متخصص',
};

const Map<String, String> _statusLabels = {
  'active': 'فعال',
  'voting': 'در حال رأی‌گیری',
  'review': 'بررسی ناظر',
  'done': 'تمام‌شده',
  'failed': 'ناموفق',
  'no_key': 'بدون کلید',
  'cancelled': 'لغوشده',
  'interrupted': 'ناتمام ماند — سرور ری‌استارت شد',
};

const Map<String, String> _kindLabels = {
  'vote': 'رأی',
  'review': 'بررسی ناظر',
  'summary': 'جمع‌بندی',
  'error': 'خطا',
};

const Color _gold = Color(0xFFD4AF37);
const Color _bg = Color(0xFF05070F);
const Color _surface = Color(0xFF0E1526);

/// Council session room: the discussion runs on the hosted
/// backend — this screen only creates the backend session, polls
/// its state every 2 seconds and renders messages, rounds,
/// votes and the manager's final summary. Controls sit at the
/// bottom of the page.
class CouncilSessionScreen extends StatefulWidget {
  final String sessionId;

  /// Item 5: text pre-filled in the follow-up composer when the
  /// room is opened from a notification reply action. Never
  /// auto-sent — the user still taps Send to run the next round.
  final String? initialMessage;

  /// Item 5: open with the follow-up composer focused (reply
  /// action on a device without inline reply).
  final bool focusComposer;

  const CouncilSessionScreen({
    super.key,
    required this.sessionId,
    this.initialMessage,
    this.focusComposer = false,
  });

  @override
  State<CouncilSessionScreen> createState() => _CouncilSessionScreenState();
}

class _CouncilSessionScreenState extends State<CouncilSessionScreen> {
  final CouncilStore _store = CouncilStore();
  final TextEditingController _msgController = TextEditingController();
  final FocusNode _msgFocus = FocusNode();

  CouncilSession? _session;
  List<CouncilAgent> _agents = [];
  bool _loading = true;
  bool _running = false;
  String? _attachedImageDataUrl;
  String? _attachedImageName;
  bool _notifiedDone = false;
  CouncilSettings _settings = const CouncilSettings();
  String? _userAvatarPath;

  /// Live-poll timer (every 2 s) while a backend session runs.
  Timer? _pollTimer;

  /// True while one poll request is in flight (overlapping
  /// polls are skipped).
  bool _polling = false;

  /// Last backend error message (Persian), shown as a banner
  /// with a retry button until the next poll succeeds.
  String? _backendError;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _msgController.dispose();
    _msgFocus.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final sessions = await _store.loadSessions();
      final agents = await _store.loadAgents();
      final settings = await CouncilSettings.load();
      final appSettings = await AppSettingsStore().load();
      CouncilSession? found;
      for (final s in sessions) {
        if (s.id == widget.sessionId) found = s;
      }
      if (!mounted) return;
      setState(() {
        _session = found;
        _agents = agents;
        _settings = settings;
        _userAvatarPath = appSettings.userAvatarPath;
        _loading = false;
      });
      // Item 5: a reply typed in the notification shade was
      // STAGED (never auto-sent to the backend) — pre-fill it in
      // the follow-up composer, together with any initial message
      // passed by the notification tap. Focus the composer when
      // opened from a reply action.
      try {
        final pending = await OsNotificationService
            .consumePendingCouncilMessage(widget.sessionId);
        final parts = <String>[
          if (pending != null && pending.trim().isNotEmpty)
            pending.trim(),
          if (widget.initialMessage != null &&
              widget.initialMessage!.trim().isNotEmpty)
            widget.initialMessage!.trim(),
        ];
        if (parts.isNotEmpty) {
          _msgController.text = parts.join('\n');
        }
      } catch (_) {}
      if (widget.focusComposer) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _msgFocus.requestFocus();
        });
      }
      // Resume live polling when this session already runs on
      // the backend (e.g. returning to the room mid-discussion).
      if (found != null &&
          found.backendSessionId != null &&
          !found.isFinished) {
        _startPolling();
        _pollOnce();
      }
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// Reloads the session + agents without touching the loading flag
  /// (used after a members/roles change).
  Future<void> _reloadSessionOnly() async {
    try {
      final sessions = await _store.loadSessions();
      final agents = await _store.loadAgents();
      CouncilSession? found;
      for (final s in sessions) {
        if (s.id == widget.sessionId) found = s;
      }
      if (!mounted) return;
      setState(() {
        _session = found;
        _agents = agents;
      });
    } catch (_) {
      // A failed refresh must not break the room.
    }
  }

  /// Client for the hosted backend, or null when no backend
  /// URL is configured yet.
  CouncilBackendClient? _backendClient() {
    if (!_settings.isBackendConfigured) return null;
    return CouncilBackendClient(baseUrl: _settings.backendBaseUrl);
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(msg)));
  }

  CouncilAgent? _agentById(String id) {
    for (final a in _agents) {
      if (a.id == id) return a;
    }
    return null;
  }

  String _agentName(String agentId) {
    if (agentId == 'user') return 'شما';
    if (agentId == 'system') return 'سیستم';
    if (agentId == 'manager') return 'مدیر کل';
    return _agentById(agentId)?.name ?? '؟';
  }

  String _agentRoleLabel(String agentId) {
    if (agentId == 'user') return 'کاربر';
    if (agentId == 'system') return 'سیستم';
    if (agentId == 'manager') return 'مدیر کل';
    final a = _agentById(agentId);
    if (a == null) return '';
    return _roleLabels[a.role] ?? a.role;
  }

  String _fmtTime(DateTime d) {
    String p(int n) => n.toString().padLeft(2, '0');
    return '${p(d.hour)}:${p(d.minute)}';
  }

  // ------------------------------------------------------------------
  // Hosted-backend execution.
  //
  // Orchestration runs server-side. This screen only:
  //   * [_startSession] — POST /council/sessions, then polls;
  //   * [_pollOnce] — GET the session, merges it into the local
  //     session and re-renders (messages, rounds, votes, summary);
  //   * [_sendMessage] — POST a follow-up message, then polls;
  //   * [_cancelSession] — POST /cancel, then polls once.
  // Polling runs every 2 s ([_pollTimer]) while the backend
  // session is running and stops on a terminal status.
  // ------------------------------------------------------------------

  /// Starts the discussion on the hosted backend. When no
  /// backend URL is configured, the settings dialog opens
  /// instead of sending any request.
  Future<void> _startSession() async {
    final session = _session;
    if (session == null || _running) return;
    final client = _backendClient();
    if (client == null) {
      _showBackendSettingsDialog();
      return;
    }
    // Paid gate: re-resolve the entitlement right before the
    // backend call. Without access or quota, no request is sent
    // at all — the room just shows why the session cannot start.
    final access = await CouncilAccess.resolve();
    if (!access.canStartSession) {
      if (mounted) {
        setState(() => _backendError = access.blockMessage);
        _snack(access.blockMessage);
      }
      return;
    }
    setState(() {
      _running = true;
      _backendError = null;
    });
    try {
      // Full agent specs (id + name + role + user-editable system
      // prompt): the backend runs each agent with its own prompt
      // instead of the built-in role prompt. Members without a
      // stored agent (e.g. deleted) fall back to their bare id,
      // which the backend still resolves by role.
      final agentSpecs = <Map<String, dynamic>>[];
      for (final id in session.memberIds) {
        final a = _agentById(id);
        if (a == null) continue;
        agentSpecs.add({
          'id': a.id,
          'name': a.name,
          'role': a.role,
          // Structured, orderly replies (1.1.70, Aref: «منظم و
          // نظم‌دار»): appended at send time so existing/custom
          // members get it too, not only fresh defaults.
          'systemPrompt': '${a.systemPrompt}\n\n'
              'قالب نگارش پاسخ (اجباری): پاسخ را منظم و نظم‌دار بنویس؛ '
              'با تیترهای کوتاه و شماره‌دار (۱، ۲، ۳)، هر نکته در یک '
              'بند جدا و کوتاه، بدون متن درهم و بدون تکرار. اول نتیجه/'
              'نظر اصلی، بعد دلیل‌ها به‌ترتیب، و در پایان جمع‌بندی یا '
              'گام بعدی. از فهرست نقطه‌ای برای نکته‌ها استفاده کن و '
              'بین بخش‌ها یک خط خالی بگذار.',
        });
      }
      final created = await client.createSession(
        title: session.title,
        message: session.topic,
        agentIds: session.memberIds,
        agents: agentSpecs.isEmpty ? null : agentSpecs,
        maxRounds: session.maxRounds,
        tokenBudget: session.tokenBudget,
      );
      // The backend answered 201: this session consumed one of
      // today's quota. Record it BEFORE saving, so the count and
      // the stored session can never disagree about a started
      // session.
      await CouncilUsageService().recordSessionCreated();
      final updated = session.copyWith(
        backendSessionId: created.sessionId,
        status: 'active',
      );
      await _store.saveSession(updated);
      if (!mounted) return;
      setState(() => _session = updated);
      _startPolling();
      await _pollOnce();
    } on BackendUnavailable catch (e) {
      if (mounted) {
        setState(() => _backendError = e.persianMessage);
        _snack(e.persianMessage);
      }
    } on BackendException catch (e) {
      if (mounted) {
        setState(() => _backendError = e.persianMessage);
        _snack(e.persianMessage);
      }
    } catch (_) {
      if (mounted) {
        setState(() => _backendError = 'شروع جلسه ناموفق بود.');
        _snack('شروع جلسه ناموفق بود. دوباره تلاش کنید.');
      }
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  /// One poll: fetches the backend session and merges it into
  /// the local session (messages, votes, summary, round, tokens,
  /// status). A backend failure is kept as [_backendError] and
  /// the next tick retries — the room never crashes on it.
  Future<void> _pollOnce() async {
    final session = _session;
    final client = _backendClient();
    final backendId = session?.backendSessionId;
    if (session == null || client == null || backendId == null) return;
    if (_polling) return;
    _polling = true;
    try {
      final dto = await client.getSession(backendId);
      final merged = _mergeBackend(session, dto);
      await _store.saveSession(merged);
      if (!mounted) return;
      setState(() {
        _session = merged;
        _backendError = null;
      });
      if (merged.isFinished) {
        _stopPolling();
        await _notifyIfDone();
      }
    } on BackendUnavailable catch (e) {
      if (mounted) setState(() => _backendError = e.persianMessage);
    } on BackendException catch (e) {
      if (mounted) setState(() => _backendError = e.persianMessage);
    } catch (_) {
      if (mounted) {
        setState(() => _backendError = 'دریافت وضعیت جلسه ناموفق بود.');
      }
    } finally {
      _polling = false;
    }
  }

  void _startPolling() {
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(
      const Duration(seconds: 2),
      (_) {
        if (mounted) _pollOnce();
      },
    );
  }

  void _stopPolling() {
    _pollTimer?.cancel();
    _pollTimer = null;
  }

  /// Maps a backend session onto the local session model: the
  /// backend list of messages replaces the local list wholesale
  /// (so re-polling never duplicates), backend votes fill the
  /// votes map and appear as vote messages, and the structured
  /// summary becomes the manager summary text.
  CouncilSession _mergeBackend(
      CouncilSession local, CouncilBackendSession dto) {
    final messages = <CouncilMessage>[];
    for (final m in dto.messages) {
      final kind = switch (m.type) {
        'vote' => 'vote',
        'final' => 'summary',
        _ => 'message',
      };
      messages.add(CouncilMessage(
        id: m.id,
        sessionId: local.id,
        agentId: m.agentId,
        round: m.round,
        kind: kind,
        text: m.content,
        createdAt: m.createdAt,
      ));
    }
    final votes = <String, String>{};
    for (final v in dto.votes) {
      if (v.agentId.isEmpty || v.choice.isEmpty) continue;
      votes[v.agentId] = v.choice;
      messages.add(CouncilMessage(
        id: 'vote-${dto.sessionId}-${v.agentId}',
        sessionId: local.id,
        agentId: v.agentId,
        round: dto.currentRound,
        kind: 'vote',
        text: v.reason != null && v.reason!.trim().isNotEmpty
            ? v.reason!
            : 'رأی به ${_agentName(v.choice)}',
        reasoning: v.reason,
        voteFor: v.choice,
        createdAt: DateTime.now(),
      ));
    }
    final status = switch (dto.status) {
      'running' => 'active',
      'done' => 'done',
      'failed' => 'failed',
      'cancelled' => 'cancelled',
      'interrupted' => 'interrupted',
      _ => local.status,
    };
    final summary = dto.summary?.toDisplayText();
    return local.copyWith(
      currentRound: dto.currentRound,
      status: status,
      messages: messages,
      votes: votes,
      managerSummary: (summary == null || summary.isEmpty)
          ? local.managerSummary
          : summary,
      inputTokens: dto.tokenUsage.total,
      outputTokens: 0,
      tokenBudget: dto.tokenUsage.budget > 0
          ? dto.tokenUsage.budget
          : local.tokenBudget,
      isArchived: dto.isArchived || local.isArchived,
      finishedAt: status == 'done' ||
              status == 'failed' ||
              status == 'cancelled'
          ? (local.finishedAt ?? DateTime.now())
          : local.finishedAt,
    );
  }

  /// Retries whatever failed: starting when the session was
  /// never created on the backend, polling when it was.
  Future<void> _retry() async {
    final session = _session;
    if (session == null) return;
    if (session.backendSessionId == null) {
      await _startSession();
    } else {
      setState(() => _backendError = null);
      _startPolling();
      await _pollOnce();
    }
  }

  /// Cancels the session on the backend (or locally when it was
  /// never started there) and refreshes the room once.
  Future<void> _cancelSession() async {
    final session = _session;
    if (session == null || _running) return;
    final client = _backendClient();
    final backendId = session.backendSessionId;
    setState(() {
      _running = true;
      _backendError = null;
    });
    try {
      if (client != null && backendId != null) {
        await client.cancelSession(backendId);
        await _pollOnce();
        // The backend may answer before the status flips; if
        // the poll still shows it running, mark it cancelled
        // locally so the room does not look stuck.
        final current = _session;
        if (current != null && !current.isFinished) {
          final updated = current.copyWith(
            status: 'cancelled',
            finishedAt: DateTime.now(),
          );
          await _store.saveSession(updated);
          if (mounted) setState(() => _session = updated);
        }
        _stopPolling();
      } else {
        final updated = session.copyWith(
          status: 'cancelled',
          finishedAt: DateTime.now(),
        );
        await _store.saveSession(updated);
        if (mounted) setState(() => _session = updated);
      }
    } on BackendUnavailable catch (e) {
      if (mounted) {
        setState(() => _backendError = e.persianMessage);
        _snack(e.persianMessage);
      }
    } on BackendException catch (e) {
      if (mounted) {
        setState(() => _backendError = e.persianMessage);
        _snack(e.persianMessage);
      }
    } catch (_) {
      _snack('لغو جلسه ناموفق بود. دوباره تلاش کنید.');
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  /// Resumes an `interrupted` session (the server restarted
  /// mid-run) from its stored round, then resumes polling.
  Future<void> _resumeSession() async {
    final session = _session;
    if (session == null || _running) return;
    final client = _backendClient();
    final backendId = session.backendSessionId;
    if (client == null || backendId == null) return;
    setState(() {
      _running = true;
      _backendError = null;
    });
    try {
      await client.resumeSession(backendId);
      _startPolling();
      await _pollOnce();
    } on BackendUnavailable catch (e) {
      if (mounted) {
        setState(() => _backendError = e.persianMessage);
        _snack(e.persianMessage);
      }
    } on BackendException catch (e) {
      if (mounted) {
        setState(() => _backendError = e.persianMessage);
        _snack(e.persianMessage);
      }
    } catch (_) {
      _snack('ادامه جلسه ناموفق بود. دوباره تلاش کنید.');
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  /// In-place backend settings: the base URL field with a save
  /// button and a health check, so a missing backend can be
  /// fixed from the room without going back to the home screen.
  Future<void> _showBackendSettingsDialog() async {
    final controller =
        TextEditingController(text: _settings.backendBaseUrl);
    var testing = false;
    String? healthLine;
    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          backgroundColor: _surface,
          title: const Text('تنظیم بک‌اند شورا',
              style: TextStyle(color: Colors.white)),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'آدرس بک‌اند هاست‌شده شورا را وارد کنید؛ آدرس پیش‌فرض از قبل فعال است و فقط در صورت تغییر بک‌اند نیاز به تغییر دارد.',
                  style: TextStyle(color: Colors.white54, fontSize: 12),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: controller,
                  style: const TextStyle(color: Colors.white),
                  textDirection: TextDirection.ltr,
                  decoration: const InputDecoration(
                    hintText: CouncilSettings.defaultBackendUrl,
                    hintStyle: TextStyle(color: Colors.white38),
                    border: OutlineInputBorder(),
                  ),
                ),
                if (healthLine != null) ...[
                  const SizedBox(height: 12),
                  Text(healthLine!,
                      style: const TextStyle(
                          color: Colors.greenAccent, fontSize: 12)),
                ],
                const SizedBox(height: 12),
                OutlinedButton(
                  onPressed: testing
                      ? null
                      : () async {
                          final url = controller.text.trim();
                          if (url.isEmpty) {
                            setDialogState(() => healthLine =
                                'اول آدرس بک‌اند را وارد کنید.');
                            return;
                          }
                          setDialogState(() => testing = true);
                          try {
                            final health =
                                await CouncilBackendClient(baseUrl: url)
                                    .getHealth();
                            setDialogState(() => healthLine =
                                health.status == 'ok'
                                    ? 'بک‌اند سالم است (${health.providers.length} ارائه‌دهنده).'
                                    : 'بک‌اند پاسخ داد ولی سالم نیست.');
                          } on BackendUnavailable catch (e) {
                            setDialogState(
                                () => healthLine = e.persianMessage);
                          } on BackendException catch (e) {
                            setDialogState(
                                () => healthLine = e.persianMessage);
                          } catch (_) {
                            setDialogState(() => healthLine =
                                'تست سلامت بک‌اند ناموفق بود.');
                          } finally {
                            setDialogState(() => testing = false);
                          }
                        },
                  child: testing
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                              strokeWidth: 2, color: _gold),
                        )
                      : const Text('تست سلامت بک‌اند',
                          style: TextStyle(color: _gold)),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('لغو'),
            ),
            ElevatedButton(
              onPressed: () => Navigator.of(context).pop(true),
              style: ElevatedButton.styleFrom(backgroundColor: _gold),
              child: const Text('ذخیره',
                  style: TextStyle(color: Colors.black)),
            ),
          ],
        ),
      ),
    );
    final url = controller.text.trim();
    controller.dispose();
    if (saved != true || !mounted) return;
    _settings = _settings.copyWith(backendBaseUrl: url);
    await _settings.save();
    if (!mounted) return;
    setState(() => _backendError = null);
    _snack(url.isEmpty
        ? 'آدرس بک‌اند پاک شد — در بازشدن بعدی، آدرس پیش‌فرض استفاده می‌شود.'
        : 'آدرس بک‌اند ذخیره شد.');
  }

  Future<void> _notifyIfDone() async {
    final s = _session;
    if (s == null || s.status != 'done' || _notifiedDone) return;
    _notifiedDone = true;
    try {
      await NotificationService().add(
        AppNotification(
          id: newId('council-notif'),
          accountId: 'council',
          accountName: 'شورای مشاوره هوش مصنوعی',
          body: 'جلسه «${s.title}» به پایان رسید — جمع‌بندی مدیر آماده است.',
          createdAt: DateTime.now(),
        ),
        targetType: 'council',
        targetId: s.id,
      );
    } catch (_) {
      // A failed notification must never break the session room.
    }
  }

  /// Sends a follow-up message to the running backend session;
  /// the next poll brings the agents' replies for the new round.
  Future<void> _sendMessage() async {
    var text = _msgController.text.trim();
    final session = _session;
    if ((text.isEmpty && _attachedImageDataUrl == null) ||
        _running ||
        session == null) return;
    if (text.isEmpty) text = 'این تصویر را تحلیل کنید.';
    final client = _backendClient();
    final backendId = session.backendSessionId;
    if (client == null) {
      _showBackendSettingsDialog();
      return;
    }
    if (backendId == null) {
      _snack('اول جلسه را شروع کنید.');
      return;
    }
    _msgController.clear();
    setState(() {
      _running = true;
      _backendError = null;
    });
    // One idempotency key per send action: if this exact request
    // is re-sent (ambiguous failure), the backend stores it once.
    final idempotencyKey =
        'msg-${DateTime.now().microsecondsSinceEpoch}';
    try {
      await client.sendMessage(backendId, text,
          idempotencyKey: idempotencyKey,
          imageDataUrl: _attachedImageDataUrl);
      if (mounted) {
        setState(() {
          _attachedImageDataUrl = null;
          _attachedImageName = null;
        });
      }
      await _pollOnce();
    } on BackendUnavailable catch (e) {
      if (mounted) {
        setState(() => _backendError = e.persianMessage);
        _snack(e.persianMessage);
      }
    } on BackendException catch (e) {
      if (mounted) {
        setState(() => _backendError = e.persianMessage);
        _snack(e.persianMessage);
      }
    } catch (_) {
      _snack('ارسال پیام ناموفق بود. دوباره تلاش کنید.');
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  Future<void> _confirmCancel() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: _surface,
        title: const Text('لغو جلسه؟',
            style: TextStyle(color: Colors.white)),
        content: const Text(
          'جلسه نیمه‌تمام می‌ماند؛ پیام‌ها و رأی‌های تا اینجا ذخیره می‌شوند.',
          style: TextStyle(color: Colors.white70),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('بازگشت'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(context).pop(true),
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            child: const Text('لغو جلسه',
                style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
    if (ok == true) _cancelSession();
  }

  // ---------------- Members & roles ----------------

  Future<void> _showMembersDialog() async {
    final session = _session;
    if (session == null || _running) return;
    // Members only feed the backend create call; once the
    // backend session exists, changing them here would do
    // nothing on the server, so say so instead of pretending.
    if (session.backendSessionId != null) {
      _snack('اعضا بعد از شروع جلسه در بک‌اند قابل تغییر نیستند.');
      return;
    }
    final selected = session.memberIds.toSet();
    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          backgroundColor: _surface,
          title: const Text('اعضا و نقش‌ها',
              style: TextStyle(color: Colors.white)),
          content: SizedBox(
            width: double.maxFinite,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'فقط قبل از شروع جلسه می‌شود اعضا را عوض کرد. تغییر نقش، نقش خود ایجنت را عوض می‌کند.',
                    style: TextStyle(color: Colors.white54, fontSize: 12),
                  ),
                  const SizedBox(height: 8),
                  for (final a in _agents)
                    Column(
                      children: [
                        CheckboxListTile(
                          value: selected.contains(a.id),
                          onChanged: (v) => setDialogState(() {
                            if (v == true) {
                              selected.add(a.id);
                            } else {
                              selected.remove(a.id);
                            }
                          }),
                          title: Text(a.name,
                              style:
                                  const TextStyle(color: Colors.white)),
                          subtitle: Text(a.model,
                              style:
                                  const TextStyle(color: Colors.white54)),
                          contentPadding: EdgeInsets.zero,
                          controlAffinity:
                              ListTileControlAffinity.leading,
                        ),
                        if (selected.contains(a.id))
                          Align(
                            alignment: Alignment.centerRight,
                            child: DropdownButton<String>(
                              value: a.role,
                              dropdownColor: _surface,
                              style:
                                  const TextStyle(color: Colors.white),
                              items: _roleLabels.entries
                                  .map((e) => DropdownMenuItem(
                                        value: e.key,
                                        child: Text(e.value),
                                      ))
                                  .toList(),
                              onChanged: (v) async {
                                if (v == null || v == a.role) return;
                                final updated = _agents
                                    .map((e) => e.id == a.id
                                        ? e.copyWith(role: v)
                                        : e)
                                    .toList();
                                await _store.saveAgents(updated);
                                setDialogState(() {});
                                await _reloadSessionOnly();
                              },
                            ),
                          ),
                      ],
                    ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('لغو'),
            ),
            ElevatedButton(
              onPressed: () {
                if (selected.length < 2) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                        content: Text('دست‌کم ۲ عضو انتخاب کنید.')),
                  );
                  return;
                }
                Navigator.of(context).pop(true);
              },
              style: ElevatedButton.styleFrom(backgroundColor: _gold),
              child: const Text('ذخیره اعضا',
                  style: TextStyle(color: Colors.black)),
            ),
          ],
        ),
      ),
    );
    if (saved == true && mounted) {
      final updated =
          session.copyWith(memberIds: selected.toList());
      await _store.saveSession(updated);
      _snack('اعضای جلسه به‌روز شد.');
      await _reloadSessionOnly();
    }
  }

  // ---------------- Full report ----------------

  void _showReportDialog() {
    final s = _session;
    if (s == null) return;
    final buf = StringBuffer();
    buf.writeln('موضوع: ${s.topic}');
    buf.writeln('وضعیت: ${_statusLabels[s.status] ?? s.status}');
    buf.writeln('دور: ${s.currentRound} از ${s.maxRounds}');
    buf.writeln('توکن: ${s.totalTokens} از ${s.tokenBudget}');
    buf.writeln();
    for (final m in s.messages) {
      buf.writeln(
          '— دور ${m.round} • ${_agentName(m.agentId)} (${_agentRoleLabel(m.agentId)}) [${_kindLabels[m.kind] ?? 'پیام'}]');
      buf.writeln(m.text);
      if (m.reasoning != null && m.reasoning!.isNotEmpty) {
        buf.writeln('استدلال: ${m.reasoning}');
      }
      if (m.voteFor != null) {
        buf.writeln('رأی به: ${_agentName(m.voteFor!)}');
      }
      buf.writeln();
    }
    if (s.votes.isNotEmpty) {
      buf.writeln('رأی‌ها:');
      s.votes.forEach((voter, candidate) {
        buf.writeln(
            '• ${_agentName(voter)} → ${_agentName(candidate)}');
      });
      buf.writeln();
    }
    if (s.managerSummary != null) {
      buf.writeln('جمع‌بندی مدیر:');
      buf.writeln(s.managerSummary);
    }
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: _surface,
        title: const Text('گزارش کامل جلسه',
            style: TextStyle(color: Colors.white)),
        content: SizedBox(
          width: double.maxFinite,
          child: SingleChildScrollView(
            child: SelectableText(
              buf.toString(),
              style: const TextStyle(color: Colors.white, fontSize: 13),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () async {
              await Clipboard.setData(
                  ClipboardData(text: buf.toString()));
              _snack('گزارش کامل شورا کپی شد.');
            },
            child: const Text('کپی گزارش کامل'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('بستن'),
          ),
        ],
      ),
    );
  }

  /// Attach a photo for council analysis (1.1.70).
  Future<void> _attachImage() async {
    try {
      final result = await FilePicker.platform
          .pickFiles(type: FileType.image, withData: true);
      final f = (result == null || result.files.isEmpty)
          ? null
          : result.files.first;
      if (f == null) return;
      final bytes = f.bytes ??
          (f.path != null ? await File(f.path!).readAsBytes() : null);
      if (bytes == null) return;
      if (bytes.length > 5 * 1024 * 1024) {
        _snack('حجم تصویر بیش از ۵ مگابایت است.');
        return;
      }
      final ext = (f.extension ?? 'jpg').toLowerCase();
      final mime = ext == 'png'
          ? 'image/png'
          : ext == 'webp'
              ? 'image/webp'
              : ext == 'gif'
                  ? 'image/gif'
                  : 'image/jpeg';
      if (!mounted) return;
      setState(() {
        _attachedImageDataUrl =
            'data:$mime;base64,${base64Encode(bytes)}';
        _attachedImageName = f.name;
      });
      _snack('تصویر پیوست شد؛ پیام را ارسال کنید تا شورا تحلیل کند.');
    } catch (_) {
      _snack('انتخاب تصویر انجام نشد.');
    }
  }

  /// Generate an image in council — ONLY after the user's
  /// explicit approval in the confirm dialog (1.1.70).
  Future<void> _generateImage() async {
    final controller = TextEditingController();
    final prompt = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: _surface,
        title: const Text('ساخت تصویر با شورا',
            style: TextStyle(color: Colors.white)),
        content: TextField(
          controller: controller,
          style: const TextStyle(color: Colors.white),
          decoration: const InputDecoration(
              hintText: 'چه تصویری ساخته شود؟',
              hintStyle: TextStyle(color: Colors.white38)),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('لغو')),
          ElevatedButton(
              onPressed: () =>
                  Navigator.pop(context, controller.text.trim()),
              child: const Text('ادامه')),
        ],
      ),
    );
    if (prompt == null || prompt.isEmpty || !mounted) return;
    final approved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: _surface,
        title: const Text('تأیید ساخت تصویر',
            style: TextStyle(color: Colors.white)),
        content: Text('تصویر «$prompt» ساخته شود؟',
            style: const TextStyle(color: Colors.white)),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('نه')),
          ElevatedButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('تأیید، بساز')),
        ],
      ),
    );
    if (approved != true || !mounted) return;
    final url =
        'https://image.pollinations.ai/prompt/${Uri.encodeComponent(prompt)}?width=1024&height=1024&nologo=true';
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: _surface,
        title: const Text('تصویر ساخته‌شده',
            style: TextStyle(color: Colors.white)),
        content: SizedBox(
          width: double.maxFinite,
          child: Image.network(url, fit: BoxFit.contain,
              loadingBuilder: (_, child, progress) => progress == null
                  ? child
                  : const Padding(
                      padding: EdgeInsets.all(32),
                      child: Center(
                          child: CircularProgressIndicator(
                              color: _gold))),
              errorBuilder: (_, __, ___) => const Text(
                  'ساخت تصویر انجام نشد؛ دوباره تلاش کنید.',
                  style: TextStyle(color: Colors.white))),
        ),
        actions: [
          TextButton(
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: url));
                _snack('لینک تصویر کپی شد.');
              },
              child: const Text('کپی لینک')),
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('بستن')),
        ],
      ),
    );
  }

  // ---------------- Build ----------------

  @override
  Widget build(BuildContext context) {
    final s = _session;
    return Scaffold(
      backgroundColor: _bg,
      appBar: AppBar(
        backgroundColor: _bg,
        title: Text(
          s?.title ?? 'جلسه شورا',
          style:
              const TextStyle(color: _gold, fontWeight: FontWeight.bold),
        ),
        iconTheme: const IconThemeData(color: Colors.white),
        actions: [
          if (s != null)
            IconButton(
              icon: const Icon(Icons.description, color: Colors.white),
              tooltip: 'گزارش کامل',
              onPressed: _showReportDialog,
            ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator(color: _gold))
          : s == null
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text('جلسه پیدا نشد.',
                          style: TextStyle(color: Colors.white)),
                      const SizedBox(height: 12),
                      ElevatedButton(
                        onPressed: () => Navigator.of(context).pop(),
                        style: ElevatedButton.styleFrom(
                            backgroundColor: _gold),
                        child: const Text('بازگشت',
                            style: TextStyle(color: Colors.black)),
                      ),
                    ],
                  ),
                )
              : _buildBody(s),
      bottomNavigationBar: s == null ? null : _buildBottomBar(s),
    );
  }

  Widget _buildBody(CouncilSession s) {
    final finished = s.isFinished;
    final thinking = <CouncilAgent>[];
    if (!finished && s.currentRound > 0) {
      for (final id in s.memberIds) {
        final answered = s.messages.any(
            (m) => m.agentId == id && m.round == s.currentRound);
        if (!answered) {
          final a = _agentById(id);
          if (a != null) thinking.add(a);
        }
      }
    }
    final rounds = s.messages.map((m) => m.round).toSet().toList()
      ..sort();
    final disagreements =
        s.messages.where((m) => m.consensus == false).toList();
    final fraction = s.budgetUsedFraction;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      children: [
        if (!_settings.isBackendConfigured)
          _card(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'بک‌اند شورا تنظیم نشده — جلسه شروع نمی‌شود.',
                  style: TextStyle(
                      color: Colors.redAccent,
                      fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 8),
                const Text(
                  'آدرس بک‌اند هاست‌شده را ثبت کنید؛ همه بحث‌ها آنجا اجرا می‌شوند.',
                  style: TextStyle(color: Colors.white70, fontSize: 12),
                ),
                const SizedBox(height: 12),
                ElevatedButton(
                  onPressed: _showBackendSettingsDialog,
                  style:
                      ElevatedButton.styleFrom(backgroundColor: _gold),
                  child: const Text('تنظیم بک‌اند',
                      style: TextStyle(color: Colors.black)),
                ),
              ],
            ),
          ),
        if (!_settings.isBackendConfigured) const SizedBox(height: 12),
        if (_settings.isBackendConfigured && _backendError != null)
          _card(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'بک‌اند در دسترس نیست: $_backendError',
                  style: const TextStyle(
                      color: Colors.redAccent,
                      fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 12),
                ElevatedButton(
                  onPressed: _running ? null : _retry,
                  style:
                      ElevatedButton.styleFrom(backgroundColor: _gold),
                  child: const Text('تلاش مجدد',
                      style: TextStyle(color: Colors.black)),
                ),
              ],
            ),
          ),
        if (_settings.isBackendConfigured && _backendError != null)
          const SizedBox(height: 12),
        if (fraction >= 0.8 && !finished)
          _banner(
            fraction >= 1.0 ? Colors.redAccent : Colors.amber,
            fraction >= 1.0
                ? 'بودجه توکن جلسه تمام شد (${s.totalTokens} از ${s.tokenBudget}).'
                : 'بیش از ۸۰٪ بودجه توکن جلسه مصرف شده (${s.totalTokens} از ${s.tokenBudget}).',
          ),
        if (fraction >= 0.8 && !finished) const SizedBox(height: 12),
        _card(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'موضوع • ${_statusLabels[s.status] ?? s.status}',
                      style: const TextStyle(
                          color: Colors.white, fontWeight: FontWeight.bold),
                    ),
                  ),
                  Text(
                    'دور ${s.currentRound} از ${s.maxRounds}',
                    style: const TextStyle(color: _gold),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(s.topic,
                  style: const TextStyle(color: Colors.white70)),
              const SizedBox(height: 8),
              LinearProgressIndicator(
                value: s.maxRounds > 0
                    ? (s.currentRound / s.maxRounds).clamp(0.0, 1.0)
                    : 0,
                backgroundColor: Colors.white10,
                color: _gold,
              ),
              const SizedBox(height: 6),
              Text(
                'توکن: ${s.totalTokens} از ${s.tokenBudget}',
                style: const TextStyle(color: Colors.white54, fontSize: 12),
              ),
            ],
          ),
        ),
        if (thinking.isNotEmpty) ...[
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final a in thinking)
                Chip(
                  label: Text('${a.name} — در حال فکر کردن...',
                      style: const TextStyle(
                          color: Colors.white, fontSize: 12)),
                  backgroundColor: _surface,
                ),
            ],
          ),
        ],
        const SizedBox(height: 16),
        if (s.messages.isEmpty)
          const Text(
            'هنوز پیامی نیست. با دکمه «شروع جلسه» پایین صفحه بحث را شروع کنید.',
            style: TextStyle(color: Colors.white54),
          )
        else
          for (final round in rounds) ...[
            Text('دور $round',
                style: const TextStyle(
                    color: _gold, fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            for (final m in s.messages.where((e) => e.round == round))
              _messageCard(m),
            const SizedBox(height: 8),
          ],
        if (s.votes.isNotEmpty) ...[
          const SizedBox(height: 8),
          _card(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('رأی‌ها',
                    style: TextStyle(
                        color: Colors.white, fontWeight: FontWeight.bold)),
                const SizedBox(height: 8),
                for (final entry in s.votes.entries)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Text(
                      '• ${_agentName(entry.key)} → ${_agentName(entry.value)}',
                      style: const TextStyle(color: Colors.white70),
                    ),
                  ),
                for (final m in s.messages.where((e) =>
                    e.kind == 'vote' &&
                    e.reasoning != null &&
                    e.reasoning!.isNotEmpty))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Text(
                      '${_agentName(m.agentId)}: ${m.reasoning}',
                      style: const TextStyle(
                          color: Colors.white54, fontSize: 12),
                    ),
                  ),
              ],
            ),
          ),
        ],
        if (disagreements.isNotEmpty) ...[
          const SizedBox(height: 12),
          _card(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('اختلاف‌نظرها',
                    style: TextStyle(
                        color: Colors.white, fontWeight: FontWeight.bold)),
                const SizedBox(height: 8),
                for (final m in disagreements)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(
                      '• ${_agentName(m.agentId)}: ${m.text}',
                      style: const TextStyle(color: Colors.white70),
                    ),
                  ),
              ],
            ),
          ),
        ],
        if (s.managerSummary != null) ...[
          const SizedBox(height: 12),
          _card(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('نتیجه نهایی مدیر',
                    style: TextStyle(
                        color: _gold,
                        fontWeight: FontWeight.bold,
                        fontSize: 16)),
                const SizedBox(height: 8),
                SelectableText(s.managerSummary!,
                    style: const TextStyle(color: Colors.white)),
                const SizedBox(height: 8),
                Text(
                  [
                    if (s.executorId != null)
                      'مجری: ${_agentName(s.executorId!)}',
                    if (s.supervisorId != null)
                      'ناظر: ${_agentName(s.supervisorId!)}',
                    if (s.chiefId != null)
                      'رئیس: ${_agentName(s.chiefId!)}',
                  ].join(' • '),
                  style: const TextStyle(
                      color: Colors.white54, fontSize: 12),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 16),
      ],
    );
  }

  Widget _messageCard(CouncilMessage m) {
    final agent = _agentById(m.agentId);
    final isUser = m.agentId == 'user';
    final kindLabel = _kindLabels[m.kind];
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: _surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white.withOpacity(0.08)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (!isUser)
                CouncilAvatar(
                  avatarPath: agent?.avatarPath,
                  avatarColor: agent?.avatarColor,
                  name: _agentName(m.agentId),
                  role: agent?.role,
                  radius: 18,
                )
              else
                CouncilAvatar(
                  avatarPath: _userAvatarPath,
                  name: 'شما',
                  radius: 18,
                ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _agentName(m.agentId),
                      style: const TextStyle(
                          color: Colors.white, fontWeight: FontWeight.bold),
                    ),
                    Text(
                      _agentRoleLabel(m.agentId),
                      style: const TextStyle(
                          color: Colors.white54, fontSize: 12),
                    ),
                  ],
                ),
              ),
              Text(_fmtTime(m.createdAt),
                  style: const TextStyle(
                      color: Colors.white38, fontSize: 11)),
              IconButton(
                icon: const Icon(Icons.copy,
                    color: Colors.white54, size: 18),
                tooltip: 'کپی پیام',
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: m.text));
                  _snack('پیام کپی شد.');
                },
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (kindLabel != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Chip(
                label: Text(kindLabel,
                    style: const TextStyle(fontSize: 11)),
                backgroundColor: _gold.withOpacity(0.2),
                labelStyle: const TextStyle(color: _gold),
                visualDensity: VisualDensity.compact,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
            ),
          if (m.consensus == false)
            const Padding(
              padding: EdgeInsets.only(bottom: 4),
              child: Chip(
                label: Text('بدون اجماع',
                    style: TextStyle(fontSize: 11)),
                backgroundColor: Colors.redAccent,
                labelStyle: TextStyle(color: Colors.white),
                visualDensity: VisualDensity.compact,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
            ),
          if (m.voteFor != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(
                'رأی به: ${_agentName(m.voteFor!)}',
                style: const TextStyle(
                    color: _gold, fontWeight: FontWeight.bold),
              ),
            ),
          SelectableText(m.text,
              style: const TextStyle(color: Colors.white)),
          if (m.reasoning != null && m.reasoning!.isNotEmpty) ...[
            const SizedBox(height: 6),
            SelectableText('استدلال: ${m.reasoning}',
                style: const TextStyle(
                    color: Colors.white54, fontSize: 12)),
          ],
        ],
      ),
    );
  }

  Widget _buildBottomBar(CouncilSession s) {
    final finished = s.isFinished;
    final started = s.backendSessionId != null;
    return SafeArea(
      child: Container(
        color: _bg,
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!finished && started)
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _msgController,
                      focusNode: _msgFocus,
                      enabled: !_running,
                      style: const TextStyle(color: Colors.white),
                      decoration: const InputDecoration(
                        hintText: 'پیام جدید برای دور بعد...',
                        hintStyle: TextStyle(color: Colors.white38),
                        border: OutlineInputBorder(),
                        contentPadding: EdgeInsets.symmetric(
                            horizontal: 12, vertical: 10),
                      ),
                      onSubmitted: (_) => _sendMessage(),
                    ),
                  ),
                  IconButton(
                    icon: Icon(
                        _attachedImageDataUrl != null
                            ? Icons.image
                            : Icons.attach_file,
                        color: _gold),
                    tooltip: _attachedImageName ?? 'پیوست تصویر برای تحلیل',
                    onPressed: _running ? null : _attachImage,
                  ),
                  IconButton(
                    icon: const Icon(Icons.auto_awesome, color: _gold),
                    tooltip: 'ساخت تصویر (با تأیید شما)',
                    onPressed: _running ? null : _generateImage,
                  ),
                  IconButton(
                    icon: const Icon(Icons.send, color: _gold),
                    tooltip: 'ارسال و اجرای دور جدید',
                    onPressed: _running ? null : _sendMessage,
                  ),
                ],
              ),
            if (!finished && started) const SizedBox(height: 8),
            if (_running)
              const Padding(
                padding: EdgeInsets.only(bottom: 8),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: _gold),
                    ),
                    SizedBox(width: 8),
                    Text('شورا در حال بحث است...',
                        style: TextStyle(color: Colors.white54)),
                  ],
                ),
              ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: [
                if (!finished && !started)
                  _actionButton('شروع جلسه', _gold, Colors.black,
                      _startSession),
                if (finished && s.status == 'failed')
                  _actionButton('تلاش دوباره', _gold, Colors.black,
                      _retry),
                if (s.status == 'interrupted')
                  _actionButton('ادامه جلسه', _gold, Colors.black,
                      _resumeSession),
                if (!finished)
                  TextButton(
                    onPressed: _running ? null : _confirmCancel,
                    child: const Text('لغو جلسه',
                        style: TextStyle(color: Colors.redAccent)),
                  ),
                _actionButton('اعضا و نقش‌ها', null, Colors.white70,
                    _showMembersDialog),
                _actionButton('گزارش کامل', null, Colors.white70,
                    _showReportDialog),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _actionButton(
      String label, Color? bg, Color fg, VoidCallback onPressed) {
    if (bg != null) {
      return ElevatedButton(
        onPressed: _running ? null : onPressed,
        style: ElevatedButton.styleFrom(backgroundColor: bg),
        child: Text(label, style: TextStyle(color: fg)),
      );
    }
    return OutlinedButton(
      onPressed: _running ? null : onPressed,
      style: OutlinedButton.styleFrom(
          side: BorderSide(color: fg.withOpacity(0.5))),
      child: Text(label, style: TextStyle(color: fg)),
    );
  }

  Widget _card({required Widget child}) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: _surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white.withOpacity(0.08)),
      ),
      child: child,
    );
  }

  Widget _banner(Color color, String text) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withOpacity(0.15),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withOpacity(0.5)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.warning_amber, color: color, size: 20),
          const SizedBox(width: 8),
          Expanded(
            child: Text(text,
                style: TextStyle(color: color, fontSize: 13)),
          ),
        ],
      ),
    );
  }
}
