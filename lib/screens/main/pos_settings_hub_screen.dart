import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../models/auth_model.dart';
import '../../models/locale_model.dart';
import '../../models/pos_session.dart';
import '../../services/category_service.dart';
import '../../services/pos_settings_service.dart';
import '../../services/version_service.dart';
import '../../services/api_service.dart';
import '../../models/category_model.dart';
import '../../utils/mongolian_date_formatter.dart';
import '../../widgets/chat_fab.dart';
import 'support_chat_page.dart';
import 'khaalt_screen.dart';
import '../../models/sales_model.dart';
import '../../utils/app_snackbar.dart';

/// Web parity: `pages/khyanalt/tokhirgoo` — profile + org/branch settings.

DateTime? _tryParseStaffDate(dynamic v) {
  if (v == null) return null;
  if (v is DateTime) return v;
  if (v is String) {
    final t = DateTime.tryParse(v);
    if (t != null) return t;
  }
  if (v is int) {
    if (v > 2000000000000) return DateTime.fromMillisecondsSinceEpoch(v);
  }
  if (v is Map) {
    final o = v[r'$date'] ?? v['date'];
    if (o is int) return DateTime.fromMillisecondsSinceEpoch(o);
    if (o is String) return DateTime.tryParse(o);
  }
  return null;
}

IconData _posSettingsIcon(PosSettingsSection s) {
  switch (s) {
    case PosSettingsSection.personal:
      return Icons.person_outlined;
    case PosSettingsSection.baraa:
      return Icons.tune_rounded;
    case PosSettingsSection.khaalt:
      return Icons.point_of_sale_rounded;
    case PosSettingsSection.categories:
      return Icons.category_outlined;
    case PosSettingsSection.notifications:
      return Icons.notifications_outlined;
    case PosSettingsSection.ebarimt:
      return Icons.receipt_long_outlined;
    case PosSettingsSection.dans:
      return Icons.account_balance_outlined;
    case PosSettingsSection.branches:
      return Icons.storefront_outlined;
    case PosSettingsSection.chatbot:
      return Icons.smart_toy_outlined;
  }
}

String _fmtMap(dynamic v) {
  if (v is Map) {
    return (v['mn'] ?? v['mon'] ?? v['en'] ?? v.values.firstOrNull)?.toString() ?? '';
  }
  return v?.toString() ?? '';
}

String? _resolveBranchNer(Map<String, dynamic>? org, String salbariinId) {
  if (org == null) return null;
  final list = org['salbaruud'];
  if (list is! List) return null;
  for (final e in list) {
    if (e is Map && e['_id']?.toString() == salbariinId) {
      return _fmtMap(e['ner']);
    }
  }
  return null;
}
class PosSettingsHubScreen extends StatefulWidget {
  const PosSettingsHubScreen({super.key, this.showAppBar = true});

  final bool showAppBar;

  @override
  State<PosSettingsHubScreen> createState() => _PosSettingsHubScreenState();
}

enum PosSettingsSection {
  personal,
  baraa,
  khaalt,
  categories,
  notifications,
  ebarimt,
  dans,
  branches,
  chatbot,
}

class _PosSettingsHubScreenState extends State<PosSettingsHubScreen> {
  PosSettingsSection _section = PosSettingsSection.personal;

  /// Хэвтээ цэсний товч бүрийн түлхүүр. Сонгосон товч дэлгэцээс гарчихсан
  /// байвал аль хэсэгт байгаагаа мэдэхгүй болдог тул сонгох бүрд харагдах
  /// байрлал руу нь гүйлгэнэ.
  final Map<PosSettingsSection, GlobalKey> _chipKeys = {
    for (final s in PosSettingsSection.values) s: GlobalKey(),
  };

  void _selectSection(PosSettingsSection s) {
    setState(() => _section = s);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = _chipKeys[s]?.currentContext;
      if (ctx == null) return;
      Scrollable.ensureVisible(
        ctx,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOutCubic,
        alignment: 0.5,
      );
    });
  }
  Map<String, dynamic>? _baiguullaga;
  bool _loading = true;
  String? _error;

  PosSession? get _session => context.read<AuthModel>().posSession;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _reload());
  }

  Future<void> _reload() async {
    final pos = _session;
    if (pos == null) {
      setState(() {
        _loading = false;
        _error = 'pos_settings_no_session';
        _baiguullaga = null;
      });
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    final doc = await posSettingsService.fetchBaiguullaga(pos.baiguullagiinId);
    if (!mounted) return;
    setState(() {
      _loading = false;
      _baiguullaga = doc;
      if (doc == null) _error = 'pos_settings_load_failed';
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    // Admins must see every section (web `tokhirgoo` for `albanTushaal === "Admin"`);
    // the old logic showed only 2 items for `hasFullAccess`, which hid org settings.
    final sections = List<PosSettingsSection>.of(PosSettingsSection.values);

    if (!sections.contains(_section)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() => _section = sections.first);
      });
    }

    return Scaffold(
      appBar: widget.showAppBar
          ? AppBar(
              title: Text(l10n.tr('pos_settings_title')),
              actions: [
                IconButton(
                  tooltip: l10n.tr('action_refresh'),
                  onPressed: _loading ? null : _reload,
                  icon: const Icon(Icons.refresh_rounded),
                ),
              ],
            )
          : null,
      body: _session == null
          ? Center(child: Text(l10n.tr('pos_settings_no_session')))
          : _loading
              ? const Center(child: CircularProgressIndicator())
              : _error != null && _baiguullaga == null
                  ? Center(child: Text(l10n.tr(_error!)))
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (_session != null && _baiguullaga != null)
                          _SettingsContextBar(
                            l10n: l10n,
                            orgName: _baiguullaga!['ner']?.toString(),
                            branchNer: _resolveBranchNer(
                              _baiguullaga,
                              _session!.salbariinId,
                            ),
                            colorScheme: colorScheme,
                            textTheme: textTheme,
                          ),
                        Expanded(
                          child: LayoutBuilder(
                            builder: (context, constraints) {
                              final wide = constraints.maxWidth >= 720;
                              if (wide) {
                                return Row(
                                  crossAxisAlignment: CrossAxisAlignment.stretch,
                                  children: [
                                    SizedBox(
                                      width: 240,
                                      child: Material(
                                        color: colorScheme
                                            .surfaceContainerHighest
                                            .withValues(alpha: 0.5),
                                        child: ListView(
                                          padding: const EdgeInsets.symmetric(
                                            vertical: 8,
                                          ),
                                          children: [
                                            for (final s in sections)
                                              _RailTile(
                                                icon: _posSettingsIcon(s),
                                                label: posSettingsSectionLabel(
                                                    l10n, s),
                                                selected: _section == s,
                                                onTap: () => _selectSection(s),
                                              ),
                                          ],
                                        ),
                                      ),
                                    ),
                                    Expanded(
                                      child: _buildPanel(
                                        l10n,
                                        textTheme,
                                        colorScheme,
                                      ),
                                    ),
                                  ],
                                );
                              }
                              return Column(
                                children: [
                                  SizedBox(
                                    height: 52,
                                    child: ListView(
                                      scrollDirection: Axis.horizontal,
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 6,
                                      ),
                                      children: [
                                        for (final s in sections) ...[
                                          Builder(builder: (context) {
                                            final isSelected = _section == s;
                                            return Padding(
                                              key: _chipKeys[s],
                                              padding:
                                                  const EdgeInsets.only(right: 6),
                                              child: FilterChip(
                                                showCheckmark: false,
                                                selected: isSelected,
                                                elevation: isSelected ? 3 : 0,
                                                label: Text(
                                                  posSettingsSectionLabel(
                                                      l10n, s),
                                                  style: TextStyle(
                                                    fontWeight: isSelected
                                                        ? FontWeight.bold
                                                        : FontWeight.w600,
                                                    color: isSelected
                                                        ? Colors.white
                                                        : colorScheme
                                                            .onSurfaceVariant,
                                                  ),
                                                ),
                                                avatar: Icon(
                                                  _posSettingsIcon(s),
                                                  size: 18,
                                                  color: isSelected
                                                      ? Colors.white
                                                      : colorScheme
                                                          .onSurfaceVariant,
                                                ),
                                                backgroundColor:
                                                    colorScheme.surfaceContainerLow,
                                                selectedColor:
                                                    colorScheme.primary,
                                                side: BorderSide(
                                                  color: isSelected
                                                      ? colorScheme.primary
                                                      : colorScheme.outlineVariant
                                                          .withValues(alpha: 0.5),
                                                  width: isSelected ? 1.5 : 1.0,
                                                ),
                                                shape: RoundedRectangleBorder(
                                                  borderRadius:
                                                      BorderRadius.circular(20),
                                                ),
                                                onSelected: (_) =>
                                                    _selectSection(s),
                                              ),
                                            );
                                          }),
                                        ],
                                      ],
                                    ),
                                  ),
                                  Expanded(
                                    child: _buildPanel(
                                      l10n,
                                      textTheme,
                                      colorScheme,
                                    ),
                                  ),
                                ],
                              );
                            },
                          ),
                        ),
                      ],
                    ),
    );
  }

  Widget _buildPanel(
    AppLocalizations l10n,
    TextTheme textTheme,
    ColorScheme colorScheme,
  ) {
    final pos = _session!;
    final bg = _baiguullaga;
    switch (_section) {
      case PosSettingsSection.personal:
        return _PersonalSettingsPanel(
          l10n: l10n,
          pos: pos,
          onSaved: _reload,
        );
      case PosSettingsSection.baraa:
        return _CombinedBaraaBonusKhaaltPanel(
          l10n: l10n,
          baiguullaga: bg,
          baiguullagiinId: pos.baiguullagiinId,
          salbariinId: pos.salbariinId,
          onSaved: _reload,
        );
      case PosSettingsSection.khaalt:
        // Кассын хаалт (вэб «Хаалт») — өмнө нь зөвхөн борлуулалтын дэлгэцийн
        // дээд мөрөөс нээгддэг байсан.
        return KhaaltScreen(showAppBar: false, onTokhirgooChanged: _reload);
      case PosSettingsSection.categories:
        return _CategoryPanel(
          l10n: l10n,
          baiguullagiinId: pos.baiguullagiinId,
        );
      case PosSettingsSection.notifications:
        return _NotificationPanel(
          baiguullaga: bg,
          baiguullagiinId: pos.baiguullagiinId,
          onSaved: _reload,
        );
      case PosSettingsSection.ebarimt:
        return _EbarimtBranchPanel(
          l10n: l10n,
          baiguullaga: bg,
          salbariinId: pos.salbariinId,
          onSaved: _reload,
        );
      case PosSettingsSection.dans:
        return _DansListPanel(
          l10n: l10n,
          salbariinId: pos.salbariinId,
        );
      case PosSettingsSection.branches:
        return _BranchesPanel(
          l10n: l10n,
          baiguullagiinId: pos.baiguullagiinId,
        );
      case PosSettingsSection.chatbot:
        return const _ChatbotSettingsPanel();
    }
  }

}

String posSettingsSectionLabel(AppLocalizations l10n, PosSettingsSection s) {
  switch (s) {
    case PosSettingsSection.personal:
      return l10n.tr('pos_settings_nav_personal');
    case PosSettingsSection.baraa:
      return 'Бусад тохиргоо';
    case PosSettingsSection.khaalt:
      return 'Хаалт хийх';
    case PosSettingsSection.categories:
      return l10n.tr('pos_settings_nav_categories');
    case PosSettingsSection.notifications:
      return l10n.tr('pos_settings_nav_notify');
    case PosSettingsSection.ebarimt:
      return l10n.tr('pos_settings_nav_ebarimt');
    case PosSettingsSection.dans:
      return l10n.tr('pos_settings_nav_dans');
    case PosSettingsSection.branches:
      return l10n.tr('pos_settings_nav_branches');
    case PosSettingsSection.chatbot:
      return 'Чатбот';
  }
}

class _SettingsContextBar extends StatelessWidget {
  const _SettingsContextBar({
    required this.l10n,
    required this.orgName,
    required this.branchNer,
    required this.colorScheme,
    required this.textTheme,
  });

  final AppLocalizations l10n;
  final String? orgName;
  final String? branchNer;
  final ColorScheme colorScheme;
  final TextTheme textTheme;

  @override
  Widget build(BuildContext context) {
    if ((orgName == null || orgName!.isEmpty) &&
        (branchNer == null || branchNer!.isEmpty)) {
      return const SizedBox.shrink();
    }
    return Material(
      color: colorScheme.surfaceContainerHigh.withValues(alpha: 0.55),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Row(
          children: [
            Icon(
              Icons.apartment_rounded,
              size: 22,
              color: colorScheme.primary,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (orgName != null && orgName!.isNotEmpty)
                    Text(
                      orgName!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.labelSmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  if (branchNer != null && branchNer!.isNotEmpty)
                    Text(
                      '${l10n.tr('pos_settings_current_branch')}: $branchNer',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RailTile extends StatelessWidget {
  const _RailTile({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
      leading: Icon(
        icon,
        size: 22,
        color: selected
            ? colorScheme.primary
            : colorScheme.onSurfaceVariant,
      ),
      selected: selected,
      title: Text(
        label,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      onTap: onTap,
      selectedTileColor: colorScheme.primaryContainer.withValues(alpha: 0.4),
    );
  }
}

class _PersonalSettingsPanel extends StatefulWidget {
  const _PersonalSettingsPanel({
    required this.l10n,
    required this.pos,
    required this.onSaved,
  });

  final AppLocalizations l10n;
  final PosSession pos;
  final Future<void> Function() onSaved;

  @override
  State<_PersonalSettingsPanel> createState() => _PersonalSettingsPanelState();
}

class _PersonalSettingsPanelState extends State<_PersonalSettingsPanel> {
  late final TextEditingController _ovog;
  late final TextEditingController _ner;
  late final TextEditingController _register;
  late final TextEditingController _utas;
  late final TextEditingController _mail;
  late final TextEditingController _khayag;
  late final TextEditingController _nuutsUg;
  late final TextEditingController _nuutsUgDavtan;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final a = widget.pos.ajiltan;
    _ovog = TextEditingController(text: a['ovog']?.toString() ?? '');
    _ner = TextEditingController(text: a['ner']?.toString() ?? '');
    _register = TextEditingController(text: a['register']?.toString() ?? '');
    _utas = TextEditingController(text: a['utas']?.toString() ?? '');
    _mail = TextEditingController(text: a['mail']?.toString() ?? '');
    _khayag = TextEditingController(text: a['khayag']?.toString() ?? '');
    _nuutsUg = TextEditingController();
    _nuutsUgDavtan = TextEditingController();
  }

  @override
  void dispose() {
    _ovog.dispose();
    _ner.dispose();
    _register.dispose();
    _utas.dispose();
    _mail.dispose();
    _khayag.dispose();
    _nuutsUg.dispose();
    _nuutsUgDavtan.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final pw = _nuutsUg.text.trim();
    final pw2 = _nuutsUgDavtan.text.trim();
    if (pw.isNotEmpty && pw != pw2) {
      showAppSnackBar(context, widget.l10n.tr('pos_settings_pw_mismatch'));
      return;
    }
    final id = widget.pos.ajiltan['_id']?.toString() ?? widget.pos.ajiltan['id']?.toString() ?? '';
    if (id.isEmpty) return;

    final body = <String, dynamic>{
      '_id': id,
      'ovog': _ovog.text.trim(),
      'ner': _ner.text.trim(),
      'register': _register.text.trim(),
      'utas': _utas.text.trim(),
      'mail': _mail.text.trim(),
      'khayag': _khayag.text.trim(),
    };
    if (pw.isNotEmpty) {
      body['nuutsUg'] = pw;
    }

    setState(() => _saving = true);
    final ok = await posSettingsService.putAjiltan(body);
    if (!mounted) return;
    setState(() => _saving = false);
    if (ok) {
      final auth = context.read<AuthModel>();
      auth.mergePosSessionAjiltan({
        'ovog': body['ovog'],
        'ner': body['ner'],
        'register': body['register'],
        'utas': body['utas'],
        'mail': body['mail'],
        'khayag': body['khayag'],
      });
      _nuutsUg.clear();
      _nuutsUgDavtan.clear();
      showAppSnackBar(context, widget.l10n.tr('pos_settings_saved'));
      await widget.onSaved();
    } else {
      showAppSnackBar(context, widget.l10n.tr('pos_settings_save_failed'));
    }
  }

  InputDecoration _decor(String label) {
    return InputDecoration(
      labelText: label,
      border: const OutlineInputBorder(),
      isDense: true,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = widget.l10n;
    final textTheme = Theme.of(context).textTheme;
    final colorScheme = Theme.of(context).colorScheme;
    final w = MediaQuery.sizeOf(context).width;
    final twoCol = w >= 500;
    final hireDate = _tryParseStaffDate(
        widget.pos.ajiltan['ajildOrsonOgnoo']);
    final hireText = hireDate == null
        ? '—'
        : MongolianDateFormatter.formatShortDate(
            DateTime(
              hireDate.year,
              hireDate.month,
              hireDate.day,
            ),
          );

    Widget twoFields(Widget a, Widget b) {
      if (twoCol) {
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: a),
            const SizedBox(width: 12),
            Expanded(child: b),
          ],
        );
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [a, const SizedBox(height: 10), b],
      );
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      children: [
        Text(
          l10n.tr('pos_settings_personal_head'),
          style: textTheme.titleLarge?.copyWith(
            fontWeight: FontWeight.w800,
            color: colorScheme.primary,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          l10n.tr('pos_settings_photo_hint'),
          style: textTheme.bodySmall?.copyWith(
            color: colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 16),
        Text(
          l10n.tr('pos_settings_sub_basic'),
          style: textTheme.labelLarge?.copyWith(
            color: colorScheme.onSurfaceVariant,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 8),
        Card(
          margin: EdgeInsets.zero,
          elevation: 0,
          color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.35),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              children: [
                twoFields(
                  TextField(
                    controller: _ovog,
                    textCapitalization: TextCapitalization.words,
                    decoration: _decor(l10n.tr('pos_settings_ovog')),
                  ),
                  TextField(
                    controller: _ner,
                    textCapitalization: TextCapitalization.words,
                    decoration: _decor(l10n.tr('pos_settings_ner')),
                  ),
                ),
                const SizedBox(height: 10),
                twoFields(
                  TextField(
                    controller: _register,
                    decoration: _decor(l10n.tr('pos_settings_register')),
                  ),
                  InputDecorator(
                    decoration: _decor(l10n.tr('pos_settings_hire_date')),
                    child: Text(
                      hireText,
                      style: textTheme.bodyLarge,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 20),
        Text(
          l10n.tr('pos_settings_sub_password'),
          style: textTheme.labelLarge?.copyWith(
            color: colorScheme.onSurfaceVariant,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          l10n.tr('pos_settings_pw_hint'),
          style: textTheme.bodySmall?.copyWith(
            color: colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 8),
        Card(
          margin: EdgeInsets.zero,
          elevation: 0,
          color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.35),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              children: [
                TextField(
                  controller: _nuutsUg,
                  decoration: _decor(l10n.tr('pos_settings_pw_new')),
                  obscureText: true,
                  autocorrect: false,
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _nuutsUgDavtan,
                  decoration: _decor(l10n.tr('pos_settings_pw_repeat')),
                  obscureText: true,
                  autocorrect: false,
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 20),
        Text(
          l10n.tr('pos_settings_sub_contact'),
          style: textTheme.labelLarge?.copyWith(
            color: colorScheme.onSurfaceVariant,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 8),
        Card(
          margin: EdgeInsets.zero,
          elevation: 0,
          color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.35),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              children: [
                TextField(
                  controller: _utas,
                  decoration: _decor(l10n.tr('pos_settings_utas')),
                  keyboardType: TextInputType.phone,
                  inputFormatters: [
                    FilteringTextInputFormatter.digitsOnly,
                    LengthLimitingTextInputFormatter(8),
                  ],
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _mail,
                  keyboardType: TextInputType.emailAddress,
                  decoration: _decor(l10n.tr('pos_settings_mail')),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _khayag,
                  decoration: _decor(l10n.tr('pos_settings_khayag')),
                  maxLines: 3,
                  minLines: 1,
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 24),
        FilledButton.icon(
          onPressed: _saving ? null : _save,
          icon: _saving
              ? const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.save_outlined, size: 20),
          label: Text(l10n.tr('save')),
        ),
      ],
    );
  }
}

/// "Бусад тохиргоо" — бараа, бонус, хаалт ГУРАВ нь өмнө нь тус тусдаа
/// "Хадгалах" товчтой байсан тул нэг дэлгэц дээр 3 товч зэрэг харагдаж,
/// аль нь юуг хадгалахыг нь мэдэхгүй байв. Одоо НЭГ л товчоор бүгдийг нь
/// нэг дор хадгална.
class _CombinedBaraaBonusKhaaltPanel extends StatefulWidget {
  const _CombinedBaraaBonusKhaaltPanel({
    required this.l10n,
    required this.baiguullaga,
    required this.baiguullagiinId,
    required this.salbariinId,
    required this.onSaved,
  });

  final AppLocalizations l10n;
  final Map<String, dynamic>? baiguullaga;
  final String baiguullagiinId;
  final String salbariinId;
  final Future<void> Function() onSaved;

  @override
  State<_CombinedBaraaBonusKhaaltPanel> createState() =>
      _CombinedBaraaBonusKhaaltPanelState();
}

class _CombinedBaraaBonusKhaaltPanelState
    extends State<_CombinedBaraaBonusKhaaltPanel> {
  bool _baraaUne = false;
  bool _bonusAshiglakh = false;
  final _bonusKhuvi = TextEditingController();
  bool _khaalt = false;

  bool _loading = true;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _syncFromOrg();
    unawaited(_loadLoyalty());
  }

  @override
  void didUpdateWidget(covariant _CombinedBaraaBonusKhaaltPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.baiguullaga != widget.baiguullaga) {
      setState(_syncFromOrg);
    }
  }

  @override
  void dispose() {
    _bonusKhuvi.dispose();
    super.dispose();
  }

  bool get _canEditBaraaUne {
    final a = context.read<AuthModel>().posSession?.ajiltan;
    if (a == null) return false;
    if (a['AdminEsekh'] == true || a['adminEsekh'] == true) return true;
    final tok = a['tsonkhniiTokhirgoo'];
    return tok is Map && tok['uniiOorchlogch'] == true;
  }

  Map<String, dynamic>? _salbar() {
    final list = widget.baiguullaga?['salbaruud'];
    if (list is! List) return null;
    for (final e in list) {
      if (e is Map && e['_id']?.toString() == widget.salbariinId) {
        return Map<String, dynamic>.from(e);
      }
    }
    return null;
  }

  int _salbarIndex() {
    final list = widget.baiguullaga?['salbaruud'];
    if (list is! List) return -1;
    for (var i = 0; i < list.length; i++) {
      final e = list[i];
      if (e is Map && e['_id']?.toString() == widget.salbariinId) return i;
    }
    return -1;
  }

  void _syncFromOrg() {
    final tok = _salbar()?['tokhirgoo'];
    final baraa = tok is Map ? tok['baraa'] : null;
    _baraaUne = baraa is Map && baraa['baraaHudaldahUne'] == true;

    final orgTok = widget.baiguullaga?['tokhirgoo'];
    _khaalt = orgTok is Map && orgTok['khaaltAshiglakhEsekh'] == true;
  }

  Future<void> _loadLoyalty() async {
    final doc = await posSettingsService.loyaltyErkhAvya(widget.baiguullagiinId);
    if (!mounted) return;
    dynamic root = doc;
    if (root is Map && root['data'] != null) root = root['data'];
    final tok = root is Map ? root['tokhirgoo'] : null;
    final loy = tok is Map ? tok['loyalty'] : null;
    setState(() {
      if (loy is Map) {
        _bonusAshiglakh = loy['ashiglakhEsekh'] == true;
        _bonusKhuvi.text = loy['khunglukhKhuvi']?.toString() ?? '';
      }
      _loading = false;
    });
  }

  Future<void> _saveAll() async {
    final l10n = widget.l10n;
    final org = widget.baiguullaga;
    if (org == null) return;

    final pct =
        int.tryParse(_bonusKhuvi.text.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0;
    if (_bonusAshiglakh && pct <= 0) {
      showAppSnackBar(context, l10n.tr('pos_settings_bonus_percent_required'),
          variant: AppSnackVariant.error);
      return;
    }

    setState(() => _saving = true);
    var ok = true;

    final idx = _salbarIndex();
    if (idx >= 0 && _canEditBaraaUne) {
      ok = await posSettingsService.tokhirgooSalbarOruulya(
            branchIndex: idx,
            tokhirgooPayload: {
              'baiguullagiinId': org['_id']?.toString(),
              'baraa': {'baraaHudaldahUne': _baraaUne},
            },
          ) &&
          ok;
    }

    ok = await posSettingsService.loyaltyErkhOruulya(
          baiguullagiinId: widget.baiguullagiinId,
          ashiglakhEsekh: _bonusAshiglakh,
          khunglukhKhuvi: pct,
        ) &&
        ok;

    ok = await posSettingsService.tokhirgooOruulya(
          baiguullagiinId: widget.baiguullagiinId,
          tokhirgooFields: {'khaaltAshiglakhEsekh': _khaalt},
        ) &&
        ok;

    if (!mounted) return;
    setState(() => _saving = false);
    showAppSnackBar(
      context,
      ok ? l10n.tr('pos_settings_saved') : l10n.tr('pos_settings_save_failed'),
      variant: ok ? AppSnackVariant.success : AppSnackVariant.error,
    );
    if (ok) {
      // Борлуулалтын дэлгэц тохиргоогоо зөвхөн нээгдэхдээ ачаалдаг тул
      // «үнэ өөрчлөх»-ийг шууд тусгана (апп дахин нээх шаардлагагүй).
      final sales = context.read<SalesModel>();
      final ctx = sales.webTaxContext;
      if (ctx != null && _canEditBaraaUne) {
        sales.setWebTaxContext(ctx.copyWith(baraaUneOorchlokh: _baraaUne));
      }
      await widget.onSaved();
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = widget.l10n;
    final tt = Theme.of(context).textTheme;
    if (widget.baiguullaga == null) {
      return Center(child: Text(l10n.tr('pos_settings_load_failed')));
    }
    if (_loading) return const Center(child: CircularProgressIndicator());

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 32),
      children: [
        if (_canEditBaraaUne) ...[
          Text(
            l10n.tr('pos_settings_baraa_head'),
            style: tt.titleMedium?.copyWith(fontWeight: FontWeight.bold),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(l10n.tr('pos_settings_baraa_une')),
            subtitle: const Text(
                'Асаавал кассын сагсны мөр бүр дээр «Үнэ өөрчлөх» товч гарна'),
            value: _baraaUne,
            onChanged: (v) => setState(() => _baraaUne = v),
          ),
          const Divider(height: 28),
        ],
        Text(
          l10n.tr('pos_settings_bonus_head'),
          style: tt.titleMedium?.copyWith(fontWeight: FontWeight.bold),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(l10n.tr('pos_settings_bonus_use')),
          subtitle: const Text(
              'Худалдан авалтын дүнгийн хувиар харилцагчид оноо хуримтлуулна'),
          value: _bonusAshiglakh,
          onChanged: (v) => setState(() => _bonusAshiglakh = v),
        ),
        TextField(
          controller: _bonusKhuvi,
          enabled: _bonusAshiglakh,
          keyboardType: TextInputType.number,
          decoration: InputDecoration(
            labelText: l10n.tr('pos_settings_bonus_percent'),
            border: const OutlineInputBorder(),
          ),
        ),
        const Divider(height: 28),
        Text(
          l10n.tr('pos_settings_door_head'),
          style: tt.titleMedium?.copyWith(fontWeight: FontWeight.bold),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(l10n.tr('pos_settings_door_use')),
          subtitle: const Text(
              'Хаалт хийхдээ «Хаалт хийх» цэсийг ашиглана'),
          value: _khaalt,
          onChanged: (v) => setState(() => _khaalt = v),
        ),
        const SizedBox(height: 24),
        FilledButton(
          onPressed: _saving ? null : _saveAll,
          style: FilledButton.styleFrom(
            minimumSize: const Size.fromHeight(48),
          ),
          child: _saving
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text(l10n.tr('save')),
        ),
      ],
    );
  }
}

class _CategoryPanel extends StatefulWidget {
  const _CategoryPanel({required this.l10n, required this.baiguullagiinId});

  final AppLocalizations l10n;
  final String baiguullagiinId;

  @override
  State<_CategoryPanel> createState() => _CategoryPanelState();
}

class _CategoryPanelState extends State<_CategoryPanel> {
  final _svc = CategoryService();
  final _ctrl = TextEditingController();
  final _dedCtrl = TextEditingController();
  List<Category> _list = [];
  bool _loading = true;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    _dedCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final r = await _svc.getCategories(baiguullagiinId: widget.baiguullagiinId);
    if (!mounted) return;
    setState(() {
      _loading = false;
      _list = r.success ? r.categories : [];
    });
  }

  Future<void> _add() async {
    final name = _ctrl.text.trim();
    if (name.isEmpty) return;
    setState(() => _saving = true);
    final ok = await posSettingsService.angilalNemii(
      baiguullagiinId: widget.baiguullagiinId,
      angilal: name,
      dedAngilal: _dedCtrl.text.trim(),
    );
    if (!mounted) return;
    setState(() => _saving = false);
    if (ok) {
      _ctrl.clear();
      _dedCtrl.clear();
      showAppSnackBar(context, widget.l10n.tr('pos_settings_saved'));
      await _load();
    } else {
      showAppSnackBar(context, widget.l10n.tr('pos_settings_save_failed'));
    }
  }

  Future<void> _deleteCategory(Category c) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Ангилал устгах уу?'),
        content: Text('"${c.angilal}" ангилалыг устгахдаа итгэлтэй байна уу?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Болих'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFFE53935),
            ),
            child: const Text('Устгах'),
          ),
        ],
      ),
    );

    if (confirm != true) return;

    final ok = await posSettingsService.angilalUstga(c.id);
    if (!mounted) return;
    if (ok) {
      showAppSnackBar(context, 'Ангилал амжилттай устгагдлаа');
      await _load();
    } else {
      showAppSnackBar(context, widget.l10n.tr('pos_settings_save_failed'));
    }
  }

  Future<void> _showAddSubcategoryDialog(Category cat) async {
    final subCtrl = TextEditingController();
    final subName = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('${cat.angilal} — Дэд ангилал нэмэх'),
        content: TextField(
          controller: subCtrl,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'Дэд ангилалын нэр',
            hintText: 'нэр оруулна уу',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Болих'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, subCtrl.text.trim()),
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFFFF4469),
            ),
            child: const Text('Хадгалах'),
          ),
        ],
      ),
    );

    if (subName == null || subName.isEmpty) return;
    final ok = await posSettingsService.dedAngilalNemii(
      baiguullagiinId: widget.baiguullagiinId,
      angilalId: cat.id,
      angilal: cat.angilal,
      dedAngilal: subName,
    );
    if (!mounted) return;
    if (ok) {
      showAppSnackBar(context, 'Дэд ангилал нэмэгдлээ');
      await _load();
    } else {
      showAppSnackBar(context, widget.l10n.tr('pos_settings_save_failed'));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = widget.l10n;
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    if (_loading) return const Center(child: CircularProgressIndicator());
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Text(
          l10n.tr('pos_settings_categories_head'),
          style: textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 14),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: colorScheme.surfaceContainerLow,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: colorScheme.outlineVariant.withValues(alpha: 0.6),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Шинэ ангилал болон дэд ангилал нэмэх',
                style: textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.bold,
                  color: colorScheme.primary,
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _ctrl,
                decoration: InputDecoration(
                  labelText: l10n.tr('pos_settings_category_new'),
                  hintText: 'Ангилалын нэр оруулна уу',
                  filled: true,
                  border: const OutlineInputBorder(),
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 16,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _dedCtrl,
                decoration: const InputDecoration(
                  labelText: 'Дэд ангилал (сонголттой)',
                  hintText: 'Дэд ангилалын нэр оруулна уу',
                  filled: true,
                  border: OutlineInputBorder(),
                  contentPadding: EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 16,
                  ),
                ),
              ),
              const SizedBox(height: 14),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: _saving ? null : _add,
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFFFF4469),
                    foregroundColor: Colors.white,
                    minimumSize: const Size.fromHeight(48),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  child: const Text(
                    'Хадгалах',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        Text(
          'Бүртгэгдсэн ангилалууд (${_list.length})',
          style: textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 10),
        if (_list.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Text(
              'Ангилал бүртгэгдээгүй байна',
              style: textTheme.bodyMedium?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          )
        else
          for (final c in _list)
            Container(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: colorScheme.surface,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: colorScheme.outlineVariant.withValues(alpha: 0.5),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.category_rounded,
                          size: 20, color: colorScheme.primary),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          c.angilal,
                          style: textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      TextButton.icon(
                        onPressed: () => _showAddSubcategoryDialog(c),
                        icon: const Icon(Icons.add_rounded, size: 16),
                        label: const Text('Дэд ангилал'),
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                        ),
                      ),
                      IconButton(
                        onPressed: () => _deleteCategory(c),
                        icon: const Icon(Icons.delete_outline_rounded,
                            size: 20, color: Color(0xFFE53935)),
                        tooltip: 'Ангилал устгах',
                        visualDensity: VisualDensity.compact,
                      ),
                    ],
                  ),
                  if (c.subcategoryNames.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: c.subcategoryNames.map((sub) {
                        return Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: colorScheme.primaryContainer
                                .withValues(alpha: 0.4),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: colorScheme.primary
                                  .withValues(alpha: 0.3),
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(
                                Icons.check_circle_rounded,
                                size: 13,
                                color: Color(0xFF4CAF50),
                              ),
                              const SizedBox(width: 5),
                              Text(
                                sub,
                                style: textTheme.bodySmall?.copyWith(
                                  fontWeight: FontWeight.w600,
                                  color: colorScheme.onSurface,
                                ),
                              ),
                            ],
                          ),
                        );
                      }).toList(),
                    ),
                  ],
                ],
              ),
            ),
      ],
    );
  }
}

class _EbarimtBranchPanel extends StatefulWidget {
  const _EbarimtBranchPanel({
    required this.l10n,
    required this.baiguullaga,
    required this.salbariinId,
    required this.onSaved,
  });

  final AppLocalizations l10n;
  final Map<String, dynamic>? baiguullaga;
  final String salbariinId;
  final Future<void> Function() onSaved;

  @override
  State<_EbarimtBranchPanel> createState() => _EbarimtBranchPanelState();
}

class _EbarimtBranchPanelState extends State<_EbarimtBranchPanel> {
  late bool _shine;
  late bool _borluulaltNuat;
  late bool _nuatTulukh;
  late bool _autoTax;
  final _tin = TextEditingController();
  final _district = TextEditingController();
  bool _saving = false;

  /// `/ebarimtMedeelelAvya` (POS API `rest/info`) — бүртгэлтэй ТТД, салбар,
  /// дүүрэг/хорооны мэдээлэл.
  Map<String, dynamic>? _registered;

  Map<String, dynamic>? _salMap() {
    final org = widget.baiguullaga;
    if (org == null) return null;
    final list = org['salbaruud'];
    if (list is! List) return null;
    for (final e in list) {
      if (e is Map && e['_id']?.toString() == widget.salbariinId) {
        return Map<String, dynamic>.from(e);
      }
    }
    return null;
  }

  @override
  void initState() {
    super.initState();
    _pull();
    unawaited(_loadRegistered());
  }

  @override
  void didUpdateWidget(covariant _EbarimtBranchPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.baiguullaga != widget.baiguullaga) _pull();
  }

  Future<void> _loadRegistered() async {
    final orgId = widget.baiguullaga?['_id']?.toString();
    if (orgId == null || orgId.isEmpty) return;
    final info = await posSettingsService.ebarimtMedeelelAvya(
      baiguullagiinId: orgId,
      salbariinId: widget.salbariinId,
    );
    if (!mounted || info == null || info.isEmpty) return;
    setState(() => _registered = info);
  }

  void _pull() {
    final sal = _salMap();
    final t = sal?['tokhirgoo'];
    final m = t is Map ? Map<String, dynamic>.from(t) : <String, dynamic>{};
    _shine = m['eBarimtShine'] == true;
    _borluulaltNuat = m['borluulaltNUAT'] == true;
    _nuatTulukh = m['nuatTulukhEsekh'] == true;
    _autoTax = m['eBarimtAutomataarTatvarluuIlgeekh'] == true;
    _tin.text = m['merchantTin']?.toString() ?? '';
    _district.text = m['districtCode']?.toString() ?? '';
  }

  @override
  void dispose() {
    _tin.dispose();
    _district.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final org = widget.baiguullaga;
    if (org == null) return;
    final list = org['salbaruud'];
    if (list is! List) return;
    var idx = -1;
    for (var i = 0; i < list.length; i++) {
      final e = list[i];
      if (e is Map && e['_id']?.toString() == widget.salbariinId) {
        idx = i;
        break;
      }
    }
    if (idx < 0) return;
    if (_shine) {
      if (_tin.text.trim().isEmpty || _district.text.trim().isEmpty) {
        showAppSnackBar(context, widget.l10n.tr('pos_settings_ebarimt_required'));
        return;
      }
    }
    setState(() => _saving = true);
    final pl = <String, dynamic>{
      'baiguullagiinId': org['_id']?.toString(),
      'eBarimtShine': _shine,
      'borluulaltNUAT': _shine ? _borluulaltNuat : false,
      'nuatTulukhEsekh': _shine ? _nuatTulukh : false,
      'eBarimtAutomataarTatvarluuIlgeekh': _shine ? _autoTax : false,
    };
    if (_shine) {
      pl['merchantTin'] = _tin.text.trim();
      pl['districtCode'] = _district.text.trim();
    }
    final ok = await posSettingsService.tokhirgooSalbarOruulya(
      branchIndex: idx,
      tokhirgooPayload: pl,
    );
    if (!mounted) return;
    setState(() => _saving = false);
    showAppSnackBar(context, ok ? widget.l10n.tr('pos_settings_saved') : widget.l10n.tr('pos_settings_save_failed'));
    if (ok) await widget.onSaved();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = widget.l10n;
    if (widget.baiguullaga == null) {
      return Center(child: Text(l10n.tr('pos_settings_load_failed')));
    }
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Text(l10n.tr('pos_settings_ebarimt_head'), style: Theme.of(context).textTheme.titleMedium),
        SwitchListTile(title: Text(l10n.tr('pos_settings_ebarimt_shine')), value: _shine, onChanged: (v) => setState(() => _shine = v)),
        SwitchListTile(
          title: Text(l10n.tr('pos_settings_ebarimt_borluulalt_nuat')),
          value: _borluulaltNuat,
          onChanged: _shine ? (v) => setState(() => _borluulaltNuat = v) : null,
        ),
        SwitchListTile(
          title: Text(l10n.tr('pos_settings_ebarimt_nuat_pay')),
          value: _nuatTulukh,
          onChanged: _shine ? (v) => setState(() => _nuatTulukh = v) : null,
        ),
        SwitchListTile(
          title: Text(l10n.tr('pos_settings_ebarimt_auto_tax')),
          value: _autoTax,
          onChanged: _shine ? (v) => setState(() => _autoTax = v) : null,
        ),
        const SizedBox(height: 16),
        // ТТД болон дүүрэг/хорооны код нь И-Баримтын БҮРТГЭЛЭЭС ирдэг тул
        // энд гараар засахыг хориглов — буруу утга бичих нь баримтыг бүхэлд
        // нь унагаадаг.
        TextField(
          controller: _tin,
          readOnly: true,
          decoration: InputDecoration(
            labelText: l10n.tr('pos_settings_ebarimt_tin'),
            border: const OutlineInputBorder(),
            filled: true,
            suffixIcon: const Icon(Icons.lock_outline, size: 18),
          ),
        ),
        // Хоёр талбар зэрэгцэн наалдсанаас доод талбарын гарчиг нь дээд
        // талбарын хүрээтэй давхцаж, уншигдахгүй байсан.
        const SizedBox(height: 16),
        TextField(
          controller: _district,
          readOnly: true,
          decoration: InputDecoration(
            labelText: l10n.tr('pos_settings_ebarimt_district'),
            border: const OutlineInputBorder(),
            filled: true,
            suffixIcon: const Icon(Icons.lock_outline, size: 18),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          l10n.tr('pos_settings_ebarimt_locked_hint'),
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
        ),
        if (_registered != null) ...[
          const SizedBox(height: 16),
          _EbarimtRegisteredCard(
            title: l10n.tr('pos_settings_ebarimt_registered'),
            info: _registered!,
          ),
        ],
        const SizedBox(height: 20),
        FilledButton(onPressed: _saving ? null : _save, child: Text(l10n.tr('save'))),
      ],
    );
  }
}

class _DansListPanel extends StatefulWidget {
  const _DansListPanel({required this.l10n, required this.salbariinId});

  final AppLocalizations l10n;
  final String salbariinId;

  @override
  State<_DansListPanel> createState() => _DansListPanelState();
}

class _DansListPanelState extends State<_DansListPanel> {
  List<Map<String, dynamic>> _rows = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final r = await posSettingsService.fetchDansList(widget.salbariinId);
    if (!mounted) return;
    setState(() {
      _loading = false;
      _rows = r;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = widget.l10n;
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    if (_loading) return const Center(child: CircularProgressIndicator());
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Text(
          l10n.tr('pos_settings_dans_head'),
          style: textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 6),
        Text(
          l10n.tr('pos_settings_dans_hint'),
          style: textTheme.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant),
        ),
        const SizedBox(height: 16),
        if (_rows.isEmpty)
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              l10n.tr('pos_settings_dans_empty'),
              style: textTheme.bodyMedium?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          )
        else
          for (final r in _rows) ...[
            Builder(builder: (context) {
              final bankName = (r['bankniiNer'] ??
                      r['bankName'] ??
                      r['bank'] ??
                      r['bankNer'] ??
                      r['bankCode'] ??
                      r['nermshil'])
                  ?.toString()
                  .trim();
              return Container(
                margin: const EdgeInsets.only(bottom: 12),
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: colorScheme.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: colorScheme.outlineVariant.withValues(alpha: 0.6),
                  ),
                ),
                child: Row(
                  children: [
                    Container(
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(
                        color: colorScheme.primaryContainer.withValues(alpha: 0.4),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Icon(
                        Icons.account_balance_rounded,
                        color: colorScheme.primary,
                        size: 24,
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  r['dansniiNer']?.toString() ?? '—',
                                  style: textTheme.titleMedium?.copyWith(
                                    fontWeight: FontWeight.bold,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              if (bankName != null && bankName.isNotEmpty)
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 8, vertical: 3),
                                  decoration: BoxDecoration(
                                    color: colorScheme.primary.withValues(alpha: 0.1),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    bankName,
                                    style: textTheme.labelSmall?.copyWith(
                                      color: colorScheme.primary,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Row(
                            children: [
                              Text(
                                r['dugaar']?.toString() ?? '—',
                                style: textTheme.bodyMedium?.copyWith(
                                  fontWeight: FontWeight.w600,
                                  color: colorScheme.onSurfaceVariant,
                                ),
                              ),
                              if (r['valyut'] != null &&
                                  r['valyut'].toString().isNotEmpty) ...[
                                const SizedBox(width: 8),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 6, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: colorScheme.secondaryContainer
                                        .withValues(alpha: 0.5),
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                  child: Text(
                                    r['valyut'].toString(),
                                    style: textTheme.labelSmall?.copyWith(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 10,
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              );
            }),
          ],
      ],
    );
  }
}

class _BranchesPanel extends StatefulWidget {
  const _BranchesPanel({required this.l10n, required this.baiguullagiinId});

  final AppLocalizations l10n;
  final String baiguullagiinId;

  @override
  State<_BranchesPanel> createState() => _BranchesPanelState();
}

class _BranchesPanelState extends State<_BranchesPanel> {
  List<Map<String, dynamic>> _rows = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final r = await posSettingsService.fetchSalbaruud(widget.baiguullagiinId);
    if (!mounted) return;
    setState(() {
      _loading = false;
      _rows = r;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = widget.l10n;
    if (_loading) return const Center(child: CircularProgressIndicator());
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Text(l10n.tr('pos_settings_branches_head'), style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        Text(l10n.tr('pos_settings_branches_hint'), style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: 12),
        for (final b in _rows)
          Card(
            child: ListTile(
              title: Text(_fmtMap(b['ner'])),
              subtitle: Text(
                '${l10n.tr('pos_settings_utas')}: ${_fmtMap(b['utas'])}\n'
                '${l10n.tr('pos_settings_khayag')}: ${_fmtMap(b['khayag'])}',
              ),
            ),
          ),
      ],
    );
  }
}

class _VersionControlPanel extends StatefulWidget {
  const _VersionControlPanel({required this.l10n});

  final AppLocalizations l10n;

  @override
  State<_VersionControlPanel> createState() => _VersionControlPanelState();
}

class _VersionControlPanelState extends State<_VersionControlPanel> {
  final _platformController = TextEditingController(text: 'android');
  final _versionController = TextEditingController();
  final _updateUrlController = TextEditingController();
  final _messageController = TextEditingController();
  bool _isForceUpdate = false;
  String _selectedProject = 'Zevtabs';
  bool _saving = false;

  @override
  void dispose() {
    _platformController.dispose();
    _versionController.dispose();
    _updateUrlController.dispose();
    _messageController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    const baseUrl = ApiConfig.baseUrl; 

    if (_versionController.text.isEmpty) {
      showAppSnackBar(context, 'Please enter version');
      return;
    }

    setState(() => _saving = true);

    final ok = await versionService.postVersion(
      baseUrl: baseUrl,
      project: _selectedProject,
      platform: _platformController.text.trim(),
      version: _versionController.text.trim(),
      isForceUpdate: _isForceUpdate,
      updateUrl: _updateUrlController.text.trim(),
      message: _messageController.text.trim(),
    );

    if (!mounted) return;
    setState(() => _saving = false);

    if (ok) {
      showAppSnackBar(context, widget.l10n.tr('pos_settings_saved'));
    } else {
      showAppSnackBar(context, widget.l10n.tr('pos_settings_save_failed'));
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Text('App Version Control', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 16),
        DropdownButtonFormField<String>(
          value: _selectedProject,
          decoration: const InputDecoration(labelText: 'Project'),
          items: const [
            DropdownMenuItem(value: 'Zevtabs', child: Text('Zevtabs')),
            DropdownMenuItem(value: 'Amarhome', child: Text('Amarhome')),
          ],
          onChanged: (v) => setState(() => _selectedProject = v!),
        ),
        const Divider(height: 32),
        DropdownButtonFormField<String>(
          value: _platformController.text,
          decoration: const InputDecoration(labelText: 'Platform'),
          items: const [
            DropdownMenuItem(value: 'android', child: Text('Android')),
            DropdownMenuItem(value: 'ios', child: Text('iOS')),
          ],
          onChanged: (v) => setState(() => _platformController.text = v!),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _versionController,
          decoration: const InputDecoration(labelText: 'Version (e.g. 2.1.3)', border: OutlineInputBorder()),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _updateUrlController,
          decoration: const InputDecoration(labelText: 'Update URL', border: OutlineInputBorder()),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _messageController,
          maxLines: 3,
          decoration: const InputDecoration(labelText: 'Message', border: OutlineInputBorder()),
        ),
        const SizedBox(height: 12),
        SwitchListTile(
          title: const Text('Force Update'),
          value: _isForceUpdate,
          onChanged: (v) => setState(() => _isForceUpdate = v),
        ),
        const SizedBox(height: 24),
        FilledButton.icon(
          onPressed: _saving ? null : _save,
          icon: _saving 
            ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
            : const Icon(Icons.cloud_upload_outlined),
          label: const Text('Save Version'),
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Chatbot Settings Panel
// ─────────────────────────────────────────────────────────────────────────────

class _ChatbotSettingsPanel extends StatefulWidget {
  const _ChatbotSettingsPanel();

  @override
  State<_ChatbotSettingsPanel> createState() => _ChatbotSettingsPanelState();
}

class _ChatbotSettingsPanelState extends State<_ChatbotSettingsPanel> {
  bool _visible = true;
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _load();
    chatFabNotifier.addListener(_onExternal);
  }

  @override
  void dispose() {
    chatFabNotifier.removeListener(_onExternal);
    super.dispose();
  }

  void _onExternal() {
    if (!mounted) return;
    setState(() => _visible = chatFabNotifier.value);
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      _visible = prefs.getBool('chat_fab_visible') ?? true;
      _loaded = true;
    });
  }

  Future<void> _toggle(bool v) async {
    setState(() => _visible = v);
    // Sync global notifier (ChatFab listens to it).
    chatFabNotifier.removeListener(_onExternal);
    chatFabNotifier.value = v;
    chatFabNotifier.addListener(_onExternal);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('chat_fab_visible', v);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    if (!_loaded) {
      return const Center(child: CircularProgressIndicator());
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // ── Header ──────────────────────────────────────────────────────
          Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: [Color(0xFFFF4469), Color(0xFFff6b8a)],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  borderRadius: BorderRadius.circular(12),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x44FF4469),
                      blurRadius: 10,
                      offset: Offset(0, 4),
                    ),
                  ],
                ),
                child: const Icon(
                  Icons.support_agent_rounded,
                  color: Colors.white,
                  size: 24,
                ),
              ),
              const SizedBox(width: 14),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Чатбот',
                    style: textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  Text(
                    'Тусламж & Дэмжлэгийн товч',
                    style: textTheme.bodySmall?.copyWith(
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 24),

          // ── Toggle card ──────────────────────────────────────────────────
          Material(
            color: cs.surfaceContainerLow,
            borderRadius: BorderRadius.circular(14),
            child: InkWell(
              onTap: () => _toggle(!_visible),
              borderRadius: BorderRadius.circular(14),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                    horizontal: 16, vertical: 14),
                child: Row(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: _visible
                            ? const Color(0xFFFF4469).withValues(alpha: 0.12)
                            : cs.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(
                        _visible
                            ? Icons.visibility_rounded
                            : Icons.visibility_off_rounded,
                        color: _visible
                            ? const Color(0xFFFF4469)
                            : cs.onSurfaceVariant,
                        size: 20,
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Чатбот товч харуулах',
                            style: textTheme.bodyLarge?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          Text(
                            'Нүүр дэлгэц дээр хөдөлдөг товч гарна',
                            style: textTheme.bodySmall?.copyWith(
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Switch(
                      value: _visible,
                      onChanged: _toggle,
                      activeThumbColor: const Color(0xFFFF4469),
                    ),
                  ],
                ),
              ),
            ),
          ),

          const SizedBox(height: 16),

          // ── Чат нээх ─────────────────────────────────────────────────────
          // Хөвдөг товчийг унтраасан үед чатбот руу орох өөр зам байдаггүй
          // байсан тул тохиргооноос шууд нээх боломж.
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const SupportChatPage()),
              ),
              icon: const Icon(Icons.chat_bubble_outline_rounded, size: 20),
              label: const Text(
                'Чат нээх',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFFFF4469),
                foregroundColor: Colors.white,
                minimumSize: const Size.fromHeight(48),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
            ),
          ),

          const SizedBox(height: 16),

          // ── Info tip ─────────────────────────────────────────────────────
          Material(
            color: cs.surfaceContainerLow,
            borderRadius: BorderRadius.circular(14),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.info_outline_rounded,
                    size: 20,
                    color: cs.primary,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Хэрэглэх заавар',
                          style: textTheme.labelLarge?.copyWith(
                            fontWeight: FontWeight.w700,
                            color: cs.primary,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          '• Товчийг чирч байрлуулна уу\n'
                          '• Дэлгэцийн доод хэсэг рүү чирвэл устгагдана\n'
                          '• Товчийг дахин харуулахыг хүсвэл энэ тохиргооноос асаана уу\n'
                          '• Товчгүйгээр ч дээрх "Чат нээх"-ээр орж болно',
                          style: textTheme.bodySmall?.copyWith(
                            color: cs.onSurfaceVariant,
                            height: 1.6,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}


/// И-Баримтын бүртгэлээс ирсэн (засагддаггүй) мэдээллийн хайрцаг.
class _EbarimtRegisteredCard extends StatelessWidget {
  const _EbarimtRegisteredCard({required this.title, required this.info});

  final String title;
  final Map<String, dynamic> info;

  static const _labels = <String, String>{
    'merchantTin': 'ТТД',
    'tin': 'ТТД',
    'name': 'Байгууллагын нэр',
    'merchantName': 'Байгууллагын нэр',
    'branchNo': 'Салбарын дугаар',
    'districtCode': 'Дүүрэг/хорооны код',
    'districtName': 'Дүүрэг/хороо',
    'posId': 'ПОС дугаар',
    'posNo': 'ПОС дугаар',
    'registerNo': 'Регистрийн дугаар',
    'vatPayer': 'НӨАТ төлөгч',
    'version': 'Хувилбар',
  };

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final rows = <MapEntry<String, String>>[];
    void collect(Map<dynamic, dynamic> m) {
      for (final e in m.entries) {
        final key = e.key.toString();
        final v = e.value;
        if (v is Map) {
          collect(v);
          continue;
        }
        if (v == null || v is List) continue;
        final text = v.toString().trim();
        if (text.isEmpty) continue;
        final label = _labels[key];
        if (label == null) continue;
        rows.add(MapEntry(label, text));
      }
    }

    collect(info);
    if (rows.isEmpty) return const SizedBox.shrink();

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.6)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: tt.titleSmall?.copyWith(fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 8),
          for (final r in rows)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 150,
                    child: Text(
                      r.key,
                      style: tt.bodySmall
                          ?.copyWith(color: cs.onSurfaceVariant),
                    ),
                  ),
                  Expanded(
                    child: Text(
                      r.value,
                      style: tt.bodyMedium
                          ?.copyWith(fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}


/// Мэдэгдэл — өдөр тутмын орлогын SMS хүлээн авах дугаар, цаг, төрөл.
/// Вэбийн Тохиргоо → Мэдэгдэл (`UtasBurtgel.js`)-тэй ижил талбарууд,
/// `/tokhirgooOruulya`-аар хадгална. SMS үйлчилгээний түлхүүр, и-мэйлийн
/// нууц үг зэрэг нэвтрэх мэдээллийг вэбээс тохируулна.
class _NotificationPanel extends StatefulWidget {
  const _NotificationPanel({
    required this.baiguullaga,
    required this.baiguullagiinId,
    required this.onSaved,
  });

  final Map<String, dynamic>? baiguullaga;
  final String baiguullagiinId;
  final Future<void> Function() onSaved;

  @override
  State<_NotificationPanel> createState() => _NotificationPanelState();
}

class _NotificationPanelState extends State<_NotificationPanel> {
  static const _tsaguud = ['07:00', '09:00', '20:00', '22:00'];

  final _utasCtrl = TextEditingController();
  List<String> _dugaaruud = [];
  String? _tsag;
  bool _system = false;
  bool _dans = false;
  bool _saving = false;
  bool _turshij = false;

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(covariant _NotificationPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.baiguullaga != widget.baiguullaga) setState(_sync);
  }

  @override
  void dispose() {
    _utasCtrl.dispose();
    super.dispose();
  }

  void _sync() {
    final tok = widget.baiguullaga?['tokhirgoo'];
    final t = tok is Map ? tok : const {};
    final d = t['msgAvakhDugaar'];
    _dugaaruud = d is List
        ? d.map((e) => e.toString()).where((e) => e.isNotEmpty).toList()
        : <String>[];
    final ts = t['msgAvakhTsag']?.toString();
    _tsag = _tsaguud.contains(ts) ? ts : null;
    final turul = t['msgAvakhTurul']?.toString() ?? '';
    _system = turul == 'bugd' || turul == 'system';
    _dans = turul == 'bugd' || turul == 'dans';
  }

  String get _turul => _system && _dans
      ? 'bugd'
      : _system
          ? 'system'
          : _dans
              ? 'dans'
              : '';

  void _dugaarNemekh() {
    final v = _utasCtrl.text.replaceAll(RegExp(r'[^0-9]'), '');
    if (v.length < 8) {
      showAppSnackBar(context, 'Утасны дугаар буруу байна',
          variant: AppSnackVariant.warning);
      return;
    }
    if (_dugaaruud.contains(v)) {
      showAppSnackBar(context, 'Энэ дугаар бүртгэгдсэн байна',
          variant: AppSnackVariant.warning);
      return;
    }
    setState(() {
      _dugaaruud.add(v);
      _utasCtrl.clear();
    });
  }

  Future<void> _khadgalakh() async {
    setState(() => _saving = true);
    final ok = await posSettingsService.tokhirgooOruulya(
      baiguullagiinId: widget.baiguullagiinId,
      tokhirgooFields: {
        'msgAvakhTurul': _turul,
        'msgAvakhDugaar': _dugaaruud,
        if (_tsag != null) 'msgAvakhTsag': _tsag,
      },
    );
    if (!mounted) return;
    setState(() => _saving = false);
    showAppSnackBar(
      context,
      ok ? 'Амжилттай хадгаллаа' : 'Хадгалахад алдаа гарлаа',
      variant: ok ? AppSnackVariant.success : AppSnackVariant.error,
    );
    if (ok) await widget.onSaved();
  }

  /// Орлогын SMS-ийг одоо туршиж илгээнэ (вэбийн «Туршиж илгээх»).
  Future<void> _turshijIlgeekh() async {
    setState(() => _turshij = true);
    try {
      final r = await posApiService.post<dynamic>(
        '/orlogoMsgIlgeeye',
        body: {'baiguullagiinId': widget.baiguullagiinId},
        parser: (d) => d,
      );
      if (!mounted) return;
      final data = r.data;
      if (r.success && data is Map && data['amjilttai'] == true) {
        final dugaar = (data['dugaaruud'] as List?)?.join(', ') ?? '';
        showAppSnackBar(context, 'Орлогын мэдээ илгээлээ: $dugaar',
            variant: AppSnackVariant.success);
      } else {
        showAppSnackBar(context, r.message ?? 'Илгээхэд алдаа гарлаа',
            variant: AppSnackVariant.error);
      }
    } catch (e) {
      if (mounted) {
        showAppSnackBar(context, e.toString(), variant: AppSnackVariant.error);
      }
    } finally {
      if (mounted) setState(() => _turshij = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tt = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    if (widget.baiguullaga == null) {
      return const Center(child: Text('Тохиргоо ачаалж чадсангүй'));
    }
    final khadgalsanDugaar = (() {
      final tok = widget.baiguullaga?['tokhirgoo'];
      final d = tok is Map ? tok['msgAvakhDugaar'] : null;
      return d is List && d.isNotEmpty;
    })();

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 32),
      children: [
        Text('Мэдэгдэл',
            style: tt.titleMedium?.copyWith(fontWeight: FontWeight.bold)),
        const SizedBox(height: 4),
        Text(
          'Өдөр бүрийн орлогын мэдээг доорх дугааруудад SMS-ээр илгээнэ.',
          style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
        ),
        const SizedBox(height: 16),
        Text('Хүлээн авах дугаар',
            style: tt.labelLarge?.copyWith(fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        if (_dugaaruud.isEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text('Дугаар бүртгээгүй байна',
                style: tt.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
          ),
        for (final d in _dugaaruud)
          Card(
            margin: const EdgeInsets.only(bottom: 6),
            child: ListTile(
              dense: true,
              leading: const Icon(Icons.phone_iphone_rounded),
              title: Text(d),
              trailing: IconButton(
                tooltip: 'Устгах',
                icon: Icon(Icons.delete_outline, color: cs.error),
                onPressed: () => setState(() => _dugaaruud.remove(d)),
              ),
            ),
          ),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _utasCtrl,
                keyboardType: TextInputType.phone,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: const InputDecoration(
                  hintText: 'Утасны дугаар',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                onSubmitted: (_) => _dugaarNemekh(),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton.tonalIcon(
              onPressed: _dugaarNemekh,
              icon: const Icon(Icons.add_rounded),
              label: const Text('Нэмэх'),
            ),
          ],
        ),
        const Divider(height: 32),
        Text('Хүлээн авах цаг',
            style: tt.labelLarge?.copyWith(fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          children: [
            for (final t in _tsaguud)
              ChoiceChip(
                label: Text(t),
                selected: _tsag == t,
                onSelected: (_) => setState(() => _tsag = t),
              ),
          ],
        ),
        const Divider(height: 32),
        Text('Мэдээнд орох дүн',
            style: tt.labelLarge?.copyWith(fontWeight: FontWeight.w700)),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Системд бүртгэгдсэн дүн'),
          value: _system,
          onChanged: (v) => setState(() => _system = v),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Дансанд орсон дүн'),
          value: _dans,
          onChanged: (v) => setState(() => _dans = v),
        ),
        const SizedBox(height: 16),
        FilledButton(
          onPressed: _saving ? null : _khadgalakh,
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
          child: _saving
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2))
              : const Text('Хадгалах'),
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: _turshij || !khadgalsanDugaar ? null : _turshijIlgeekh,
          icon: _turshij
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.send_rounded),
          label: const Text('Туршиж илгээх'),
          style:
              OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(44)),
        ),
        if (!khadgalsanDugaar)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              'Туршиж илгээхийн өмнө дугаараа хадгална уу.',
              style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
            ),
          ),
      ],
    );
  }
}
