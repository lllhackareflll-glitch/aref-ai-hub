import 'package:flutter/material.dart';
import '../services/activity_service.dart';
import 'purple_style.dart';

/// Full activity log (the bottom-nav Activity tab): every recorded
/// entry, newest first, with time + title + subtitle. The log is
/// local-only; entries are created only by real actions (account
/// added / deleted). Empty state is honest — no invented entries.
class ActivityScreen extends StatefulWidget {
  const ActivityScreen({super.key});
  @override
  State<ActivityScreen> createState() => _ActivityScreenState();
}

class _ActivityScreenState extends State<ActivityScreen> {
  final _activity = ActivityService();
  List<ActivityEntry> _entries = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final entries = await _activity.list();
    if (mounted) setState(() => _entries = entries);
  }

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      onRefresh: _load,
      color: PurpleStyle.lavender,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
        children: [
          const Text(
            'فعالیت‌ها',
            style: TextStyle(
              color: PurpleStyle.titleText,
              fontSize: 22,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            _entries.isEmpty
                ? 'فعالیت‌های شما اینجا ثبت می‌شود.'
                : '${_entries.length} مورد',
            style: const TextStyle(color: PurpleStyle.labelText),
          ),
          const SizedBox(height: 16),
          if (_entries.isEmpty)
            Container(
              padding: const EdgeInsets.symmetric(vertical: 40),
              decoration: PurpleStyle.glass(),
              child: const Center(
                child: Text(
                  'هنوز فعالیتی ثبت نشده است.',
                  style: TextStyle(color: PurpleStyle.labelText),
                ),
              ),
            )
          else
            for (final e in _entries)
              Container(
                margin: const EdgeInsets.only(bottom: 10),
                decoration: PurpleStyle.glass(radius: 16),
                // 1.1.65: ListTile's InkWell needs its own
                // Material between the decorated Container and
                // the tile, else InkState null-checks and every
                // row renders as an error card (Aref 17:12).
                child: Material(
                  type: MaterialType.transparency,
                  child: ListTile(
                  leading: Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: PurpleStyle.accent.withOpacity(0.25),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      Icons.history,
                      color: PurpleStyle.lavender,
                      size: 20,
                    ),
                  ),
                  title: Text(
                    e.title,
                    style: const TextStyle(
                      color: PurpleStyle.titleText,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  subtitle: Text(
                    e.subtitle.isEmpty
                        ? persianRelativeTime(e.time)
                        : '${e.subtitle} • ${persianRelativeTime(e.time)}',
                    style:
                        const TextStyle(color: PurpleStyle.labelText),
                  ),
                  ),
                ),
              ),
        ],
      ),
    );
  }
}
