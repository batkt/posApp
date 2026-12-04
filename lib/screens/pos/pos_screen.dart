import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../../models/auth_model.dart';
import '../../models/locale_model.dart';
import '../../models/sales_model.dart';
import '../../models/cart_model.dart';
import '../../models/inventory_model.dart';
import '../../theme/app_theme.dart';
import '../../utils/mnt_amount_formatter.dart';
import '../../utils/responsive_helper.dart';
import '../../utils/mongolian_date_formatter.dart';
import '../../utils/uramshuulal_helper.dart';
import '../../payment/payment_navigation.dart';
import '../../widgets/barcode_scan_sheet.dart';
import '../../widgets/test_image_widget.dart';
import '../../widgets/authenticated_image.dart';
import '../../widgets/box_line_pieces_sheet.dart';
import '../../widgets/weight_line_grams_sheet.dart';
import '../../widgets/beleg_songokh_sheet.dart';
import '../../widgets/dorvon_neg_tie_breaker_sheet.dart';
import '../../services/terminal_tulbur_signal_service.dart';
import '../../services/pos_transaction_service.dart';
import '../../services/pos_settings_service.dart';
import '../../services/uramshuulal_service.dart';
import '../../services/shiree_zakhialga_service.dart';
import '../../payment/pos_payment_core.dart';
import '../../utils/clean_barcode.dart';
import '../../utils/app_snackbar.dart';
import 'shiree_screen.dart';
import 'zakhialga_daraalal_screen.dart';

/// How many of this product are in the current sale (0 = not in cart).
/// Урамшууллын бэлэг мөрийг нь оруулж НИЙЛБЭРЛЭНЭ — [SalesModel.qtyForProduct].
int _saleQtyForProduct(SalesModel sales, Product product) =>
    sales.qtyForProduct(product);

/// Хайрцаг задлах / грамм оруулах цонхыг нээнэ.
///
/// Бараа сагсанд байхгүй бол ЭХЛЭЭД нэмнэ — эс тэгвээс засах мөр байхгүй
/// тул цонх хоосон нээгдэнэ.
Future<void> _openQuantitySheet(
  BuildContext context,
  InventoryModel inventory,
  SalesModel sales,
  InventoryItem item,
) async {
  var line = sales.currentSaleItems
      .where((e) => e.product.id == item.product.id && !e.isGiftLine)
      .firstOrNull;
  if (line == null) {
    if (!inventory.canSell(item.product.id)) {
      showAppSnackBar(context, 'Бүтээгдэхүүн дууссан',
          variant: AppSnackVariant.error);
      return;
    }
    if (!inventory.deductStock(item.product.id, 1)) {
      showAppSnackBar(context, 'Барааны үлдэгдэл олдсонгүй',
          variant: AppSnackVariant.error);
      return;
    }
    sales.addToSale(item.product);
    line = sales.currentSaleItems
        .where((e) => e.product.id == item.product.id && !e.isGiftLine)
        .firstOrNull;
    if (line == null) return;
  }
  if (!context.mounted) return;
  if (item.product.isWeightSaleUnit) {
    await showWeightLineGramsSheet(context, line);
  } else {
    await showBoxLinePiecesSheet(context, line);
  }
}

/// Картыг удаан дарах эсвэл "×N" дээр дарахад тоо хэмжээг гараар бичнэ.
/// Ширхэгийн бараанд бүхэл тоо, метр/литрийн бараанд бутархай (2.5) бичнэ.
/// Үлдэгдлийг зөрүүгээр нь хасаж/буцааж нэмнэ — "сагс + үлдэгдэл == анхны
/// үлдэгдэл" тэнцэл хадгалагдана. Хайрцаг/жингийн бараанд өөрийн цонх нээгдэнэ.
Future<void> _openTypeQuantityDialog(
  BuildContext context,
  InventoryModel inventory,
  SalesModel sales,
  InventoryItem item,
) async {
  final product = item.product;
  if (product.isBoxSaleUnit || product.isWeightSaleUnit) {
    return _openQuantitySheet(context, inventory, sales, item);
  }
  final productId = product.id;
  final butarkhai = product.isFractionalSaleUnit;
  final line = sales.currentSaleItems
      .where((e) => e.product.id == productId && !e.isGiftLine)
      .firstOrNull;
  final current = line == null ? 0.0 : line.effectivePieces;
  final reserved = line?.quantity ?? 0;
  final isService = product.ajilUilchilgeeEsekh == true;
  final bolomjtoi = item.currentStock + reserved;

  final shine = await showDialog<double>(
    context: context,
    builder: (ctx) => _QuantityInputDialog(
      title: product.name,
      initial: current,
      butarkhai: butarkhai,
      unit: product.posStockQuantitySuffix,
      uldegdel: isService ? null : bolomjtoi,
    ),
  );
  if (shine == null || !context.mounted) return;
  if ((shine - current).abs() < 0.0005) return;

  if (shine <= 0) {
    sales.removeLineRestoringStock(productId, inventory: inventory);
    return;
  }
  final shineNuuts = shine.ceil();
  if (!isService && shineNuuts > bolomjtoi) {
    showAppSnackBar(
      context,
      'Үлдэгдэл хүрэлцэхгүй (боломжтой: $bolomjtoi ${product.posStockQuantitySuffix})',
      variant: AppSnackVariant.error,
    );
    return;
  }

  // Сагсанд байхгүй бол эхлээд 1-ийг нэмнэ (үлдэгдлээс 1 хасна).
  if (line == null) {
    if (!inventory.deductStock(productId, 1)) {
      showAppSnackBar(context, 'Барааны үлдэгдэл олдсонгүй',
          variant: AppSnackVariant.error);
      return;
    }
    sales.addToSale(product);
  }

  if (butarkhai) {
    sales.setFractionalLineQty(productId, shine, inventory: inventory);
    return;
  }
  final umnukh = line == null ? 1 : reserved;
  final shineToo = shine.round();
  final zuruu = shineToo - umnukh;
  if (zuruu > 0) {
    inventory.deductStock(productId, zuruu);
  } else if (zuruu < 0) {
    inventory.restock(productId, -zuruu);
  }
  sales.updateSaleQuantity(productId, shineToo);
}

/// Зөвхөн тоо, нэг бутархайн тэмдэг ("." эсвэл ","), түүний ард 3 хүртэл
/// орон. Үсэг болон бусад тэмдгийг үл тооно — "1.5", "1,8" хоёулаа болно.
class _ButarkhaiToonFormatter extends TextInputFormatter {
  const _ButarkhaiToonFormatter();

  @override
  TextEditingValue formatEditUpdate(
      TextEditingValue oldValue, TextEditingValue newValue) {
    final buf = StringBuffer();
    var tasgaltai = false;
    var butarkhaiOron = 0;
    for (final ch in newValue.text.split('')) {
      final isDigit = ch.codeUnitAt(0) >= 48 && ch.codeUnitAt(0) <= 57;
      if (isDigit) {
        if (tasgaltai) {
          if (butarkhaiOron >= 3) continue;
          butarkhaiOron++;
        }
        buf.write(ch);
      } else if ((ch == '.' || ch == ',') && !tasgaltai) {
        tasgaltai = true;
        buf.write(ch);
      }
    }
    final text = buf.toString();
    if (text == newValue.text) return newValue;
    return TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }
}

/// Тоо хэмжээ бичих цонх. TextEditingController-оо ӨӨРӨӨ эзэмшинэ — цонх
/// хаагдах анимейшн дууссаны дараа л устгагдана. (Өмнө нь showDialog-ийн
/// дараа шууд dispose хийдэг байсан тул "_dependents.isEmpty" алдаагаар
/// апп унадаг байв.)
class _QuantityInputDialog extends StatefulWidget {
  const _QuantityInputDialog({
    required this.title,
    required this.initial,
    required this.butarkhai,
    required this.unit,
    this.uldegdel,
  });

  final String title;
  final double initial;
  final bool butarkhai;
  final String unit;
  final int? uldegdel;

  @override
  State<_QuantityInputDialog> createState() => _QuantityInputDialogState();
}

class _QuantityInputDialogState extends State<_QuantityInputDialog> {
  late final TextEditingController _c;

  @override
  void initState() {
    super.initState();
    final v = widget.initial;
    _c = TextEditingController(text: v > 0 ? fmtButarkhai(v) : '');
    _c.selection = TextSelection(baseOffset: 0, extentOffset: _c.text.length);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  double? get _utga {
    final t = _c.text.trim().replaceAll(',', '.');
    if (t.isEmpty) return null;
    final v = double.tryParse(t);
    if (v == null || v < 0 || !v.isFinite) return null;
    return widget.butarkhai ? v : v.roundToDouble();
  }

  void _batlakh() {
    final v = _utga;
    if (v == null) return;
    Navigator.of(context).pop(v);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title, maxLines: 2, overflow: TextOverflow.ellipsis),
      content: TextField(
        controller: _c,
        autofocus: true,
        // Бутархай: зарим Android гарын тоон горимд "." "," товч байдаггүй тул
        // ЭНГИЙН гар нээнэ; үсгийг доорх шүүлтүүр хаана (зөвхөн тоо , .).
        keyboardType: widget.butarkhai
            ? TextInputType.text
            : TextInputType.number,
        autocorrect: false,
        enableSuggestions: false,
        inputFormatters: [
          widget.butarkhai
              ? const _ButarkhaiToonFormatter()
              : FilteringTextInputFormatter.digitsOnly,
        ],
        textAlign: TextAlign.center,
        style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w800),
        decoration: InputDecoration(
          labelText: widget.butarkhai ? 'Тоо хэмжээ (${widget.unit})' : 'Тоо ширхэг',
          helperText: widget.uldegdel == null
              ? null
              : 'Үлдэгдэл: ${widget.uldegdel} ${widget.unit}',
        ),
        onChanged: (_) => setState(() {}),
        onSubmitted: (_) => _batlakh(),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Болих'),
        ),
        FilledButton(
          onPressed: _utga == null ? null : _batlakh,
          child: const Text('Хадгалах'),
        ),
      ],
    );
  }
}

class POSScreen extends StatefulWidget {
  const POSScreen({
    super.key,
    this.cashierMode = false,
    this.mobileStaffMode = false,
    this.shireeguiGorim = false,
  });

  /// "Ширээгүй худалдах" цонх — ширээний зураглалыг үндсэн болгохгүй, шууд
  /// бараа харуулна (авч явах / хурдан борлуулалт).
  final bool shireeguiGorim;

  /// When true, embedded under kiosk [CashierMainScreen] or mobile [MobilePosMainScreen] (no scaffold).
  final bool cashierMode;

  /// `/khyanalt/mobile` staff only: two-step layout (same UniPOS card flow as kiosk).
  final bool mobileStaffMode;

  @override
  State<POSScreen> createState() => _POSScreenState();
}

class _POSScreenState extends State<POSScreen> {
  final TextEditingController _searchController = TextEditingController();
  String _selectedCategory = 'Бүгд';

  /// Cashier phone: product step (0) vs cart / payment step (1).
  PageController? _cashierPageController;
  int _cashierMobilePage = 0;
  int _appliedCashierReturnEpoch = 0;

  static const Duration _cashierPageAnim = Duration(milliseconds: 320);
  static const Curve _cashierPageCurve = Curves.easeOutCubic;

  /// Урамшууллын сервер тооцоо (`POST /uramshuulalShalgay`) — вэбийн
  /// `debouncedUramshuulalShalgakh`-тай ижил.
  Timer? _promoSyncTimer;
  bool _promoSyncInFlight = false;
  bool _belegSheetOpen = false;
  String? _lastPromoSignature;
  SalesModel? _promoWatchedSales;

  static const Duration _promoSyncDebounce = Duration(milliseconds: 350);

  /// Терминал руу илгээсэн картын хүсэлтийн үр дүнг хүлээх (3 сек тутам).
  Timer? _terminalTuluvTimer;
  static const Duration _terminalTuluvInterval = Duration(seconds: 3);
  static const Duration _terminalTuluvMax = Duration(minutes: 20);

  /// "ПОС дээр харуулах" (Тохиргоо → Объект) идэвхтэй объект салбарт бий эсэх.
  /// Бий бол вэбтэй адил ширээний зураглал ПОС-ын ҮНДСЭН харагдац болно.
  bool _objektTeiEsekh = false;

  /// Утасны тооцооны хэсэгт задаргаа (Дүн, НӨАТ) нээлттэй эсэх.
  bool _tootsooDelgerengui = false;

  @override
  void initState() {
    super.initState();
    if (widget.cashierMode) {
      _cashierPageController = PageController();
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadTaxContext());
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadDorvonNegPromo());
    WidgetsBinding.instance.addPostFrameCallback((_) => _attachPromoSync());
    WidgetsBinding.instance.addPostFrameCallback((_) => _objektShalgakh());
  }

  /// Идэвхтэй объект байгаа эсэхийг шалгана ("Ширээгүй худалдах" цонхонд биш).
  Future<void> _objektShalgakh() async {
    if (!mounted || widget.shireeguiGorim) return;
    final auth = context.read<AuthModel>();
    final session = auth.posSession;
    if (!auth.canSubmitPosSales || session == null) return;
    try {
      final objektuud = await shireeZakhialgaService.idevkhteiObjektuud(
        baiguullagiinId: session.baiguullagiinId,
        salbariinId: session.salbariinId,
      );
      final tei = objektuud.any((o) => o.shireenuud.isNotEmpty);
      if (mounted && tei != _objektTeiEsekh) {
        setState(() => _objektTeiEsekh = tei);
      }
    } catch (_) {
      // Сүлжээгүй г.м — ердийн барааны харагдацаар үргэлжилнэ.
    }
  }

  /// Вэбийн ПОС шиг: идэвхтэй объекттой салбарт ширээ сонгоогүй үед барааны
  /// оронд ширээний зураглал (үндсэн харагдац). Ширээ сонгоход бараа руу
  /// шилжинэ; "Ширээгүй худалдах" нь үндсэнийг солихгүй, тусдаа цонх нээнэ.
  Widget _baraaEsvelShiree(BuildContext context, Widget baraa) {
    if (!_objektTeiEsekh || widget.shireeguiGorim) return baraa;
    return Consumer<SalesModel>(
      builder: (context, sales, _) {
        if (sales.shireeTeiEsekh) return baraa;
        return ShireeScreen(
          embedded: true,
          onShireeguiKhudaldakh: () => _shireeguiKhudaldakhNeekh(context),
        );
      },
    );
  }

  void _attachPromoSync() {
    if (!mounted) return;
    final sales = context.read<SalesModel>();
    if (identical(_promoWatchedSales, sales)) return;
    _promoWatchedSales?.removeListener(_onCartChangedForPromo);
    _promoWatchedSales = sales..addListener(_onCartChangedForPromo);
    _onCartChangedForPromo();
  }

  /// Сагсны "хэрэглэгчийн санаа"-г илэрхийлэх гарын үсэг. Серверийн хариуг
  /// хэрэглэсний ДАРАА үүссэн гарын үсгийг тэмдэглэдэг тул хариу нь өөрөө
  /// дахин синк өдөөж, төгсгөлгүй давтагдахгүй.
  static String _cartSignature(SalesModel sales) {
    final b = StringBuffer();
    for (final line in sales.currentSaleItems) {
      b
        ..write(line.product.id)
        ..write('|')
        ..write(line.quantity)
        ..write('|')
        ..write(line.unitPrice)
        ..write('|')
        ..write(line.boxPiecesSold ?? '')
        ..write('|')
        ..write(line.uramshuulaliinId ?? '')
        ..write(';');
    }
    b.write('#picks:');
    final picks = sales.dorvonNegManualPicks.entries.toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    for (final e in picks) {
      b
        ..write(e.key)
        ..write('=')
        ..write(e.value)
        ..write(',');
    }
    // Кассчны сонгосон бэлэг өөрчлөгдвөл сервер дахин тооцох ёстой.
    b.write('#beleg:');
    final belguud = sales.songogdsonBelegnuud
        .map((g) => '${g['uramshuulaliinId'] ?? ''}|${g['code'] ?? ''}')
        .toList()
      ..sort();
    for (final k in belguud) {
      b
        ..write(k)
        ..write(',');
    }
    return b.toString();
  }

  void _onCartChangedForPromo() {
    if (!mounted) return;
    final sales = _promoWatchedSales;
    if (sales == null) return;
    final signature = _cartSignature(sales);
    if (signature == _lastPromoSignature) return;
    _promoSyncTimer?.cancel();
    _promoSyncTimer = Timer(_promoSyncDebounce, _runPromoSync);
  }

  Future<void> _runPromoSync() async {
    if (!mounted || _promoSyncInFlight) return;
    final sales = _promoWatchedSales;
    if (sales == null) return;
    final auth = context.read<AuthModel>();
    final session = auth.posSession;
    // Урамшууллыг зөвхөн POS API идэвхтэй үед сервер тооцно; офлайн үед
    // клиентийн [DorvonNegUramshuulal] хэвээрээ ажиллана.
    if (session == null || !auth.canSubmitPosSales) return;
    if (sales.isSaleEmpty) {
      _lastPromoSignature = _cartSignature(sales);
      return;
    }

    final requestSignature = _cartSignature(sales);
    // [applyUramshuulalResult] нь `notifyListeners()`-ээ ШУУД дууддаг тул
    // серверийн хариуг хэрэглэх үед дахин нэг debounce timer төлөвлөгддөг.
    // Тэр таймер асахад сагс аль хэдийн синкчлэгдсэн байдаг — дахин хүсэлт
    // явуулахгүй.
    if (requestSignature == _lastPromoSignature) return;
    _promoSyncInFlight = true;
    try {
      final result = await uramshuulalService.shalgay(
        baiguullagiinId: session.baiguullagiinId,
        salbariinId: session.salbariinId,
        songogdsonEmnuud: sales.buildUramshuulalRows(
          fallbackSalbariinId: session.salbariinId,
        ),
        songogdsonBelegnuud: sales.songogdsonBelegnuud,
        dorvonNegManualPicks: sales.dorvonNegManualPicks,
      );
      if (!mounted || result == null) return;
      // Хүсэлт явж байх зуур кассчин сагсаа өөрчилсөн бол хариуг хаяад
      // шинэ төлөвөөр дахин тооцуулна.
      if (_cartSignature(sales) != requestSignature) {
        _promoSyncInFlight = false;
        _onCartChangedForPromo();
        return;
      }
      sales.applyUramshuulalResult(
        songogdsonEmnuud: result.songogdsonEmnuud,
        songokhBelegnuud: result.songokhBelegnuud,
        dorvonNegTie: result.dorvonNegTie,
      );
      _lastPromoSignature = _cartSignature(sales);
    } finally {
      _promoSyncInFlight = false;
    }

    // Нэг урамшуулалд олон бэлэг байвал сервер аль нь ч өгөхгүй — кассчин
    // сонгож өгтөл урамшуулал хэрэгжихгүй тул сонголтыг нэн даруй асууна.
    if (mounted && sales.songokhBelegnuud.isNotEmpty && !_belegSheetOpen) {
      _belegSheetOpen = true;
      try {
        await showBelegSongokhSheet(context, sales);
      } finally {
        _belegSheetOpen = false;
      }
    }
  }

  Future<void> _loadTaxContext() async {
    if (!mounted) return;
    final auth = context.read<AuthModel>();
    final session = auth.posSession;
    if (session != null) {
      final ctx = await posSettingsService.loadPosWebTaxContext(
        baiguullagiinId: session.baiguullagiinId,
        salbariinId: session.salbariinId,
      );
      if (mounted) {
        context.read<SalesModel>().setWebTaxContext(ctx);
      }
    }
  }

  /// "N-т 1 үнэгүй" — энэ салбарт идэвхтэй `khamgiinKhyamd` урамшуулал байвал ачаална.
  Future<void> _loadDorvonNegPromo() async {
    if (!mounted) return;
    final auth = context.read<AuthModel>();
    final session = auth.posSession;
    if (session == null) return;
    final promo = await uramshuulalService.fetchActive(
      baiguullagiinId: session.baiguullagiinId,
      salbariinId: session.salbariinId,
    );
    if (mounted) {
      context.read<SalesModel>().setDorvonNegPromo(promo);
    }
  }

  @override
  void dispose() {
    _promoSyncTimer?.cancel();
    _terminalTuluvTimer?.cancel();
    _promoWatchedSales?.removeListener(_onCartChangedForPromo);
    _searchController.dispose();
    _cashierPageController?.dispose();
    super.dispose();
  }

  void _goCashierProductsStep() {
    final c = _cashierPageController;
    if (c == null || !c.hasClients) return;
    c.animateToPage(0, duration: _cashierPageAnim, curve: _cashierPageCurve);
  }

  void _goCashierCheckoutStep() {
    final c = _cashierPageController;
    if (c == null || !c.hasClients) return;
    c.animateToPage(1, duration: _cashierPageAnim, curve: _cashierPageCurve);
  }

  String _staffCartPaymentBanner(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return l10n.tr(
      widget.mobileStaffMode
          ? 'staff_mobile_cart_payment_banner'
          : 'staff_kiosk_cart_payment_banner',
    );
  }

  String _staffSalePanelTitle(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    if (!widget.cashierMode) return l10n.tr('current_sale');
    return widget.mobileStaffMode
        ? l10n.tr('current_sale')
        : l10n.tr('staff_kiosk_sale_panel_title');
  }

  String _staffCartChipLabel(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return widget.mobileStaffMode
        ? l10n.tr('pos')
        : l10n.tr('staff_kiosk_cart_chip');
  }

  void _clearSaleAndRestock(BuildContext context, SalesModel sales) {
    final inventory = context.read<InventoryModel>();
    for (final line in sales.currentSaleItems) {
      inventory.restock(line.product.id, line.quantity);
    }
    sales.clearSale();
  }

  Future<void> _parkCurrentSale(BuildContext context) async {
    final auth = context.read<AuthModel>();
    final sales = context.read<SalesModel>();
    final l10n = AppLocalizations.of(context);
    if (!auth.canSubmitPosSales) return;
    if (sales.isSaleEmpty) {
      showAppSnackBar(context, l10n.tr('pos_park_empty_cart'));
      return;
    }
    final session = auth.posSession!;

    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const PopScope(
        canPop: false,
        child: Center(
          child: SizedBox(
            width: 48,
            height: 48,
            child: CircularProgressIndicator(strokeWidth: 3),
          ),
        ),
      ),
    );

    try {
      final svc = PosTransactionService();
      var orderNo = sales.guilgeeniiDugaar;
      if (orderNo == null || orderNo.isEmpty) {
        final d = await svc.fetchZakhialgiinDugaar(
          baiguullagiinId: session.baiguullagiinId,
        );
        if (d == null || d.isEmpty) {
          throw PosTransactionException('Захиалгын дугаар авах боломжгүй');
        }
        orderNo = d;
        sales.setGuilgeeniiDugaar(d);
      }

      if (widget.cashierMode) {
        final taxCtx = await posSettingsService.loadPosWebTaxContext(
          baiguullagiinId: session.baiguullagiinId,
          salbariinId: session.salbariinId,
        );
        final totals = PosPaymentCore.calculateCashierTotalsWeb(
          lineGrossAmounts:
              sales.currentSaleItems.map((e) => e.total.toDouble()).toList(),
          noatBodohPerLine: sales.currentSaleItems
              .map((e) => e.product.noatBodohEsekh == true)
              .toList(),
          nhatBodohPerLine: sales.currentSaleItems
              .map((e) => e.product.nhatBodohEsekh == true)
              .toList(),
          discountMnt: 0,
          ctx: taxCtx,
        );
        await svc.parkGuilgeeniiTuukh(
          session: session,
          sales: sales,
          guilgeeniiDugaar: orderNo,
          niitUne: totals.total,
          hungulsunDun: totals.cappedDiscount,
          noatiinDun: totals.vat,
          noatguiDun: totals.net,
          nhatiinDun: totals.nhhat,
          webTaxContext: taxCtx,
          cashierDiscountMnt: 0,
        );
      } else {
        final std = PosPaymentCore.calculateStandardSaleTotals(sales.subtotal);
        await svc.parkGuilgeeniiTuukh(
          session: session,
          sales: sales,
          guilgeeniiDugaar: orderNo,
          niitUne: std.total,
          hungulsunDun: 0,
          noatiinDun: std.vat,
          noatguiDun: std.net,
          nhatiinDun: 0,
          webTaxContext: null,
          cashierDiscountMnt: 0,
        );
      }

      if (context.mounted) {
        Navigator.of(context, rootNavigator: true).pop();
      }
      if (!context.mounted) return;
      _clearSaleAndRestock(context, sales);
      if (context.mounted) {
        showAppSnackBar(context, l10n.tr('pos_park_success'));
      }
    } catch (e) {
      if (context.mounted) {
        Navigator.of(context, rootNavigator: true).pop();
      }
      if (context.mounted) {
        showAppSnackBar(context, e is PosTransactionException
                  ? posPaymentErrorUserMessage(e)
                  : l10n.tr('pos_park_failed'));
      }
    }
  }

  /// "Ширээгүй худалдах" — ширээний зураглал үндсэн хэвээр, бараа сонгох +
  /// төлөх ПОС-ыг тусдаа бүтэн дэлгэцийн цонхонд нээнэ.
  Future<void> _shireeguiKhudaldakhNeekh(BuildContext context) {
    final pos = POSScreen(
      cashierMode: widget.cashierMode,
      mobileStaffMode: widget.mobileStaffMode,
      shireeguiGorim: true,
    );
    return Navigator.of(context).push(
      MaterialPageRoute(
        fullscreenDialog: true,
        // Касс горимд POSScreen өөрөө Scaffold-гүй тул гарчигтай Scaffold-д
        // ороож хаах (✕) товч өгнө; бусад горимд өөрийн AppBar-тай.
        builder: (_) => widget.cashierMode
            ? Scaffold(
                appBar: AppBar(title: const Text('Ширээгүй худалдах')),
                body: pos,
              )
            : pos,
      ),
    );
  }

  /// Сагсны үйлдлүүд — нэг мөрөнд: Хүлээлгэ/Ширээнд хадгалах · Захиалга
  /// (· терминал руу картын хүсэлт). Ширээ сонгосон бол дээр нь ширээний шошго.
  /// Утасны тооцооны хэсэг өндөр болж барааны жагсаалтыг дардаг байсан тул
  /// товчнуудыг нэг мөрөнд, намхан хэлбэрээр байрлуулна.
  Widget _buildParkSaleActions(
    BuildContext context,
    SalesModel sales, {
    VoidCallback? onTerminal,
  }) {
    final auth = context.read<AuthModel>();
    if (!auth.canSubmitPosSales) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final cs = Theme.of(context).colorScheme;
    final shireeniiNer = sales.shiree?['shireeniiNer']?.toString() ?? '';

    final kompaktStyle = OutlinedButton.styleFrom(
      minimumSize: const Size(0, 42),
      padding: const EdgeInsets.symmetric(horizontal: 8),
      visualDensity: VisualDensity.compact,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    );
    Widget tovch({
      required IconData icon,
      required String label,
      required VoidCallback? onPressed,
    }) =>
        Expanded(
          child: OutlinedButton.icon(
            style: kompaktStyle,
            onPressed: onPressed,
            icon: Icon(icon, size: 18),
            label: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
            ),
          ),
        );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (sales.shireeTeiEsekh) ...[
          Container(
            padding: const EdgeInsets.fromLTRB(10, 0, 0, 0),
            decoration: BoxDecoration(
              color: cs.primaryContainer.withValues(alpha: 0.5),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              children: [
                Icon(Icons.table_restaurant_rounded, size: 16, color: cs.primary),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    '${sales.shiree?['objektiinNer'] ?? ''} · $shireeniiNer',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontWeight: FontWeight.w700, fontSize: 13),
                  ),
                ),
                IconButton(
                  tooltip: 'Ширээнээс салгах',
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.close_rounded, size: 18),
                  // Ширээнээс гарна. Сагстай бол цэвэрлэнэ — ширээний
                  // хадгалсан захиалга серверт хэвээр үлдэх тул сагсыг
                  // ширээгүйгээр хадгалж/төлж давхардуулахгүй.
                  onPressed: () async {
                    if (sales.isSaleEmpty) {
                      sales.setShiree(null);
                      return;
                    }
                    final ok = await showDialog<bool>(
                      context: context,
                      builder: (d) => AlertDialog(
                        title: const Text('Ширээнээс гарах уу?'),
                        content: const Text(
                            'Сагс цэвэрлэгдэнэ. Ширээнд хадгалсан захиалга хэвээр үлдэнэ.'),
                        actions: [
                          TextButton(
                              onPressed: () => Navigator.pop(d, false),
                              child: const Text('Болих')),
                          FilledButton(
                              onPressed: () => Navigator.pop(d, true),
                              child: const Text('Гарах')),
                        ],
                      ),
                    );
                    if (ok == true && context.mounted) {
                      _clearSaleAndRestock(context, sales);
                    }
                  },
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
        ],
        Row(
          children: [
            tovch(
              icon: sales.shireeTeiEsekh
                  ? Icons.save_rounded
                  : Icons.pause_circle_outline_rounded,
              label: sales.shireeTeiEsekh
                  ? 'Ширээнд хадгалах'
                  : l10n.tr('pos_park_put'),
              onPressed:
                  sales.isSaleEmpty ? null : () => _parkCurrentSale(context),
            ),
            const SizedBox(width: 8),
            // Захиалга (KDS-ээс дууссан) — ширээгүй салбарт ч хэрэгтэй.
            tovch(
              icon: Icons.soup_kitchen_rounded,
              label: 'Захиалга',
              onPressed: () => ZakhialgaDaraalalScreen.open(context),
            ),
            if (onTerminal != null) ...[
              const SizedBox(width: 8),
              tovch(
                icon: Icons.point_of_sale_rounded,
                label: 'Касс руу',
                onPressed: sales.isSaleEmpty ? null : onTerminal,
              ),
            ],
          ],
        ),
      ],
    );
  }

  void _showBulkPricingSheet(BuildContext context, SaleItem item) {
    final l10n = AppLocalizations.of(context);
    final p = item.product;
    if (p.buuniiUneEsekh != true || p.buuniiUneJagsaalt.isEmpty) {
      showAppSnackBar(context, l10n.tr('pos_sale_no_bulk'));
      return;
    }
    final tiers = List<Map<String, dynamic>>.from(p.buuniiUneJagsaalt)
      ..sort(
        (a, b) => ((a['buuniiToo'] as num?) ?? 0).compareTo(
              (b['buuniiToo'] as num?) ?? 0,
            ),
      );
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) {
        return SafeArea(
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                  child: Text(
                    l10n.tr('pos_sale_bulk_sheet_title'),
                    style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                  ),
                ),
                for (final t in tiers)
                  ListTile(
                    leading: const Icon(Icons.layers_outlined),
                    title: Text(
                      '≥ ${t['buuniiToo']} — ${MntAmountFormatter.format((t['buuniiUne'] as num?)?.toDouble() ?? 0)}',
                    ),
                    onTap: () {
                      final u = (t['buuniiUne'] as num?)?.toDouble() ?? 0;
                      ctx.read<SalesModel>().applyWholesaleTierUnit(
                            item.product.id,
                            u,
                          );
                      Navigator.pop(ctx);
                    },
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  void _showPromotionSheet(BuildContext context, SaleItem item) {
    final l10n = AppLocalizations.of(context);
    final now = DateTime.now();
    final active = UramshuulalHelper.activePromotions(item.product.uramshuulal, now);
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) {
        return SafeArea(
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                  child: Text(
                    l10n.tr('pos_sale_promo_sheet_title'),
                    style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                  ),
                ),
                // Урамшууллыг сервер (`POST /uramshuulalShalgay`) тооцож,
                // бэлгийг 0 үнэтэй ТУСДАА мөр болгож сагсанд нэмдэг. Тиймээс
                // энэ хуудас нь зөвхөн МЭДЭЭЛЭЛ. Өмнө нь эндээс мөрөнд гараар
                // `uramshuulaliinId` тавьдаг байсан нь үндсэн барааг бэлэг мөр
                // мэт болгож, төлөх дүнг буруу гаргадаг байв.
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: Text(
                    'Урамшууллын бэлэг автоматаар сагсанд нэмэгдэнэ',
                    style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                          color: Theme.of(ctx).colorScheme.onSurfaceVariant,
                        ),
                  ),
                ),
                if (active.isEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                    child: Text(
                      l10n.tr('pos_sale_no_active_promos'),
                      style: Theme.of(ctx).textTheme.bodyMedium?.copyWith(
                            color: Theme.of(ctx).colorScheme.onSurfaceVariant,
                          ),
                    ),
                  )
                else
                  for (final r in active)
                    ListTile(
                      leading: const Icon(Icons.local_offer_outlined),
                      title: Text(r['ner']?.toString() ?? '—'),
                      trailing:
                          item.uramshuulaliinId == UramshuulalHelper.promotionPickId(r)
                              ? Icon(
                                  Icons.check_circle,
                                  color: Theme.of(ctx).colorScheme.primary,
                                )
                              : null,
                    ),
              ],
            ),
          ),
        );
      },
    );
  }

  void _openPaymentScreen(BuildContext context) {
    openPosPaymentScreen(
      context,
      cashierMode: widget.cashierMode,
      mobileStaffMode: widget.mobileStaffMode,
    );
  }


  /// Look up a product in the local inventory by barcode or code.
  InventoryItem? _findByBarcode(InventoryModel inventory, String barcode) {
    final candidates = getBarcodeCandidates(barcode).map((c) => c.toLowerCase().trim()).toSet();
    try {
      return inventory.inventory.firstWhere(
        (item) {
          final bc = item.product.barCode?.toLowerCase().trim() ?? '';
          final code = item.product.code?.toLowerCase().trim() ?? '';
          if (bc.isNotEmpty && candidates.contains(bc)) return true;
          if (code.isNotEmpty && candidates.contains(code)) return true;
          return item.product.olonBarCodeJagsaalt.any((b) {
            final bLower = b.toLowerCase().trim();
            return bLower.isNotEmpty && candidates.contains(bLower);
          });
        },
      );
    } catch (_) {
      return null;
    }
  }



  /// Rapid scan-to-cart: scan multiple barcodes, preview list, then go directly
  /// to payment. Returns after the payment screen is popped.
  Future<void> _quickScanToCart(BuildContext context) async {
    // Capture both models before the async gap.
    final inventory = context.read<InventoryModel>();
    final sales = context.read<SalesModel>();
    // Сканнер нээхийн өмнө хайлтын гарыг хаана.
    FocusScope.of(context).unfocus();

    final batch = await showBarcodeQuickScanSheet(
      context,
      findProduct: (barcode) => _findByBarcode(inventory, barcode),
    );

    if (batch == null || batch.isEmpty) return;
    if (!mounted) return;

    // Commit the whole batch to the cart + deduct local shelf stock.
    for (final entry in batch) {
      // Үлдэгдэл нь хасах утгатай байж болно (илүү зарсан) — clamp-ийн
      // дээд хязгаар доод хязгаараасаа бага бол ArgumentError шиднэ.
      final qty = entry.quantity.clamp(
        1,
        entry.item.currentStock < 1 ? 1 : entry.item.currentStock,
      );
      for (var i = 0; i < qty; i++) {
        // Үлдэгдэл дуусвал зогсоно — сагс болон үлдэгдэл салахгүй.
        if (!inventory.deductStock(entry.item.product.id, 1)) break;
        sales.addToSale(entry.item.product);
      }
    }

    if (!mounted) return;
    if (widget.cashierMode) {
      _goCashierCheckoutStep();
    } else {
      setState(() {});
    }
  }



  /// Картын терминал руу илгээсэн хүсэлтийн үр дүнг арын горимд хүлээнэ.
  ///
  /// Сагс нь илгээх мөчид аль хэдийн цэвэрлэгдсэн ([_sendTerminalCardSignal]).
  /// Терминал амжилттай бол юу ч хийхгүй (бараа терминал дээр бүртгэгдсэн);
  /// цуцлагдсан/хугацаа дууссан бол үлдэгдлийг буцааж, сагсыг сэргээх эсэхийг
  /// асууна.
  void _watchTerminalRequest(
    String requestId,
    List<SaleItem> ilgeesenMuruud,
    String? guilgeeniiDugaar,
  ) {
    _terminalTuluvTimer?.cancel();
    final ekhelsen = DateTime.now();
    var shalgajBaina = false;
    _terminalTuluvTimer = Timer.periodic(_terminalTuluvInterval, (timer) async {
      if (shalgajBaina) return;
      if (!mounted || DateTime.now().difference(ekhelsen) > _terminalTuluvMax) {
        timer.cancel();
        return;
      }
      shalgajBaina = true;
      final tuluv = await TerminalTulburSignalService().fetchStatus(requestId);
      shalgajBaina = false;
      if (tuluv == null || tuluv == 'pending' || !mounted) return;
      timer.cancel();

      if (tuluv == 'completed') {
        showAppSnackBar(context, 'Картын гүйлгээ амжилттай',
            variant: AppSnackVariant.success);
        return;
      }

      // Амжилтгүй — илгээхэд хасагдсан үлдэгдлийг буцаана
      final inventory = context.read<InventoryModel>();
      for (final line in ilgeesenMuruud) {
        inventory.restock(line.product.id, line.quantity);
      }
      final sergeekh = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(tuluv == 'expired'
              ? 'Картын хүсэлтийн хугацаа дууслаа'
              : 'Картын гүйлгээ амжилтгүй/цуцлагдлаа'),
          content: const Text('Илгээсэн сагсыг сэргээж дахин оролдох уу?'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Үгүй'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Сагс сэргээх'),
            ),
          ],
        ),
      );
      if (sergeekh != true || !mounted) return;
      final sales = context.read<SalesModel>();
      if (!sales.isSaleEmpty) {
        showAppSnackBar(
          context,
          'Сагсанд шинэ бараа байна — эхлээд дуусгах эсвэл цэвэрлэнэ үү',
          variant: AppSnackVariant.warning,
        );
        return;
      }
      for (final line in ilgeesenMuruud) {
        inventory.deductStock(line.product.id, line.quantity);
      }
      sales.restoreParkedSale(
        ilgeesenMuruud,
        guilgeeniiDugaar: guilgeeniiDugaar ?? '',
      );
      if (widget.cashierMode && _cashierPageController != null) {
        _goCashierCheckoutStep();
      }
    });
  }

  /// Mobile staff → posBack → kiosk polls and can open UniPOS for this amount.
  Future<void> _sendTerminalCardSignal(
    BuildContext context,
    SalesModel sales,
  ) async {
    final l10n = AppLocalizations.of(context);
    final auth = context.read<AuthModel>();
    if (!auth.canSubmitPosSales) {
      if (context.mounted) {
        showAppSnackBar(context, l10n.tr('terminal_signal_failed'));
      }
      return;
    }
    final session = auth.posSession!;
    try {
      final created = await TerminalTulburSignalService().createRequest(
        salbariinId: session.salbariinId,
        amountMnt: sales.total,
        tailbar:
            '${sales.uniqueSaleItems} төрөл · ${sales.salePieceCountApprox} ширхэг',
        // Терминал ердийн кассын борлуулалт шиг бодит бараа, НӨАТ/НХАТ-аар
        // бүртгэхийн тулд мөр бүрийг бүтнээр нь илгээнэ.
        baraanuud: sales.currentSaleItems
            .map((l) => <String, dynamic>{
                  'baraa': l.product.toBaraaDocument(
                    fallbackSalbariinId: session.salbariinId,
                  ),
                  'too': l.quantity,
                  'unitPrice': l.unitPrice,
                  'retailUnitPrice': l.retailUnitPrice,
                  if (l.soldWeightKg != null) 'soldWeightKg': l.soldWeightKg,
                  if (l.boxPiecesSold != null) 'boxPiecesSold': l.boxPiecesSold,
                  if (l.uramshuulaliinId != null)
                    'uramshuulaliinId': l.uramshuulaliinId,
                })
            .toList(),
      );
      if (!context.mounted) return;
      showAppSnackBar(context, l10n.tr('terminal_signal_sent'),
          variant: AppSnackVariant.success);
      if (created != null) {
        // Терминал хүлээж авмагц апп дээрх гүйлгээг ШУУД цэвэрлэнэ —
        // худалдагч дараагийн үйлчлүүлэгчийг шууд эхлүүлнэ. Үлдэгдлийг
        // буцаахгүй (терминал борлуулалтыг бүртгэнэ); амжилтгүй болбол
        // [_watchTerminalRequest] буцааж, сэргээх боломж өгнө.
        final ilgeesenMuruud = List<SaleItem>.of(sales.currentSaleItems);
        final dugaar = sales.guilgeeniiDugaar;
        sales.clearSale();
        if (_cashierPageController != null) _goCashierProductsStep();
        _watchTerminalRequest(created.id, ilgeesenMuruud, dugaar);
      }
    } on TerminalTulburSignalException catch (e) {
      if (context.mounted) {
        showAppSnackBar(context, e.message, variant: AppSnackVariant.error);
      }
    } catch (e) {
      if (context.mounted) {
        showAppSnackBar(context, '${l10n.tr('terminal_signal_failed')}: $e', variant: AppSnackVariant.error);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    // Two-step PageView (products → cart/pay): mobile staff always; kiosk only on narrow width.
    // After receipt, [ReceiptScreen] bumps [cashierReturnToProductsEpoch] — must animate to page 0 for both.
    final cashierMobileTwoStep = widget.cashierMode &&
        (widget.mobileStaffMode || ResponsiveHelper.isMobile(context));
    if (cashierMobileTwoStep) {
      final returnEpoch = context
          .select<SalesModel, int>((s) => s.cashierReturnToProductsEpoch);
      if (returnEpoch != _appliedCashierReturnEpoch && returnEpoch > 0) {
        _appliedCashierReturnEpoch = returnEpoch;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _goCashierProductsStep();
        });
      }
      return _buildCashierMobileTwoStepFlow(context);
    }

    final content = ResponsiveHelper.buildResponsive(
      context: context,
      mobile: _buildMobileLayout(context),
      tablet: _buildTabletLayout(context),
      desktop: _buildDesktopLayout(context),
      posDevice: _buildPosLayout(context),
    );

    if (widget.cashierMode) {
      return content;
    }

    final l10n = AppLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              l10n.tr('pos'),
              style: TextStyle(
                fontSize: context.responsiveFontSize(20),
              ),
            ),
            Text(
              MongolianDateFormatter.formatDate(DateTime.now()),
              style: TextStyle(
                fontSize: context.responsiveFontSize(12),
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
        centerTitle: true,
        actions: [
          IconButton(
            icon: Icon(
              Icons.bug_report,
              size: context.responsiveIconSize(24),
            ),
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (context) => const TestImageWidget(),
                ),
              );
            },
            tooltip: 'Test Images',
          ),
          if (context.isPosDevice)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Icon(
                Icons.desktop_windows,
                size: 20,
                color: Theme.of(context).colorScheme.primary,
              ),
            ),
        ],
      ),
      body: content,
    );
  }

  // Mobile layout - single column, optimized for phones
  Widget _buildMobileLayout(BuildContext context) {
    if (widget.cashierMode && ResponsiveHelper.isMobile(context)) {
      return _buildCashierMobileTwoStepFlow(context);
    }

    // Flex split avoids fixed 200px cart height (overflowed header + summary + list).
    final gridFlex = widget.cashierMode ? 5 : 3;
    final cartFlex = widget.cashierMode ? 4 : 2;
    return Column(
      children: [
        Expanded(
          flex: gridFlex,
          child: _baraaEsvelShiree(
            context,
            Column(
              children: [
                _buildSearchAndCategories(context),
                Expanded(
                  child: _buildProductsGrid(
                    context,
                    gridCrossAxisCount: context.isMobile ? 2 : null,
                    gridChildAspectRatio: context.isMobile ? 0.74 : null,
                  ),
                ),
              ],
            ),
          ),
        ),
        Expanded(
          flex: cartFlex,
          child: Container(
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surfaceContainerHighest,
              border: Border(
                top: BorderSide(
                  color: Theme.of(context).colorScheme.outlineVariant,
                ),
              ),
            ),
            child: _buildSalePanel(context),
          ),
        ),
      ],
    );
  }

  /// Cashier on phone: 2-column product grid, then cart + totals + pay after "next".
  Widget _buildCashierMobileTwoStepFlow(BuildContext context) {
    final controller = _cashierPageController!;
    return PopScope(
      canPop: _cashierMobilePage == 0,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop && _cashierMobilePage == 1) {
          _goCashierProductsStep();
        }
      },
      child: Column(
        children: [
          Expanded(
            child: PageView(
              controller: controller,
              physics: const BouncingScrollPhysics(),
              onPageChanged: (i) => setState(() => _cashierMobilePage = i),
              children: [
                Column(
                  children: [
                    Expanded(
                      child: _baraaEsvelShiree(
                        context,
                        Column(
                          children: [
                            _buildSearchAndCategories(context),
                            Expanded(
                              child: _buildProductsGrid(
                                context,
                                gridCrossAxisCount: 2,
                                gridChildAspectRatio: 0.74,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
                _buildCashierMobileCheckoutPage(context),
              ],
            ),
          ),
          if (_cashierMobilePage == 0) _buildCashierMobileProductBar(context),
        ],
      ),
    );
  }

  /// Step 2: line items, totals, and payment (only after user taps next on step 1).
  Widget _buildCashierMobileCheckoutPage(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;

    return Consumer<SalesModel>(
      builder: (context, sales, _) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Material(
              color: cs.surface,
              elevation: 0,
              child: Padding(
                padding: EdgeInsets.only(
                  left: 4,
                  right: 8,
                  top: MediaQuery.paddingOf(context).top > 0 ? 4 : 8,
                  bottom: 8,
                ),
                child: Row(
                  children: [
                    IconButton(
                      tooltip: 'Бараа руу буцах',
                      onPressed: _goCashierProductsStep,
                      icon: const Icon(Icons.arrow_back_rounded),
                    ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _staffCartPaymentBanner(context),
                            style: tt.titleLarge?.copyWith(
                              fontWeight: FontWeight.w800,
                              letterSpacing: -0.3,
                            ),
                          ),
                          Text(
                            sales.isSaleEmpty
                                ? 'Эхлээд бараа сонгоно уу'
                                : '${sales.uniqueSaleItems} төрөл · ${sales.salePieceCountApprox} ширхэг',
                            style: tt.bodySmall?.copyWith(
                              color: cs.onSurfaceVariant,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (!sales.isSaleEmpty)
                      IconButton.filledTonal(
                        tooltip: 'Сагс цэвэрлэх',
                        onPressed: () => _clearSaleAndRestock(context, sales),
                        icon: Icon(
                          Icons.delete_sweep_rounded,
                          color: cs.error,
                        ),
                        style: IconButton.styleFrom(
                          backgroundColor:
                              cs.errorContainer.withValues(alpha: 0.45),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            Divider(height: 1, color: cs.outlineVariant),
            Expanded(
              child: sales.isSaleEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(32),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              Icons.shopping_basket_outlined,
                              size: 56,
                              color: cs.onSurfaceVariant.withValues(alpha: 0.6),
                            ),
                            const SizedBox(height: 16),
                            Text(
                              'Сагс хоосон',
                              style: tt.titleMedium?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              'Бараа нэмсний дараа энд харагдана',
                              textAlign: TextAlign.center,
                              style: tt.bodyMedium?.copyWith(
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                            const SizedBox(height: 24),
                            FilledButton.tonalIcon(
                              onPressed: _goCashierProductsStep,
                              icon: const Icon(Icons.storefront_rounded),
                              label: const Text('Бараа сонгох'),
                            ),
                          ],
                        ),
                      ),
                    )
                  : ListView(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                      physics: const BouncingScrollPhysics(),
                      children: [
                        for (final item in sales.currentSaleItems)
                          _buildSaleItemTile(context, item, sheetStyle: true),
                      ],
                    ),
            ),
            if (!sales.isSaleEmpty) _buildSheetSaleSummary(context, sales),
          ],
        );
      },
    );
  }

  Widget _buildCashierMobileProductBar(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;

    return Material(
      elevation: 8,
      shadowColor: Colors.black38,
      color: cs.surface,
      child: SafeArea(
        top: false,
        child: Container(
          decoration: BoxDecoration(
            border: Border(
              top: BorderSide(color: cs.outlineVariant),
            ),
          ),
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: Consumer<SalesModel>(
            builder: (context, sales, _) {
              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _staffCartChipLabel(context),
                              style: tt.labelLarge?.copyWith(
                                color: cs.onSurfaceVariant,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              sales.isSaleEmpty
                                  ? 'Бараа сонгоно уу'
                                  : '${sales.uniqueSaleItems} төрөл · ${sales.salePieceCountApprox} ширхэг',
                              style: tt.bodyMedium?.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (!sales.isSaleEmpty)
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Text(
                              'Нийт',
                              style: tt.labelSmall?.copyWith(
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                            Text(
                              // Кассанд авах бодит дүн (НӨАТ-гүй борлуулалтад
                              // хасалт хийгдсэний дараах).
                              MntAmountFormatter.formatTugrikSpaced(
                                  sales.payableTotal),
                              style: tt.titleMedium?.copyWith(
                                fontWeight: FontWeight.w800,
                                color: cs.primary,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ],
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed:
                        sales.isSaleEmpty ? null : _goCashierCheckoutStep,
                    icon: const Icon(Icons.arrow_forward_rounded, size: 22),
                    label: const Text(
                      'Дараагийн алхам',
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 16,
                      ),
                    ),
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  // Tablet layout - side by side
  Widget _buildTabletLayout(BuildContext context) {
    return Row(
      children: [
        // Products panel - 70% width
        Expanded(
          flex: 7,
          child: _baraaEsvelShiree(
            context,
            Column(
              children: [
                _buildSearchAndCategories(context),
                Expanded(child: _buildProductsGrid(context)),
              ],
            ),
          ),
        ),
        // Sale panel - 30% width
        Expanded(
          flex: 3,
          child: Container(
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surfaceContainerHighest,
              border: Border(
                left: BorderSide(
                  color: Theme.of(context).colorScheme.outlineVariant,
                ),
              ),
            ),
            child: _buildSalePanel(context),
          ),
        ),
      ],
    );
  }

  // Desktop layout - larger side by side
  Widget _buildDesktopLayout(BuildContext context) {
    return Row(
      children: [
        // Products panel - 65% width
        Expanded(
          flex: 13,
          child: _baraaEsvelShiree(
            context,
            Column(
              children: [
                _buildSearchAndCategories(context),
                Expanded(child: _buildProductsGrid(context)),
              ],
            ),
          ),
        ),
        // Sale panel - 35% width
        Expanded(
          flex: 7,
          child: Container(
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surfaceContainerLow,
              border: Border(
                left: BorderSide(
                  color: Theme.of(context).colorScheme.outlineVariant.withValues(alpha: 0.5),
                ),
              ),
            ),
            child: _buildSalePanel(context),
          ),
        ),
      ],
    );
  }

  // POS Device layout - optimized for large screens
  Widget _buildPosLayout(BuildContext context) {
    return Row(
      children: [
        // Products panel - 60% width
        Expanded(
          flex: 6,
          child: _baraaEsvelShiree(
            context,
            Column(
              children: [
                _buildSearchAndCategories(context),
                Expanded(child: _buildProductsGrid(context)),
              ],
            ),
          ),
        ),
        // Sale panel - 40% width
        Expanded(
          flex: 4,
          child: Container(
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surfaceContainerLow,
              border: Border(
                left: BorderSide(
                  color: Theme.of(context).colorScheme.outlineVariant.withValues(alpha: 0.5),
                ),
              ),
            ),
            child: _buildSalePanel(context),
          ),
        ),
      ],
    );
  }

  // Search and categories section
  Widget _buildSearchAndCategories(BuildContext context) {
    return Padding(
      padding: context.responsivePadding,
      child: Column(
        children: [
          TextField(
            controller: _searchController,
            onChanged: (value) => setState(() {}),
            textInputAction: TextInputAction.search,
            // "Хайх" дарахад гар хаагдана — жагсаалт аль хэдийн шүүгдсэн.
            onSubmitted: (_) => FocusScope.of(context).unfocus(),
            decoration: InputDecoration(
              hintText: 'Бүтээгдэхүүн хайх...',
              prefixIcon:
                  Icon(Icons.search, size: context.responsiveIconSize(24)),
              suffixIcon: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: 'Баркод уншуулах',
                    icon: Icon(
                      Icons.qr_code_scanner_rounded,
                      size: context.responsiveIconSize(22),
                    ),
                    onPressed: () => _quickScanToCart(context),
                  ),
                  if (_searchController.text.isNotEmpty)
                    IconButton(
                      icon: Icon(
                        Icons.clear,
                        size: context.responsiveIconSize(20),
                      ),
                      onPressed: () {
                        _searchController.clear();
                        setState(() {});
                      },
                    ),
                ],
              ),
            ),
          ),
          SizedBox(height: context.spacing),
          SizedBox(
            height: context.isMobile ? 36 : 40,
            child: Consumer<InventoryModel>(
              builder: (context, inventory, child) {
                final categoryChips = inventory.categories
                    .where((c) => c != 'Бүгд' && c != 'All')
                    .toList();
                int countFor(String category) {
                  return inventory.inventory.where((item) {
                    final p = item.product;
                    return p.category == category ||
                        p.angilal == category ||
                        (p.angilal?.contains(category) == true);
                  }).length;
                }

                return Row(
                  children: [
                    // "View All" button
                    Padding(
                      padding: EdgeInsets.only(right: context.spacing * 0.5),
                      child: FilterChip(
                        label: Text(
                          'Бүгдийг харах (${inventory.inventory.length})',
                          style: TextStyle(
                            fontSize: context.responsiveFontSize(12),
                          ),
                        ),
                        selected: _selectedCategory == 'Бүгд',
                        onSelected: (selected) {
                          setState(() => _selectedCategory = 'Бүгд');
                        },
                      ),
                    ),
                    // Category chips
                    Expanded(
                      child: ListView.builder(
                        scrollDirection: Axis.horizontal,
                        itemCount: categoryChips.length,
                        itemBuilder: (context, index) {
                          final category = categoryChips[index];
                          final isSelected = _selectedCategory == category;
                          return Padding(
                            padding:
                                EdgeInsets.only(right: context.spacing * 0.5),
                            child: FilterChip(
                              label: Text(
                                '$category (${countFor(category)})',
                                style: TextStyle(
                                  fontSize: context.responsiveFontSize(12),
                                ),
                              ),
                              selected: isSelected,
                              onSelected: (selected) {
                                setState(() => _selectedCategory = category);
                              },
                            ),
                          );
                        },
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

  // Products grid section
  Widget _buildProductsGrid(
    BuildContext context, {
    int? gridCrossAxisCount,
    double? gridChildAspectRatio,
  }) {
    final crossCount = gridCrossAxisCount ?? context.gridColumns;
    // Таблет/Z Fold дээр 1.0 (дөрвөлжин) байхад зургийн хэсэг маш намхан
    // болж −/тоо/+ товчнууд давхцдаг байв — утастай ижил өндөр карт.
    final aspect = gridChildAspectRatio ?? 0.72;

    return Consumer2<InventoryModel, SalesModel>(
      builder: (context, inventory, sales, child) {
        // Use raw [inventory.inventory], not [filteredInventory]: the latter applies
        // [InventoryModel]'s global search/category (e.g. from Inventory screen), which
        // would persist and hide products here while this screen's search field stays empty.
        final products = inventory.inventory.where((item) {
          final showAll =
              _selectedCategory == 'Бүгд' || _selectedCategory == 'All';
          final p = item.product;
          final matchesCategory = showAll ||
              p.category == _selectedCategory ||
              p.angilal == _selectedCategory ||
              (p.angilal?.contains(_selectedCategory) == true);
          final matchesSearch = _searchQuery.isEmpty ||
              item.product.name
                  .toLowerCase()
                  .contains(_searchQuery.toLowerCase()) ||
              item.product.code
                      ?.toLowerCase()
                      .contains(_searchQuery.toLowerCase()) ==
                  true ||
              item.product.barCode
                      ?.toLowerCase()
                      .contains(_searchQuery.toLowerCase()) ==
                  true;
          return matchesCategory && matchesSearch;
        }).toList();

        // Keep rows that are still in the *current* sale with in-stock items until the
        // sale is cleared; only then sort true out-of-stock to the bottom.
        bool gridShelfSortActive(InventoryItem i) {
          if (!i.product.isAvailable) return false;
          final inThisSale = _saleQtyForProduct(sales, i.product);
          return i.currentStock > 0 || inThisSale > 0;
        }

        products.sort((a, b) {
          final aa = gridShelfSortActive(a);
          final ab = gridShelfSortActive(b);
          if (aa != ab) return aa ? -1 : 1;
          // Хамгийн СҮҮЛД бүртгэсэн бараа эхэнд — өмнө нь нэрээр цагаан
          // толгойн дарааллаар эрэмбэлдэг тул шинэ бараа доогуур булагдаж,
          // кассчин олдоггүй байв. Бараа материалын дэлгэцтэй ЯГ ижил
          // түлхүүрээр ([InventoryItem.registeredAtKey]) эрэмбэлнэ.
          final byStamp = b.registeredAtKey.compareTo(a.registeredAtKey);
          if (byStamp != 0) return byStamp;
          return a.product.name.compareTo(b.product.name);
        });

        if (products.isEmpty) {
          return Center(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  Icons.search_off,
                  size: context.responsiveIconSize(64),
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
                SizedBox(height: context.spacing),
                Text(
                  'Бүтээгдэхүүн олдсонгүй',
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                        fontSize: context.responsiveFontSize(16),
                      ),
                ),
              ],
            ),
          );
        }

        return RefreshIndicator(
          // Үлдэгдлийг ГАРААР шинэчлэх зам — сокет тасарсан үед ч кассчин
          // тооллого/вебийн хөдөлгөөнийг шууд татаж чадна.
          onRefresh: () => inventory.refreshInventory(force: true),
          child: GridView.builder(
          padding: context.responsivePadding,
          // Баганын тоог тогтоогоогүй үед (таблет/десктоп) дэлгэцийн биш, энэ
          // хэсгийн бодит өргөнөөр (карт ≤170px) — хажууд сагсны самбартай
          // тул нээлттэй Z Fold дээр 4 багана хэт нарийн карт болдог байв.
          gridDelegate: gridCrossAxisCount != null
              ? SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: crossCount,
                  childAspectRatio: aspect,
                  crossAxisSpacing: context.spacing,
                  mainAxisSpacing: context.spacing,
                )
              : SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 170,
                  childAspectRatio: aspect,
                  crossAxisSpacing: context.spacing,
                  mainAxisSpacing: context.spacing,
                ),
          cacheExtent: 280,
          physics: const AlwaysScrollableScrollPhysics(
            parent: BouncingScrollPhysics(),
          ),
          itemCount: products.length,
          itemBuilder: (context, index) {
            final item = products[index];
            final inSale = _saleQtyForProduct(sales, item.product);
            return _ProductCard(
              key: ValueKey(item.product.id),
              item: item,
              inSaleQuantity: inSale,
              // Үлдэгдэл ҮЛДСЭН үед л "+" идэвхтэй. Өмнө нь `|| inSale > 0`
              // байсан тул нэг ч ширхэг сагсанд орсны дараа үлдэгдэл дууссан
              // ч "+" ажилласаар, үлдэгдэл нь "−15 хайрцаг" хүртэл хасах утга
              // руу ордог байв. [InventoryModel.deductStock] нь тэнцлээ
              // хадгалахын тулд хасах утгыг хориглодоггүй тул хязгаарыг ЭНД
              // тавина ([InventoryModel.canSell]).
              onTap: inventory.canSell(item.product.id)
                  ? () {
                      // Бараа сонгосны дараа хайлтын гар хаагдана.
                      FocusScope.of(context).unfocus();
                      // Үлдэгдлийг ХАСАЖ чадсан үед л сагсанд нэмнэ —
                      // ингэснээр сагс ба үлдэгдэл хэзээ ч салахгүй.
                      if (inventory.deductStock(item.product.id, 1)) {
                        sales.addToSale(item.product);
                        return;
                      }
                      showAppSnackBar(context, 'Барааны үлдэгдэл олдсонгүй', variant: AppSnackVariant.error);
                    }
                  : () {
                      FocusScope.of(context).unfocus();
                      showAppSnackBar(context, 'Бүтээгдэхүүн дууссан', variant: AppSnackVariant.error);
                    },
              onRemoveOneFromSale: inSale > 0
                  ? () {
                      // Үлдэгдлийг ЗӨВХӨН үнэхээр хассан үед буцаана — эс
                      // тэгвээс хасагдаагүй ч үлдэгдэл нэмэгдсээр байна.
                      if (sales.decrementSaleQuantity(item.product)) {
                        inventory.restock(item.product.id, 1);
                      }
                    }
                  : null,
              onRemoveLineFromSale: inSale > 0
                  ? () => sales.removeLineRestoringStock(
                        item.product.id,
                        inventory: inventory,
                      )
                  : null,
              saleQuantityLabel: sales.saleQuantityLabel(item.product),
              onEditQuantity: (item.product.isBoxSaleUnit ||
                      item.product.isWeightSaleUnit)
                  ? () => _openQuantitySheet(context, inventory, sales, item)
                  : null,
              onTypeQuantity: () {
                FocusScope.of(context).unfocus();
                _openTypeQuantityDialog(context, inventory, sales, item);
              },
            );
          },
          ),
        );
      },
    );
  }

  // Sale panel section (split layouts: tablet / desktop / non-cashier mobile).
  Widget _buildSalePanel(BuildContext context) {
    return Consumer<SalesModel>(
      builder: (context, sales, child) {
        return ListView(
          padding: EdgeInsets.zero,
          physics: const ClampingScrollPhysics(),
          children: _salePanelListChildren(context, sales),
        );
      },
    );
  }

  Widget _buildSaleItemTile(
    BuildContext context,
    SaleItem item, {
    required bool sheetStyle,
  }) {
    final sales = context.read<SalesModel>();
    final ajiltan = context.read<AuthModel>().posSession?.ajiltan;
    final tok = ajiltan?['tsonkhniiTokhirgoo'];
    final hasPricePerm = ajiltan != null &&
        (ajiltan['AdminEsekh'] == true ||
            ajiltan['adminEsekh'] == true ||
            (tok is Map && tok['uniiOorchlogch'] == true));
    return _SaleItemTile(
      sheetMode: sheetStyle,
      item: item,
      dorvonNegFreeUnits:
          sales.dorvonNegCalc.freeUnitsById[item.product.id] ?? 0,
      showBulkAction:
          item.product.buuniiUneEsekh == true &&
          item.product.buuniiUneJagsaalt.isNotEmpty,
      showPromoAction: item.product.uramshuulal.isNotEmpty,
      onBulkTap: () => _showBulkPricingSheet(context, item),
      onPromoTap: () => _showPromotionSheet(context, item),
      onPriceTap: sales.webTaxContext?.baraaUneOorchlokh == true &&
              hasPricePerm &&
              !item.isGiftLine
          ? () => _showUneOorchlokhDialog(context, item)
          : null,
      onBoxPiecesTap: item.product.isBoxSaleUnit &&
              item.uramshuulaliinId == null
          ? () => showBoxLinePiecesSheet(context, item)
          : null,
      onIncrement: () {
        final inventory = context.read<InventoryModel>();
        if (item.product.isBoxSaleUnit && item.boxPiecesSold != null) {
          final neg = item.negPerBox;
          final maxPieces = item.product.boditUldegdel * neg;
          if (item.boxPiecesSold! + 1 > maxPieces + 0.001) {
            showAppSnackBar(context, 'Үлдэгдэл хүрэлцэхгүй байна',
                variant: AppSnackVariant.error);
            return;
          }
          sales.setBoxLinePieces(
            item.product.id,
            item.boxPiecesSold! + 1,
            inventory: inventory,
          );
          return;
        }
        // Үлдэгдлээс ИЛҮҮ зарахыг хориглоно — сагсны мөрөн дээрх "+" нь
        // картныхтай ижил дүрэмтэй байх ёстой, эс тэгвээс үлдэгдэл эндүүр
        // хасах утга руу орно.
        if (!inventory.canSell(item.product.id)) {
          showAppSnackBar(context, 'Бүтээгдэхүүн дууссан',
              variant: AppSnackVariant.error);
          return;
        }
        // Үлдэгдлийг хасаж чадсан тохиолдолд Л сагсны тоог нэмнэ.
        if (!inventory.deductStock(item.product.id, 1)) {
          showAppSnackBar(context, 'Барааны үлдэгдэл олдсонгүй');
          return;
        }
        sales.incrementSaleQuantity(item.product.id);
      },
      onDecrement: () {
        final inventory = context.read<InventoryModel>();
        if (item.product.isBoxSaleUnit && item.boxPiecesSold != null) {
          if (item.boxPiecesSold! > 1) {
            sales.setBoxLinePieces(
              item.product.id,
              item.boxPiecesSold! - 1,
              inventory: inventory,
            );
          } else {
            sales.removeLineRestoringStock(item.product.id, inventory: inventory);
          }
          return;
        }
        if (sales.decrementSaleQuantity(item.product)) {
          inventory.restock(item.product.id, 1);
        }
      },
      onRemove: () {
        final inventory = context.read<InventoryModel>();
        sales.removeLineRestoringStock(item.product.id, inventory: inventory);
      },
    );
  }

  List<Widget> _salePanelListChildren(
    BuildContext context,
    SalesModel sales,
  ) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    final summaryBlock = _buildClassicSaleSummary(context, sales);

    return [
      // Modern Glass / Elevated Header Card
      Container(
        margin: const EdgeInsets.fromLTRB(14, 14, 14, 8),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        decoration: BoxDecoration(
          color: colorScheme.surface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: colorScheme.outlineVariant.withValues(alpha: 0.6),
          ),
          boxShadow: [
            BoxShadow(
              color: colorScheme.shadow.withValues(alpha: 0.04),
              blurRadius: 10,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            // Нарийн самбарт (Z Fold нээлттэй, босоо таблет — дэлгэцийн 30%)
            // багтахаар: гарчиг таслагдана, шошго жижгэрнэ, дүрс нуугдана.
            LayoutBuilder(
              builder: (context, c) {
                final narii = c.maxWidth < 220;
                return Row(
                  children: [
                    if (!narii) ...[
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: colorScheme.primaryContainer
                              .withValues(alpha: 0.5),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Icon(
                          Icons.shopping_bag_rounded,
                          color: colorScheme.primary,
                          size: 20,
                        ),
                      ),
                      const SizedBox(width: 12),
                    ],
                    Expanded(
                      child: Text(
                        _staffSalePanelTitle(context),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w800,
                          fontSize: context.responsiveFontSize(17),
                          letterSpacing: 0.2,
                        ),
                      ),
                    ),
                    if (!sales.isSaleEmpty) ...[
                      Flexible(
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 5),
                          decoration: BoxDecoration(
                            color: colorScheme.primaryContainer,
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              '${sales.saleItemCount} бараа',
                              style: textTheme.labelSmall?.copyWith(
                                color: colorScheme.onPrimaryContainer,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 2),
                      IconButton(
                        tooltip: 'Цэвэрлэх',
                        visualDensity: VisualDensity.compact,
                        padding: EdgeInsets.zero,
                        constraints:
                            const BoxConstraints(minWidth: 36, minHeight: 36),
                        onPressed: () => _clearSaleAndRestock(context, sales),
                        icon: const Icon(
                          Icons.delete_outline_rounded,
                          size: 20,
                          color: AppColors.error,
                        ),
                      ),
                    ],
                  ],
                );
              },
            ),
            if (sales.dorvonNegPromo != null &&
                sales.dorvonNegCalc.freeCount > 0) ...[
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  color: AppColors.successContainer,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: AppColors.success.withValues(alpha: 0.4),
                  ),
                ),
                child: Text(
                  '🎁 ${sales.dorvonNegPromo?['ner'] ?? 'Урамшуулал'} — '
                  '${sales.dorvonNegCalc.freeCount} ширхэг үнэгүй',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: AppColors.onSuccessContainer,
                    fontWeight: FontWeight.w700,
                    fontSize: 12,
                  ),
                ),
              ),
            ],
            if (sales.dorvonNegCalc.hasTie) ...[
              const SizedBox(height: 8),
              Material(
                color: Colors.amber.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(10),
                child: InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: () => showDorvonNegTieBreakerSheet(context, sales),
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 10, vertical: 8),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: Colors.amber.withValues(alpha: 0.5),
                      ),
                    ),
                    child: Text(
                      '⚖️ Ижил үнэтэй ${sales.dorvonNegCalc.tieCandidates.length}'
                      ' бараанаас ${sales.dorvonNegCalc.tieSlotsNeeded} ширхэгийг сонгох',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: Colors.amber.shade900,
                        fontWeight: FontWeight.w700,
                        fontSize: 12,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
      if (sales.isSaleEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 44, horizontal: 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.all(22),
                decoration: BoxDecoration(
                  color: colorScheme.primaryContainer.withValues(alpha: 0.3),
                  shape: BoxShape.circle,
                  boxShadow: [
                    BoxShadow(
                      color: colorScheme.primary.withValues(alpha: 0.1),
                      blurRadius: 20,
                      spreadRadius: 2,
                    ),
                  ],
                ),
                child: Icon(
                  Icons.shopping_bag_outlined,
                  size: 54,
                  color: colorScheme.primary,
                ),
              ),
              const SizedBox(height: 16),
              Text(
                'Сагс хоосон байна',
                style: textTheme.titleMedium?.copyWith(
                  color: colorScheme.onSurface,
                  fontWeight: FontWeight.w800,
                  fontSize: 17,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 6),
              Text(
                'Зүүн талын бүтээгдэхүүнүүдээс сонгон сагсанд нэмнэ үү',
                style: textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                  fontSize: 13,
                ),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        )
      else
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final item in sales.currentSaleItems)
                _buildSaleItemTile(context, item, sheetStyle: false),
            ],
          ),
        ),
      summaryBlock,
    ];
  }

  Widget _buildClassicSaleSummary(BuildContext context, SalesModel sales) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final auth = context.watch<AuthModel>();
    return Container(
      margin: const EdgeInsets.fromLTRB(14, 8, 14, 16),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: colorScheme.outlineVariant.withValues(alpha: 0.7),
        ),
        boxShadow: [
          BoxShadow(
            color: colorScheme.shadow.withValues(alpha: 0.08),
            blurRadius: 16,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Тооцоо',
            style: textTheme.labelLarge?.copyWith(
              color: colorScheme.onSurfaceVariant,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.4,
            ),
          ),
          const SizedBox(height: 12),
          _buildSummaryRow(
            context: context,
            label: 'Дүн',
            amount:
                sales.lineGrossBase > 0 ? sales.lineGrossBase : sales.subtotal,
            isTotal: false,
          ),
          if (sales.effectiveDiscount > 0.009) ...[
            const SizedBox(height: 6),
            _buildSummaryRow(
              context: context,
              label: 'Хөнгөлөлт',
              amount: -sales.effectiveDiscount,
              isTotal: false,
            ),
          ],
          // НӨАТ-гүй борлуулалтад мөрийн дүнгээс НӨАТ хасагддаг — үүнийг
          // харуулахгүй бол "Дүн" ба "Нийт төлөх"-ийн зөрүү тайлбаргүй үлдэнэ.
          if (sales.excludedVat > 0.009) ...[
            const SizedBox(height: 6),
            _buildSummaryRow(
              context: context,
              label: 'НӨАТ (хасагдсан)',
              amount: -sales.excludedVat,
              isTotal: false,
            ),
          ],
          // НӨАТ-гүй дүн → НӨАТ → нийт төлөх. НӨАТ-ийн дээрх мөр нь НӨАТ
          // багтсан бүтэн дүн байсан тул задаргаа нь нийлбэртэйгээ таардаггүй,
          // НӨАТ нь дээрээс НЭМЭГДЭЖ байгаа мэт харагддаг байв.
          if (sales.tax > 0) ...[
            const SizedBox(height: 6),
            _buildSummaryRow(
              context: context,
              label: 'НӨАТ-гүй дүн',
              amount: sales.netTotal,
              isTotal: false,
            ),
            const SizedBox(height: 6),
            _buildSummaryRow(
              context: context,
              label: 'НӨАТ (10%)',
              amount: sales.tax,
              isTotal: false,
            ),
          ],
          const SizedBox(height: 12),
          Divider(height: 1, color: colorScheme.outlineVariant),
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(
                flex: 2,
                child: Text(
                  'Нийт төлөх',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                    fontSize: 16,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                flex: 3,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerRight,
                  child: Text(
                    MntAmountFormatter.formatTugrikSpaced(sales.payableTotal),
                    style: textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w900,
                      color: colorScheme.primary,
                      fontSize: 22,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          _buildParkSaleActions(context, sales),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            height: 52,
            child: FilledButton.icon(
              onPressed:
                  sales.isSaleEmpty ? null : () => _openPaymentScreen(context),
              icon: const Icon(Icons.payments_rounded, size: 22),
              label: const Text(
                'Төлбөр төлөх',
                style: TextStyle(
                  fontWeight: FontWeight.w800,
                  fontSize: 16,
                ),
              ),
              style: FilledButton.styleFrom(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
                elevation: 2,
              ),
            ),
          ),
          if (widget.mobileStaffMode ||
              auth.staffAccess.allowsMobile ||
              auth.staffAccess.allowsPosSystem ||
              auth.canSubmitPosSales) ...[
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              // Тогтмол 48px өндөр + урт шошго ("Касс руу картын хүсэлт
              // илгээх") нарийн дэлгэц дээр багтахгүй тасардаг байсан тул
              // хамгийн багадаа 48px, шаардлагатай бол 2 мөрөөр өснө.
              child: OutlinedButton.icon(
                onPressed: sales.isSaleEmpty
                    ? null
                    : () => _sendTerminalCardSignal(context, sales),
                icon: const Icon(Icons.point_of_sale_rounded, size: 20),
                label: Text(
                  AppLocalizations.of(context)
                      .tr('terminal_signal_send_kiosk'),
                  maxLines: 2,
                  textAlign: TextAlign.center,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 14,
                    height: 1.15,
                  ),
                ),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// Утасны "Борлуулалт ба төлбөр" хуудасны доод хэсэг — намхан: Нийт төлөх
  /// (дарахад задаргаа), нэг мөр үйлдэл, Төлбөр төлөх. Өмнө нь "Тооцоо" карт,
  /// задаргааны мөрүүд, 4-5 товч дэлгэцийн тал хувийг эзэлж барааны
  /// жагсаалт бараг харагддаггүй байв.
  Widget _buildSheetSaleSummary(BuildContext context, SalesModel sales) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final auth = context.watch<AuthModel>();
    final terminalKharuulakh = widget.mobileStaffMode ||
        auth.staffAccess.allowsMobile ||
        auth.staffAccess.allowsPosSystem ||
        auth.canSubmitPosSales;
    final zadargaaTei = sales.excludedVat > 0.009 || sales.tax > 0;

    return Material(
      color: cs.surface,
      elevation: 8,
      shadowColor: Colors.black26,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: zadargaaTei
                    ? () => setState(
                        () => _tootsooDelgerengui = !_tootsooDelgerengui)
                    : null,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    children: [
                      Text(
                        'Нийт төлөх',
                        style: tt.titleMedium?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      if (zadargaaTei)
                        Icon(
                          _tootsooDelgerengui
                              ? Icons.expand_less_rounded
                              : Icons.expand_more_rounded,
                          size: 20,
                          color: cs.onSurfaceVariant,
                        ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerRight,
                          child: Text(
                            MntAmountFormatter.formatTugrikSpaced(
                                sales.payableTotal),
                            style: tt.titleLarge?.copyWith(
                              fontWeight: FontWeight.w800,
                              color: cs.primary,
                              fontSize: 20,
                              fontFeatures: const [
                                FontFeature.tabularFigures()
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (_tootsooDelgerengui && zadargaaTei) ...[
                const SizedBox(height: 4),
                _sheetSummaryLine(
                  context,
                  'Дүн',
                  sales.lineGrossBase > 0 ? sales.lineGrossBase : sales.subtotal,
                  false,
                ),
                if (sales.excludedVat > 0.009) ...[
                  const SizedBox(height: 4),
                  _sheetSummaryLine(
                      context, 'НӨАТ (хасагдсан)', -sales.excludedVat, false),
                ],
                if (sales.tax > 0) ...[
                  const SizedBox(height: 4),
                  _sheetSummaryLine(
                      context, 'НӨАТ-гүй дүн', sales.netTotal, false),
                  const SizedBox(height: 4),
                  _sheetSummaryLine(context, 'НӨАТ (10%)', sales.tax, false),
                ],
              ],
              const SizedBox(height: 8),
              _buildParkSaleActions(
                context,
                sales,
                onTerminal: terminalKharuulakh
                    ? () => _sendTerminalCardSignal(context, sales)
                    : null,
              ),
              const SizedBox(height: 8),
              FilledButton.icon(
                onPressed: sales.isSaleEmpty
                    ? null
                    : () => _openPaymentScreen(context),
                icon: const Icon(Icons.payments_rounded, size: 22),
                label: const Text(
                  'Төлбөр төлөх',
                  style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
                ),
                style: FilledButton.styleFrom(
                  minimumSize: const Size(0, 50),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _sheetSummaryLine(
    BuildContext context,
    String label,
    double amount,
    bool emphasize,
  ) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Flexible(
          flex: 2,
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: tt.bodyLarge?.copyWith(
              color: cs.onSurfaceVariant,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
        const SizedBox(width: 8),
        Flexible(
          flex: 3,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerRight,
            child: Text(
              MntAmountFormatter.formatTugrikSpaced(amount),
              style: tt.bodyLarge?.copyWith(
                fontWeight: FontWeight.w700,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildSummaryRow({
    required BuildContext context,
    required String label,
    required double amount,
    required bool isTotal,
  }) {
    final textTheme = Theme.of(context).textTheme;
    final colorScheme = Theme.of(context).colorScheme;

    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Flexible(
          flex: 2,
          child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: isTotal
              ? textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                  fontSize: context.responsiveFontSize(16),
                )
              : textTheme.bodyMedium?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                  fontSize: context.responsiveFontSize(14),
                ),
        ),
        ),
        const SizedBox(width: 8),
        Flexible(
          flex: 3,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerRight,
            child: Text(
              'MNT ${MntAmountFormatter.format(amount)}',
              style: isTotal
                  ? textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: colorScheme.primary,
                      fontSize: context.responsiveFontSize(18),
                    )
                  : textTheme.bodyMedium?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                      fontSize: context.responsiveFontSize(14),
                    ),
            ),
          ),
        ),
      ],
    );
  }

  // Get search query
  String get _searchQuery => _searchController.text.trim();
}

class _ProductCard extends StatelessWidget {
  final InventoryItem item;
  final VoidCallback onTap;

  /// Units of this SKU in the active sale (drives border + badge).
  final int inSaleQuantity;

  /// Remove one unit from sale + restock (shown as − on card when in sale).
  final VoidCallback? onRemoveOneFromSale;

  /// Барааг сагснаас БҮРЭН хасах (картны зүүн дээд буланд (x)).
  final VoidCallback? onRemoveLineFromSale;

  /// Хайрцаг задлах / грамм оруулах цонхыг нээх (зөвхөн тийм бараанд).
  final VoidCallback? onEditQuantity;

  /// Сагсанд орсон тоог харуулах шошго — жингийн бараанд "250гр" гэх мэт.
  final String? saleQuantityLabel;

  /// Тоо ширхэгийг гараар бичих (картыг удаан дарах / "×N" дээр дарах).
  final VoidCallback? onTypeQuantity;

  const _ProductCard({
    super.key,
    required this.item,
    required this.onTap,
    this.inSaleQuantity = 0,
    this.onRemoveOneFromSale,
    this.onRemoveLineFromSale,
    this.onEditQuantity,
    this.saleQuantityLabel,
    this.onTypeQuantity,
  });

  static const Color _stockPlentyGreen = Color(0xFF16A34A);
  static const Color _stockLowRed = Color(0xFFDC2626);

  /// Fixed footer so every grid tile has the same total height (image + info).
  static double _footerHeight(BuildContext context) {
    final fs = context.responsiveFontSize(11);
    final fs9 = context.responsiveFontSize(9);
    final fs10 = context.responsiveFontSize(10);
    final padV = 8.0 + (context.spacing * 0.5 + 4);
    final titleH = fs * 1.2 * 2;
    final codeH = fs9 * 1.25;
    final gapSmall = context.spacing * 0.2;
    final stockH = fs10 * 1.35;
    // spaceBetween gap + small buffer for price alignment
    return (padV + titleH + gapSmall + codeH + 6 + stockH + 2)
        .clamp(90.0, 132.0);
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final inCart = inSaleQuantity > 0;
    final multiInCart = inSaleQuantity >= 2;
    final isService = item.product.ajilUilchilgeeEsekh == true;
    final stock = item.currentStock;
    final stockHealthy = stock > 20;
    final stockColor = isService
        ? colorScheme.primary
        : (stockHealthy ? _stockPlentyGreen : _stockLowRed);

    // Үлдэгдэл ба үнийн шошго нь ИЖИЛ хэлбэртэй байх ёстой — доорх
    // хэмжээсүүдийг хоёул хуваалцана (өмнө нь радиус 100/10, доторх зай
    // 3/5, үсгийн хэмжээ 9/11 гэж зөрж, өөр өндөртэй харагддаг байв).
    const badgeRadius = 100.0;
    const badgePadding =
        EdgeInsets.symmetric(horizontal: 10, vertical: 4);
    final badgeFontSize = context.responsiveFontSize(10);
    const badgeFontWeight = FontWeight.w700;

    final borderColor =
        inCart ? colorScheme.primary : colorScheme.outlineVariant;
    final borderWidth = inCart ? 2.5 : 1.0;

    return LayoutBuilder(builder: (context, constraints) {
    final kompakt = constraints.maxWidth < 150;
    return Material(
      color: inCart
          ? colorScheme.primaryContainer.withValues(alpha: 0.35)
          : colorScheme.surface,
      elevation: 1,
      shadowColor: Colors.black26,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: borderColor, width: borderWidth),
      ),
      clipBehavior: Clip.antiAlias,
      // Карт дээр дарахад 1-ээр нэмнэ ("+"-тэй ижил). Зүүн/баруун талын
      // төвд −/+ товч, голд нь тоо ширхэг. Удаан дарахад тоо бичих цонх.
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        onLongPress: onTypeQuantity,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  AuthenticatedImage(
                    imageUrl: item.product.imageUrl,
                    fit: BoxFit.cover,
                  ),
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    height: 44,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            Colors.transparent,
                            Colors.black.withValues(alpha: 0.55),
                          ],
                        ),
                      ),
                    ),
                  ),
                  if (item.isOutOfStock && !inCart && !isService)
                    Container(
                      color: Colors.black54,
                      alignment: Alignment.center,
                      child: Text(
                        'ДУУССАН',
                        style: textTheme.labelMedium?.copyWith(
                          color: Colors.white,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.5,
                        ),
                      ),
                    ),
                  if (inCart)
                    const Positioned(
                      top: 8,
                      left: 8,
                      child: Icon(
                        Icons.check_circle_rounded,
                        size: 22,
                        color: Colors.white,
                        shadows: [
                          Shadow(
                            color: Colors.black54,
                            blurRadius: 6,
                          ),
                        ],
                      ),
                    ),
                  // Тоо ширхэг — зургийн ГОЛД (дарахад тоо бичих цонх).
                  if (inCart)
                    Positioned.fill(
                      child: Center(
                      child: GestureDetector(
                        onTap: onTypeQuantity,
                        behavior: HitTestBehavior.opaque,
                        child: Container(
                        padding: EdgeInsets.symmetric(
                          horizontal: kompakt ? 7 : (multiInCart ? 12 : 10),
                          vertical: kompakt ? 4 : 7,
                        ),
                        decoration: BoxDecoration(
                          color: multiInCart
                              ? colorScheme.primary
                              : colorScheme.primary.withValues(alpha: 0.92),
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(
                            color: Colors.white,
                            width: multiInCart ? 2 : 1.5,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.35),
                              blurRadius: 8,
                              offset: const Offset(0, 2),
                            ),
                          ],
                        ),
                        child: Text(
                          saleQuantityLabel ?? '$inSaleQuantity',
                          style: textTheme.labelLarge?.copyWith(
                            color: colorScheme.onPrimary,
                            fontWeight: FontWeight.w900,
                            fontSize: kompakt ? 14 : 18,
                            height: 1,
                            fontFeatures: const [
                              FontFeature.tabularFigures(),
                            ],
                          ),
                        ),
                      ),
                      ),
                      ),
                    ),
                  if (inCart && onRemoveLineFromSale != null)
                    Positioned(
                      left: 0,
                      top: 0,
                      child: _ImageStepperButton(
                        kompakt: kompakt,
                        icon: Icons.close_rounded,
                        tooltip: 'Сагснаас хасах',
                        negative: true,
                        onTap: onRemoveLineFromSale,
                      ),
                    ),
                  // "−" — зүүн ирмэгийн босоо төвд
                  if (inCart && onRemoveOneFromSale != null)
                    Positioned(
                      left: 0,
                      top: 0,
                      bottom: 0,
                      child: Center(
                        child: _ImageStepperButton(
                        kompakt: kompakt,
                          icon: Icons.remove_rounded,
                          tooltip: 'Нэгээр хасах',
                          negative: true,
                          onTap: onRemoveOneFromSale,
                        ),
                      ),
                    ),
                  // Хайрцаг задлах / жин оруулах — АВТОМАТААР гарахгүй,
                  // зөвхөн энэ товчоор нээгдэнэ. Голд нь тоо ширхэг, хоёр
                  // талын төвд −/+ байрлах тул баруун ДЭЭД буланд.
                  if (onEditQuantity != null)
                    Positioned(
                      top: 0,
                      right: 0,
                      child: _ImageStepperButton(
                        kompakt: kompakt,
                        icon: item.product.isWeightSaleUnit
                            ? Icons.scale_rounded
                            : Icons.inventory_2_outlined,
                        tooltip: item.product.isWeightSaleUnit
                            ? 'Жин оруулах'
                            : 'Хайрцаг задлах',
                        onTap: onEditQuantity,
                      ),
                    ),
                  // "+" — баруун ирмэгийн босоо төвд; зөвхөн сагсанд орсон
                  // үед (эхний нэмэлтийг карт дээр дарж хийнэ).
                  if (inCart)
                  Positioned(
                    right: 0,
                    top: 0,
                    bottom: 0,
                    child: Center(
                      child: _ImageStepperButton(
                        kompakt: kompakt,
                        icon: Icons.add_rounded,
                        tooltip: 'Нэгээр нэмэх',
                        onTap: onTap,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            SizedBox(
              height: _footerHeight(context),
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  10,
                  8,
                  10,
                  context.spacing * 0.5 + 4,
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              SizedBox(
                                height:
                                    context.responsiveFontSize(11) * 1.2 * 2,
                                width: double.infinity,
                                child: Text(
                                  item.product.name,
                                  style: textTheme.titleSmall?.copyWith(
                                    fontWeight: FontWeight.w700,
                                    fontSize: context.responsiveFontSize(11),
                                    height: 1.2,
                                  ),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              SizedBox(height: context.spacing * 0.2),
                              SizedBox(
                                height: context.responsiveFontSize(9) * 1.25,
                                width: double.infinity,
                                child: Align(
                                  alignment: Alignment.centerLeft,
                                  child: Text(
                                    item.product.code ??
                                        item.product.barCode ??
                                        '',
                                    style: textTheme.labelSmall?.copyWith(
                                      color: colorScheme.onSurfaceVariant,
                                      fontSize: context.responsiveFontSize(9),
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          // Үлдэгдлийг бөөрөнхий "шошго" (pill) хэлбэрээр.
                          // Урьд нь энгийн текст байсан тул нарийн хайрцагт
                          // "Үлдэгдэл: 2..." гэж тасардаг байв — одоо
                          // [FittedBox] дотор багтаж, бүтнээрээ харагдана.
                          Tooltip(
                            message: isService
                                ? 'Ажил үйлчилгээ'
                                : (item.product.boxPiecesPerBoxHint ??
                                    'Үлдэгдэл: $stock ${item.product.posStockQuantitySuffix}'),
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: Alignment.centerLeft,
                                child: Container(
                                  padding: badgePadding,
                                  decoration: BoxDecoration(
                                    color: stockColor.withValues(alpha: 0.13),
                                    borderRadius:
                                        BorderRadius.circular(badgeRadius),
                                  ),
                                  child: Text(
                                    isService
                                        ? 'Ажил'
                                        : '$stock ${item.product.posStockQuantitySuffix}',
                                    maxLines: 1,
                                    softWrap: false,
                                    style: textTheme.labelSmall?.copyWith(
                                      color: stockColor,
                                      fontWeight: badgeFontWeight,
                                      fontSize: badgeFontSize,
                                      height: 1.1,
                                      fontFeatures: const [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    SizedBox(width: context.spacing * 0.5),
                    Flexible(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.end,
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          DecoratedBox(
                            decoration: BoxDecoration(
                              color: colorScheme.primaryContainer,
                              borderRadius:
                                  BorderRadius.circular(badgeRadius),
                            ),
                            child: Padding(
                              padding: badgePadding,
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  MntAmountFormatter.formatTugrikSpaced(
                                      item.product.price),
                                  style: textTheme.labelSmall?.copyWith(
                                    color: colorScheme.onPrimaryContainer,
                                    fontWeight: badgeFontWeight,
                                    fontSize: badgeFontSize,
                                    height: 1.1,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                  textAlign: TextAlign.right,
                                ),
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
          ],
        ),
      ),
    );
    });
  }
}

/// Барааны зураг дээрх дугуй +/− товч (сагсан дахь мөрийн тоологч).
class _ImageStepperButton extends StatelessWidget {
  const _ImageStepperButton({
    required this.icon,
    required this.onTap,
    required this.tooltip,
    this.negative = false,
    this.kompakt = false,
  });

  /// Нарийн карт (< 150px): жижиг товч — −, тоо, + хоорондоо давхцахгүй.
  final bool kompakt;

  final IconData icon;
  final VoidCallback? onTap;
  final String tooltip;

  /// "Хасах" товч уу. Нэмэх/хасах хоёрыг ӨНГӨӨР нь ялгаж, санамсаргүй буруу
  /// товч дарахаас сэргийлнэ.
  final bool negative;

  /// Хүрэх талбайн хэмжээ. Урьд нь дүрс 20px + дотор зай 6px = 32px байсан нь
  /// Material-ийн доод хэмжээ (48dp)-ээс хамаагүй бага, бас зурган дээр
  /// хагас тунгалаг хар дэвсгэртэй байсан тул "бараа нэмээд буцаад хасахад
  /// хүндрэлтэй" байв.
  static const double _hitSize = 46;
  static const double _visualSize = 34;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final bg = negative ? cs.error : cs.primary;
    final fg = negative ? cs.onError : cs.onPrimary;

    final hit = kompakt ? 34.0 : _hitSize;
    final visual = kompakt ? 28.0 : _visualSize;
    return Tooltip(
      message: tooltip,
      child: SizedBox(
        width: hit,
        height: hit,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: onTap,
            customBorder: const CircleBorder(),
            child: Center(
              child: Container(
                width: visual,
                height: visual,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: bg,
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white, width: 1.5),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.35),
                      blurRadius: 6,
                      offset: const Offset(0, 2),
                    ),
                  ],
                ),
                child: Icon(icon, size: kompakt ? 16 : 20, color: fg),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SaleItemTile extends StatelessWidget {
  const _SaleItemTile({
    required this.item,
    required this.onIncrement,
    required this.onDecrement,
    required this.onRemove,
    required this.showBulkAction,
    required this.showPromoAction,
    required this.onBulkTap,
    required this.onPromoTap,
    this.onBoxPiecesTap,
    this.onPriceTap,
    this.sheetMode = false,
    this.dorvonNegFreeUnits = 0,
  });

  final SaleItem item;
  final VoidCallback onIncrement;
  final VoidCallback onDecrement;
  final VoidCallback onRemove;
  final bool showBulkAction;
  final bool showPromoAction;
  final VoidCallback onBulkTap;
  final VoidCallback onPromoTap;
  final VoidCallback? onBoxPiecesTap;

  /// Тохиргоонд «Барааны худалдах үнэ өөрчлөх» асаалттай үед л.
  final VoidCallback? onPriceTap;
  final bool sheetMode;

  /// "N-т 1 үнэгүй" урамшуулалд энэ мөрөнд ноогдсон үнэгүй ширхэгийн тоо.
  final int dorvonNegFreeUnits;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final lineTotal = item.total;
    final dorvonNegFullyFree =
        dorvonNegFreeUnits > 0 && dorvonNegFreeUnits >= item.quantity;
    final dorvonNegPartiallyFree =
        dorvonNegFreeUnits > 0 && !dorvonNegFullyFree;

    final bool isBoxBroken =
        item.product.isBoxSaleUnit && item.boxPiecesSold != null;
    final bool isWeightCustom =
        item.product.isFractionalSaleUnit && item.soldWeightKg != null;
    final String butarkhaiNegj =
        item.product.isWeightSaleUnit ? 'кг' : item.product.posStockQuantitySuffix;

    final String stepperMainText;
    final String stepperSubText;
    if (isBoxBroken) {
      final p = item.boxPiecesSold!;
      stepperMainText =
          p % 1 == 0 ? p.toInt().toString() : p.toStringAsFixed(2);
      stepperSubText = 'ш';
    } else if (isWeightCustom) {
      final w = item.soldWeightKg!;
      stepperMainText =
          w % 1 == 0 ? w.toInt().toString() : w.toStringAsFixed(2);
      stepperSubText = butarkhaiNegj;
    } else {
      stepperMainText = '${item.quantity}';
      stepperSubText = item.product.posStockQuantitySuffix;
    }

    final String priceQtyText;
    if (isBoxBroken) {
      final perPiece = item.unitPrice / item.negPerBox;
      final p = item.boxPiecesSold!;
      final pStr =
          p % 1 == 0 ? p.toInt().toString() : p.toStringAsFixed(2);
      priceQtyText = '${MntAmountFormatter.format(perPiece)} × $pStr ш';
    } else if (isWeightCustom) {
      final w = item.soldWeightKg!;
      final wStr =
          w % 1 == 0 ? w.toInt().toString() : w.toStringAsFixed(3);
      priceQtyText = '${MntAmountFormatter.format(item.unitPrice)} × $wStr $butarkhaiNegj';
    } else {
      final suffix = item.product.isBoxSaleUnit ? ' хайрцаг' : '';
      priceQtyText =
          '${MntAmountFormatter.format(item.unitPrice)} × ${item.quantity}$suffix';
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final thumb = constraints.maxWidth < 360 ? 44.0 : 48.0;
        return Padding(
          padding: EdgeInsets.only(bottom: sheetMode ? 6 : 8),
          child: Material(
            color: dorvonNegFullyFree
                ? AppColors.success.withValues(alpha: 0.08)
                : sheetMode
                    ? colorScheme.surfaceContainerLow
                    : colorScheme.surfaceContainerHighest,
            elevation: 0,
            shadowColor: Colors.transparent,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: BorderSide(
                color: dorvonNegFullyFree
                    ? AppColors.success.withValues(alpha: 0.5)
                    : dorvonNegPartiallyFree
                        ? AppColors.success.withValues(alpha: 0.3)
                        : colorScheme.outline.withValues(alpha: 0.12),
                width: dorvonNegFullyFree ? 1.4 : 1,
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(10, 8, 6, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: AuthenticatedImage(
                          imageUrl: item.product.imageUrl,
                          width: thumb,
                          height: thumb,
                          fit: BoxFit.cover,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              item.product.name,
                              style: textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w700,
                                height: 1.2,
                                letterSpacing: -0.15,
                                fontSize: 14,
                              ),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            if (item.uramshuulaliinId != null) ...[
                              const SizedBox(height: 4),
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.local_offer_rounded,
                                    size: 13,
                                    color: colorScheme.tertiary,
                                  ),
                                  const SizedBox(width: 4),
                                  Flexible(
                                    child: Text(
                                      AppLocalizations.of(context)
                                          .tr('pos_sale_promo'),
                                      style: textTheme.labelSmall?.copyWith(
                                        color: colorScheme.tertiary,
                                        fontWeight: FontWeight.w700,
                                      ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                ],
                              ),
                            ],
                            if (dorvonNegFreeUnits > 0) ...[
                              const SizedBox(height: 4),
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Text('🎁', style: TextStyle(fontSize: 12)),
                                  const SizedBox(width: 4),
                                  Flexible(
                                    child: Text(
                                      dorvonNegFullyFree
                                          ? 'Үнэгүй'
                                          : '$dorvonNegFreeUnits ш үнэгүй',
                                      style: textTheme.labelSmall?.copyWith(
                                        color: AppColors.success,
                                        fontWeight: FontWeight.w700,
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
                      IconButton(
                        tooltip: 'Устгах',
                        onPressed: onRemove,
                        style: IconButton.styleFrom(
                          backgroundColor: colorScheme.errorContainer
                              .withValues(alpha: 0.35),
                          foregroundColor: colorScheme.error,
                          visualDensity: VisualDensity.compact,
                          padding: EdgeInsets.zero,
                          minimumSize: const Size(36, 36),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        icon: const Icon(Icons.delete_outline_rounded, size: 20),
                      ),
                    ],
                  ),
                  if (onBoxPiecesTap != null) ...[
                    const SizedBox(height: 6),
                    SizedBox(
                      width: double.infinity,
                      height: 36,
                      child: FilledButton.tonalIcon(
                        onPressed: onBoxPiecesTap,
                        icon: Icon(
                          Icons.inventory_2_outlined,
                          size: 18,
                          color: colorScheme.onSecondaryContainer,
                        ),
                        label: Text(
                          item.boxPiecesSold != null
                              ? 'Ширхэглэсэн (${item.boxPiecesSold! % 1 == 0 ? item.boxPiecesSold!.toInt() : item.boxPiecesSold!.toStringAsFixed(2)} ш)'
                              : AppLocalizations.of(context)
                                  .tr('pos_sale_box_pieces'),
                        ),
                        style: FilledButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          textStyle: textTheme.labelLarge?.copyWith(
                            fontWeight: FontWeight.w800,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                      ),
                    ),
                  ],
                  if (showBulkAction || showPromoAction || onPriceTap != null) ...[
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 2,
                      runSpacing: 0,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (onPriceTap != null)
                          TextButton.icon(
                            onPressed: onPriceTap,
                            icon: const Icon(Icons.edit_outlined, size: 16),
                            label: Text(
                              'Үнэ өөрчлөх',
                              style: textTheme.labelMedium?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            style: TextButton.styleFrom(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 0,
                              ),
                              minimumSize: Size.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              foregroundColor: colorScheme.primary,
                            ),
                          ),
                        if (showBulkAction)
                          TextButton(
                            onPressed: onBulkTap,
                            style: TextButton.styleFrom(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 0,
                              ),
                              minimumSize: Size.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              foregroundColor: colorScheme.primary,
                            ),
                            child: Text(
                              AppLocalizations.of(context).tr('pos_sale_bulk'),
                              style: textTheme.labelMedium?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        if (showPromoAction)
                          TextButton(
                            onPressed: onPromoTap,
                            style: TextButton.styleFrom(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 0,
                              ),
                              minimumSize: Size.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              foregroundColor: colorScheme.tertiary,
                            ),
                            child: Text(
                              AppLocalizations.of(context).tr('pos_sale_promo'),
                              style: textTheme.labelMedium?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 6),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Expanded(
                        child: Text(
                          priceQtyText,
                          style: textTheme.bodySmall?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                            fontWeight: FontWeight.w600,
                            height: 1.15,
                            fontSize: 12,
                          ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (dorvonNegFullyFree) ...[
                        Text(
                          MntAmountFormatter.format(lineTotal),
                          style: textTheme.bodySmall?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                            decoration: TextDecoration.lineThrough,
                            fontSize: 12,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          '0',
                          style: textTheme.titleMedium?.copyWith(
                            color: AppColors.success,
                            fontWeight: FontWeight.w900,
                            fontSize: sheetMode ? 17 : 16,
                          ),
                        ),
                      ] else
                        Text(
                          MntAmountFormatter.format(lineTotal),
                          style: textTheme.titleMedium?.copyWith(
                            color: colorScheme.primary,
                            fontWeight: FontWeight.w900,
                            fontSize: sheetMode ? 17 : 16,
                            fontFeatures: const [
                              FontFeature.tabularFigures(),
                            ],
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: colorScheme.surface,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: colorScheme.outlineVariant,
                      ),
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: Row(
                        children: [
                          Expanded(
                            child: InkWell(
                              onTap: onDecrement,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(vertical: 8),
                                child: Icon(
                                  Icons.remove_rounded,
                                  size: 20,
                                  color: colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ),
                          ),
                          Container(
                            width: 1,
                            height: 22,
                            color: colorScheme.outlineVariant,
                          ),
                          InkWell(
                            onTap: onBoxPiecesTap,
                            borderRadius: BorderRadius.circular(8),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 4,
                              ),
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(minWidth: 36),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      stepperMainText,
                                      textAlign: TextAlign.center,
                                      style: textTheme.titleMedium?.copyWith(
                                        fontWeight: FontWeight.w900,
                                        fontFeatures: const [
                                          FontFeature.tabularFigures(),
                                        ],
                                      ),
                                    ),
                                    Text(
                                      stepperSubText,
                                      textAlign: TextAlign.center,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: textTheme.labelSmall?.copyWith(
                                        fontWeight: FontWeight.w700,
                                        fontSize: 9,
                                        height: 1,
                                        color: colorScheme.onSurfaceVariant,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          Container(
                            width: 1,
                            height: 22,
                            color: colorScheme.outlineVariant,
                          ),
                          Expanded(
                            child: InkWell(
                              onTap: onIncrement,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 8,
                                ),
                                child: Icon(
                                  Icons.add_rounded,
                                  size: 20,
                                  color: colorScheme.primary,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}


/// Кассаас мөрийн нэгж үнийг гараар өөрчлөх (вэб `handleZarahUneChange`).
/// Тохиргоонд «Барааны худалдах үнэ өөрчлөх эсэх» асаалттай үед л дуудагдана.
Future<void> _showUneOorchlokhDialog(BuildContext context, SaleItem item) async {
  final ctrl = TextEditingController(
    text: item.unitPrice % 1 == 0
        ? item.unitPrice.toStringAsFixed(0)
        : item.unitPrice.toStringAsFixed(2),
  );
  final khairtsag = item.product.isBoxSaleUnit;
  final shine = await showDialog<double>(
    context: context,
    builder: (ctx) {
      void batlakh() {
        final v = double.tryParse(ctrl.text.replaceAll(',', '.').trim());
        if (v == null || v <= 0) return;
        Navigator.pop(ctx, v);
      }

      return AlertDialog(
        title: const Text('Үнэ өөрчлөх'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(item.product.name,
                style: Theme.of(ctx)
                    .textTheme
                    .titleSmall
                    ?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            Text(
              'Үндсэн үнэ: ${MntAmountFormatter.formatTugrik(item.product.price)}',
              style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                    color: Theme.of(ctx).colorScheme.onSurfaceVariant,
                  ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: ctrl,
              autofocus: true,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
              ],
              decoration: InputDecoration(
                labelText: khairtsag ? 'Нэг хайрцгийн зарах үнэ' : 'Зарах нэгж үнэ',
                suffixText: '₮',
                border: const OutlineInputBorder(),
              ),
              onSubmitted: (_) => batlakh(),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Болих'),
          ),
          FilledButton(onPressed: batlakh, child: const Text('Хадгалах')),
        ],
      );
    },
  );
  ctrl.dispose();
  if (shine == null || !context.mounted) return;
  context.read<SalesModel>().updateSaleItemPrice(item.product.id, shine);
}
