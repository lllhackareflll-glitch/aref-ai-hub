import 'dart:io';
import 'home_overlay_screen.dart';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';

import '../models/account.dart';
import '../services/activity_service.dart';
import '../services/api_client.dart';
import '../services/brief_service.dart';
import '../services/notification_service.dart';
import '../services/os_notification_service.dart';
import '../services/profile_browser_service.dart';
import '../services/settings_service.dart';
import '../services/thread_service.dart';
import '../widgets/agent_lock_gate.dart';
import '../widgets/service_avatar.dart';
import 'account_dialogs.dart';
import 'announcements_screen.dart';
import 'automations_screen.dart';
import 'computer_assistant_screen.dart';
import 'conference_screen.dart';
import 'model_picker.dart';
import 'profile_browser_screen.dart';
import 'purple_style.dart';

/// One agent's chat (MausBot-style), built on the honest rule:
///
/// TurkBot agents are WEB WORKSPACES (muse.ai, grok.com, ...).
/// The app calls NO provider API and generates NO replies. This
/// thread is a LOCAL record: the user's messages are stored as
/// sent; an agent's reply enters ONLY when the user records it
/// from the agent's workspace («ثبت پاسخ ایجنت» — the same honest
/// pattern as the conference's «ثبت پاسخ عضو»). «منتظر پاسخ
/// ایجنت…» is shown when the last message is the user's and no
/// reply has been recorded yet — the user IS waiting, so that is
/// a true statement, not a simulated working state.
class AgentChatScreen extends StatefulWidget {
  final AgentAccount account;
  final VoidCallback? onAccountChanged;

  /// §5: what the back button does when the chat is EMBEDDED in
  /// the messenger's main pane (wide layout). There, the
  /// messenger route is the only route on the stack, so
  /// Navigator.maybePop() has nothing to pop and the button did
  /// nothing — the user could not get back to Home/stats. The
  /// messenger passes its _goHome (clear the selection, show the
  /// home view). When the chat is pushed as its own route
  /// (narrow phone), this stays null and the button pops.
  final VoidCallback? onBack;

  /// Show a back button in the header. True when the chat is
  /// pushed as a full-screen route on the phone (narrow layout);
  /// false when it is shown inline in the messenger's work pane
  /// on a wide screen (the sidebar is visible there, so no back
  /// button is needed).
  final bool showBackButton;

  /// Item 5: open with the reply composer focused — used when a
  /// notification's «پاسخ» action is tapped on a device without
  /// inline reply, and when the notification body is tapped.
  /// The composer itself stays empty: a shade reply was already
  /// saved to this thread (and staged as the pending workspace
  /// message, see [_load]), so it must not be typed twice.
  final bool focusComposer;

  const AgentChatScreen({
    super.key,
    required this.account,
    this.onAccountChanged,
    this.onBack,
    this.showBackButton = false,
    this.focusComposer = false,
  });

  @override
  State<AgentChatScreen> createState() => _AgentChatScreenState();
}

class _AgentChatScreenState extends State<AgentChatScreen> {
  late AgentAccount _account;
  AppSettings _settings = const AppSettings();
  List<ChatMessage> _messages = [];
  String _effectiveModel = 'Auto';
  List<BriefItem> _brief = [];
  bool _briefLoading = true;
  bool _briefExpanded = true;
  bool _pendingDelete = false;
  bool _askOpen = false;
  /// The last message the user sent that has not been carried
  /// into the workspace yet. When the workspace opens, the message
  /// is pre-filled into the site's chat box so the user only taps
  /// the site's own Send button — no re-typing, no going back
  /// and forth between the chat and the site.
  String? _pendingWorkspaceMessage;
  /// Guards _duplicate/_deleteAgent: a second tap cannot re-run
  /// while the first is in flight (the waits are bounded by the
  /// 3s HTTP timeout and the 10s deleteProfile timeout).
  bool _actionBusy = false;
  String? _pendingAttachment;
  bool _canSend = false;
  bool _loading = true;
  // 1.1.69 direct entry: settings loaded + lock unlocked.
  bool _settingsLoaded = false;
  bool _gateUnlocked = false;
  bool _skipDone = false;
  /// Finding 7: while the first load is still running, a
  /// not-found account must never pop the chat (finding 5).
  bool _initializing = true;
  /// Finding 5: set when the account is not found in storage;
  /// the chat pops only after a second read still misses it.
  bool _accountMissing = false;

  final _api = ApiClient();
  final _threads = ThreadStore();
  final _activity = ActivityService();
  final _composerController = TextEditingController();
  final _composerFocus = FocusNode();
  final _scrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    _account = widget.account;
    _load();
  }

  @override
  void didUpdateWidget(AgentChatScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    _reloadSettingsIfChanged();
  }

  /// The chat loads settings once in [_load]. When the user flips
  /// Advanced mode in Settings and comes back to an already-open
  /// chat (the wide layout keeps it alive in the main pane), the
  /// model chip would stay hidden until the chat is reopened.
  /// Re-read settings on every parent rebuild and apply them
  /// when Advanced mode actually changed — setState only then,
  /// so there is no rebuild loop.
  Future<void> _reloadSettingsIfChanged() async {
    try {
      final fresh = await AppSettingsStore().load();
      if (!mounted) return;
      if (fresh.advancedMode != _settings.advancedMode) {
        setState(() => _settings = fresh);
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    _composerController.dispose();
    _composerFocus.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    // _loading must ALWAYS clear in the finally: any throw above
    // (settings, account, messages, model, brief) used to leave
    // the chat on a spinner forever.
    try {
      // Finding 7: the account refresh is NOT in the parallel
      // Future.wait anymore — it runs sequentially after the first
      // frame, so a racing refresh can never pop the chat before
      // the messages are even shown (finding 5).
      final settings = await AppSettingsStore().load();
      _settings = settings;
      _settingsLoaded = true;
      _maybeSkipIntermediate();
      await _reloadMessages();
      // Opening the chat means its replies were read: clear
      // this account's message notifications (best-effort).
      try {
        await NotificationService()
            .markAllReadForAccount(_account.id);
      } catch (_) {}
      // Item 5: a reply typed in the Android notification shade
      // was saved to this thread by the notification handler and
      // staged as the pending workspace message — pick it up so
      // opening the workspace pre-fills it on the provider site
      // for the user's own tap on Send. Appended, never
      // overwriting a pending message that is already there.
      try {
        final pending = await OsNotificationService
            .consumePendingWorkspaceMessage(_account.id);
        if (pending != null && pending.trim().isNotEmpty) {
          _pendingWorkspaceMessage = _pendingWorkspaceMessage == null
              ? pending
              : '$_pendingWorkspaceMessage\n$pending';
        }
      } catch (_) {}
      // Item 5: opened from a notification reply action — focus
      // the composer once the first frame is up.
      if (widget.focusComposer) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _composerFocus.requestFocus();
        });
      }
      await _reloadModel();
      if (!mounted) return;
      setState(() => _settings = settings);
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        await _refreshAccount();
        if (mounted) setState(() => _initializing = false);
      });
      // Mark the thread read on open.
      if (_account.unread) {
        final ok =
            await _api.saveAccount(_account.copyWith(unread: false));
        if (!ok) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                  content: Text('ذخیره نشد — دوباره تلاش کنید')),
            );
          }
        } else {
          if (!mounted) return;
          setState(() => _account = _account.copyWith(unread: false));
          widget.onAccountChanged?.call();
        }
      }
      await _reloadBrief();
    } finally {
      if (mounted) setState(() => _loading = false);
      _scrollToBottom();
    }
  }

  /// Reloads the account fresh from storage (it may have been
  /// edited elsewhere). If it no longer exists, leaves the screen.
  ///
  /// Finding 5: a first not-found does NOT pop the chat — the
  /// account may just not have been written yet. It sets
  /// [_accountMissing], waits 500ms, re-reads once, and only pops
  /// when the second read still misses (with a SnackBar first).
  /// During startup ([_initializing]) it never pops on a miss.
  Future<void> _refreshAccount() async {
    final accounts = await _api.listAccounts();
    for (final a in accounts) {
      if (a.id == _account.id) {
        if (mounted) {
          setState(() {
            _account = a;
            _accountMissing = false;
          });
        }
        return;
      }
    }
    if (_initializing) {
      if (mounted) setState(() => _accountMissing = true);
      return;
    }
    // First miss: wait and re-read once before concluding the
    // account is gone.
    if (!_accountMissing) {
      if (mounted) setState(() => _accountMissing = true);
      await Future.delayed(const Duration(milliseconds: 500));
      if (!mounted) return;
      final again = await _api.listAccounts();
      if (again.any((a) => a.id == _account.id)) {
        if (mounted) setState(() => _accountMissing = false);
        await _refreshAccount();
        return;
      }
    }
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('این حساب دیگر وجود ندارد')),
      );
      Navigator.of(context).pop();
    }
  }

  /// Mark this account as logged in — SELF-REPORTED (D16), never
  /// verified: the user logs in inside the workspace (the
  /// service's own website), then taps «وارد شدم ✓» here so the
  /// status updates, the brief drops the "needs login" item and
  /// the agent counts as active. A mistaken tap (or a login that
  /// actually failed) reports the account healthy forever. No
  /// auto-detection from the WebView — it is unreliable — so the
  /// UI must say this is the user's own mark, not a verified login.
  Future<void> _markLoggedIn() async {
    try {
      // SHARED A: save-or-upsert, verified; the refresh below
      // would otherwise revert the status to needs_login and the
      // user sees "ثبت نمیشه".
      final ok = await _api.saveAccount(
          _account.copyWith(status: 'connected'));
      if (!ok) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('ثبت نشد — دوباره تلاش کنید')),
          );
        }
        return;
      }
      if (!mounted) return;
      setState(() => _account = _account.copyWith(status: 'connected'));
      widget.onAccountChanged?.call();
      await _refreshAccount();
      await _reloadBrief();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content: Text(
                  'حساب به‌عنوان «واردشده (به گفته شما)» علامت خورد — ورود در سایت بررسی نشده است.')),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content:
                  Text('به‌روزرسانی وضعیت ناموفق بود. دوباره تلاش کنید.')),
        );
      }
    }
  }

  Future<void> _reloadMessages() async {
    final messages = await _threads.messagesFor(_account.id);
    if (mounted) setState(() => _messages = messages);
  }

  Future<void> _reloadModel() async {
    final threadModel = await _threads.threadModel(_account.id);
    if (mounted) {
      setState(() {
        _effectiveModel = threadModel ?? _account.model ?? 'Auto';
      });
    }
  }

  Future<void> _reloadBrief() async {
    setState(() => _briefLoading = true);
    try {
      final brief = await BriefService.load();
      if (mounted) setState(() => _brief = brief);
    } finally {
      // The brief card spinner must always clear, even if the
      // brief load fails.
      if (mounted) setState(() => _briefLoading = false);
    }
  }

  void _scrollToBottom() {
    // Finding 11: guard first, then animate to the bottom.
    if (!_scrollController.hasClients) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      }
    });
  }

  // ---------- header actions ----------

  /// Finding 36: the picker already applies the choice, but the
  /// header updates only when the save verifiably landed —
  /// otherwise the old model stays and the user is told.
  Future<void> _pickModel() async {
    final picked = await showModelPicker(context, account: _account);
    if (picked == null || !mounted) return;
    final previousModel = _effectiveModel;
    await _refreshAccount();
    await _reloadModel();
    if (!mounted) return;
    if (picked != 'Auto' && _effectiveModel != picked) {
      setState(() => _effectiveModel = previousModel);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('ذخیره مدل انجام نشد — مدل قبلی باقی ماند.')),
      );
    }
  }

  /// Opens the account's workspace (the in-app browser).
  ///
  /// Finding 9: the pending message is passed as a parameter and
  /// is only consumed when the browser is known to have opened
  /// (the push returned). On failure the message is restored to
  /// [_pendingWorkspaceMessage] so it is not lost.
  ///
  /// SHARED C: the browser now pops once with a result, so this
  /// caller survives and the post-return dialog/refresh below
  /// runs on ANY return value.
  ///
  /// Returns true when the browser opened and returned normally.
  /// Direct entry (Aref 23:55): when the intermediate page
  /// is disabled in Settings, opening any app/web/agent
  /// goes straight into its workspace; returning exits the
  /// intermediate page too (pop / go-home). Waits for both
  /// settings and PIN unlock; notification-reply entry
  /// (focusComposer) still shows the intermediate page.
  void _maybeSkipIntermediate() {
    if (_skipDone || !_settingsLoaded || !_gateUnlocked) return;
    if (_settings.showIntermediatePage || widget.focusComposer) return;
    _skipDone = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      await _openWorkspace();
      if (!mounted) return;
      if (widget.onBack != null) {
        widget.onBack!.call();
      } else {
        Navigator.of(context).maybePop();
      }
    });
  }

  Future<bool> _openWorkspace({String? message}) async {
    // The pending message goes with the user into the workspace
    // and is pre-filled into the site's chat box there. It is
    // consumed only after the browser is known open, so a failed
    // open does not lose it (the message itself is safe in the
    // thread).
    final text = message ?? _pendingWorkspaceMessage;
    bool opened = false;
    try {
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => ProfileBrowserScreen(
            account: _account,
            initialMessage: text,
          ),
        ),
      );
      opened = true;
    } catch (_) {
      opened = false;
    }
    if (!opened) {
      // The workspace never opened: restore the pending message
      // and say so.
      if (text != null) _pendingWorkspaceMessage = text;
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content:
                  Text('پیام ذخیره شد — فضای کاری باز نشد، دوباره تلاش کنید')),
        );
      }
      return false;
    }
    _pendingWorkspaceMessage = null;
    if (!mounted) return true;
    // Last Active (D15): the workspace was just used.
    // SHARED A: check the save; a failed save must not silently
    // revert the last-activity update on the next refresh.
    final saved = await _api.saveAccount(
        _account.copyWith(lastActivityAt: DateTime.now()));
    if (!saved && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('ذخیره نشد — دوباره تلاش کنید')),
      );
    }
    await _refreshAccount();
    await _reloadMessages();
    await _reloadBrief();
    // The app cannot tell whether the user actually logged in on
    // the site (no auto-detection — D16), so after returning from
    // the workspace, ask outright while the account still needs
    // login. This is what makes the "needs login" item disappear
    // from the daily summary and the agent count as active.
    if (mounted &&
        (_account.status == 'needs_login' ||
            _account.status == 'expired')) {
      final marked = await showDialog<bool>(
        context: context,
        builder: (ctx) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            title: const Text('در سایت وارد شدی؟'),
            content: const Text(
              'اگر در فضای کاری وارد حساب شدی، «وارد شدم ✓» را بزن تا وضعیت حساب به «متصل» تغییر کند، «نیاز به ورود» از خلاصه روزت برداشته شود و ایجنت فعال حساب شود. اگر هنوز وارد نشدی، «نه، بعداً» را بزن.',
            ),
            actions: [
              const HomeButton(),
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('نه، بعداً'),
              ),
              ElevatedButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('وارد شدم ✓'),
              ),
            ],
          ),
        ),
      );
      if (marked == true && mounted) {
        await _markLoggedIn();
      }
    }
    return true;
  }

  Future<void> _openComputerAssistant() async {
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const ComputerAssistantScreen()),
    );
  }

  Future<void> _editProfile() async {
    final changed =
        await AccountDialogs.showEditAccount(context, _account);
    if (changed == true && mounted) {
      await _refreshAccount();
      widget.onAccountChanged?.call();
    }
  }

  Future<void> _updateAccount(AgentAccount updated) async {
    // SHARED A: check the save; on failure keep the old account
    // in the header and say so instead of showing an unsaved one.
    final ok = await _api.saveAccount(updated);
    if (!ok) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('ذخیره نشد — دوباره تلاش کنید')),
        );
      }
      return;
    }
    if (mounted) setState(() => _account = updated);
    widget.onAccountChanged?.call();
  }

  Future<void> _duplicate() async {
    if (_actionBusy) return;
    _actionBusy = true;
    try {
      final copy = await _api.createAccount(
        _account.providerSlug,
        '${_account.displayName} (کپی)',
        websiteUrl: _account.websiteUrl,
        region: _account.region,
        browser: _account.browser,
        requireVpn: _account.requireVpn,
      );
      final saved = await _api.saveAccount(copy.copyWith(
        model: _account.model,
        instructions: _account.instructions,
        avatarColor: _account.avatarColor,
        avatarPath: _account.avatarPath,
        departmentId: _account.departmentId,
      ));
      // Fix #6 (round-2 Tester FAIL): check the save result — a
      // failed save must not claim the duplicate was created.
      if (!saved) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('ذخیره نشد — دوباره تلاش کنید')),
          );
        }
        return;
      }
      widget.onAccountChanged?.call();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('کپی ایجنت ساخته شد.')),
        );
      }
    } catch (e) {
      // Storage failure (L15/D3): report it and leave the UI
      // unchanged — never assume the duplicate happened.
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تکثیر ایجنت انجام نشد: $e')),
        );
      }
    } finally {
      _actionBusy = false;
    }
  }

  Future<void> _confirmClearThread() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('پاک کردن گفت‌وگو'),
        content: Text(
            'همه پیام‌های گفت‌وگو با «${_account.displayName}» پاک شود؟'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('لغو'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('پاک کردن'),
          ),
        ],
      ),
    );
    if (ok == true) {
      await _threads.clearThread(_account.id);
      await _reloadMessages();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('گفت‌وگو پاک شد.')),
        );
      }
    }
  }

  /// The delete flow (same as the dashboard's _deleteAccount,
  /// minus its confirm dialog — the inline card IS the confirm).
  Future<void> _deleteAgent() async {
    if (_actionBusy) return;
    _actionBusy = true;
    try {
      final name = _account.displayName;
      final profileName = _account.profileName;
      // Profile FIRST (D17): on profile-delete failure the
      // account stays, with a retryable warning.
      final profile =
          await ProfileBrowserService.deleteProfile(profileName);
      if (!profile.deleted) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
                content: Text(
                    'داده‌های مرورگر «$name» پاک نشد (${profile.status})؛ حساب نگه داشته شد — ${ProfileBrowserService.deleteFailureHint(profile.status)}')),
          );
        }
        return;
      }
      await _api.deleteAccount(_account.id);
      await _activity.record('حساب حذف شد', name);
      widget.onAccountChanged?.call();
      if (!mounted) return;
      Navigator.of(context).pop();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('حذف حساب انجام نشد: $e')),
        );
      }
    } finally {
      _actionBusy = false;
    }
  }

  Future<void> _onMenu(String value) async {
    switch (value) {
      case 'mark_logged_in':
        await _markLoggedIn();
        break;
      case 'pin':
        await _updateAccount(_account.copyWith(pinned: !_account.pinned));
        break;
      case 'unread':
        await _updateAccount(_account.copyWith(unread: !_account.unread));
        break;
      case 'agent_lock':
        await showAgentPinDialog(
          context,
          accountId: _account.id,
          accountName: _account.displayName,
        );
        break;
      case 'edit':
        await _editProfile();
        break;
      case 'duplicate':
        await _duplicate();
        break;
      case 'copy_id':
        await Clipboard.setData(ClipboardData(text: _account.id));
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('شناسه گفت‌وگو کپی شد.')),
          );
        }
        break;
      case 'hide':
        await _updateAccount(_account.copyWith(hidden: !_account.hidden));
        break;
      case 'clear':
        await _confirmClearThread();
        break;
      case 'delete':
        setState(() => _pendingDelete = true);
        _scrollToBottom();
        break;
    }
  }

  // ---------- brief navigation ----------

  Future<void> _onBriefTap(BriefItem item) async {
    switch (item.kind) {
      case 'login':
        if (item.refId == _account.id) {
          _composerFocus.requestFocus();
          _scrollToBottom();
          return;
        }
        final accounts = await _api.listAccounts();
        AgentAccount? target;
        for (final a in accounts) {
          if (a.id == item.refId) target = a;
        }
        if (target != null && mounted) {
          await Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => AgentChatScreen(
                account: target!,
                onAccountChanged: widget.onAccountChanged,
              ),
            ),
          );
          if (mounted) _reloadBrief();
        }
        break;
      case 'reminder':
        if (!mounted) return;
        await Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => const AutomationsScreen()),
        );
        if (mounted) _reloadBrief();
        break;
      case 'conference':
        final rooms = await _api.listConferences();
        final accounts = await _api.listAccounts();
        for (final room in rooms) {
          if (room.id == item.refId && mounted) {
            await Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => ConferenceDetailScreen(
                  room: room,
                  accounts: accounts,
                ),
              ),
            );
            if (mounted) _reloadBrief();
            return;
          }
        }
        break;
      case 'announcement':
        if (!mounted) return;
        await Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => const AnnouncementsScreen()),
        );
        if (mounted) _reloadBrief();
        break;
    }
  }

  IconData _briefIcon(String kind) {
    switch (kind) {
      case 'login':
        return Icons.login;
      case 'reminder':
        return Icons.alarm;
      case 'conference':
        return Icons.groups;
      case 'announcement':
        return Icons.campaign;
      default:
        return Icons.info_outline;
    }
  }

  // ---------- sending / recording ----------

  Future<void> _send() async {
    final text = _composerController.text.trim();
    if (text.isEmpty) return;
    final attachment = _pendingAttachment;
    final attachmentPath = _pendingAttachmentPath;
    _composerController.clear();
    setState(() {
      _pendingAttachment = null;
      _pendingAttachmentPath = null;
      _canSend = false;
      _askOpen = false;
    });
    try {
      await _threads.addMessage(
        agentId: _account.id,
        role: 'user',
        text: text,
        attachmentName: attachment,
        // Finding 10: only include the path when there is a name.
        attachmentPath: attachment != null ? attachmentPath : null,
      );
    } catch (_) {
      // The message was never stored: put the text (and the
      // attachment) back in the composer and say so, instead of
      // silently swallowing the tap.
      if (mounted) {
        _composerController.text = text;
        setState(() {
          _pendingAttachment = attachment;
          _pendingAttachmentPath = attachmentPath;
          _canSend = true;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content: Text('پیام ذخیره نشد. دوباره تلاش کنید.')),
        );
      }
      return;
    }
    await _activity.record(
      'پیام به ${_account.displayName}',
      text.length > 60 ? '${text.substring(0, 60)}…' : text,
    );
    // SHARED A: the last-activity save is verified; a failure is
    // reported instead of silently reverting on the next refresh.
    final savedActivity = await _api.saveAccount(
        _account.copyWith(lastActivityAt: DateTime.now()));
    if (!savedActivity && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('ذخیره نشد — دوباره تلاش کنید')),
      );
    }
    await _reloadMessages();
    _scrollToBottom();
    // Finding 11: scroll again after the frame, once the new
    // message is laid out.
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToBottom());
    // The message goes with the user into the workspace: it is
    // pre-filled into the site's chat box there, so there is no
    // need to keep tapping "Open workspace" and re-typing it.
    // The attachment is named in the pre-fill (D34) — the agent
    // never receives the file itself; the user attaches it in the
    // site's own UI if the site supports it.
    final pendingText = attachment == null
        ? text
        : '$text\n[پیوست: $attachment]';
    // Finding 9: pass the message as a parameter; it is only
    // consumed when the browser is known open. On failure
    // _openWorkspace restores it and shows the error.
    _pendingWorkspaceMessage = pendingText;
    // Ask/Auto: Ask asks before opening the workspace, Auto
    // opens it right away. (Auto is the default: the workspace
    // is where the reply lives, so asking first is just friction.)
    if (_settings.askBeforeOpeningWorkspace) {
      if (mounted) setState(() => _askOpen = true);
      _scrollToBottom();
    } else {
      final opened = await _openWorkspace(message: pendingText);
      if (!opened && mounted) {
        // _openWorkspace already restored the pending message
        // and showed the error.
        setState(() {});
      }
    }
  }

  /// Path of the pending attachment's local copy (D34), parallel
  /// to [_pendingAttachment] (its display name).
  String? _pendingAttachmentPath;

  Future<void> _pickAttachment() async {
    try {
      final result = await FilePicker.platform.pickFiles();
      if (result == null || result.files.isEmpty) return;
      final picked = result.files.first;
      final name = picked.name;
      if (name.isEmpty) return;
      // Copy into the app's documents dir (D34): the thread used
      // to store only the NAME of a file that might no longer
      // exist. Cap 10 MB; bigger files keep the name only, with
      // a warning that the agent will not receive the file.
      String? localPath;
      final sourcePath = picked.path;
      if (sourcePath != null && sourcePath.isNotEmpty) {
        try {
          final source = File(sourcePath);
          final size = await source.length();
          if (size <= 10 * 1024 * 1024) {
            final dir = await getApplicationDocumentsDirectory();
            final attachments = Directory(
                '${dir.path}/attachments/${_account.id}');
            await attachments.create(recursive: true);
            final target = File(
                '${attachments.path}/${DateTime.now().millisecondsSinceEpoch}_$name');
            await source.copy(target.path);
            localPath = target.path;
          } else if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                  content: Text(
                      'فایل بزرگ‌تر از ۱۰ مگابایت است — فقط نامش ثبت می‌شود و ایجنت فایل را نمی‌گیرد.')),
            );
          }
        } catch (_) {
          // Copy failed: fall back to name-only (old behaviour).
          localPath = null;
        }
      }
      setState(() {
        _pendingAttachment = name;
        _pendingAttachmentPath = localPath;
      });
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('انتخاب فایل انجام نشد.')),
        );
      }
    }
  }

  /// A chat attachment is tappable: open it with the system's
  /// default app, or save a copy to a storage location the user
  /// picks (the system save dialog). A legacy name-only message
  /// (no stored path) has nothing to open — say so honestly
  /// instead of failing silently.
  Future<void> _onAttachmentTap(ChatMessage m) async {
    final name = m.attachmentName;
    final path = m.attachmentPath;
    if (name == null) return;
    if (path == null || path.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content: Text('این فایل ذخیره نشده است — فقط نامش هست.')),
        );
      }
      return;
    }
    final file = File(path);
    if (!await file.exists()) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('فایل پیدا نشد.')),
        );
      }
      return;
    }
    final action = await showDialog<String>(
      context: context,
      builder: (context) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: Text(name, maxLines: 2, overflow: TextOverflow.ellipsis),
          content: const Text('با این فایل چه کار کنم؟'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, 'open'),
              child: const Text('باز کردن'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, 'save'),
              child: const Text('ذخیره در...'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('لغو'),
            ),
          ],
        ),
      ),
    );
    if (action == null || !mounted) return;
    if (action == 'open') {
      final result = await OpenFilex.open(path);
      if (!mounted) return;
      if (result.type != ResultType.done) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text(
                  'باز کردن فایل انجام نشد: ${result.message}')),
        );
      }
      return;
    }
    // Save a copy to a location the user picks.
    try {
      final dest = await FilePicker.platform.saveFile(
        dialogTitle: 'ذخیره فایل',
        fileName: name,
      );
      if (dest == null) return; // The user cancelled.
      await file.copy(dest);
      if (!mounted) return;
      final saved = await File(dest).exists();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text(saved
                ? 'فایل ذخیره شد.'
                : 'ذخیره فایل انجام نشد.')),
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('ذخیره فایل انجام نشد.')),
        );
      }
    }
  }

  Future<void> _showMicSheet() async {
    await showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'ورودی صوتی',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              const Text(
                'ورودی صوتی داخل فضای کاری سرویس است — دکمه میکروفون را در همان صفحه بزنید. این برنامه موتور تبدیل گفتار به متن ندارد.',
              ),
              const SizedBox(height: 12),
              ElevatedButton(
                onPressed: () {
                  Navigator.pop(ctx);
                  _openWorkspace();
                },
                child: const Text('باز کردن فضای کاری'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('بستن'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// «ثبت پاسخ ایجنت»: the ONLY way an 'agent' message enters
  /// the thread — pasted by the user from the agent's workspace.
  /// No reply is ever generated or simulated by the app.
  Future<void> _showRecordReply() async {
    final controller = TextEditingController();
    // Finding 12: if the clipboard holds the very message the
    // user just sent (not the agent's reply), leave the field
    // empty and say so — pasting the sent message as a "reply"
    // would fake a reply.
    String? pasteHint;
    try {
      final clip = await Clipboard.getData(Clipboard.kTextPlain);
      final clipText = clip?.text?.trim() ?? '';
      if (clipText.isNotEmpty) {
        String? lastSent;
        for (var i = _messages.length - 1; i >= 0; i--) {
          if (_messages[i].role == 'user') {
            lastSent = _messages[i].text.trim();
            break;
          }
        }
        if (lastSent != null && clipText == lastSent) {
          pasteHint =
              'این همان پیام ارسالی است — پاسخ را از سایت کپی کنید';
        } else {
          // If the user copied the agent's reply from the
          // workspace, it is already on the clipboard: pre-fill
          // it so recording the reply is one tap (just press
          // "ثبت پاسخ").
          controller.text = clipText;
        }
      }
    } catch (_) {
      // No clipboard access: the field just starts empty.
    }
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('ثبت پاسخ ایجنت'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: controller,
              decoration: InputDecoration(
                labelText: 'پاسخ ایجنت را از فضای کاری کپی کن و اینجا بچسبان',
                hintText:
                    'متن پاسخ را از فضای کاری ${_account.displayName} کپی کنید.',
              ),
              maxLines: 6,
              minLines: 3,
            ),
            const SizedBox(height: 8),
            if (pasteHint != null)
              Text(
                pasteHint,
                style: const TextStyle(
                    color: Color(0xFFFFB74D), fontSize: 12),
              ),
            const Text(
              'پاسخ‌ها فقط از متنی که شما می‌چسبانید ثبت می‌شوند؛ هیچ پاسخی به‌صورت خودکار ساخته نمی‌شود.',
              style: TextStyle(color: Colors.grey, fontSize: 12),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('لغو'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('ثبت پاسخ'),
          ),
        ],
      ),
    );
    final text = controller.text.trim();
    if (saved != true || text.isEmpty) return;
    await _threads.addMessage(
      agentId: _account.id,
      role: 'agent',
      text: text,
    );
    // SHARED A: the unread-clear is verified; on failure the
    // badge stays and the user is told.
    final ok =
        await _api.saveAccount(_account.copyWith(unread: false));
    if (!ok) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('ذخیره نشد — دوباره تلاش کنید')),
        );
      }
    } else {
      if (mounted) {
        setState(() => _account = _account.copyWith(unread: false));
      }
    }
    await _reloadMessages();
    _scrollToBottom();
  }

  // ---------- widgets ----------

  /// Header avatar: the account's profile photo first, then the
  /// service's brand logo on its brand colour, then the brand
  /// letter (see [ServiceAvatar]). Tapping it opens the account
  /// edit dialog, where [EditableAvatar] lives — the photo is
  /// saved on the account there and survives restarts.
  Widget _headerAvatar() {
    return Tooltip(
      message: 'ویرایش پروفایل ایجنت',
      child: GestureDetector(
        onTap: _editProfile,
        child: ServiceAvatar.forAccount(_account, radius: 18),
      ),
    );
  }

  Widget _header() {
    return Container(
      height: 56,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(color: Colors.white.withOpacity(0.08)),
        ),
      ),
      child: Row(
        children: [
          // Back button — ALWAYS shown (finding 35), on every
          // width: the wide-layout header had no way back except
          // the sidebar, and the narrow-only condition hid it
          // exactly where it was needed.
          IconButton(
            icon: const Icon(Icons.arrow_back, color: Colors.white),
            tooltip: 'بازگشت',
            // §5: when embedded in the messenger pane, pop has
            // nothing to pop — go Home via the callback instead.
            onPressed: () {
              if (widget.onBack != null) {
                widget.onBack!();
              } else {
                Navigator.of(context).maybePop();
              }
            },
          ),
          _headerAvatar(),
          const SizedBox(width: 8),
          // Header-overflow fix: the account name keeps 2/3 of the
          // flexible space so the model chip below cannot squeeze
          // it to nothing on a ~360px phone.
          Expanded(
            flex: 2,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    _account.displayName,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.edit, size: 16),
                  tooltip: 'ویرایش نام',
                  onPressed: _editProfile,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(),
                ),
              ],
            ),
          ),
          if (_settings.advancedMode)
            // Header-overflow fix: the model chip is Flexible (and
            // capped at 160px) so a long model name truncates
            // instead of pushing the ⋯ menu off-screen on a ~360px
            // phone. The ⋯ (PopupMenuButton) is a fixed child, so
            // it is always laid out. Tap behaviour unchanged.
            Flexible(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 160),
                child: InkWell(
                  onTap: _pickModel,
                  borderRadius: BorderRadius.circular(16),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                      color: const Color(0xFF26262B),
                      borderRadius: BorderRadius.circular(16),
                      border:
                          Border.all(color: Colors.white.withOpacity(0.10)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: Text(
                            _effectiveModel,
                            style: const TextStyle(
                                color: Colors.white, fontSize: 12),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const Icon(Icons.arrow_drop_down,
                            size: 16, color: Colors.white70),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          IconButton(
            icon: const Icon(Icons.phone),
            tooltip: 'گفت‌وگو با ایجنت',
            onPressed: _openWorkspace,
          ),
          IconButton(
            icon: const Icon(Icons.monitor),
            tooltip: 'دستیار کامپیوتر',
            onPressed: _openComputerAssistant,
          ),
          PopupMenuButton<String>(
            icon: const Icon(Icons.more_vert),
            onSelected: _onMenu,
            itemBuilder: (context) => [
              // The user looked for "I logged in" in this menu and
              // reported "وارد شدم اما ثبت نمیشه" — so the mark is
              // offered here too, first, while the account needs
              // login. (Same action as the card under the brief
              // and the button on the home dashboard card.)
              if (_account.status == 'needs_login' ||
                  _account.status == 'expired')
                const PopupMenuItem(
                  value: 'mark_logged_in',
                  child: Text(
                    'وارد شدم ✓',
                    style: TextStyle(
                        color: Colors.greenAccent,
                        fontWeight: FontWeight.bold),
                  ),
                ),
              PopupMenuItem(
                value: 'pin',
                child: Text(
                    _account.pinned ? 'برداشتن سنجاق' : 'سنجاق کردن'),
              ),
              PopupMenuItem(
                value: 'unread',
                child: Text(
                    _account.unread ? 'خوانده‌شده' : 'علامت خوانده‌نشده'),
              ),
              const PopupMenuItem(
                value: 'agent_lock',
                child: Text('🔒 قفل کردن اپ'),
              ),
              const PopupMenuItem(
                value: 'edit',
                child: Text('ویرایش پروفایل'),
              ),
              const PopupMenuItem(
                value: 'duplicate',
                child: Text('تکثیر'),
              ),
              const PopupMenuItem(
                value: 'copy_id',
                child: Text('کپی شناسه گفت‌وگو'),
              ),
              PopupMenuItem(
                value: 'hide',
                child:
                    Text(_account.hidden ? 'نمایش دادن' : 'پنهان کردن'),
              ),
              const PopupMenuItem(
                value: 'clear',
                child: Text('پاک کردن گفت‌وگو'),
              ),
              const PopupMenuItem(
                value: 'delete',
                child: Text(
                  'حذف ایجنت',
                  style: TextStyle(color: Colors.redAccent),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _briefCard() {
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 12, 12, 4),
      decoration: PurpleStyle.glass(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: () => setState(() => _briefExpanded = !_briefExpanded),
            borderRadius: BorderRadius.circular(PurpleStyle.cardRadius),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Row(
                children: [
                  const Icon(Icons.wb_sunny_outlined,
                      size: 18, color: PurpleStyle.lavender),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      'خلاصه روزت',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  Icon(
                    _briefExpanded
                        ? Icons.keyboard_arrow_up
                        : Icons.keyboard_arrow_down,
                    color: Colors.white70,
                  ),
                ],
              ),
            ),
          ),
          if (_briefExpanded)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
              child: _briefLoading
                  ? const Center(
                      child: Padding(
                        padding: EdgeInsets.all(8),
                        child: SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                      ),
                    )
                  : _brief.isEmpty
                      ? const Text(
                          'کاری نیست که نیاز به تو داشته باشد.',
                          style:
                              TextStyle(color: Colors.white70, fontSize: 13),
                        )
                      : Column(
                          children: [
                            for (final item in _brief)
                              InkWell(
                                onTap: () => _onBriefTap(item),
                                borderRadius: BorderRadius.circular(12),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                      vertical: 6),
                                  child: Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Icon(
                                        _briefIcon(item.kind),
                                        size: 18,
                                        color: PurpleStyle.lavender,
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              item.title,
                                              style: const TextStyle(
                                                color: Colors.white,
                                                fontSize: 13,
                                                fontWeight: FontWeight.bold,
                                              ),
                                            ),
                                            Text(
                                              item.subtitle,
                                              style: const TextStyle(
                                                color: Colors.white70,
                                                fontSize: 12,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      const Icon(
                                        Icons.chevron_left,
                                        size: 18,
                                        color: Colors.white54,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                          ],
                        ),
            ),
        ],
      ),
    );
  }

  String _dayLabel(DateTime t) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(t.year, t.month, t.day);
    final diff = today.difference(day).inDays;
    if (diff == 0) return 'امروز';
    if (diff == 1) return 'دیروز';
    return '${t.year}/${t.month}/${t.day}';
  }

  bool _sameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  Widget _dateDivider(DateTime day) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          decoration: BoxDecoration(
            color: Colors.white.withOpacity(0.06),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Text(
            _dayLabel(day),
            style: const TextStyle(color: Colors.grey, fontSize: 12),
          ),
        ),
      ),
    );
  }

  Widget _messageBubble(ChatMessage m) {
    if (m.role == 'system') {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 6),
        child: Center(
          child: Text(
            m.text,
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.grey, fontSize: 12),
          ),
        ),
      );
    }
    final isUser = m.role == 'user';
    final bubble = Container(
      constraints: BoxConstraints(
        maxWidth: MediaQuery.of(context).size.width * 0.78,
      ),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: isUser ? const Color(0xFF6B5416) : const Color(0xFF26262B),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            m.text,
            style: const TextStyle(color: Colors.white, fontSize: 15),
          ),
          if (m.attachmentName != null) ...[
            const SizedBox(height: 6),
            // The attachment is tappable: open it with the
            // system's default app, or save a copy to a
            // location the user picks.
            InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: () => _onAttachmentTap(m),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.attach_file,
                      size: 14, color: Colors.white70),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text(
                      m.attachmentName!,
                      style: const TextStyle(
                          color: Colors.white70, fontSize: 12),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 4),
                  const Icon(Icons.open_in_new,
                      size: 12, color: Colors.white54),
                ],
              ),
            ),
          ],
        ],
      ),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Column(
        crossAxisAlignment:
            isUser ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: [
          Align(
            alignment:
                isUser ? Alignment.centerRight : Alignment.centerLeft,
            child: bubble,
          ),
          Padding(
            padding: const EdgeInsets.only(top: 3),
            child: Text(
              isUser
                  ? persianRelativeTime(m.createdAt)
                  : 'ثبت‌شده از فضای کاری • ${persianRelativeTime(m.createdAt)}',
              style: const TextStyle(color: Colors.grey, fontSize: 11),
            ),
          ),
        ],
      ),
    );
  }

  Widget _deleteCard() {
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFF26262B),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.redAccent.withOpacity(0.5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'حذف ایجنت «${_account.displayName}»؟',
            style: const TextStyle(
              color: Colors.white,
              fontSize: 15,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 6),
          const Text(
            'حساب، گفت‌وگو و پروفایل مرورگرش حذف می‌شود.',
            style: TextStyle(color: Colors.white70, fontSize: 13),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: PurpleStyle.okGreen,
                    foregroundColor: Colors.black,
                  ),
                  onPressed: _deleteAgent,
                  child: const Text('تایید'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF3A3A40),
                    foregroundColor: Colors.white,
                  ),
                  onPressed: () => setState(() => _pendingDelete = false),
                  child: const Text('انصراف'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// Shown while the account is marked "needs login" (or expired):
  /// the user logs in inside the workspace, then taps «وارد شدم ✓»
  /// so the status becomes 'connected' and the brief stops saying
  /// the account needs login. Disappears once connected.
  Widget _loginStatusCard() {
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFF26262B),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white.withOpacity(0.10)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'اگر در فضای کاری وارد حساب شدید، اینجا بزنید تا وضعیت به‌روز شود و «نیاز به ورود» از خلاصه روزت برداشته شود.',
            style: TextStyle(color: Colors.white, fontSize: 14),
          ),
          const SizedBox(height: 12),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: PurpleStyle.okGreen,
              foregroundColor: Colors.black,
            ),
            onPressed: _markLoggedIn,
            child: const Text('وارد شدم ✓ (ثبت دستی)'),
          ),
        ],
      ),
    );
  }

  Widget _askCard() {
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFF26262B),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white.withOpacity(0.10)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'پیام ثبت شد — فضای کاری «${_account.displayName}» باز شود؟',
            style: const TextStyle(
              color: Colors.white,
              fontSize: 14,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: PurpleStyle.okGreen,
                    foregroundColor: Colors.black,
                  ),
                  onPressed: () {
                    setState(() => _askOpen = false);
                    _openWorkspace();
                  },
                  child: const Text('باز کردن'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF3A3A40),
                    foregroundColor: Colors.white,
                  ),
                  onPressed: () => setState(() => _askOpen = false),
                  child: const Text('بعداً'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  List<Widget> _transcriptChildren() {
    final children = <Widget>[_briefCard()];
    // While the account is marked "needs login" (or expired),
    // show the "I logged in" card right under the brief so the
    // user can mark it connected (see _loginStatusCard).
    if (_account.status == 'needs_login' ||
        _account.status == 'expired') {
      children.add(_loginStatusCard());
    }
    if (_messages.isEmpty) {
      children.add(
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 24, vertical: 48),
          child: Text(
            'هنوز پیامی نیست — پیامت را بنویس و با «ثبت پاسخ ایجنت» پاسخش را از فضای کاری ثبت کن.',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.white70, fontSize: 14),
          ),
        ),
      );
    } else {
      DateTime? lastDay;
      for (final m in _messages) {
        final day =
            DateTime(m.createdAt.year, m.createdAt.month, m.createdAt.day);
        if (lastDay == null || !_sameDay(lastDay, day)) {
          children.add(_dateDivider(m.createdAt));
          lastDay = day;
        }
        children.add(_messageBubble(m));
      }
      if (_messages.last.role == 'user') {
        // The agent never auto-replies — replies only enter by
        // pasting them («ثبت پاسخ ایجنت»), and the reply itself
        // lives in the workspace (the service's own website). So
        // the waiting state is an ACTION, not a promise: tapping
        // it opens the workspace where the reply is produced.
        children.add(
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Align(
              alignment: Alignment.centerLeft,
              child: InkWell(
                onTap: _openWorkspace,
                borderRadius: BorderRadius.circular(8),
                child: const Padding(
                  padding:
                      EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.open_in_new,
                              size: 15, color: Color(0xFFA78BFA)),
                          SizedBox(width: 6),
                          Text(
                            'برای گرفتن پاسخ، فضای کاری را باز کنید',
                            style: TextStyle(
                              color: Color(0xFFA78BFA),
                              fontSize: 13,
                            ),
                          ),
                        ],
                      ),
                      // Finding 12: say where the reply comes from.
                      SizedBox(height: 2),
                      Text(
                        'پاسخ را از سایت کپی کرده و اینجا ثبت کنید',
                        style: TextStyle(
                          color: Color(0xFFA78BFA),
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      }
    }
    if (_pendingDelete) children.add(_deleteCard());
    if (_askOpen) children.add(_askCard());
    children.add(const SizedBox(height: 12));
    return children;
  }

  Widget _bottomArea() {
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF0A0618),
        border: Border(
          top: BorderSide(color: Colors.white.withOpacity(0.08)),
        ),
      ),
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: ElevatedButton.icon(
                  icon: const Icon(Icons.edit_note, size: 18),
                  label: const Text('ثبت پاسخ ایجنت'),
                  onPressed: _showRecordReply,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.open_in_browser, size: 18),
                  label: const Text('باز کردن فضای کاری'),
                  onPressed: _openWorkspace,
                ),
              ),
            ],
          ),
          if (_pendingAttachment != null) ...[
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerRight,
              child: Chip(
                label: Text(
                  _pendingAttachment!,
                  style: const TextStyle(fontSize: 12),
                ),
                avatar: const Icon(Icons.attach_file, size: 16),
                deleteIcon: const Icon(Icons.close, size: 16),
                // Finding 10: clear BOTH attachment fields
                // together — a stale path with no name (or vice
                // versa) must never survive.
                onDeleted: () => setState(() {
                  _pendingAttachment = null;
                  _pendingAttachmentPath = null;
                }),
              ),
            ),
          ],
          const SizedBox(height: 8),
          Container(
            decoration: BoxDecoration(
              color: const Color(0xFF26262B),
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: Colors.white.withOpacity(0.10)),
            ),
            child: Row(
              children: [
                IconButton(
                  icon: const Icon(Icons.add),
                  tooltip: 'پیوست فایل',
                  onPressed: _pickAttachment,
                ),
                Expanded(
                  child: TextField(
                    controller: _composerController,
                    focusNode: _composerFocus,
                    decoration: InputDecoration(
                      hintText: 'پیام به ${_account.displayName}',
                      border: InputBorder.none,
                      contentPadding:
                          const EdgeInsets.symmetric(vertical: 10),
                    ),
                    minLines: 1,
                    maxLines: 4,
                    textInputAction: TextInputAction.send,
                    onChanged: (v) =>
                        setState(() => _canSend = v.trim().isNotEmpty),
                    onSubmitted: (_) => _send(),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.mic),
                  tooltip: 'ورودی صوتی',
                  onPressed: _showMicSheet,
                ),
                Padding(
                  padding: const EdgeInsetsDirectional.only(end: 4),
                  child: Container(
                    decoration: BoxDecoration(
                      color: _canSend
                          ? const Color(0xFFD4AF37)
                          : Colors.white.withOpacity(0.12),
                      shape: BoxShape.circle,
                    ),
                    child: IconButton(
                      icon: const Icon(Icons.arrow_upward),
                      color:
                          _canSend ? Colors.black : Colors.white54,
                      tooltip: 'ارسال',
                      onPressed: _canSend ? _send : null,
                    ),
                  ),
                ),
              ],
            ),
          ),
          // Finding 12: persistent affordance UNDER the composer —
          // the paste dialog is always one tap away, even when the
          // top "ثبت پاسخ ایجنت" row has scrolled off.
          const SizedBox(height: 8),
          TextButton.icon(
            icon: const Icon(Icons.content_paste, size: 18),
            label: const Text('ثبت پاسخ ایجنت (چسباندن)'),
            onPressed: _showRecordReply,
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AgentLockGate(
      accountId: _account.id,
      accountName: _account.displayName,
      onUnlocked: () {
        _gateUnlocked = true;
        _maybeSkipIntermediate();
      },
      child: _buildChat(context),
    );
  }

  Widget _buildChat(BuildContext context) {
    return Scaffold(
      body: Container(
        decoration:
            const BoxDecoration(gradient: PurpleStyle.pageGradient),
        child: SafeArea(
          child: Column(
            children: [
              _header(),
              Expanded(
                child: _loading
                    ? const Center(child: CircularProgressIndicator())
                    : ListView(
                        controller: _scrollController,
                        children: _transcriptChildren(),
                      ),
              ),
              _bottomArea(),
            ],
          ),
        ),
      ),
    );
  }
}
