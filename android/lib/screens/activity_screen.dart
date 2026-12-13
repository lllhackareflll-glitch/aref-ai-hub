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

  bool _showArchived = false;

  Future<void> _load() async {
    final entries = await _activity.list();
    if (mounted) setState(() => _entries = entries);
  }

  List<ActivityEntry> get _visible =>
      _entries.where((e) => e.archived == _showArchived).toList();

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
            _visible.isEmpty
                ? 'فعالیت‌های شما اینجا ثبت می‌شود.'
                : '${_visible.length} مورد',
            style: const TextStyle(color: PurpleStyle.labelText),
          ),
          const SizedBox(height: 8),
          Row(children: [
            ChoiceChip(
              label: const Text('فعالیت‌ها'),
              selected: !_showArchived,
              onSelected: (_) => setState(() => _showArchived = false),
            ),
            const SizedBox(width: 8),
            ChoiceChip(
              label: const Text('بایگانی'),
              selected: _showArchived,
              onSelected: (_) => setState(() => _showArchived = true),
            ),
          ]),
          const SizedBox(height: 16),
          if (_visible.isEmpty)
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
            for (final e in _visible)
              Dismissible(
                key: ValueKey(e.id),
                // Swipe one way = delete, other way = archive
                // (Aref 2026-12-14). RTL: startToEnd is
                // right-to-left visually; backgrounds label
                // each action so direction is never a guess.
                background: Container(
                  margin: const EdgeInsets.only(bottom: 10),
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  decoration: BoxDecoration(
                    color: Colors.orange.shade800,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  alignment: Alignment.centerRight,
                  child: const Row(mainAxisSize: MainAxisSize.min, children: [
                    Icon(Icons.archive, color: Colors.white),
                    SizedBox(width: 6),
                    Text('بایگانی', style: TextStyle(color: Colors.white)),
                  ]),
                ),
                secondaryBackground: Container(
                  margin: const EdgeInsets.only(bottom: 10),
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  decoration: BoxDecoration(
                    color: Colors.red.shade800,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  alignment: Alignment.centerLeft,
                  child: const Row(mainAxisSize: MainAxisSize.min, children: [
                    Text('حذف', style: TextStyle(color: Colors.white)),
                    SizedBox(width: 6),
                    Icon(Icons.delete, color: Colors.white),
                  ]),
                ),
                onDismissed: (direction) async {
                  setState(() => _entries.removeWhere((x) => x.id == e.id));
                  if (direction == DismissDirection.endToStart) {
                    await _activity.delete(e.id);
                  } else {
                    await _activity.archive(e.id, archived: !_showArchived);
                  }
                  _load();
                },
                child: Container(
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
              ),
        ],
      ),
    );
  }
}
