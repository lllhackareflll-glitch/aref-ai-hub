/// Pure navigation routing for the narrow (phone) layout and the
/// dashboard stat cards (1.1.70).
///
/// Bug fixed: tapping «چت» in the new dashboard's bottom nav only
/// flipped `_showHome` to false, which rendered the OLD sidebar
/// menu — the old dashboard leaking into the new style. The chats
/// tab now has its own view, and this resolver is the single
/// place that decides what the narrow layout shows, so no tab can
/// land on the old menu while the new style is selected.
enum NarrowView { dashboard, chats, oldMenu }

/// Resolve the narrow-layout view.
///
/// - New style: chats tab -> [NarrowView.chats] (new-style chat
///   list), otherwise the new dashboard. The old menu is NEVER
///   returned in the new style.
/// - Old style: always the old menu (its first page), exactly as
///   before — the bottom nav only exists in the new style.
NarrowView resolveNarrowView({
  required bool dashboardStyleNew,
  required bool showHome,
  required bool showChats,
}) {
  if (!dashboardStyleNew) return NarrowView.oldMenu;
  if (showChats) return NarrowView.chats;
  return NarrowView.dashboard;
}

/// Where each dashboard stat card («مشاهده بیشتر») must land.
/// 1.1.70: these were rotated — «پیام‌های جدید» opened the active
/// agents list, «اپ‌های فعال» opened conferences, and
/// «ایجنت‌های فعال» opened finished conferences.
enum StatDestination { notifications, activeApps, activeAgents, success }

StatDestination statDestinationFor(String label) {
  switch (label) {
    case 'پیام‌های جدید':
      return StatDestination.notifications;
    case 'اپ‌های فعال':
      return StatDestination.activeApps;
    case 'ایجنت‌های فعال':
      return StatDestination.activeAgents;
    default:
      return StatDestination.success;
  }
}

/// Back-history stack (1.1.74, Aref 06:27 video): back
/// toggled dashboard <-> chats forever because the bottom
/// «برگشت» at home (nothing to pop) switched TO chats and
/// back at chats switched home. Now back walks the actual
/// visited views one step at a time, never loops, and at
/// home with empty history it exits (null).
class NavHistory {
  final List<NarrowView> _stack = [NarrowView.dashboard];
  NarrowView get current => _stack.last;
  int get depth => _stack.length;

  /// Record a user navigation to [view]. Consecutive
  /// duplicates and A->B->A bounce entries collapse.
  void visit(NarrowView view) {
    if (view == current) return;
    if (_stack.length >= 2 && _stack[_stack.length - 2] == view) {
      _stack.removeLast();
      return;
    }
    _stack.add(view);
    if (_stack.length > 20) _stack.removeAt(1);
  }

  /// One step back. Returns the view to show, or null at
  /// home with nothing behind it (caller exits/pops route).
  NarrowView? back() {
    if (_stack.length <= 1) return null;
    _stack.removeLast();
    return current;
  }
}
