import 'package:flutter/foundation.dart';

import 'api_client.dart';
import 'reminder_service.dart';
import 'remote_config_service.dart';

/// One row of «خلاصه روزت» (Your brief).
///
/// Every item comes from REAL local data only — accounts that need
/// the user, due reminders, conferences waiting for a decision,
/// and the active announcement. Nothing is ever invented here.
class BriefItem {
  final String title;
  final String subtitle;

  /// 'login' | 'reminder' | 'conference' | 'announcement'
  final String kind;

  /// Account id / reminder id / conference id / announcement id.
  final String? refId;

  const BriefItem({
    required this.title,
    required this.subtitle,
    required this.kind,
    this.refId,
  });
}

/// Builds «خلاصه روزت» from real data only. Never throws: on any
/// failure it returns whatever was collected so far (possibly []).
/// An empty list means the UI shows the honest line
/// 'کاری نیست که نیاز به تو داشته باشد.'
class BriefService {
  static Future<List<BriefItem>> load() async {
    final items = <BriefItem>[];
    try {
      final api = ApiClient();

      // Accounts that need the user (login / expired).
      try {
        final accounts = await api.listAccounts();
        for (final a in accounts) {
          if (a.status == 'needs_login' || a.status == 'expired') {
            items.add(BriefItem(
              title: 'نیاز به تو: ${a.displayName}',
              subtitle: 'این حساب نیاز به ورود دارد.',
              kind: 'login',
              refId: a.id,
            ));
          }
        }
      } catch (_) {
        // One source failing must not kill the whole brief.
      }

      // Conferences waiting for the user.
      try {
        final rooms = await api.listConferences();
        for (final room in rooms) {
          if (room.stage == 'voting') {
            items.add(BriefItem(
              title: 'کنفرانس ${room.title} منتظر رای است',
              subtitle: 'اعضا رای داده‌اند — نتیجه را مشخص کن.',
              kind: 'conference',
              refId: room.id,
            ));
          } else if (room.stage == 'discussion' && room.turns.isNotEmpty) {
            items.add(BriefItem(
              title: 'کنفرانس ${room.title} در حال بحث است',
              subtitle: '${room.turns.length} پیام ثبت شده است.',
              kind: 'conference',
              refId: room.id,
            ));
          }
        }
      } catch (_) {}

      // Due reminders.
      try {
        final due = await ReminderStore().due();
        for (final r in due) {
          items.add(BriefItem(
            title: r.title,
            subtitle: r.message.isEmpty ? 'یادآوری' : r.message,
            kind: 'reminder',
            refId: r.id,
          ));
        }
      } catch (_) {}

      // Active announcement (null-safe: none active → no item).
      // A stale cached copy (D40) is shown with its date, never
      // silently dropped when offline.
      try {
        final announcement = await RemoteConfigService.fetchAnnouncement();
        if (announcement != null) {
          final stale = RemoteConfigService.lastAnnouncementStale;
          items.add(BriefItem(
            title: announcement.title,
            subtitle: announcement.body +
                (stale && announcement.date.isNotEmpty
                    ? ' (${announcement.date})'
                    : ''),
            kind: 'announcement',
            refId: announcement.id,
          ));
        }
      } catch (e) {
        debugPrint('BriefService: announcement load failed: $e');
      }
    } catch (_) {
      // Never throw: return what was collected (possibly []).
    }
    return items;
  }
}
