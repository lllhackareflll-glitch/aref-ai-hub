import 'package:flutter/material.dart';

import '../models/account.dart';
import '../services/api_client.dart';
import '../services/provider_urls.dart';
import '../services/templates.dart';
import 'agent_chat_screen.dart';
import 'conference_screen.dart';
import 'purple_style.dart';

/// Templates page: free ready-made agent templates (one tap reviews
/// and creates a real agent) and conference templates (one tap
/// opens the real conference creation flow). Nothing here is
/// invented — every card leads to a real create flow, and every
/// template in the catalogs is shown.
class TemplatesScreen extends StatefulWidget {
  const TemplatesScreen({super.key});

  @override
  State<TemplatesScreen> createState() => _TemplatesScreenState();
}

class _TemplatesScreenState extends State<TemplatesScreen> {
  final _api = ApiClient();

  /// 0 = agent templates, 1 = conference templates.
  int _tab = 0;

  /// Review sheet for an agent template: provider, model,
  /// instructions, an editable name, a VPN-only switch, and the
  /// create button at the BOTTOM of the sheet. On success the
  /// sheet closes, a SnackBar confirms, and the new agent's chat
  /// replaces this screen.
  Future<void> _reviewAgentTemplate(AgentTemplate template) async {
    final pageContext = context;
    final nameController = TextEditingController(text: template.name);
    bool requireVpn = false;
    bool creating = false;
    await showModalBottomSheet<void>(
      context: pageContext,
      isScrollControlled: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (sheetStateContext, setSheetState) => Directionality(
          textDirection: TextDirection.rtl,
          child: Padding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.of(sheetStateContext).viewInsets.bottom,
            ),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 48,
                        height: 48,
                        decoration: BoxDecoration(
                          color: Color(template.color).withOpacity(0.25),
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          template.icon,
                          color: Color(template.color),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          template.name,
                          style: const TextStyle(
                            color: PurpleStyle.titleText,
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                          color: PurpleStyle.warnAmber,
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: const Text(
                          'رایگان',
                          style: TextStyle(
                            color: PurpleStyle.bgMid,
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'سرویس: ${providerLabels[template.provider] ?? template.provider}',
                    style: const TextStyle(color: PurpleStyle.labelText),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'مدل: ${template.model.isEmpty ? 'خودکار' : template.model}',
                    style: const TextStyle(color: PurpleStyle.labelText),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    template.instructions,
                    style: const TextStyle(color: PurpleStyle.titleText),
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: nameController,
                    style: const TextStyle(color: PurpleStyle.titleText),
                    decoration: const InputDecoration(
                      labelText: 'نام ایجنت',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 8),
                  SwitchListTile(
                    title: const Text(
                      'فقط با فیلترشکن باز شود',
                      style: TextStyle(color: PurpleStyle.titleText),
                    ),
                    subtitle: const Text(
                      'اگر فیلترشکن وصل نباشد، این ایجنت اصلاً باز نمی‌شود.',
                      style: TextStyle(color: PurpleStyle.labelText),
                    ),
                    value: requireVpn,
                    onChanged: (v) => setSheetState(() => requireVpn = v),
                  ),
                  const SizedBox(height: 16),
                  // Create button — at the BOTTOM of the sheet.
                  ElevatedButton(
                    onPressed: creating
                        ? null
                        : () async {
                            setSheetState(() => creating = true);
                            final name = nameController.text.trim();
                            try {
                              final AgentAccount created =
                                  await createAgentFromTemplate(
                                _api,
                                template,
                                name: name.isEmpty ? template.name : name,
                                requireVpn: requireVpn,
                              );
                              if (!pageContext.mounted) return;
                              Navigator.pop(sheetContext);
                              ScaffoldMessenger.of(pageContext).showSnackBar(
                                SnackBar(
                                  content: Text(
                                      'ایجنت «${created.displayName}» ساخته شد.'),
                                ),
                              );
                              Navigator.pushReplacement(
                                pageContext,
                                MaterialPageRoute(
                                  builder: (_) =>
                                      AgentChatScreen(account: created),
                                ),
                              );
                            } catch (e) {
                              setSheetState(() => creating = false);
                              if (pageContext.mounted) {
                                ScaffoldMessenger.of(pageContext).showSnackBar(
                                  SnackBar(
                                    content: Text('ساخت ایجنت ناموفق بود: $e'),
                                  ),
                                );
                              }
                            }
                          },
                    style: ElevatedButton.styleFrom(
                      backgroundColor: PurpleStyle.warnAmber,
                      foregroundColor: PurpleStyle.bgMid,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                    ),
                    child: Text(
                      creating ? 'در حال ساخت…' : 'ساخت ایجنت',
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    nameController.dispose();
  }

  /// A conference template opens the real conference creation
  /// dialog, pre-filled with the template's title and brief and
  /// with the suggested members (the user's accounts whose
  /// provider is one of the template's suggested providers)
  /// pre-selected. On success the room is created for real.
  Future<void> _openConferenceTemplate(ConferenceTemplate template) async {
    List<String> suggested = [];
    try {
      final accounts = await ApiClient().listAccounts();
      suggested = accounts
          .where((a) => template.suggestedProviders.contains(a.providerSlug))
          .map((a) => a.id)
          .toList();
    } catch (_) {
      // No accounts to suggest — the dialog still opens and the
      // user picks members (or adds an account) there.
    }
    final created = await showCreateConferenceDialog(
      context,
      initialTitle: template.name,
      initialBrief: template.brief,
      initialMemberIds: suggested,
    );
    if (created && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('کنفرانس ساخته شد.')),
      );
    }
  }

  Widget _segmentedControl() {
    Widget tabButton(String label, int value) {
      final selected = _tab == value;
      return Expanded(
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: () => setState(() => _tab = value),
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 12),
            decoration: BoxDecoration(
              color: selected
                  ? PurpleStyle.accent
                  : Colors.white.withOpacity(0.05),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Text(
              label,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: selected ? Colors.white : PurpleStyle.labelText,
                fontWeight:
                    selected ? FontWeight.bold : FontWeight.normal,
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      decoration: PurpleStyle.glass(radius: 16),
      padding: const EdgeInsets.all(4),
      child: Row(
        children: [
          tabButton('قالب‌های ایجنت', 0),
          const SizedBox(width: 4),
          tabButton('قالب‌های کنفرانس', 1),
        ],
      ),
    );
  }

  Widget _agentCard(AgentTemplate template) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: PurpleStyle.glass(),
      child: InkWell(
        borderRadius: BorderRadius.circular(PurpleStyle.cardRadius),
        onTap: () => _reviewAgentTemplate(template),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: Color(template.color).withOpacity(0.25),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  template.icon,
                  color: Color(template.color),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      template.name,
                      style: const TextStyle(
                        color: PurpleStyle.titleText,
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      template.description,
                      style: const TextStyle(
                          color: PurpleStyle.labelText, fontSize: 13),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      providerLabels[template.provider] ?? template.provider,
                      style: const TextStyle(
                          color: PurpleStyle.faintText, fontSize: 12),
                    ),
                  ],
                ),
              ),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: PurpleStyle.warnAmber,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: const Text(
                  'رایگان',
                  style: TextStyle(
                    color: PurpleStyle.bgMid,
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _conferenceCard(ConferenceTemplate template) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: PurpleStyle.glass(),
      child: InkWell(
        borderRadius: BorderRadius.circular(PurpleStyle.cardRadius),
        onTap: () => _openConferenceTemplate(template),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: Color(template.color).withOpacity(0.25),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  template.icon,
                  color: Color(template.color),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      template.name,
                      style: const TextStyle(
                        color: PurpleStyle.titleText,
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      template.description,
                      style: const TextStyle(
                          color: PurpleStyle.labelText, fontSize: 13),
                    ),
                  ],
                ),
              ),
              const Icon(Icons.chevron_left, color: PurpleStyle.labelText),
            ],
          ),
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
          title: const Text('قالب‌ها'),
          // Explicit back button (top of the page).
          leading: IconButton(
            icon: const Icon(Icons.arrow_back),
            tooltip: 'بازگشت',
            onPressed: () => Navigator.of(context).pop(),
          ),
        ),
        body: Container(
          decoration: const BoxDecoration(
            gradient: PurpleStyle.pageGradient,
          ),
          child: Column(
            children: [
              // Segmented control — top of the page.
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                child: _segmentedControl(),
              ),
              // Free note — top, under the control.
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 12, 16, 0),
                child: Text(
                  'همه قالب‌ها رایگان‌اند و با سرویس‌هایی که وارد شده‌اید کار می‌کنند.',
                  style: TextStyle(color: PurpleStyle.labelText),
                  textAlign: TextAlign.center,
                ),
              ),
              const SizedBox(height: 8),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                  children: [
                    if (_tab == 0) ...[
                      if (agentTemplates.isEmpty)
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 24),
                          child: Text(
                            'هنوز قالب ایجنتی اضافه نشده است.',
                            style:
                                TextStyle(color: PurpleStyle.labelText),
                            textAlign: TextAlign.center,
                          ),
                        )
                      else
                        for (final t in agentTemplates) _agentCard(t),
                    ] else ...[
                      if (conferenceTemplates.isEmpty)
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 24),
                          child: Text(
                            'هنوز قالب کنفرانسی اضافه نشده است.',
                            style:
                                TextStyle(color: PurpleStyle.labelText),
                            textAlign: TextAlign.center,
                          ),
                        )
                      else
                        for (final t in conferenceTemplates)
                          _conferenceCard(t),
                    ],
                    PurpleStyle.developerCredit(),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
