import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../data/payment_display_config.dart';
import '../../models/auth_model.dart';
import '../../models/locale_model.dart';
import '../../models/sales_model.dart';
import 'zarlaga_screen.dart';
import '../../services/guilgee_service.dart';
import '../../services/hudaldan_avalt_service.dart';
import '../../services/toololt_service.dart';
import '../../utils/mnt_amount_formatter.dart';
import '../../utils/mongolian_date_formatter.dart';
import '../../widgets/completed_sale_detail_sheet.dart';
import '../../widgets/parked_guilgee_sheet.dart';
import '../../widgets/app_date_range_filter_button.dart';

String _fmtMnt(double v) => MntAmountFormatter.formatTugrik(v);

/// Sale detail bottom sheet — same modal shell as [showKhaaltModal] (`completed_sale_detail_sheet.dart`).
void showPOSCompletedSaleSheet(
  BuildContext context,
  CompletedSale sale,
  AppLocalizations l10n,
) =>
    showCompletedSaleDetailSheet(context, sale);

/// Best-effort label from `guilgeeniiTuukh.ajiltan` (id/ner only on older rows).
String? _saleStaffCaption(Map<String, dynamic>? a) {
  if (a == null || a.isEmpty) return null;
  final ner = a['ner'] ?? a['name'];
  if (ner != null && ner.toString().trim().isNotEmpty) {
    return ner.toString().trim();
  }
  final login = a['burtgeliinDugaar'];
  if (login != null && login.toString().trim().isNotEmpty) {
    return login.toString().trim();
  }
  final id = a['id'] ?? a['_id'];
  if (id != null && id.toString().trim().isNotEmpty) {
    return id.toString().trim();
  }
  return null;
}

enum _HistoryDocType {
  sales('Борлуулалт', Icons.point_of_sale_rounded),
  returns('Буцаалт', Icons.assignment_return_outlined),
  purchase('Худалдан авалт', Icons.shopping_cart_outlined),
  expense('Зарлага', Icons.output_rounded),
  inventoryCount('Тооллого', Icons.fact_check_outlined),
  movement('Хөдөлгөөн', Icons.swap_horiz_rounded);

  const _HistoryDocType(this.label, this.icon);
  final String label;
  final IconData icon;
}

enum _ReturnSubType {
  sales('Борлуулалт'),
  purchase('Худалдан авалт');

  const _ReturnSubType(this.label);
  final String label;
}

class SalesHistoryScreen extends StatefulWidget {
  const SalesHistoryScreen({super.key, this.showAppBar = true});

  /// False when shown inside [MainScreen] (shell already shows [sales_history]).
  final bool showAppBar;

  @override
  State<SalesHistoryScreen> createState() => _SalesHistoryScreenState();
}

class _SalesHistoryScreenState extends State<SalesHistoryScreen> {
  final HudaldanAvaltService _orlogoZarlagaService = HudaldanAvaltService();
  final ToololtService _toololtService = ToololtService();

  _HistoryDocType _docType = _HistoryDocType.sales;
  _ReturnSubType _returnSubType = _ReturnSubType.sales;
  Future<GuilgeeListResult>? _remoteFuture;
  Future<HudaldanAvaltPageResult>? _orlogoZarlagaFuture;
  Future<ToololtListResult>? _toololtFuture;
  String? _lastSessionKey;
  String? _lastOtherSessionKey;
  int _refreshGen = 0;

  late DateTimeRange _range = _defaultRange();

  static DateTimeRange _defaultRange() {
    final n = DateTime.now();
    return DateTimeRange(
      start: DateTime(n.year, n.month, 1),
      end: DateTime(n.year, n.month + 1, 0, 23, 59, 59),
    );
  }

  bool _inRange(DateTime ts) {
    final d = ts.toLocal();
    return !d.isBefore(_range.start) && !d.isAfter(_range.end);
  }

  List<CompletedSale> _applyDateFilter(List<CompletedSale> list) {
    return list.where((s) => _inRange(s.timestamp)).toList();
  }

  Widget _docTypeFilterBar(ColorScheme colorScheme, TextTheme textTheme) {
    return SizedBox(
      height: 46,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(12, 6, 12, 4),
        itemCount: _HistoryDocType.values.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final t = _HistoryDocType.values[index];
          final selected = t == _docType;
          return Material(
            color: selected ? colorScheme.primary : colorScheme.surface,
            borderRadius: BorderRadius.circular(20),
            child: InkWell(
              borderRadius: BorderRadius.circular(20),
              onTap: () {
                if (_docType == t) return;
                setState(() {
                  _docType = t;
                  _lastSessionKey = null;
                  _lastOtherSessionKey = null;
                });
              },
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: selected
                        ? colorScheme.primary
                        : colorScheme.outlineVariant.withValues(alpha: 0.7),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      t.icon,
                      size: 16,
                      color: selected
                          ? colorScheme.onPrimary
                          : colorScheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      t.label,
                      style: textTheme.labelMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: selected
                            ? colorScheme.onPrimary
                            : colorScheme.onSurface,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _dateFilterBar(AppLocalizations l10n) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 4),
      child: AppDateRangeFilterButton(
        range: _range,
        onPressed: (picked) => setState(() {
          _range = picked;
          _lastOtherSessionKey = null;
        }),
      ),
    );
  }

  Widget _bodyWithDateFilter(
    AppLocalizations l10n,
    Widget inner, {
    Widget? belowFilter,
  }) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _docTypeFilterBar(colorScheme, textTheme),
        _dateFilterBar(l10n),
        if (belowFilter != null) belowFilter,
        Expanded(child: inner),
      ],
    );
  }

  Widget? _parkedQueueBanner(
    BuildContext context,
    AuthModel auth,
    AppLocalizations l10n,
    ColorScheme colorScheme,
    TextTheme textTheme,
  ) {
    if (!auth.canSubmitPosSales || auth.posSession == null) return null;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
      child: Material(
        color: colorScheme.primaryContainer.withValues(alpha: 0.42),
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => showParkedGuilgeeSheet(context),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            child: Row(
              children: [
                Icon(
                  Icons.inventory_2_outlined,
                  color: colorScheme.primary,
                  size: 26,
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        l10n.tr('pos_park_queue'),
                        style: textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        l10n.tr('pos_park_queue_banner_hint'),
                        style: textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                          height: 1.35,
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(
                  Icons.chevron_right_rounded,
                  color: colorScheme.onSurfaceVariant,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  static String? _resolveAjiltanId(AuthModel auth) {
    final u = auth.currentUser?.id.trim();
    if (u != null && u.isNotEmpty) return u;
    final pos = auth.posSession;
    if (pos == null) return null;
    final m = pos.ajiltan;
    final fromMap = m['_id']?.toString().trim() ?? m['id']?.toString().trim();
    if (fromMap != null && fromMap.isNotEmpty) return fromMap;
    return null;
  }

  List<CompletedSale> _mergeRemoteAndLocal(
    List<CompletedSale> remote,
    List<CompletedSale> local,
  ) {
    final ids = remote.map((e) => e.id).toSet();
    final extra = local.where((s) => !ids.contains(s.id)).toList();
    return [...remote, ...extra];
  }

  Future<void> _onRefresh(
    AuthModel auth,
    bool allowRemote,
  ) async {
    if (!allowRemote || auth.posSession == null) return;
    setState(() {
      _refreshGen++;
      _lastSessionKey = null;
      _lastOtherSessionKey = null;
    });
    await Future<void>.delayed(Duration.zero);
    if (!mounted) return;
    try {
      if (_docType == _HistoryDocType.sales ||
          (_docType == _HistoryDocType.returns &&
              _returnSubType == _ReturnSubType.sales)) {
        if (_remoteFuture != null) await _remoteFuture;
      } else if (_docType == _HistoryDocType.inventoryCount) {
        if (_toololtFuture != null) await _toololtFuture;
      } else {
        if (_orlogoZarlagaFuture != null) await _orlogoZarlagaFuture;
      }
    } catch (_) {}
  }

  OrlogoZarlagaDocType? get _orlogoZarlagaDocType {
    switch (_docType) {
      case _HistoryDocType.purchase:
        return OrlogoZarlagaDocType.purchase;
      case _HistoryDocType.returns:
        return _returnSubType == _ReturnSubType.purchase
            ? OrlogoZarlagaDocType.purchaseReturn
            : null;
      case _HistoryDocType.expense:
        return OrlogoZarlagaDocType.expense;
      case _HistoryDocType.movement:
        return OrlogoZarlagaDocType.movement;
      case _HistoryDocType.sales:
      case _HistoryDocType.inventoryCount:
        return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final l10n = AppLocalizations.of(context);
    final auth = context.watch<AuthModel>();
    final sales = context.watch<SalesModel>();

    final allow = auth.staffAccess.allowsSalesHistory;
    final pos = auth.posSession;
    final ajiltanId = _resolveAjiltanId(auth);

    final isGuilgeeTab = _docType == _HistoryDocType.sales ||
        (_docType == _HistoryDocType.returns &&
            _returnSubType == _ReturnSubType.sales);

    if (isGuilgeeTab) {
      final returnsOnly = _docType == _HistoryDocType.returns;
      final sessionKey = (allow && pos != null)
          ? '${pos.baiguullagiinId}|${pos.salbariinId}|$ajiltanId|$returnsOnly|$_refreshGen'
          : null;

      if (sessionKey != _lastSessionKey) {
        _lastSessionKey = sessionKey;
        _remoteFuture = (allow && pos != null)
            ? guilgeeService.listGuilgeeniiTuukh(
                baiguullagiinId: pos.baiguullagiinId,
                salbariinId: pos.salbariinId,
                ajiltanId: ajiltanId,
                returnsOnly: returnsOnly,
              )
            : null;
      }
    } else if (allow && pos != null) {
      final otherKey =
          '${pos.baiguullagiinId}|${pos.salbariinId}|${_docType.name}|${_returnSubType.name}|${_range.start.millisecondsSinceEpoch}|${_range.end.millisecondsSinceEpoch}|$_refreshGen';
      if (otherKey != _lastOtherSessionKey) {
        _lastOtherSessionKey = otherKey;
        final ozType = _orlogoZarlagaDocType;
        if (ozType != null) {
          _orlogoZarlagaFuture = _orlogoZarlagaService.fetchPage(
            baiguullagiinId: pos.baiguullagiinId,
            salbariinId: pos.salbariinId,
            ognooFrom: _range.start,
            ognooTo: _range.end,
            docType: ozType,
          );
        } else if (_docType == _HistoryDocType.inventoryCount) {
          _toololtFuture = _toololtService.listToollogs(
            baiguullagiinId: pos.baiguullagiinId,
            salbariinId: pos.salbariinId,
          );
        }
      }
    }

    final canRemote = allow &&
        pos != null &&
        (isGuilgeeTab
            ? _remoteFuture != null
            : (_orlogoZarlagaFuture != null || _toololtFuture != null));

    return Scaffold(
      backgroundColor: colorScheme.surfaceContainerLowest,
      appBar: widget.showAppBar
          ? AppBar(
              title: Column(
                crossAxisAlignment: CrossAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    l10n.tr('sales_history'),
                    style: textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  Text(
                    l10n.tr('sales_history_subtitle'),
                    style: textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
              centerTitle: true,
              actions: [
                if (auth.canSubmitPosSales && auth.posSession != null)
                  IconButton(
                    tooltip: l10n.tr('pos_park_queue'),
                    onPressed: () => showParkedGuilgeeSheet(context),
                    icon: const Icon(Icons.inventory_2_outlined),
                  ),
                if (canRemote)
                  IconButton(
                    tooltip: l10n.tr('sales_history_refresh'),
                    onPressed: () => _onRefresh(auth, true),
                    icon: const Icon(Icons.refresh_rounded),
                  ),
              ],
            )
          : null,
      body: _buildBody(
        context,
        colorScheme,
        textTheme,
        l10n,
        auth,
        sales,
        canRemote,
      ),
    );
  }

  Widget _buildBody(
    BuildContext context,
    ColorScheme colorScheme,
    TextTheme textTheme,
    AppLocalizations l10n,
    AuthModel auth,
    SalesModel sales,
    bool canRemote,
  ) {
    final isSales = _docType == _HistoryDocType.sales;
    final isReturns = _docType == _HistoryDocType.returns;
    final returnSubFilter = isReturns
        ? Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
            child: Row(
              children: _ReturnSubType.values.map((sub) {
                final selected = sub == _returnSubType;
                return Expanded(
                  child: Padding(
                    padding: EdgeInsets.only(
                      right: sub == _ReturnSubType.sales ? 4 : 0,
                      left: sub == _ReturnSubType.purchase ? 4 : 0,
                    ),
                    child: ChoiceChip(
                      label: SizedBox(
                        width: double.infinity,
                        child: Text(sub.label, textAlign: TextAlign.center),
                      ),
                      selected: selected,
                      onSelected: (_) {
                        if (_returnSubType == sub) return;
                        setState(() {
                          _returnSubType = sub;
                          _lastSessionKey = null;
                          _lastOtherSessionKey = null;
                        });
                      },
                    ),
                  ),
                );
              }).toList(),
            ),
          )
        : null;
    final parkedBanner = isSales
        ? _parkedQueueBanner(context, auth, l10n, colorScheme, textTheme)
        : returnSubFilter;

    if (!isSales &&
        !(isReturns && _returnSubType == _ReturnSubType.sales)) {
      if (auth.posSession == null) {
        return _bodyWithDateFilter(
          l10n,
          _emptyDocMessage(
            colorScheme,
            textTheme,
            l10n.tr('sales_history_offline_hint'),
            Icons.info_outline_rounded,
          ),
          belowFilter: returnSubFilter,
        );
      }
      if (_docType == _HistoryDocType.inventoryCount) {
        return _bodyWithDateFilter(
          l10n,
          _buildToololtBody(context, colorScheme, textTheme, l10n, auth),
        );
      }
      return _bodyWithDateFilter(
        l10n,
        _buildOrlogoZarlagaBody(context, colorScheme, textTheme, l10n, auth),
        belowFilter: isReturns
            ? returnSubFilter
            : (_docType == _HistoryDocType.expense &&
                    (auth.staffAccess.allowsZarlaga ||
                        auth.staffAccess.allowsBaraaOrlogokh))
                ? Padding(
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
                child: SizedBox(
                  width: double.infinity,
                  child: FilledButton.tonalIcon(
                    onPressed: () async {
                      final ok = await Navigator.push<bool>(
                        context,
                        MaterialPageRoute(
                          builder: (_) => const ZarlagaScreen(),
                        ),
                      );
                      if (ok == true && mounted) {
                        _onRefresh(auth, true);
                      }
                    },
                    icon: const Icon(Icons.add_rounded, size: 18),
                    label: const Text('Шинэ зарлага'),
                  ),
                ),
              )
            : null,
      );
    }

    if (!auth.staffAccess.allowsSalesHistory) {
      final raw = isSales ? sales.salesHistory : const <CompletedSale>[];
      final filtered = _applyDateFilter(raw);
      return _bodyWithDateFilter(
        l10n,
        _salesScrollable(
          context,
          filtered,
          colorScheme,
          textTheme,
          l10n,
          canRemote: false,
          onRefresh: null,
          sourceCountBeforeFilter: raw.length,
        ),
        belowFilter: parkedBanner,
      );
    }
    if (auth.posSession == null || _remoteFuture == null) {
      final raw = isSales ? sales.salesHistory : const <CompletedSale>[];
      final filtered = _applyDateFilter(raw);
      return _bodyWithDateFilter(
        l10n,
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
              child: Material(
                color: colorScheme.primaryContainer.withValues(alpha: 0.35),
                borderRadius: BorderRadius.circular(12),
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Row(
                    children: [
                      Icon(Icons.info_outline_rounded,
                          color: colorScheme.primary, size: 22),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          l10n.tr('sales_history_offline_hint'),
                          style: textTheme.bodyMedium?.copyWith(
                            color: colorScheme.onSurface,
                            height: 1.35,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            Expanded(
              child: _salesScrollable(
                context,
                filtered,
                colorScheme,
                textTheme,
                l10n,
                canRemote: false,
                onRefresh: null,
                sourceCountBeforeFilter: raw.length,
              ),
            ),
          ],
        ),
        belowFilter: parkedBanner,
      );
    }

    return _bodyWithDateFilter(
      l10n,
      FutureBuilder<GuilgeeListResult>(
        future: _remoteFuture,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting &&
              !snapshot.hasData) {
            return Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const CircularProgressIndicator(),
                  const SizedBox(height: 16),
                  Text(
                    l10n.tr('sales_history_loading'),
                    style: textTheme.bodyMedium?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            );
          }
          final result = snapshot.data;
          if (result != null && result.success) {
            final merged = isSales
                ? _mergeRemoteAndLocal(result.sales, sales.salesHistory)
                : result.sales;
            final filtered = _applyDateFilter(merged);
            return _salesScrollable(
              context,
              filtered,
              colorScheme,
              textTheme,
              l10n,
              canRemote: canRemote,
              onRefresh: canRemote ? () => _onRefresh(auth, true) : null,
              sourceCountBeforeFilter: merged.length,
            );
          }
          if (result != null && !result.success) {
            final raw = isSales ? sales.salesHistory : const <CompletedSale>[];
            final filtered = _applyDateFilter(raw);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
                  child: Material(
                    color: colorScheme.errorContainer.withValues(alpha: 0.45),
                    borderRadius: BorderRadius.circular(12),
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Row(
                        children: [
                          Icon(Icons.error_outline_rounded,
                              color: colorScheme.error, size: 22),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              result.error ??
                                  l10n.tr('sales_history_load_error'),
                              style: textTheme.bodyMedium?.copyWith(
                                color: colorScheme.onErrorContainer,
                                height: 1.35,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: _salesScrollable(
                    context,
                    filtered,
                    colorScheme,
                    textTheme,
                    l10n,
                    canRemote: canRemote,
                    onRefresh: canRemote ? () => _onRefresh(auth, true) : null,
                    sourceCountBeforeFilter: raw.length,
                  ),
                ),
              ],
            );
          }
          final raw = sales.salesHistory;
          final filtered = _applyDateFilter(raw);
          return _salesScrollable(
            context,
            filtered,
            colorScheme,
            textTheme,
            l10n,
            canRemote: canRemote,
            onRefresh: canRemote ? () => _onRefresh(auth, true) : null,
            sourceCountBeforeFilter: raw.length,
          );
        },
      ),
      belowFilter: parkedBanner,
    );
  }

  Widget _salesScrollable(
    BuildContext context,
    List<CompletedSale> list,
    ColorScheme colorScheme,
    TextTheme textTheme,
    AppLocalizations l10n, {
    required bool canRemote,
    required Future<void> Function()? onRefresh,
    required int sourceCountBeforeFilter,
  }) {
    final filteredEmpty = list.isEmpty &&
        sourceCountBeforeFilter > 0;
    if (list.isEmpty) {
      final empty = _emptyState(
        colorScheme,
        textTheme,
        l10n,
        filteredEmpty: filteredEmpty,
      );
      if (onRefresh == null) return empty;
      return RefreshIndicator(
        onRefresh: onRefresh,
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverFillRemaining(hasScrollBody: false, child: empty),
          ],
        ),
      );
    }

    final grouped = _groupSalesByDate(list);
    final slivers = <Widget>[];
    for (final g in grouped) {
      slivers.add(
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 20, 16, 8),
            child: _DateHeader(date: g.date, l10n: l10n),
          ),
        ),
      );
      slivers.add(
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          sliver: SliverList(
            delegate: SliverChildBuilderDelegate(
              (context, i) => Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: _SaleCard(sale: g.sales[i], l10n: l10n),
              ),
              childCount: g.sales.length,
            ),
          ),
        ),
      );
    }
    slivers.add(const SliverToBoxAdapter(child: SizedBox(height: 24)));

    final scroll = CustomScrollView(
      physics: const AlwaysScrollableScrollPhysics(
        parent: BouncingScrollPhysics(),
      ),
      slivers: slivers,
    );

    if (onRefresh == null) return scroll;
    return RefreshIndicator(
      onRefresh: onRefresh,
      child: scroll,
    );
  }

  Widget _emptyState(
    ColorScheme colorScheme,
    TextTheme textTheme,
    AppLocalizations l10n, {
    bool filteredEmpty = false,
  }) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: filteredEmpty
                    ? colorScheme.surfaceContainerHighest
                        .withValues(alpha: 0.8)
                    : colorScheme.primaryContainer.withValues(alpha: 0.4),
                shape: BoxShape.circle,
              ),
              child: Icon(
                filteredEmpty
                    ? Icons.filter_alt_outlined
                    : Icons.receipt_long_rounded,
                size: 56,
                color: filteredEmpty
                    ? colorScheme.onSurfaceVariant
                    : colorScheme.primary,
              ),
            ),
            const SizedBox(height: 24),
            Text(
              filteredEmpty
                  ? l10n.tr('sales_filter_no_matches')
                  : l10n.tr('no_sales_history'),
              textAlign: TextAlign.center,
              style: textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
                color: colorScheme.onSurface,
              ),
            ),
            if (!filteredEmpty) ...[
              const SizedBox(height: 8),
              Text(
                l10n.tr('complete_sale_to_see'),
                textAlign: TextAlign.center,
                style: textTheme.bodyMedium?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                  height: 1.4,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  List<_DateGroup> _groupSalesByDate(List<CompletedSale> sales) {
    final groups = <DateTime, List<CompletedSale>>{};

    for (final sale in sales) {
      final local = sale.timestamp.toLocal();
      final date = DateTime(local.year, local.month, local.day);
      groups.putIfAbsent(date, () => []);
      groups[date]!.add(sale);
    }

    final sortedDates = groups.keys.toList()..sort((a, b) => b.compareTo(a));

    return sortedDates
        .map((date) => _DateGroup(
              date: date,
              sales: groups[date]!
                ..sort((a, b) => b.timestamp.compareTo(a.timestamp)),
            ))
        .toList();
  }

  Widget _emptyDocMessage(
    ColorScheme colorScheme,
    TextTheme textTheme,
    String message,
    IconData icon,
  ) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: colorScheme.primaryContainer.withValues(alpha: 0.35),
                shape: BoxShape.circle,
              ),
              child: Icon(icon, size: 48, color: colorScheme.primary),
            ),
            const SizedBox(height: 16),
            Text(
              message,
              textAlign: TextAlign.center,
              style: textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w700,
                color: colorScheme.onSurface,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildOrlogoZarlagaBody(
    BuildContext context,
    ColorScheme colorScheme,
    TextTheme textTheme,
    AppLocalizations l10n,
    AuthModel auth,
  ) {
    return FutureBuilder<HudaldanAvaltPageResult>(
      future: _orlogoZarlagaFuture,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting &&
            !snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final res = snapshot.data;
        if (res == null || !res.ok) {
          return _emptyDocMessage(
            colorScheme,
            textTheme,
            res?.error ?? l10n.tr('sales_history_load_error'),
            Icons.error_outline_rounded,
          );
        }
        final rows = res.rows;
        if (rows.isEmpty) {
          return RefreshIndicator(
            onRefresh: () => _onRefresh(auth, true),
            child: CustomScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: _emptyDocMessage(
                    colorScheme,
                    textTheme,
                    '${_docType.label} баримт олдсонгүй',
                    _docType.icon,
                  ),
                ),
              ],
            ),
          );
        }

        final grouped = <DateTime, List<HudaldanAvaltRow>>{};
        for (final row in rows) {
          final local = row.ognoo.toLocal();
          final d = DateTime(local.year, local.month, local.day);
          grouped.putIfAbsent(d, () => []).add(row);
        }
        final dates = grouped.keys.toList()..sort((a, b) => b.compareTo(a));

        final slivers = <Widget>[];
        for (final date in dates) {
          final dayRows = grouped[date]!
            ..sort((a, b) => b.ognoo.compareTo(a.ognoo));
          slivers.add(
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 20, 16, 8),
                child: _DateHeader(date: date, l10n: l10n),
              ),
            ),
          );
          slivers.add(
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              sliver: SliverList(
                delegate: SliverChildBuilderDelegate(
                  (context, i) => Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: _OrlogoZarlagaDocCard(
                      row: dayRows[i],
                      docType: _docType,
                    ),
                  ),
                  childCount: dayRows.length,
                ),
              ),
            ),
          );
        }
        slivers.add(const SliverToBoxAdapter(child: SizedBox(height: 24)));

        return RefreshIndicator(
          onRefresh: () => _onRefresh(auth, true),
          child: CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(
              parent: BouncingScrollPhysics(),
            ),
            slivers: slivers,
          ),
        );
      },
    );
  }

  Widget _buildToololtBody(
    BuildContext context,
    ColorScheme colorScheme,
    TextTheme textTheme,
    AppLocalizations l10n,
    AuthModel auth,
  ) {
    return FutureBuilder<ToololtListResult>(
      future: _toololtFuture,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting &&
            !snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final res = snapshot.data;
        if (res == null || !res.success) {
          return _emptyDocMessage(
            colorScheme,
            textTheme,
            res?.error ?? l10n.tr('sales_history_load_error'),
            Icons.error_outline_rounded,
          );
        }
        final rows = res.rows.where((r) {
          final ts = r.ekhelsenOgnoo ?? r.duussanOgnoo;
          return ts == null || _inRange(ts);
        }).toList();

        if (rows.isEmpty) {
          return RefreshIndicator(
            onRefresh: () => _onRefresh(auth, true),
            child: CustomScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: _emptyDocMessage(
                    colorScheme,
                    textTheme,
                    'Тооллогын баримт олдсонгүй',
                    _HistoryDocType.inventoryCount.icon,
                  ),
                ),
              ],
            ),
          );
        }

        return RefreshIndicator(
          onRefresh: () => _onRefresh(auth, true),
          child: ListView.separated(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
            physics: const AlwaysScrollableScrollPhysics(
              parent: BouncingScrollPhysics(),
            ),
            itemCount: rows.length,
            separatorBuilder: (_, __) => const SizedBox(height: 10),
            itemBuilder: (context, i) => _ToololtDocCard(row: rows[i]),
          ),
        );
      },
    );
  }
}

class _DateGroup {
  final DateTime date;
  final List<CompletedSale> sales;

  _DateGroup({required this.date, required this.sales});
}

class _DateHeader extends StatelessWidget {
  final DateTime date;
  final AppLocalizations l10n;

  const _DateHeader({required this.date, required this.l10n});

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final colorScheme = Theme.of(context).colorScheme;

    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final yesterday = today.subtract(const Duration(days: 1));

    final String label;
    if (date == today) {
      label = l10n.tr('today_label');
    } else     if (date == yesterday) {
      label = l10n.tr('yesterday');
    } else {
      final lang = Localizations.localeOf(context).languageCode;
      label = lang == 'mn'
          ? MongolianDateFormatter.formatSalesHistorySectionDate(date)
          : DateFormat('EEEE, MMM d, y').format(date);
    }

    return Row(
      children: [
        Container(
          width: 4,
          height: 18,
          decoration: BoxDecoration(
            color: colorScheme.primary,
            borderRadius: BorderRadius.circular(4),
          ),
        ),
        const SizedBox(width: 10),
        Text(
          label,
          style: textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.w800,
            color: colorScheme.primary,
            letterSpacing: 0.2,
          ),
        ),
      ],
    );
  }
}

class _SaleCard extends StatelessWidget {
  final CompletedSale sale;
  final AppLocalizations l10n;

  const _SaleCard({required this.sale, required this.l10n});

  int get _pieceCount =>
      sale.items.fold<int>(0, (sum, item) => sum + item.quantity);

  Color _paymentColor(String method, ColorScheme cs) {
    switch (method) {
      case 'cash':
        return const Color(0xFF91C713);
      case 'card':
        return const Color(0xFF1E637C);
      case 'qpay':
        return const Color(0xFFF59E0B);
      case 'toki':
        return const Color(0xFFE6C200);
      case 'account':
        return const Color(0xFF1E637C);
      case 'credit':
        return const Color(0xFFF59E0B);
      default:
        return cs.primary;
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final paymentIcon = PaymentDisplayConfig.iconForMethod(sale.paymentMethod);
    final lang = Localizations.localeOf(context).languageCode;
    final paymentLabel = lang == 'mn'
        ? PaymentDisplayConfig.labelMn(sale.paymentMethod)
        : PaymentDisplayConfig.labelEn(sale.paymentMethod);
    final linesLabel = l10n
        .tr('sales_history_lines_count')
        .replaceAll('{n}', '${sale.items.length}');
    final staffCaption = _saleStaffCaption(sale.ajiltan);
    final payColor = _paymentColor(sale.paymentMethod, colorScheme);

    return Material(
      color: colorScheme.surface,
      elevation: 0,
      shadowColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: colorScheme.outlineVariant.withValues(alpha: 0.65),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => showPOSCompletedSaleSheet(context, sale, l10n),
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(0, 0, 0, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // ── Top section ──────────────────────────────────────────
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 14, 14, 10),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // POS icon with payment-tinted bg
                    Container(
                      width: 46,
                      height: 46,
                      decoration: BoxDecoration(
                        color: payColor.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(13),
                      ),
                      child: Icon(
                        Icons.point_of_sale_rounded,
                        color: payColor,
                        size: 24,
                      ),
                    ),
                    const SizedBox(width: 12),
                    // Order ID + time
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            sale.id,
                            style: textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w800,
                              letterSpacing: -0.2,
                              color: colorScheme.onSurface,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 4),
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              Icon(
                                Icons.access_time_rounded,
                                size: 12,
                                color: colorScheme.onSurfaceVariant,
                              ),
                              const SizedBox(width: 4),
                              Text(
                                MongolianDateFormatter.formatTime(
                                    sale.timestamp,
                                    seconds: true),
                                style: textTheme.bodySmall?.copyWith(
                                  color: colorScheme.onSurface,
                                  fontWeight: FontWeight.w600,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures()
                                  ],
                                ),
                              ),
                            ],
                          ),
                          if (staffCaption != null) ...[
                            const SizedBox(height: 3),
                            Row(
                              children: [
                                Icon(
                                  Icons.person_outline_rounded,
                                  size: 12,
                                  color: colorScheme.onSurfaceVariant,
                                ),
                                const SizedBox(width: 3),
                                Expanded(
                                  child: Text(
                                    staffCaption,
                                    style: textTheme.bodySmall?.copyWith(
                                      color: colorScheme.onSurfaceVariant,
                                      fontWeight: FontWeight.w500,
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ],
                      ),
                    ),
                    // Amount + payment method
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      mainAxisAlignment: MainAxisAlignment.start,
                      children: [
                        Text(
                          _fmtMnt(sale.total),
                          style: textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w900,
                            color: colorScheme.primary,
                            fontFeatures: const [
                              FontFeature.tabularFigures()
                            ],
                          ),
                        ),
                        const SizedBox(height: 5),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 7, vertical: 3),
                          decoration: BoxDecoration(
                            color: payColor.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                paymentIcon,
                                size: 11,
                                color: payColor,
                              ),
                              const SizedBox(width: 3),
                              Text(
                                paymentLabel,
                                style: textTheme.labelSmall?.copyWith(
                                  color: payColor,
                                  fontWeight: FontWeight.w700,
                                  fontSize: 10,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (sale.ebarimtAvsan || sale.nhhat > 0.009) ...[
                          const SizedBox(height: 4),
                          Wrap(
                            spacing: 4,
                            runSpacing: 4,
                            alignment: WrapAlignment.end,
                            children: [
                              if (sale.ebarimtAvsan)
                                _SaleTag(
                                  icon: Icons.receipt_rounded,
                                  label: l10n.tr('ebarimt_badge'),
                                  color: colorScheme.primary,
                                  background: colorScheme.primaryContainer
                                      .withValues(alpha: 0.5),
                                  textTheme: textTheme,
                                ),
                              if (sale.nhhat > 0.009)
                                _SaleTag(
                                  icon: Icons.local_fire_department_rounded,
                                  label: 'НХАТ',
                                  color: colorScheme.tertiary,
                                  background: colorScheme.tertiaryContainer
                                      .withValues(alpha: 0.5),
                                  textTheme: textTheme,
                                ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),

              // ── Bottom strip ─────────────────────────────────────────
              Container(
                decoration: BoxDecoration(
                  color: colorScheme.surfaceContainerLowest,
                  border: Border(
                    top: BorderSide(
                      color: colorScheme.outlineVariant.withValues(alpha: 0.5),
                      width: 1,
                    ),
                  ),
                ),
                padding: const EdgeInsets.fromLTRB(14, 8, 6, 8),
                child: Row(
                  children: [
                    Icon(
                      Icons.shopping_bag_outlined,
                      size: 14,
                      color: colorScheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: 5),
                    Expanded(
                      child: Text(
                        '$linesLabel · $_pieceCount ${l10n.tr('items_count')}',
                        style: textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                    TextButton.icon(
                      onPressed: () =>
                          showPOSCompletedSaleSheet(context, sale, l10n),
                      icon: const Icon(Icons.chevron_right_rounded, size: 16),
                      label: Text(l10n.tr('view_details')),
                      style: TextButton.styleFrom(
                        iconColor: colorScheme.primary,
                        foregroundColor: colorScheme.primary,
                        padding:
                            const EdgeInsets.symmetric(horizontal: 10),
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        textStyle: textTheme.labelMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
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

/// Small pill badge for e-barimt / НХАТ flags on a [_SaleCard].
class _SaleTag extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  final Color background;
  final TextTheme textTheme;

  const _SaleTag({
    required this.icon,
    required this.label,
    required this.color,
    required this.background,
    required this.textTheme,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 10, color: color),
          const SizedBox(width: 3),
          Text(
            label,
            style: textTheme.labelSmall?.copyWith(
              color: color,
              fontWeight: FontWeight.w700,
              fontSize: 10,
            ),
          ),
        ],
      ),
    );
  }
}

class _OrlogoZarlagaDocCard extends StatelessWidget {
  const _OrlogoZarlagaDocCard({
    required this.row,
    required this.docType,
  });

  final HudaldanAvaltRow row;
  final _HistoryDocType docType;

  String _subtitleLabel() {
    if (docType == _HistoryDocType.returns) {
      return 'Худалдан авалтын буцаалт';
    }
    final turul = row.rawMap['turul']?.toString() ?? '';
    if (docType == _HistoryDocType.expense) {
      if (turul == 'act') return 'Акт';
      if (turul == 'busadZarlaga') return 'Бусад зарлага';
    }
    if (docType == _HistoryDocType.movement) {
      final salbar = row.rawMap['khariltsagchiinNer']?.toString().trim();
      if (salbar != null && salbar.isNotEmpty) return salbar;
      return 'Салбар хоорондын хөдөлгөөн';
    }
    switch (row.khelber) {
      case 'belen':
        return 'Бэлэн төлөлт';
      case 'zeel':
        return 'Зээл';
      case 'dans':
        return 'Дансаар';
      default:
        return docType.label;
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final docNo = row.rawMap['barimtiinDugaar']?.toString().trim();
    final title = (docNo != null && docNo.isNotEmpty)
        ? docNo
        : (row.khariltsagchiinNer.isNotEmpty
            ? row.khariltsagchiinNer
            : docType.label);
    final timeStr = DateFormat('HH:mm').format(row.ognoo.toLocal());
    final qtyStr = row.lineQtySum == row.lineQtySum.roundToDouble()
        ? '${row.lineQtySum.toInt()}'
        : row.lineQtySum.toStringAsFixed(2);

    return Material(
      color: colorScheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: colorScheme.outlineVariant.withValues(alpha: 0.65),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _showOrlogoZarlagaDetailSheet(context, row, title),
        borderRadius: BorderRadius.circular(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 14, 14, 10),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 46,
                    height: 46,
                    decoration: BoxDecoration(
                      color: colorScheme.primary.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(13),
                    ),
                    child: Icon(
                      docType.icon,
                      color: colorScheme.primary,
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          'Цаг: $timeStr',
                          style: textTheme.bodySmall?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                        if (row.khariltsagchiinNer.isNotEmpty &&
                            title != row.khariltsagchiinNer)
                          Text(
                            row.khariltsagchiinNer,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.bodySmall?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        _fmtMnt(row.niitDun),
                        style: textTheme.titleSmall?.copyWith(
                          color: colorScheme.primary,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        _subtitleLabel(),
                        style: textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            Divider(
              height: 1,
              color: colorScheme.outlineVariant.withValues(alpha: 0.4),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 9, 14, 10),
              child: Row(
                children: [
                  Icon(
                    Icons.inventory_2_outlined,
                    size: 14,
                    color: colorScheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      '${row.items.length} төрөл · $qtyStr ширхэг',
                      style: textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  Text(
                    'Дэлгэрэнгүй',
                    style: textTheme.labelMedium?.copyWith(
                      color: colorScheme.primary,
                      fontWeight: FontWeight.w700,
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

void _showOrlogoZarlagaDetailSheet(
  BuildContext context,
  HudaldanAvaltRow row,
  String title,
) {
  final colorScheme = Theme.of(context).colorScheme;
  final textTheme = Theme.of(context).textTheme;
  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useRootNavigator: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (ctx) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    style: textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                Text(
                  _fmtMnt(row.niitDun),
                  style: textTheme.titleMedium?.copyWith(
                    color: colorScheme.primary,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (row.items.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 16),
                child: Text(
                  'Барааны мэдээлэл байхгүй',
                  style: textTheme.bodyMedium?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              )
            else
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.of(ctx).size.height * 0.45,
                ),
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: row.items.length,
                  separatorBuilder: (_, __) => const Divider(height: 12),
                  itemBuilder: (_, i) {
                    final it = row.items[i];
                    final qty = it.too == it.too.roundToDouble()
                        ? '${it.too.toInt()}'
                        : it.too.toStringAsFixed(2);
                    return Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                it.ner,
                                style: textTheme.bodyMedium?.copyWith(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              if (it.code.isNotEmpty)
                                Text(
                                  it.code,
                                  style: textTheme.bodySmall?.copyWith(
                                    color: colorScheme.onSurfaceVariant,
                                  ),
                                ),
                            ],
                          ),
                        ),
                        Text(
                          '$qty × ${_fmtMnt(it.urtugUne)}',
                          style: textTheme.bodySmall?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    ),
  );
}

class _ToololtDocCard extends StatelessWidget {
  const _ToololtDocCard({required this.row});

  final ToololtRow row;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final ts = (row.ekhelsenOgnoo ?? row.duussanOgnoo)?.toLocal();
    final dateStr = ts != null ? DateFormat('yyyy-MM-dd HH:mm').format(ts) : '';

    return Material(
      color: colorScheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: colorScheme.outlineVariant.withValues(alpha: 0.65),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          children: [
            Container(
              width: 46,
              height: 46,
              decoration: BoxDecoration(
                color: colorScheme.primary.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(13),
              ),
              child: Icon(
                Icons.fact_check_outlined,
                color: colorScheme.primary,
                size: 22,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    row.ner.isNotEmpty ? row.ner : 'Тооллого',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  if (dateStr.isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(
                      dateStr,
                      style: textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                  if (row.niitBaraa != null) ...[
                    const SizedBox(height: 3),
                    Text(
                      'Нийт: ${row.niitBaraa}'
                      '${row.toologdoogui != null ? ' · Тоологдоогүй: ${row.toologdoogui}' : ''}',
                      style: textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (row.tuluv.isNotEmpty)
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: colorScheme.primary.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  row.tuluv,
                  style: textTheme.labelSmall?.copyWith(
                    color: colorScheme.primary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
