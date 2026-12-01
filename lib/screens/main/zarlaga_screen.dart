import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../models/auth_model.dart';
import '../../models/cart_model.dart';
import '../../models/inventory_model.dart';
import '../../services/khariltsagch_service.dart';
import '../../services/zarlaga_service.dart';
import '../../utils/app_snackbar.dart';
import '../../utils/mnt_amount_formatter.dart';

/// Барааны зарлага бүртгэх цонх.
/// Вэбийн `/khyanalt/aguulakh/zarlaga` (`POST /baraaniiGuilgeeKhiie`)-тай ижил урсгал.
class ZarlagaScreen extends StatefulWidget {
  const ZarlagaScreen({
    super.key,
    this.showAppBar = true,
  });

  final bool showAppBar;

  @override
  State<ZarlagaScreen> createState() => _ZarlagaScreenState();
}

class _ZarlagaScreenState extends State<ZarlagaScreen> {
  final List<ZarlagaMur> _muruud = [];
  final TextEditingController _tailbarCtrl = TextEditingController();

  String _turul = 'act'; // 'act' | 'busadZarlaga'
  bool _useKhudaldakhUne = false; // false: Нэгж үнэ (urtugUne), true: Худалдах үнэ (zarakhUne)
  DateTime _ognoo = DateTime.now();
  Map<String, dynamic>? _khariltsagch;
  bool _khadgalj = false;

  @override
  void dispose() {
    _tailbarCtrl.dispose();
    super.dispose();
  }

  double get _niitDun => _muruud.fold(0, (a, m) => a + m.dun);

  ZarlagaMur _murUusgekh(Product p) => ZarlagaMur(
        product: p,
        too: 1,
        urtugUne: (p.urtugUne ?? p.costPrice ?? 0).toDouble(),
        zarakhUne: (p.niitUne != null && p.niitUne! > 0) ? p.niitUne! : p.price,
        useKhudaldakhUne: _useKhudaldakhUne,
      );

  void _setPriceMode(bool useKhudaldakh) {
    if (_useKhudaldakhUne == useKhudaldakh) return;
    setState(() {
      _useKhudaldakhUne = useKhudaldakh;
      for (final m in _muruud) {
        m.useKhudaldakhUne = useKhudaldakh;
      }
    });
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _ognoo,
      firstDate: DateTime(now.year - 3),
      lastDate: DateTime(now.year + 1),
    );
    if (picked != null && mounted) {
      setState(() => _ognoo = picked);
    }
  }

  Future<void> _khariltsagchSongokh() async {
    final songoson = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => const _ZarlagaKhariltsagchSheet(),
    );
    if (songoson != null && mounted) {
      setState(() => _khariltsagch = songoson);
    }
  }

  Future<void> _baraaNemekh() async {
    final baigaa = _muruud.map((m) => m.product.id).toSet();
    final songoson = await showModalBottomSheet<List<Product>>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _ZarlagaBaraaSongokhSheet(baigaa: baigaa),
    );
    if (songoson == null || songoson.isEmpty) return;
    setState(() => _muruud.addAll(songoson.map(_murUusgekh)));
  }

  Future<void> _khadgalakh() async {
    if (_khadgalj) return;
    if (_muruud.isEmpty) {
      showAppSnackBar(
        context,
        'Бараа сонгоогүй байна',
        variant: AppSnackVariant.warning,
      );
      return;
    }
    for (final m in _muruud) {
      if (!(m.too > 0)) {
        showAppSnackBar(
          context,
          '${m.product.name}: тоо хэмжээ 0-ээс их байх ёстой',
          variant: AppSnackVariant.warning,
        );
        return;
      }
      final maxStock = m.product.uldegdel ?? m.product.stock.toDouble();
      if (maxStock >= 0 && m.too > maxStock) {
        showAppSnackBar(
          context,
          '${m.product.name}: үлдэгдэл хүрэлцэхгүй байна ($maxStock)',
          variant: AppSnackVariant.warning,
        );
        return;
      }
    }

    final pos = context.read<AuthModel>().posSession;
    if (pos == null) {
      showAppSnackBar(
        context,
        'ПОС нэвтрэлт олдсонгүй',
        variant: AppSnackVariant.warning,
      );
      return;
    }

    setState(() => _khadgalj = true);
    final result = await ZarlagaService().baraaniiGuilgeeKhiie(
      baiguullagiinId: pos.baiguullagiinId,
      salbariinId: pos.salbariinId,
      ajiltan: pos.ajiltanPayload,
      turul: _turul,
      ognoo: _ognoo,
      muruud: _muruud,
      khariltsagchiinId: _khariltsagch?['_id']?.toString(),
      khariltsagchiinNer:
          _khariltsagch != null ? _khariltsagchNer(_khariltsagch!) : null,
      tailbar: _tailbarCtrl.text,
    );
    if (!mounted) return;
    setState(() => _khadgalj = false);

    if (!result.success) {
      showAppSnackBar(
        context,
        result.error ?? 'Зарлага бүртгэхэд алдаа гарлаа',
        variant: AppSnackVariant.error,
      );
      return;
    }

    showAppSnackBar(
      context,
      'Зарлага амжилттай хадгалагдлаа',
      variant: AppSnackVariant.success,
    );
    unawaited(context.read<InventoryModel>().refreshInventory(force: true));

    if (widget.showAppBar && Navigator.canPop(context)) {
      Navigator.pop(context, true);
    } else {
      setState(() {
        _muruud.clear();
        _khariltsagch = null;
        _tailbarCtrl.clear();
        _ognoo = DateTime.now();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;

    return Scaffold(
      backgroundColor: cs.surfaceContainerLowest,
      appBar: widget.showAppBar
          ? AppBar(
              title: const Text('Зарлага'),
            )
          : null,
      body: Column(
        children: [
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
              children: [
                _buildHeaderFormCard(cs, tt),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Сонгосон бараа (${_muruud.length})',
                        style: tt.titleSmall?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    FilledButton.tonalIcon(
                      onPressed: _baraaNemekh,
                      icon: const Icon(Icons.add_rounded, size: 18),
                      label: const Text('Бараа нэмэх'),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                if (_muruud.isEmpty)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 32,
                    ),
                    decoration: BoxDecoration(
                      color: cs.surface,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: cs.outlineVariant.withValues(alpha: 0.6),
                      ),
                    ),
                    child: Column(
                      children: [
                        Icon(
                          Icons.inventory_2_outlined,
                          size: 40,
                          color: cs.onSurfaceVariant,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'Зарлагадах бараагаа «Бараа нэмэх» товчоор сонгоно уу',
                          textAlign: TextAlign.center,
                          style: tt.bodyMedium?.copyWith(
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  )
                else
                  ...List.generate(_muruud.length, (i) {
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: _ZarlagaMurCard(
                        mur: _muruud[i],
                        onChanged: () => setState(() {}),
                        onRemove: () => setState(() => _muruud.removeAt(i)),
                      ),
                    );
                  }),
              ],
            ),
          ),
          _buildBottomBar(cs, tt),
        ],
      ),
    );
  }

  Widget _buildHeaderFormCard(ColorScheme cs, TextTheme tt) {
    final dateStr = DateFormat('yyyy-MM-dd').format(_ognoo);
    return Card(
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.65)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Зарлагын төрөл',
              style: tt.labelMedium?.copyWith(
                color: cs.onSurfaceVariant,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: ChoiceChip(
                    label: const SizedBox(
                      width: double.infinity,
                      child: Text('Акт', textAlign: TextAlign.center),
                    ),
                    selected: _turul == 'act',
                    onSelected: (_) {
                      setState(() => _turul = 'act');
                      _setPriceMode(false);
                    },
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: ChoiceChip(
                    label: const SizedBox(
                      width: double.infinity,
                      child:
                          Text('Бусад зарлага', textAlign: TextAlign.center),
                    ),
                    selected: _turul == 'busadZarlaga',
                    onSelected: (_) =>
                        setState(() => _turul = 'busadZarlaga'),
                  ),
                ),
              ],
            ),
            if (_turul == 'busadZarlaga') ...[
              const SizedBox(height: 6),
              CheckboxListTile(
                value: _useKhudaldakhUne,
                onChanged: (v) => _setPriceMode(v == true),
                title: Text(
                  'Худалдах үнээр хасах',
                  style: tt.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
                ),
                subtitle: Text(
                  _useKhudaldakhUne
                      ? 'Худалдах үнээр тооцогдоно'
                      : 'Нэгж өртгөөр тооцогдоно',
                  style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                ),
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                dense: true,
              ),
            ],
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: _pickDate,
                    child: InputDecorator(
                      decoration: const InputDecoration(
                        labelText: 'Огноо',
                        border: OutlineInputBorder(),
                        isDense: true,
                        prefixIcon: Icon(Icons.calendar_today_outlined, size: 18),
                      ),
                      child: Text(dateStr, style: tt.bodyMedium),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: _khariltsagchSongokh,
                    child: InputDecorator(
                      decoration: InputDecoration(
                        labelText: 'Харилцагч',
                        border: const OutlineInputBorder(),
                        isDense: true,
                        suffixIcon: _khariltsagch != null
                            ? IconButton(
                                icon: const Icon(Icons.close_rounded, size: 18),
                                onPressed: () =>
                                    setState(() => _khariltsagch = null),
                              )
                            : const Icon(Icons.expand_more_rounded, size: 18),
                      ),
                      child: Text(
                        _khariltsagch != null
                            ? _khariltsagchNer(_khariltsagch!)
                            : 'Сонгох (заавал биш)',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: tt.bodyMedium?.copyWith(
                          color: _khariltsagch != null
                              ? cs.onSurface
                              : cs.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _tailbarCtrl,
              maxLines: 2,
              onTapOutside: (_) => FocusScope.of(context).unfocus(),
              decoration: const InputDecoration(
                labelText: 'Тайлбар',
                hintText: 'Шалтгаан эсвэл нэмэлт тайлбар...',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBottomBar(ColorScheme cs, TextTheme tt) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
      decoration: BoxDecoration(
        color: cs.surface,
        border: Border(
          top: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.6)),
        ),
      ),
      child: SafeArea(
        top: false,
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'Нийт дүн',
                    style: tt.bodySmall?.copyWith(
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                  Text(
                    MntAmountFormatter.formatTugrik(_niitDun),
                    style: tt.titleMedium?.copyWith(
                      color: cs.primary,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ],
              ),
            ),
            FilledButton.icon(
              onPressed: _khadgalj ? null : _khadgalakh,
              icon: _khadgalj
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.check_rounded),
              label: Text(_khadgalj ? 'Хадгалж байна...' : 'Хадгалах'),
            ),
          ],
        ),
      ),
    );
  }
}

class _ZarlagaMurCard extends StatefulWidget {
  const _ZarlagaMurCard({
    required this.mur,
    required this.onChanged,
    required this.onRemove,
  });

  final ZarlagaMur mur;
  final VoidCallback onChanged;
  final VoidCallback onRemove;

  @override
  State<_ZarlagaMurCard> createState() => _ZarlagaMurCardState();
}

class _ZarlagaMurCardState extends State<_ZarlagaMurCard> {
  late final TextEditingController _qtyCtrl;

  double get _maxStock =>
      (widget.mur.product.uldegdel ?? widget.mur.product.stock).toDouble();

  @override
  void initState() {
    super.initState();
    _qtyCtrl = TextEditingController(text: _fmtQty(widget.mur.too));
  }

  @override
  void dispose() {
    _qtyCtrl.dispose();
    super.dispose();
  }

  String _fmtQty(double q) =>
      q == q.roundToDouble() ? '${q.toInt()}' : q.toStringAsFixed(2);

  void _setQty(double next) {
    final clamped = next < 0
        ? 0.0
        : (_maxStock > 0 && next > _maxStock ? _maxStock : next);
    widget.mur.too = clamped;
    _qtyCtrl.text = _fmtQty(clamped);
    widget.onChanged();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final p = widget.mur.product;

    return Card(
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.65)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        p.name,
                        style: tt.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Үлдэгдэл: ${_fmtQty(_maxStock)} · ${widget.mur.useKhudaldakhUne ? 'Худалдах үнэ' : 'Нэгж үнэ'}: ${MntAmountFormatter.formatTugrik(widget.mur.unitPrice)}',
                        style: tt.bodySmall?.copyWith(
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  onPressed: widget.onRemove,
                  icon: Icon(Icons.delete_outline_rounded, color: cs.error),
                  tooltip: 'Устгах',
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                IconButton.outlined(
                  onPressed: widget.mur.too > 1
                      ? () => _setQty(widget.mur.too - 1)
                      : null,
                  icon: const Icon(Icons.remove_rounded, size: 18),
                  visualDensity: VisualDensity.compact,
                ),
                const SizedBox(width: 6),
                SizedBox(
                  width: 72,
                  child: TextField(
                    controller: _qtyCtrl,
                    textAlign: TextAlign.center,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    inputFormatters: [
                      FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d*')),
                    ],
                    decoration: const InputDecoration(
                      border: OutlineInputBorder(),
                      isDense: true,
                      contentPadding: EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 8,
                      ),
                    ),
                    onChanged: (v) {
                      final parsed = double.tryParse(v) ?? 0;
                      widget.mur.too =
                          (_maxStock > 0 && parsed > _maxStock)
                              ? _maxStock
                              : parsed;
                      widget.onChanged();
                    },
                  ),
                ),
                const SizedBox(width: 6),
                IconButton.outlined(
                  onPressed: (_maxStock <= 0 || widget.mur.too < _maxStock)
                      ? () => _setQty(widget.mur.too + 1)
                      : null,
                  icon: const Icon(Icons.add_rounded, size: 18),
                  visualDensity: VisualDensity.compact,
                ),
                const Spacer(),
                Text(
                  MntAmountFormatter.formatTugrik(widget.mur.dun),
                  style: tt.titleSmall?.copyWith(
                    color: cs.primary,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

String _khariltsagchNer(Map<String, dynamic> k) {
  final n = k['ner']?.toString().trim();
  if (n != null && n.isNotEmpty) return n;
  return (k['utas'] ?? k['register'] ?? 'Харилцагч').toString();
}

class _ZarlagaKhariltsagchSheet extends StatefulWidget {
  const _ZarlagaKhariltsagchSheet();

  @override
  State<_ZarlagaKhariltsagchSheet> createState() =>
      _ZarlagaKhariltsagchSheetState();
}

class _ZarlagaKhariltsagchSheetState extends State<_ZarlagaKhariltsagchSheet> {
  final _search = TextEditingController();
  Timer? _debounce;
  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _jagsaalt = const [];

  @override
  void initState() {
    super.initState();
    _achaalakh();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  Future<void> _achaalakh() async {
    final pos = context.read<AuthModel>().posSession;
    if (pos == null) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    final r = await KhariltsagchService().fetchList(
      baiguullagiinId: pos.baiguullagiinId,
      salbariinId: pos.salbariinId,
      search: _search.text,
      branchOnly: false,
      pageSize: 50,
    );
    if (!mounted) return;
    setState(() {
      _loading = false;
      _error = r.success ? null : r.error;
      _jagsaalt = r.success ? r.rows : const [];
    });
  }

  @override
  Widget build(BuildContext context) {
    final h = MediaQuery.sizeOf(context).height;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SizedBox(
        height: h * 0.7,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: TextField(
                controller: _search,
                autofocus: true,
                onTapOutside: (_) => FocusScope.of(context).unfocus(),
                decoration: const InputDecoration(
                  hintText: 'Харилцагч хайх',
                  prefixIcon: Icon(Icons.search_rounded),
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                onChanged: (_) {
                  _debounce?.cancel();
                  _debounce =
                      Timer(const Duration(milliseconds: 350), _achaalakh);
                },
              ),
            ),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _error != null
                      ? Center(child: Text(_error!))
                      : _jagsaalt.isEmpty
                          ? const Center(child: Text('Харилцагч олдсонгүй'))
                          : ListView.separated(
                              keyboardDismissBehavior:
                                  ScrollViewKeyboardDismissBehavior.onDrag,
                              itemCount: _jagsaalt.length,
                              separatorBuilder: (_, __) =>
                                  const Divider(height: 1),
                              itemBuilder: (_, i) {
                                final k = _jagsaalt[i];
                                return ListTile(
                                  title: Text(_khariltsagchNer(k)),
                                  subtitle: Text(
                                    (k['utas'] ?? k['register'] ?? '')
                                        .toString(),
                                  ),
                                  onTap: () => Navigator.pop(context, k),
                                );
                              },
                            ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ZarlagaBaraaSongokhSheet extends StatefulWidget {
  const _ZarlagaBaraaSongokhSheet({required this.baigaa});

  final Set<String> baigaa;

  @override
  State<_ZarlagaBaraaSongokhSheet> createState() =>
      _ZarlagaBaraaSongokhSheetState();
}

class _ZarlagaBaraaSongokhSheetState
    extends State<_ZarlagaBaraaSongokhSheet> {
  final _search = TextEditingController();
  final Set<String> _songoson = {};

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final inv = context.watch<InventoryModel>();
    final q = _search.text.trim().toLowerCase();
    final products = inv.inventory
        .map((i) => i.product)
        .where((p) {
      if (p.olonBarCodeEsekh == true ||
          p.ajilUilchilgeeEsekh == true ||
          widget.baigaa.contains(p.id)) {
        return false;
      }
      final stock = (p.uldegdel ?? p.stock).toDouble();
      if (stock <= 0) return false;
      if (q.isEmpty) return true;
      return p.name.toLowerCase().contains(q) ||
          (p.code ?? '').toLowerCase().contains(q) ||
          (p.barCode ?? '').toLowerCase().contains(q);
    }).toList();

    final h = MediaQuery.sizeOf(context).height;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SizedBox(
        height: h * 0.78,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: TextField(
                controller: _search,
                autofocus: true,
                onTapOutside: (_) => FocusScope.of(context).unfocus(),
                decoration: const InputDecoration(
                  hintText: 'Бараа хайх (нэр, код, баркод)',
                  prefixIcon: Icon(Icons.search_rounded),
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                onChanged: (_) => setState(() {}),
              ),
            ),
            Expanded(
              child: products.isEmpty
                  ? const Center(child: Text('Үлдэгдэлтэй бараа олдсонгүй'))
                  : ListView.separated(
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.onDrag,
                      itemCount: products.length,
                      separatorBuilder: (_, __) => const Divider(height: 1),
                      itemBuilder: (_, i) {
                        final p = products[i];
                        final checked = _songoson.contains(p.id);
                        final stock = p.uldegdel ?? p.stock.toDouble();
                        final stockStr = stock == stock.roundToDouble()
                            ? '${stock.toInt()}'
                            : stock.toStringAsFixed(2);
                        return CheckboxListTile(
                          value: checked,
                          onChanged: (v) {
                            setState(() {
                              if (v == true) {
                                _songoson.add(p.id);
                              } else {
                                _songoson.remove(p.id);
                              }
                            });
                          },
                          title: Text(p.name),
                          subtitle: Text(
                            'Үлдэгдэл: $stockStr · Өртөг: ${MntAmountFormatter.formatTugrik((p.urtugUne ?? p.costPrice ?? 0).toDouble())}',
                          ),
                        );
                      },
                    ),
            ),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: _songoson.isEmpty
                        ? null
                        : () {
                            final picked = products
                                .where((p) => _songoson.contains(p.id))
                                .toList();
                            Navigator.pop(context, picked);
                          },
                    child: Text('Сонгох (${_songoson.length})'),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
