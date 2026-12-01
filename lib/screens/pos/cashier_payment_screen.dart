import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../data/payment_display_config.dart';
import '../../models/auth_model.dart';
import '../../models/cart_model.dart';
import '../../models/customer_model.dart';
import '../main/customers_screen.dart';
import '../../models/sales_model.dart';
import '../../payment/pos_payment_core.dart';
import '../../services/khariltsagch_service.dart';
import '../../services/pos_settings_service.dart';
import '../../services/pos_transaction_service.dart';
import '../../services/terminal_hardware_service.dart';
import '../../services/qpay_service.dart';
import '../../services/unipos_service.dart';
import '../../services/offline/offline_guilgee_queue.dart';
import '../../services/offline/online_tuluv.dart';
import '../../theme/app_theme.dart';
import '../../utils/khariltsagch_promo_discount.dart';
import '../../utils/mnt_amount_formatter.dart';
import '../../utils/tender_amount_input.dart';
import '../../widgets/qpay_invoice_dialog.dart';
import '../../widgets/toki_invoice_dialog.dart';
import '../../widgets/box_line_pieces_sheet.dart';
import '../shared/receipt_screen.dart';
import '../../utils/app_snackbar.dart';

/// Default cashier terminal: UniPOS card (kiosk and mobile staff).
enum CashierTerminalPaymentMode {
  /// UniPOS `CARD` only (no terminal QPay).
  cardOnly,

  /// Merchant QPay API (`/qpayGargaya` …) instead of UniPOS — optional / legacy.
  qpayOnly,
}

/// Cashier: **Бэлэн** / **Карт** or **QPay** / **Данс** (`khariltsakh`) / **Зээл** (`zeel`).
/// Бэлэн: дүн + хариултын sheet; карт/данс/QPay: шууд терминал / QPay; зээл: харилцагч сонгоод API.
class CashierPaymentScreen extends StatefulWidget {
  const CashierPaymentScreen({
    super.key,
    this.terminalMode = CashierTerminalPaymentMode.cardOnly,
  });

  /// [CashierTerminalPaymentMode.cardOnly] for UniPOS card (kiosk and mobile staff).
  final CashierTerminalPaymentMode terminalMode;

  @override
  State<CashierPaymentScreen> createState() => _CashierPaymentScreenState();
}

enum _PayKind { cash, card, dans, zeel, toki }

String _fmtMnt(double v) => MntAmountFormatter.formatTugrik(v);

class _CashierPaymentScreenState extends State<CashierPaymentScreen> {
  _PayKind _kind = _PayKind.cash;
  double _discountMnt = 0;
  bool _busy = false;

  /// Web `posSystem/index.js` tax flags (`borluulaltNUAT`, `eBarimtShine`, …).
  PosWebTaxContext _taxCtx = PosWebTaxContext.paymentDefault;

  /// Байгууллагын `tokhirgoo.toki.ashiglakh` — асаалттай үед л Toki харагдана.
  bool _tokiAshiglakh = false;

  /// Web `posKhariltsagchModal` — сонгосон харилцагчийн мөр (`/khariltsagch`); хөнгөлөлт эндээс тооцогдоно.
  Map<String, dynamic>? _khariltsagchRawRow;
  double _promoBonusAshiglasan = 0;

  /// Blocks double-submit before the next frame applies [_busy].
  bool _submitInFlight = false;

  /// Нэг борлуулалтын (баримтын дугаар) давтагдашгүй ID — дахин оролдоход
  /// ижил хэвээр үлдэж, сервер давхар бүртгэхгүй.
  String? _clientId;
  String? _clientIdDugaar;

  bool get _online => OnlineTuluv.instance.online;

  void _offlineSanuulakh(String text) {
    showAppSnackBar(context, text, variant: AppSnackVariant.error);
  }

  late final String _orderPreview;
  late final TextEditingController _discountInput;
  late final FocusNode _discountFocus;

  @override
  void initState() {
    super.initState();
    _discountInput = TextEditingController();
    _discountFocus = FocusNode();
    _orderPreview = PaymentDisplayConfig.generateOrderPreview();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _primeOrderNumber();
      _loadPosWebTaxContext();
      _loadTokiTokhirgoo();
    });
  }

  Future<void> _loadPosWebTaxContext() async {
    final auth = context.read<AuthModel>();
    final s = auth.posSession;
    if (s == null) return;
    try {
      final ctx = await posSettingsService.loadPosWebTaxContext(
        baiguullagiinId: s.baiguullagiinId,
        salbariinId: s.salbariinId,
      );
      if (mounted) setState(() => _taxCtx = ctx);
    } catch (_) {}
  }

  Future<void> _loadTokiTokhirgoo() async {
    final s = context.read<AuthModel>().posSession;
    if (s == null) return;
    // Toki зөвхөн гар утасны (mobile) ПОС-д — Андройд ПОС терминал дээр
    // (PAX/EPOS, Sunmi) төлбөрийн хэлбэрт харуулахгүй.
    try {
      final hw = await TerminalHardwareInfo.probe();
      if (hw.isPosTerminal) {
        if (mounted && _tokiAshiglakh) setState(() => _tokiAshiglakh = false);
        return;
      }
    } catch (_) {}
    try {
      final org = await posSettingsService.fetchBaiguullaga(s.baiguullagiinId);
      final toki = (org?['tokhirgoo'] as Map?)?['toki'];
      final on = toki is Map && toki['ashiglakh'] == true;
      if (mounted && on != _tokiAshiglakh) setState(() => _tokiAshiglakh = on);
    } catch (_) {}
  }

  Map<String, dynamic>? _checkoutKhariltsagchPayload() {
    final raw = _khariltsagchRawRow;
    if (raw == null) return null;
    return KhariltsagchPromoDiscount.buildCheckoutPayload(
      khariltsagchRow: raw,
      bonusAshiglasan: _promoBonusAshiglasan,
    );
  }

  /// Харилцагчийн хөнгөлөлт → гараар оруулсан хөнгөлөлт → "N-т 1 үнэгүй"
  /// (автомат, идэвхтэй бол) — эхнийх нь тодорхой байвал дараагийнхыг үл хэрэгсэнэ
  /// (вэб `niitDunNoat.hungulsunDun`).
  double _effectiveDiscountMnt(SalesModel sales) {
    final sub = sales.lineGrossBase;
    final payload = _checkoutKhariltsagchPayload();
    if (payload != null) {
      final d = KhariltsagchPromoDiscount.computeHungulsunDunTotal(
        lineGrossBeforeDiscount:
            sales.currentSaleItems.map((e) => e.total.toDouble()).toList(),
        payload: payload,
      );
      return d.clamp(0.0, sub);
    }
    if (_discountMnt > 0.009) {
      return _discountMnt.clamp(0.0, sub);
    }
    if (sales.dorvonNegPromo != null) {
      return sales.dorvonNegCalc.discount.clamp(0.0, sub);
    }
    return 0.0;
  }

  /// "N-т 1 үнэгүй" одоо идэвхтэй бол (харилцагч/гараар хөнгөлөлт сонгоогүй үед)
  /// товч тайлбар — [_SummaryPanel]-д харагдана.
  String? _dorvonNegActiveLabel(SalesModel sales) {
    if (_khariltsagchRawRow != null || _discountMnt > 0.009) return null;
    final promo = sales.dorvonNegPromo;
    final calc = sales.dorvonNegCalc;
    if (promo == null || calc.discount <= 0.009) return null;
    final name = promo['ner']?.toString() ?? 'Урамшуулал';
    return '$name (${calc.freeCount} үнэгүй)';
  }

  CashierTotals _cashierTotals(SalesModel sales, double discountMnt) {
    final items = sales.currentSaleItems;
    return PosPaymentCore.calculateCashierTotalsWeb(
      lineGrossAmounts: items.map((e) => e.total).toList(),
      noatBodohPerLine:
          items.map((e) => e.product.noatBodohEsekh == true).toList(),
      nhatBodohPerLine:
          items.map((e) => e.product.nhatBodohEsekh == true).toList(),
      discountMnt: discountMnt,
      ctx: _taxCtx,
    );
  }

  @override
  void dispose() {
    _discountInput.dispose();
    _discountFocus.dispose();
    super.dispose();
  }

  void _onDiscountTextChanged(double maxSubtotal) {
    if (_khariltsagchRawRow != null) return;
    final raw = MntAmountFormatter.parseUserAmount(_discountInput.text);
    final v = raw.clamp(0.0, maxSubtotal);
    setState(() => _discountMnt = v);
    if (raw > maxSubtotal + 0.01 && _discountInput.text.isNotEmpty) {
      final t = v > 0.009 ? MntAmountFormatter.format(v) : '';
      if (t != _discountInput.text) {
        _discountInput.value = TextEditingValue(
          text: t,
          selection: TextSelection.collapsed(offset: t.length),
        );
      }
    }
  }

  void _formatDiscountFieldForDisplay(double maxSubtotal) {
    if (_khariltsagchRawRow != null) return;
    final v = _discountMnt.clamp(0.0, maxSubtotal);
    setState(() => _discountMnt = v);
    _discountInput.text = v > 0.009 ? MntAmountFormatter.format(v) : '';
    _discountInput.selection =
        TextSelection.collapsed(offset: _discountInput.text.length);
  }

  Future<void> _openKhariltsagchPromoSheet(
    BuildContext context,
    SalesModel sales,
  ) async {
    final auth = context.read<AuthModel>();
    final s = auth.posSession;
    if (s == null) return;
    if (!_online) {
      _offlineSanuulakh(
          'Интернэтгүй үед харилцагчийн хөнгөлөлт, бонус ашиглах боломжгүй');
      return;
    }
    final r = await showModalBottomSheet<_KhariltsagchPromoSheetResult>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (ctx) => _KhariltsagchPromoSheet(
        baiguullagiinId: s.baiguullagiinId,
        salbariinId: s.salbariinId,
        initialRaw: _khariltsagchRawRow,
        initialBonusAshiglasan: _promoBonusAshiglasan,
      ),
    );
    if (!mounted || r == null) return;
    if (r.cleared) {
      setState(() {
        _khariltsagchRawRow = null;
        _promoBonusAshiglasan = 0;
        _discountMnt = 0;
        _discountInput.clear();
      });
      return;
    }
    setState(() {
      _khariltsagchRawRow = Map<String, dynamic>.from(r.raw!);
      _promoBonusAshiglasan = r.bonusAshiglasan;
    });
    if (!mounted) return;
    final d = _effectiveDiscountMnt(sales);
    setState(() {
      _discountMnt = d;
      _discountInput.text = d > 0.009 ? MntAmountFormatter.format(d) : '';
      _discountInput.selection =
          TextSelection.collapsed(offset: _discountInput.text.length);
    });
  }

  Future<void> _primeOrderNumber() async {
    final auth = context.read<AuthModel>();
    final sales = context.read<SalesModel>();
    if (!auth.canSubmitPosSales ||
        sales.isSaleEmpty ||
        sales.guilgeeniiDugaar != null) {
      return;
    }
    // Офлайн үед дугаарыг төлбөр хадгалах үед төхөөрөмж дээр үүсгэнэ.
    if (!_online) return;
    try {
      final d = await PosTransactionService().fetchZakhialgiinDugaar(
        baiguullagiinId: auth.posSession!.baiguullagiinId,
      );
      if (d != null && d.isNotEmpty && mounted) {
        sales.setGuilgeeniiDugaar(d);
        setState(() {});
      }
    } catch (e) {
      if (OnlineTuluv.holboltiinAldaaEsekh(e)) {
        OnlineTuluv.instance.holboltTasarsan();
      }
    }
  }

  /// Баримтын дугаар: онлайн бол серверээс, интернэтгүй бол төхөөрөмж дээр
  /// давтагдашгүй офлайн дугаар (ОФ...).
  Future<String> _dugaarAvakh(PosTransactionService svc, String baiguullagiinId) async {
    if (_online) {
      try {
        final d = await svc.fetchZakhialgiinDugaar(baiguullagiinId: baiguullagiinId);
        if (d != null && d.isNotEmpty) return d;
      } catch (e) {
        if (!OnlineTuluv.holboltiinAldaaEsekh(e)) rethrow;
        OnlineTuluv.instance.holboltTasarsan();
      }
    }
    if (!_online) return OfflineGuilgeeQueue.offlineDugaarUusgekh();
    throw PosTransactionException('Захиалгын дугаар авах боломжгүй');
  }

  String _methodId(_PayKind k) {
    switch (k) {
      case _PayKind.cash:
        return PosPaymentCore.methodCash;
      case _PayKind.card:
        return widget.terminalMode == CashierTerminalPaymentMode.qpayOnly
            ? PosPaymentCore.methodQpay
            : PosPaymentCore.methodCard;
      case _PayKind.dans:
        return PosPaymentCore.methodAccount;
      case _PayKind.zeel:
        return PosPaymentCore.methodCredit;
      case _PayKind.toki:
        return PosPaymentCore.methodToki;
    }
  }

  String _paymentKindLabelMn(_PayKind k) {
    switch (k) {
      case _PayKind.cash:
        return 'Бэлэн төлөлт';
      case _PayKind.card:
        return widget.terminalMode == CashierTerminalPaymentMode.qpayOnly
            ? 'QPay'
            : 'Карт';
      case _PayKind.dans:
        return 'Данс';
      case _PayKind.zeel:
        return 'Зээл';
      case _PayKind.toki:
        return 'Toki';
    }
  }

  /// After kiosk UniPOS or mobile QPay confirms — `guilgeeniiTuukhKhadgalya` + e-barimt + receipt.
  Future<void> _finalizeApiSale(
    SalesModel sales,
    double tender,
    CashierTotals totals, {
    String? zeelKhariltsagchiinId,
    String? tokiOrderId,
  }) async {
    final due = totals.total;
    final isCash = _kind == _PayKind.cash;
    final tulsunDun = isCash ? tender : due;
    final hariult = isCash ? (tender - due).clamp(0.0, double.infinity) : 0.0;

    final auth = context.read<AuthModel>();
    final session = auth.posSession!;
    final svc = PosTransactionService();
    var orderNo = sales.guilgeeniiDugaar;
    String? guilgeeMongoId;
    if (orderNo == null || orderNo.isEmpty) {
      final d = await _dugaarAvakh(svc, session.baiguullagiinId);
      orderNo = d;
      sales.setGuilgeeniiDugaar(d);
    }
    if (_clientIdDugaar != orderNo || _clientId == null) {
      _clientIdDugaar = orderNo;
      _clientId = OfflineGuilgeeQueue.clientIdUusgekh();
    }

    // Вэб `tulburTuluhModal.onFinish`-тэй ижил: урамшууллаар үнэгүй өгсөн
    // барааны үнийг хөнгөлөлт дээр нэмнэ. Бэлэг мөр 0 үнээр бичигддэг тул
    // үүнгүйгээр баримтын жагсаалтын "Хөнгөлөлт" багана урамшуулалтай
    // борлуулалт дээр үргэлж 0 гардаг.
    final hungulsunDun =
        totals.cappedDiscount + sales.uramshuulaliinBelegniiDun;

    final body = svc.buildGuilgeeniiTuukhBody(
      session: session,
      sales: sales,
      paymentTurul:
          PosTransactionService.paymentMethodToTurul(_methodId(_kind)),
      niitUne: due,
      tulsunDun: tulsunDun,
      hariult: hariult,
      hungulsunDun: hungulsunDun,
      noatiinDun: totals.vat,
      noatguiDun: totals.net,
      nhatiinDun: totals.nhhat,
      guilgeeniiDugaar: orderNo,
      khariltsagch: _checkoutKhariltsagchPayload(),
      zeelKhariltsagchiinId: zeelKhariltsagchiinId,
      webTaxContext: _taxCtx,
      baraaNUATModalOpen: _taxCtx.baraaNUATModalOpen,
      cashierDiscountMnt: totals.cappedDiscount,
      clientGuilgeeniiId: _clientId,
      tokiOrderId: tokiOrderId,
    );

    var offlineKhadgalakh = !_online;
    if (!offlineKhadgalakh) {
      try {
        final saveResp = await svc.postGuilgeeBody(body);
        guilgeeMongoId =
            PosTransactionService.parseGuilgeeniiMongoIdFromSaveResponse(saveResp);
      } catch (e) {
        // Серверт хүрч чадаагүй — офлайн дараалалд хийнэ. Хүсэлт серверт
        // хүрсэн байсан ч clientGuilgeeniiId-аар давхардал шүүгдэнэ.
        if (!OnlineTuluv.holboltiinAldaaEsekh(e)) rethrow;
        OnlineTuluv.instance.holboltTasarsan();
        offlineKhadgalakh = true;
      }
    }
    if (offlineKhadgalakh) {
      body['offlineEsekh'] = true;
      body['ognoo'] = DateTime.now().toUtc().toIso8601String();
      try {
        await OfflineGuilgeeQueue.instance.nemekh(
          payload: body,
          uldegdelKhasakh: sales.reservedQtyByProductId,
        );
      } catch (_) {
        throw PosTransactionException(
          'Интернэт тасарсан бөгөөд борлуулалтыг төхөөрөмж дээр хадгалж чадсангүй',
        );
      }
      if (mounted) {
        showAppSnackBar(
          context,
          'Интернэтгүй тул төхөөрөмж дээр хадгаллаа. Холболт сэргэхэд автоматаар илгээгдэнэ.',
        );
      }
    }
    _clientId = null;
    _clientIdDugaar = null;

    if (!mounted) return;
    final completed = sales.completeCashierSale(
      paymentMethod: _methodId(_kind),
      discountMnt: totals.cappedDiscount,
      totalsSnapshot: totals,
      orderId: orderNo,
    );
    _goReceipt(
      completed,
      guilgeeniiMongoId: guilgeeMongoId,
    );
  }

  /// Web parity: `POST /qpayGargaya` → QR → `POST /qpayShalgakh` (no UniPOS).
  Future<void> _runMobileQpayFlow(
    SalesModel sales,
    CashierTotals totals,
    double tender,
  ) async {
    if (sales.isSaleEmpty || _busy || _submitInFlight) return;

    final auth = context.read<AuthModel>();
    if (!auth.canSubmitPosSales) {
      await _submit(sales, tender, totals: totals);
      return;
    }
    if (!_online) {
      _offlineSanuulakh(
          'Интернэтгүй үед QPay ашиглах боломжгүй. Бэлэн, карт эсвэл дансаар төлнө үү.');
      return;
    }

    final due = totals.total;
    final session = auth.posSession!;
    final svc = PosTransactionService();

    _submitInFlight = true;
    setState(() => _busy = true);
    try {
      var orderNo = sales.guilgeeniiDugaar;
      if (orderNo == null || orderNo.isEmpty) {
        final d = await svc.fetchZakhialgiinDugaar(
          baiguullagiinId: session.baiguullagiinId,
        );
        if (d == null || d.isEmpty) {
          throw PosTransactionException('Захиалгын дугаар авах боломжгүй');
        }
        orderNo = d;
        if (mounted) sales.setGuilgeeniiDugaar(d);
      }

      final zakhKey = '$orderNo${due.round()}';
      final khariu = await QpayService().gargaya(
        dun: due,
        baiguullagiinId: session.baiguullagiinId,
        salbariinId: session.salbariinId,
        zakhialgiinDugaar: zakhKey,
      );

      if (!mounted) return;

      final paid = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => QpayInvoiceDialog(
          khariu: khariu,
          amountMnt: due,
          baiguullagiinId: session.baiguullagiinId,
          salbariinId: session.salbariinId,
          zakhialgiinDugaar: zakhKey,
        ),
      );

      if (paid != true || !mounted) return;

      await _finalizeApiSale(sales, tender, totals, zeelKhariltsagchiinId: null);
    } on PosTransactionException catch (e) {
      if (mounted) {
        showAppSnackBar(context, posPaymentErrorUserMessage(e), variant: AppSnackVariant.error);
      }
    } catch (e) {
      if (mounted) {
        showAppSnackBar(context, posPaymentErrorUserMessage(e), variant: AppSnackVariant.error);
      }
    } finally {
      _submitInFlight = false;
      if (mounted) setState(() => _busy = false);
    }
  }

  /// TokiPay: QR / утасны хүсэлт → төлөгдсөний дараа гүйлгээ хадгална.
  Future<void> _runTokiFlow(SalesModel sales, CashierTotals totals) async {
    if (sales.isSaleEmpty || _busy || _submitInFlight) return;
    if (!_online) {
      _offlineSanuulakh(
          'Интернэтгүй үед Toki ашиглах боломжгүй. Бэлэн, карт эсвэл дансаар төлнө үү.');
      return;
    }
    final auth = context.read<AuthModel>();
    final session = auth.posSession;
    if (session == null || !auth.canSubmitPosSales) {
      showAppSnackBar(context, 'POS сесс олдсонгүй');
      return;
    }
    final due = totals.total;
    _submitInFlight = true;
    setState(() => _busy = true);
    try {
      var orderNo = sales.guilgeeniiDugaar;
      if (orderNo == null || orderNo.isEmpty) {
        final d = await PosTransactionService()
            .fetchZakhialgiinDugaar(baiguullagiinId: session.baiguullagiinId);
        if (d == null || d.isEmpty) {
          throw PosTransactionException('Захиалгын дугаар авах боломжгүй');
        }
        orderNo = d;
        if (mounted) sales.setGuilgeeniiDugaar(d);
      }
      if (!mounted) return;
      final tokiOrderId = await showDialog<String>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => TokiInvoiceDialog(
          amountMnt: due,
          baiguullagiinId: session.baiguullagiinId,
          salbariinId: session.salbariinId,
          guilgeeniiDugaar: orderNo!,
        ),
      );
      if (tokiOrderId == null || !mounted) return;
      // Мөнгө Toki дээр татагдсан — хадгалалт амжилтгүй бол кассчинд мэдэгдэнэ.
      await _finalizeApiSale(sales, due, totals, tokiOrderId: tokiOrderId);
    } catch (e) {
      if (mounted) {
        showAppSnackBar(context, posPaymentErrorUserMessage(e),
            variant: AppSnackVariant.error);
      }
    } finally {
      _submitInFlight = false;
      if (mounted) setState(() => _busy = false);
    }
  }

  /// [tender] = бэлэн олгосон дүн (вэб `tulburTuluhModal`: `tulsunDun`); картын үед = нийт дүн.
  Future<void> _submit(
    SalesModel sales,
    double tender, {
    required CashierTotals totals,
    String? zeelKhariltsagchiinId,
  }) async {
    if (sales.isSaleEmpty || _busy || _submitInFlight) return;

    final due = totals.total;
    // Бэлэн: олгосон дүн + хариулт; карт/данс/зээл: нийт дүнээр, хариултгүй.
    final isCash = _kind == _PayKind.cash;
    // Тэвчээр нь [_TulburConfirmSheetState._tenderOk]-тэй ижил байх ёстой:
    // бутархай дүнг бүтнээр нь оруулдаг болсон тул 0.5₮ дутуу авахыг
    // чимээгүй зөвшөөрөхөө болино.
    if (isCash && tender + 0.005 < due) {
      if (mounted) {
        showAppSnackBar(context, 'Олгосон дүн (${_fmtMnt(tender)}) нийт дүнгээс (${_fmtMnt(due)}) багасан байна', variant: AppSnackVariant.error);
      }
      return;
    }

    final tulsunDun = isCash ? tender : due;

    final auth = context.read<AuthModel>();
    final useApi = auth.canSubmitPosSales;

    _submitInFlight = true;
    setState(() => _busy = true);
    try {
      if (useApi) {
        if (_kind == _PayKind.card &&
            widget.terminalMode == CashierTerminalPaymentMode.cardOnly) {
          final terminal = await UniPosService.purchase(amount: tulsunDun);
          UniPosService.requireSuccessfulTerminalCardPayment(terminal);
        }
        await _finalizeApiSale(
          sales,
          tender,
          totals,
          zeelKhariltsagchiinId: zeelKhariltsagchiinId,
        );
      } else {
        if (!mounted) return;
        final tw = _cashierTotals(
          sales,
          _effectiveDiscountMnt(sales),
        );
        final completed = sales.completeCashierSale(
          paymentMethod: _methodId(_kind),
          discountMnt: tw.cappedDiscount,
          totalsSnapshot: tw,
          orderId: _orderPreview,
        );
        _goReceipt(completed);
      }
    } on PosTransactionException catch (e) {
      if (mounted) {
        showAppSnackBar(context, posPaymentErrorUserMessage(e), variant: AppSnackVariant.error);
      }
    } catch (e) {
      if (mounted) {
        showAppSnackBar(context, posPaymentErrorUserMessage(e), variant: AppSnackVariant.error);
      }
    } finally {
      _submitInFlight = false;
      if (mounted) setState(() => _busy = false);
    }
  }

  void _goReceipt(
    CompletedSale completed, {
    String? guilgeeniiMongoId,
  }) {
    final slip = (completed.discount > 0.009 ||
            completed.nhhat > 0.009 ||
            completed.tax > 0.009)
        ? CashierSlipTotals(
            grossSubtotal: completed.subtotal,
            discount: completed.discount,
            noatgui: completed.noatguiSum,
            noat: completed.tax,
            nhat: completed.nhhat,
            payable: completed.total,
          )
        : null;
    Navigator.pushReplacement(
      context,
      MaterialPageRoute(
        builder: (context) => ReceiptScreen(
          items: completed.items
              .map((i) => CartItem(product: i.product, quantity: i.quantity))
              .toList(),
          saleLines: buildReceiptLines(completed.items),
          total: completed.total,
          paymentMethod: completed.paymentMethod,
          orderNumber: completed.id,
          guilgeeniiMongoId: guilgeeniiMongoId,
          cashierSlipTotals: slip,
          vatExcludedSale: _taxCtx.vatExcludedSale,
        ),
      ),
    );
  }

  Future<void> _startPayFlow(SalesModel sales, CashierTotals totals) async {
    final due = totals.total;

    if (_kind == _PayKind.cash) {
      final tender = await showModalBottomSheet<double>(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        barrierColor: Colors.black54,
        builder: (ctx) => Theme(
          data: Theme.of(context),
          child: _TulburConfirmSheet(
            kind: _kind,
            due: due,
          ),
        ),
      );
      if (tender != null && mounted) {
        await _submit(sales, tender, totals: totals);
      }
      return;
    }

    if (_kind == _PayKind.zeel) {
      if (!mounted) return;
      if (!_online) {
        _offlineSanuulakh(
            'Интернэтгүй үед зээлээр төлөх боломжгүй. Бэлэн, карт эсвэл дансаар төлнө үү.');
        return;
      }
      final session = context.read<AuthModel>().posSession;
      if (session == null) {
        showAppSnackBar(context, 'POS сесс олдсонгүй');
        return;
      }
      final id = await showModalBottomSheet<String>(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        barrierColor: Colors.black54,
        builder: (ctx) => Theme(
          data: Theme.of(context),
          child: Align(
            alignment: Alignment.bottomCenter,
            child: Material(
              color: Theme.of(ctx).colorScheme.surface,
              borderRadius:
                  const BorderRadius.vertical(top: Radius.circular(20)),
              clipBehavior: Clip.antiAlias,
              child: _ZeelCustomerPickerSheet(
                baiguullagiinId: session.baiguullagiinId,
                salbariinId: session.salbariinId,
              ),
            ),
          ),
        ),
      );
      if (id == null || !mounted) return;
      await _submit(
        sales,
        due,
        totals: totals,
        zeelKhariltsagchiinId: id,
      );
      return;
    }

    if (_kind == _PayKind.toki) {
      await _runTokiFlow(sales, totals);
      return;
    }

    if (!mounted) return;
    if (widget.terminalMode == CashierTerminalPaymentMode.qpayOnly &&
        _kind == _PayKind.card) {
      await _runMobileQpayFlow(sales, totals, due);
    } else {
      await _submit(sales, due, totals: totals);
    }
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthModel>();
    final usePosBackend = auth.canSubmitPosSales;
    final showZeelOption = true;
    // Байгууллагын тохиргоонд Toki асаалттай үед л харагдана.
    final showTokiOption = usePosBackend && _tokiAshiglakh;

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_rounded),
          onPressed: () => Navigator.pop(context),
        ),
        title: const Text(
          'Төлбөр тооцоо',
          style: TextStyle(fontWeight: FontWeight.w800, fontSize: 18),
        ),
        centerTitle: true,
      ),
      body: Consumer<SalesModel>(
        builder: (context, sales, _) {
          if (sales.isSaleEmpty) {
            final cs = Theme.of(context).colorScheme;
            return Center(
              child: Text(
                'Сагс хоосон',
                style: TextStyle(
                  color: cs.onSurfaceVariant,
                  fontSize: 16,
                  fontWeight: FontWeight.w500,
                ),
              ),
            );
          }

          final effectiveDiscount = _effectiveDiscountMnt(sales);
          final dorvonNegLabelNow = _dorvonNegActiveLabel(sales);
          if (_khariltsagchRawRow != null) {
            if (!_discountFocus.hasFocus) {
              final t = effectiveDiscount > 0.009
                  ? MntAmountFormatter.format(effectiveDiscount)
                  : '';
              if ((_discountMnt - effectiveDiscount).abs() > 0.009 ||
                  _discountInput.text != t) {
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (!mounted) return;
                  setState(() {
                    _discountMnt = effectiveDiscount;
                    _discountInput.value = TextEditingValue(
                      text: t,
                      selection: TextSelection.collapsed(offset: t.length),
                    );
                  });
                });
              }
            }
          } else if (dorvonNegLabelNow != null) {
            // Автомат — _discountMnt-д бичихгүй (тэр нь "гараар оруулсан" гэсэн
            // тэмдэг тул сагс өөрчлөгдөхөд автомат сэргэхийг нь блоклоно);
            // зөвхөн харагдах текстийг шинэчилнэ.
            if (!_discountFocus.hasFocus) {
              final t = effectiveDiscount > 0.009
                  ? MntAmountFormatter.format(effectiveDiscount)
                  : '';
              if (_discountInput.text != t) {
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (!mounted) return;
                  setState(() {
                    _discountInput.value = TextEditingValue(
                      text: t,
                      selection: TextSelection.collapsed(offset: t.length),
                    );
                  });
                });
              }
            }
          } else {
            final clampedManual =
                _discountMnt.clamp(0.0, sales.lineGrossBase).toDouble();
            if (clampedManual != _discountMnt) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (!mounted) return;
                setState(() {
                  _discountMnt = clampedManual;
                  if (!_discountFocus.hasFocus) {
                    _discountInput.text = clampedManual > 0.009
                        ? MntAmountFormatter.format(clampedManual)
                        : '';
                  }
                });
              });
            }
          }
          final totals = _cashierTotals(sales, effectiveDiscount);
          final due = totals.total;

          return LayoutBuilder(
            builder: (context, constraints) {
              final wide = constraints.maxWidth >= 720;
              final pad = EdgeInsets.symmetric(
                horizontal: wide ? 28 : 16,
                vertical: 12,
              );

              final orderLabel = usePosBackend
                  ? (sales.guilgeeniiDugaar ?? _orderPreview)
                  : _orderPreview;

              final summary = _SummaryPanel(
                orderId: orderLabel,
                subtotal: sales.lineGrossBase,
                discount: totals.cappedDiscount,
                vat: totals.vat,
                nhhat: totals.nhhat,
                total: totals.total,
                totalBeforeDiscount: _cashierTotals(sales, 0).total,
                // "Борлуулалтын НӨАТ" асаалттай үед мөрийн суурь /1.1 болдог
                // (вэбтэй ижил) — зөрүүг ил гаргаж, Дүн − хасалтууд = Нийт
                // дүн болгож тулгана.
                excludedVat: ((sales.lineGrossBase - totals.cappedDiscount) -
                        totals.total)
                    .clamp(0.0, double.infinity)
                    .toDouble(),
                paymentKindLabel: _paymentKindLabelMn(_kind),
                discountController: _discountInput,
                discountFocus: _discountFocus,
                customerPromoLocked: _khariltsagchRawRow != null,
                customerPromoName: _khariltsagchRawRow?['ner']?.toString(),
                onOpenCustomerPromo: showZeelOption
                    ? () => _openKhariltsagchPromoSheet(context, sales)
                    : null,
                onClearCustomerPromo: _khariltsagchRawRow != null
                    ? () => setState(() {
                          _khariltsagchRawRow = null;
                          _promoBonusAshiglasan = 0;
                          _discountMnt = 0;
                          _discountInput.clear();
                        })
                    : null,
                onDiscountChanged: () =>
                    _onDiscountTextChanged(sales.lineGrossBase),
                onDiscountEditingComplete: () =>
                    _formatDiscountFieldForDisplay(sales.lineGrossBase),
                dorvonNegLabel: _dorvonNegActiveLabel(sales),
              );

              final payment = _PaymentPanel(
                kind: _kind,
                terminalMode: widget.terminalMode,
                showZeelOption: showZeelOption,
                showTokiOption: showTokiOption,
                dueFormatted: _fmtMnt(due),
                onKind: (k) => setState(() => _kind = k),
                onCancel: () => Navigator.pop(context),
                onPay: _busy ? null : () => _startPayFlow(sales, totals),
                busy: _busy,
                taxCtx: _taxCtx,
                onNuatSwitch: (v) => setState(
                  () => _taxCtx = _taxCtx.copyWith(baraaNUATModalOpen: v),
                ),
              );

              if (wide) {
                return Padding(
                  padding: pad,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _CashierBoxSaleLinesBar(sales: sales),
                      const SizedBox(height: 12),
                      Expanded(
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Expanded(flex: 5, child: summary),
                            const SizedBox(width: 20),
                            Expanded(flex: 4, child: payment),
                          ],
                        ),
                      ),
                    ],
                  ),
                );
              }

              return SingleChildScrollView(
                padding: pad,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _CashierBoxSaleLinesBar(sales: sales),
                    const SizedBox(height: 12),
                    summary,
                    const SizedBox(height: 20),
                    payment,
                  ],
                ),
              );
            },
          );
        },
      ),
    );
  }
}

/// Хайрцагтай мөрүүдийг **Төлбөр тооцоо** дэлгэцэнд харагдуулна (сагсны жагсаалт энд багатай).
class _CashierBoxSaleLinesBar extends StatelessWidget {
  const _CashierBoxSaleLinesBar({required this.sales});

  final SalesModel sales;

  @override
  Widget build(BuildContext context) {
    final lines = sales.currentSaleItems
        .where(
          (e) => e.product.isBoxSaleUnit && e.uramshuulaliinId == null,
        )
        .toList();
    if (lines.isEmpty) return const SizedBox.shrink();

    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;

    return Material(
      color: cs.secondaryContainer.withValues(alpha: 0.45),
      borderRadius: BorderRadius.circular(14),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final item in lines)
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(
                    child: Text(
                      item.product.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: tt.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
                    ),
                  ),
                  TextButton(
                    onPressed: () => showBoxLinePiecesSheet(context, item),
                    child: Text(
                      item.boxPiecesSold != null
                          ? 'Ширхэглэсэн (${item.boxPiecesSold! % 1 == 0 ? item.boxPiecesSold!.toInt() : item.boxPiecesSold!.toStringAsFixed(2)} ш)'
                          : 'Хайрцаглах',
                      style: const TextStyle(fontWeight: FontWeight.w800),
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

class _SummaryPanel extends StatelessWidget {
  const _SummaryPanel({
    required this.orderId,
    required this.subtotal,
    required this.discount,
    required this.vat,
    required this.nhhat,
    required this.total,
    required this.totalBeforeDiscount,
    required this.excludedVat,
    required this.paymentKindLabel,
    required this.discountController,
    required this.discountFocus,
    required this.onDiscountChanged,
    required this.onDiscountEditingComplete,
    this.customerPromoLocked = false,
    this.customerPromoName,
    this.onOpenCustomerPromo,
    this.onClearCustomerPromo,
    this.dorvonNegLabel,
  });

  final String orderId;
  final double subtotal;
  final double discount;
  final double vat;
  final double nhhat;
  final double total;

  /// "Борлуулалтын НӨАТ" тохиргоо асаалттай үед мөрийн дүнгээс ХАСАГДСАН
  /// НӨАТ. Энэ тохиргоотой үед [vat] нь 0 болдог тул үүнийг тусад нь
  /// харуулахгүй бол "Дүн" ба "Нийт дүн" хоёрын зөрүү тайлбаргүй үлдэнэ.
  final double excludedVat;

  /// Хөнгөлөлт оруулахААС ӨМНӨХ бодит нийт дүн — хөнгөлөлт 0 үед яг ижил
  /// томьёогоор дахин бодсон утга.
  ///
  /// `total + discount` гэж НЭМЖ БОДОЖ БОЛОХГҮЙ: "Борлуулалтын НӨАТ"
  /// асаалттай үед мөрийн дүн `/1.1` болдог тул хөнгөлөлтийн НӨАТ-ын хувь
  /// (хөнгөлөлт/11) давхар нэмэгдээд, зурлагатай "хуучин үнэ" нь хөнгөлөлтгүй
  /// үеийн бодит дүнгээс зөрдөг байв (11,600₮ дээр 10,636.36 vs 10,545.45).
  final double totalBeforeDiscount;

  final String paymentKindLabel;
  final TextEditingController discountController;
  final FocusNode discountFocus;
  final VoidCallback onDiscountChanged;
  final VoidCallback onDiscountEditingComplete;
  final bool customerPromoLocked;
  final String? customerPromoName;
  final VoidCallback? onOpenCustomerPromo;
  final VoidCallback? onClearCustomerPromo;

  /// "N-т 1 үнэгүй" одоо идэвхтэй бол (жиш нь "test (1 үнэгүй)") — тэр үед л харагдана.
  final String? dorvonNegLabel;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: cs.outlineVariant),
        boxShadow: [
          BoxShadow(
            color: cs.shadow.withValues(alpha: 0.06),
            blurRadius: 16,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: AppColors.successContainer,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(
                    color: AppColors.success.withValues(alpha: 0.35),
                  ),
                ),
                child: Text(
                  'Захиалгын: $orderId',
                  style: const TextStyle(
                    color: AppColors.onSuccessContainer,
                    fontWeight: FontWeight.w700,
                    fontSize: 12,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          _row(context, 'Дүн', _fmtMnt(subtotal)),
          if (dorvonNegLabel != null) ...[
            const SizedBox(height: 6),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              decoration: BoxDecoration(
                color: AppColors.successContainer,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: AppColors.success.withValues(alpha: 0.4),
                ),
              ),
              child: Text(
                '🎁 $dorvonNegLabel',
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: AppColors.onSuccessContainer,
                  fontWeight: FontWeight.w700,
                  fontSize: 12,
                ),
              ),
            ),
          ],
          if (onOpenCustomerPromo != null) ...[
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: onOpenCustomerPromo,
              icon: const Icon(Icons.person_search_rounded, size: 20),
              label: const Text(
                'Харилцагчийн урамшуулал',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
            if (customerPromoLocked &&
                customerPromoName != null &&
                customerPromoName!.isNotEmpty) ...[
              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Харилцагч: $customerPromoName',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: cs.primary,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  if (onClearCustomerPromo != null)
                    TextButton(
                      onPressed: onClearCustomerPromo,
                      child: const Text('Цэвэрлэх'),
                    ),
                ],
              ),
            ],
          ],
          Padding(
            padding: const EdgeInsets.only(top: 6, bottom: 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  customerPromoLocked
                      ? 'Хөнгөлөлт (харилцагч)'
                      : dorvonNegLabel != null
                          ? 'Хөнгөлөлт (урамшуулал)'
                          : 'Хөнгөлөлт (₮)',
                  style: TextStyle(
                    color: cs.onSurfaceVariant,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 6),
                ListenableBuilder(
                  listenable: discountController,
                  builder: (context, _) {
                    return TextField(
                      controller: discountController,
                      focusNode: discountFocus,
                      readOnly: customerPromoLocked || dorvonNegLabel != null,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                        signed: false,
                      ),
                      inputFormatters: [
                        FilteringTextInputFormatter.allow(RegExp(r'[\d.,\s]')),
                      ],
                      onChanged: (_) => onDiscountChanged(),
                      onEditingComplete: onDiscountEditingComplete,
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                        color: cs.onSurface,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                      decoration: InputDecoration(
                        hintText: '0',
                        isDense: true,
                        filled: true,
                        fillColor: cs.surfaceContainerHighest
                            .withValues(alpha: 0.55),
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 12,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        suffixIcon: customerPromoLocked
                            ? (onClearCustomerPromo != null
                                ? IconButton(
                                    tooltip: 'Харилцагчийн урамшуулал арилгах',
                                    onPressed: onClearCustomerPromo,
                                    icon: Icon(
                                      Icons.person_off_outlined,
                                      size: 20,
                                      color: cs.outline,
                                    ),
                                  )
                                : null)
                            : (discountController.text.trim().isNotEmpty
                                ? IconButton(
                                    tooltip: 'Арилгах',
                                    onPressed: () {
                                      discountController.clear();
                                      onDiscountChanged();
                                    },
                                    icon: Icon(
                                      Icons.clear_rounded,
                                      size: 20,
                                      color: cs.outline,
                                    ),
                                  )
                                : null),
                      ),
                    );
                  },
                ),
                const SizedBox(height: 4),
                Text(
                  'Дээд ${_fmtMnt(subtotal)} · одоо тооцоололд ${_fmtMnt(discount)}',
                  style: TextStyle(
                    color: cs.onSurfaceVariant.withValues(alpha: 0.9),
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
          // НӨАТ-гүй дүн → НӨАТ → нийт дүн. Задаргаа нь нийт дүнтэйгээ
          // таарч байхын тулд НӨАТ-ийн ДЭЭР нь суурь дүнг харуулна.
          if (vat > 0 || nhhat > 0)
            _row(context, 'НӨАТ-гүй дүн', _fmtMnt(total - vat - nhhat)),
          if (vat > 0) _row(context, 'НӨАТ', _fmtMnt(vat)),
          if (excludedVat > 0.009)
            _row(context, 'НӨАТ (хасагдсан)', '−${_fmtMnt(excludedVat)}'),
          if (nhhat > 0) _row(context, 'НХАТ', _fmtMnt(nhhat)),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Divider(color: cs.outlineVariant, height: 1),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Нийт дүн',
                  style: TextStyle(
                    color: cs.onSurface,
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    if (discount > 0.009)
                      Text(
                        _fmtMnt(totalBeforeDiscount),
                        style: TextStyle(
                          color: cs.onSurfaceVariant,
                          fontSize: 12,
                          decoration: TextDecoration.lineThrough,
                        ),
                      ),
                    Text(
                      _fmtMnt(total),
                      style: TextStyle(
                        color: cs.primary,
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          _row(context, 'Төлбөрийн төрөл', paymentKindLabel, sub: true),
        ],
      ),
    );
  }

  Widget _row(
    BuildContext context,
    String label,
    String value, {
    bool emphasize = false,
    bool sub = false,
    bool positive = false,
    bool accent = false,
    VoidCallback? onTap,
    String? hint,
  }) {
    final cs = Theme.of(context).colorScheme;
    final valueColor = positive
        ? AppColors.onSuccessContainer
        : (emphasize
            ? cs.primary
            : (accent ? cs.primary : cs.onSurface));
    final child = Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            children: [
              Text(
                label,
                style: TextStyle(
                  color: sub ? cs.onSurfaceVariant : cs.onSurface,
                  fontSize: sub ? 12 : 13,
                  fontWeight: emphasize ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
              if (onTap != null && hint != null) ...[
                const SizedBox(width: 6),
                Icon(
                  Icons.edit_outlined,
                  size: 14,
                  color: cs.onSurfaceVariant.withValues(alpha: 0.7),
                ),
              ],
            ],
          ),
          Text(
            value,
            style: TextStyle(
              color: valueColor,
              fontSize: emphasize ? 18 : (sub ? 13 : 14),
              fontWeight: emphasize ? FontWeight.w800 : FontWeight.w600,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );

    if (onTap == null) return child;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: child,
      ),
    );
  }
}

class _PaymentPanel extends StatelessWidget {
  const _PaymentPanel({
    required this.kind,
    required this.terminalMode,
    required this.showZeelOption,
    this.showTokiOption = false,
    required this.dueFormatted,
    required this.onKind,
    required this.onCancel,
    required this.onPay,
    required this.busy,
    required this.taxCtx,
    required this.onNuatSwitch,
  });

  final _PayKind kind;
  final CashierTerminalPaymentMode terminalMode;
  final bool showZeelOption;
  final bool showTokiOption;
  final String dueFormatted;
  final ValueChanged<_PayKind> onKind;
  final VoidCallback onCancel;
  final VoidCallback? onPay;
  final bool busy;

  /// Вэбийн `salbar.tokhirgoo` татварын тугнууд + "НӨАТ ашиглах эсэх" төлөв.
  final PosWebTaxContext taxCtx;
  final ValueChanged<bool> onNuatSwitch;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final mid = terminalMode == CashierTerminalPaymentMode.qpayOnly
        ? (
            _PayKind.card,
            'QPay',
            Icons.qr_code_2_rounded,
          )
        : (
            _PayKind.card,
            'Карт',
            Icons.credit_card_rounded,
          );
    final methods = <(_PayKind, String, IconData)>[
      (_PayKind.cash, 'Бэлэн', Icons.payments_rounded),
      mid,
      (_PayKind.dans, 'Данс', Icons.account_balance_rounded),
    ];
    if (showZeelOption) {
      methods.add((_PayKind.zeel, 'Зээл', Icons.schedule_outlined));
    }
    if (showTokiOption) {
      methods.add(
          (_PayKind.toki, 'Toki', Icons.account_balance_wallet_outlined));
    }

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: cs.outlineVariant),
        boxShadow: [
          BoxShadow(
            color: cs.shadow.withValues(alpha: 0.06),
            blurRadius: 16,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Төлбөрийн төрөл сонгох',
            style: TextStyle(
              color: cs.onSurfaceVariant,
              fontSize: 12,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.4,
            ),
          ),
          const SizedBox(height: 12),
          if (methods.length <= 3)
            Row(
              children: [
                for (var i = 0; i < methods.length; i++) ...[
                  if (i > 0) const SizedBox(width: 8),
                  Expanded(
                    child: _methodTile(
                      context,
                      methods[i].$1,
                      methods[i].$2,
                      methods[i].$3,
                    ),
                  ),
                ],
              ],
            )
          else
            Column(
              children: [
                for (var r = 0; r < methods.length; r += 2) ...[
                  if (r > 0) const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: _methodTile(
                          context,
                          methods[r].$1,
                          methods[r].$2,
                          methods[r].$3,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: r + 1 < methods.length
                            ? _methodTile(
                                context,
                                methods[r + 1].$1,
                                methods[r + 1].$2,
                                methods[r + 1].$3,
                              )
                            : const SizedBox.shrink(),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          // Вэбийн `tulburTuluhModal`-тай ижил "НӨАТ ашиглах эсэх" унтраалга —
          // зөвхөн `eBarimtShine && borluulaltNUAT` салбарт харагдана. Өмнө нь
          // апп нь энэ сонголтгүй, үргэлж НӨАТ-гүй горимоор бодож байсан тул
          // И-Баримт автоматаар хасагдаж байв.
          if (taxCtx.showNuatSwitch) ...[
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.symmetric(
                horizontal: 14,
                vertical: 6,
              ),
              decoration: BoxDecoration(
                color: cs.surfaceContainerHighest.withValues(alpha: 0.5),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: cs.outlineVariant),
              ),
              child: Row(
                children: [
                  Icon(Icons.receipt_long_rounded, size: 20, color: cs.primary),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'НӨАТ ашиглах эсэх',
                      style: TextStyle(
                        color: cs.onSurface,
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  Switch(
                    value: taxCtx.baraaNUATModalOpen,
                    onChanged: onNuatSwitch,
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 20),
          Text(
            'Төлөх дүн (сагснаас)',
            style: TextStyle(
              color: cs.onSurfaceVariant,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 8),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
            decoration: BoxDecoration(
              color: cs.surfaceContainerHighest.withValues(alpha: 0.65),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: cs.outlineVariant),
            ),
            child: Text(
              dueFormatted,
              style: TextStyle(
                color: cs.onSurface,
                fontSize: 22,
                fontWeight: FontWeight.w700,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: onPay,
            style: FilledButton.styleFrom(
              padding: const EdgeInsets.symmetric(vertical: 16),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
            child: busy
                ? SizedBox(
                    height: 22,
                    width: 22,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.5,
                      color: cs.onPrimary,
                    ),
                  )
                : const Text(
                    'Төлбөр үргэлжлүүлэх',
                    style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
                  ),
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: onCancel,
            icon: const Icon(Icons.close_rounded, size: 20),
            label: const Text('Цуцлах'),
            style: OutlinedButton.styleFrom(
              foregroundColor: cs.error,
              side: BorderSide(color: cs.error.withValues(alpha: 0.45)),
              padding: const EdgeInsets.symmetric(vertical: 12),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _methodTile(
    BuildContext context,
    _PayKind k,
    String label,
    IconData icon,
  ) {
    final cs = Theme.of(context).colorScheme;
    final sel = kind == k;
    return Material(
      color: sel
          ? cs.primaryContainer.withValues(alpha: 0.65)
          : cs.surfaceContainerHighest.withValues(alpha: 0.4),
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        onTap: () => onKind(k),
        borderRadius: BorderRadius.circular(16),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: sel ? cs.primary : cs.outlineVariant,
              width: sel ? 1.5 : 1,
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (k == _PayKind.toki)
                ClipRRect(
                  borderRadius: BorderRadius.circular(5),
                  child: Image.asset('assets/images/toki_logo.png',
                      width: 22, height: 22),
                )
              else
                Icon(
                  icon,
                  size: 22,
                  color: sel ? cs.primary : cs.onSurfaceVariant,
                ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  label,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: sel ? cs.onPrimaryContainer : cs.onSurface,
                    fontWeight: FontWeight.w800,
                    fontSize: 14,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Web `zeelModal.js`: [khariltsagchiinId] for `tulbur.turul === "zeel"`.
class _ZeelCustomerPickerSheet extends StatefulWidget {
  const _ZeelCustomerPickerSheet({
    required this.baiguullagiinId,
    required this.salbariinId,
  });

  final String baiguullagiinId;
  final String salbariinId;

  @override
  State<_ZeelCustomerPickerSheet> createState() =>
      _ZeelCustomerPickerSheetState();
}

class _ZeelCustomerPickerSheetState extends State<_ZeelCustomerPickerSheet> {
  final _search = TextEditingController();
  final _service = KhariltsagchService();
  Timer? _debounce;
  List<Map<String, dynamic>> _rows = [];
  bool _loading = false;
  String? _err;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _err = null;
    });
    final r = await _service.fetchList(
      baiguullagiinId: widget.baiguullagiinId,
      salbariinId: widget.salbariinId,
      search: _search.text,
    );
    if (!mounted) return;
    setState(() {
      _loading = false;
      if (r.success) {
        _rows = r.rows;
      } else {
        _err = r.error;
        _rows = [];
      }
    });
  }

  void _scheduleLoad() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), _load);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final bottom = MediaQuery.viewInsetsOf(context).bottom;
    final maxH = MediaQuery.sizeOf(context).height * 0.65;

    return Padding(
      padding: EdgeInsets.only(bottom: bottom),
      child: SizedBox(
        height: maxH,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 8, 4, 0),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Зээл',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        color: cs.onSurface,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 0, 20, 4),
              child: Text(
                'Харилцагч сонгоно уу',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _search,
                      decoration: InputDecoration(
                        labelText: 'Хайх',
                        hintText: 'Нэр, утас, имэйл, регистр…',
                        prefixIcon: const Icon(Icons.search_rounded),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      onChanged: (_) => _scheduleLoad(),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.tonalIcon(
                    onPressed: () async {
                      final ok = await showCustomerRegisterSheet(context);
                      if (ok == true && mounted) _load();
                    },
                    icon: const Icon(Icons.person_add_alt_1_rounded, size: 18),
                    label: const Text('Нэмэх'),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: _loading && _rows.isEmpty
                  ? const Center(child: CircularProgressIndicator())
                  : _err != null && _rows.isEmpty
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Text(
                              _err!,
                              textAlign: TextAlign.center,
                              style: TextStyle(color: cs.error),
                            ),
                          ),
                        )
                      : _rows.isEmpty
                          ? Center(
                              child: Text(
                                'Харилцагч олдсонгүй',
                                style: TextStyle(color: cs.onSurfaceVariant),
                              ),
                            )
                          : ListView.separated(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 12),
                              itemCount: _rows.length,
                              separatorBuilder: (_, __) =>
                                  const Divider(height: 1),
                              itemBuilder: (context, i) {
                                final m = _rows[i];
                                final c = Customer.fromKhariltsagch(m);
                                final id = m['_id']?.toString() ?? '';
                                return ListTile(
                                  title: Text(
                                    c.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  subtitle: Text(
                                    c.phone,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  trailing: const Icon(
                                      Icons.chevron_right_rounded),
                                  onTap: id.isEmpty
                                      ? null
                                      : () => Navigator.pop(context, id),
                                );
                              },
                            ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
              child: OutlinedButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Болих'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _KhariltsagchPromoSheetResult {
  const _KhariltsagchPromoSheetResult.saved(this.raw, this.bonusAshiglasan)
      : cleared = false;

  const _KhariltsagchPromoSheetResult.cleared()
      : cleared = true,
        raw = null,
        bonusAshiglasan = 0;

  final bool cleared;
  final Map<String, dynamic>? raw;
  final double bonusAshiglasan;
}

/// Вэб `PosKhariltsagchModal`: харилцагч сонгох + хөнгөлөлт/бонус.
class _KhariltsagchPromoSheet extends StatefulWidget {
  const _KhariltsagchPromoSheet({
    required this.baiguullagiinId,
    required this.salbariinId,
    this.initialRaw,
    this.initialBonusAshiglasan = 0,
  });

  final String baiguullagiinId;
  final String salbariinId;
  final Map<String, dynamic>? initialRaw;
  final double initialBonusAshiglasan;

  @override
  State<_KhariltsagchPromoSheet> createState() => _KhariltsagchPromoSheetState();
}

class _KhariltsagchPromoSheetState extends State<_KhariltsagchPromoSheet> {
  final _search = TextEditingController();
  final _bonusAshiglasanCtrl = TextEditingController();
  final _service = KhariltsagchService();
  Timer? _debounce;
  List<Map<String, dynamic>> _rows = [];
  bool _loading = false;
  String? _err;
  Map<String, dynamic>? _selected;
  bool _loyaltyBonusEnabled = false;

  static double _num(dynamic v) {
    if (v == null) return 0;
    if (v is num) return v.toDouble();
    return double.tryParse(v.toString()) ?? 0;
  }

  @override
  void initState() {
    super.initState();
    _selected = widget.initialRaw != null
        ? Map<String, dynamic>.from(widget.initialRaw!)
        : null;
    if (widget.initialBonusAshiglasan > 0.009) {
      _bonusAshiglasanCtrl.text =
          MntAmountFormatter.format(widget.initialBonusAshiglasan);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _loadLoyalty();
      _load();
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    _bonusAshiglasanCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadLoyalty() async {
    final m =
        await posSettingsService.loyaltyErkhAvya(widget.baiguullagiinId);
    if (!mounted) return;
    final t = m?['tokhirgoo'];
    final l = t is Map ? t['loyalty'] : null;
    setState(() {
      _loyaltyBonusEnabled = l is Map && l['ashiglakhEsekh'] == true;
    });
  }

  Future<void> _load() async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _err = null;
    });
    final r = await _service.fetchList(
      baiguullagiinId: widget.baiguullagiinId,
      salbariinId: widget.salbariinId,
      search: _search.text,
    );
    if (!mounted) return;
    setState(() {
      _loading = false;
      if (r.success) {
        _rows = r.rows;
      } else {
        _err = r.error;
        _rows = [];
      }
    });
  }

  void _scheduleLoad() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), _load);
  }

  bool get _canSave {
    final s = _selected;
    if (s == null) return false;
    if (s['khunglukhEsekh'] == true) return true;
    if (_loyaltyBonusEnabled) return true;
    return false;
  }

  double _parseBonusAshiglasan() {
    return MntAmountFormatter.parseUserAmount(_bonusAshiglasanCtrl.text)
        .clamp(0.0, double.infinity);
  }

  void _onSave() {
    final s = _selected;
    if (s == null || !_canSave) return;
    final cap = _num(s['onoo']);
    final bonus = _parseBonusAshiglasan().clamp(0.0, cap);
    Navigator.pop(
      context,
      _KhariltsagchPromoSheetResult.saved(s, bonus),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final bottom = MediaQuery.viewInsetsOf(context).bottom;
    final maxH = MediaQuery.sizeOf(context).height * 0.72;

    return Padding(
      padding: EdgeInsets.only(bottom: bottom),
      child: SizedBox(
        height: maxH,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 4, 0),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Харилцагчийн урамшуулал',
                      textAlign: TextAlign.center,
                      style: tt.titleLarge?.copyWith(fontWeight: FontWeight.w800),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 6),
              child: Text(
                'Харилцагч сонгох:',
                style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _search,
                      decoration: InputDecoration(
                        labelText: 'Хайх',
                        hintText: 'Нэр, утас, имэйл, регистр…',
                        prefixIcon: const Icon(Icons.search_rounded),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      onChanged: (_) => _scheduleLoad(),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.tonalIcon(
                    onPressed: () async {
                      final ok = await showCustomerRegisterSheet(context);
                      if (ok == true && mounted) _load();
                    },
                    icon: const Icon(Icons.person_add_alt_1_rounded, size: 18),
                    label: const Text('Нэмэх'),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              flex: _selected == null ? 1 : 2,
              child: _loading && _rows.isEmpty
                  ? const Center(child: CircularProgressIndicator())
                  : _err != null && _rows.isEmpty
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Text(
                              _err!,
                              textAlign: TextAlign.center,
                              style: TextStyle(color: cs.error),
                            ),
                          ),
                        )
                      : _rows.isEmpty
                          ? Center(
                              child: Text(
                                'Харилцагч олдсонгүй',
                                style: TextStyle(color: cs.onSurfaceVariant),
                              ),
                            )
                          : ListView.separated(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 12),
                              itemCount: _rows.length,
                              separatorBuilder: (_, __) =>
                                  const Divider(height: 1),
                              itemBuilder: (context, i) {
                                final m = _rows[i];
                                final c = Customer.fromKhariltsagch(m);
                                final id = m['_id']?.toString() ?? '';
                                final sel = id.isNotEmpty &&
                                    id == (_selected?['_id']?.toString());
                                return ListTile(
                                  selected: sel,
                                  title: Text(
                                    c.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  subtitle: Text(
                                    c.phone,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  onTap: id.isEmpty
                                      ? null
                                      : () => setState(() {
                                            _selected =
                                                Map<String, dynamic>.from(m);
                                          }),
                                );
                              },
                            ),
            ),
            if (_selected != null)
              Expanded(
                flex: 1,
                child: Material(
                  color: cs.surfaceContainerHighest.withValues(alpha: 0.35),
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          'Хөнгөлөлттэй эсэх: ${_selected!['khunglukhEsekh'] == true ? "Тийм" : "Үгүй"}',
                          style: tt.bodyMedium,
                        ),
                        if (_selected!['khunglukhTurul']?.toString() == 'Хувь')
                          Text(
                            'Хөнгөлөх хувь: ${_selected!['khunglukhEsekh'] == true ? _num(_selected!['khunglukhKhuvi']) : 0}%',
                            style: tt.bodyMedium,
                          )
                        else
                          Text(
                            'Хөнгөлөх дүн: ${_selected!['khunglukhEsekh'] == true ? MntAmountFormatter.format(_num(_selected!['khunglukhDun'])) : "0"}',
                            style: tt.bodyMedium,
                          ),
                        if (_loyaltyBonusEnabled) ...[
                          const SizedBox(height: 12),
                          Text(
                            'Цуглуулсан оноо: ${MntAmountFormatter.format(_num(_selected!['onoo']))}',
                            style: tt.bodyMedium,
                          ),
                          const SizedBox(height: 6),
                          TextField(
                            controller: _bonusAshiglasanCtrl,
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            inputFormatters: [
                              FilteringTextInputFormatter.allow(
                                  RegExp(r'[\d.,\s]')),
                            ],
                            decoration: InputDecoration(
                              labelText: 'Ашиглах урамшуулалын оноо (заавал биш)',
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.pop(
                        context,
                        const _KhariltsagchPromoSheetResult.cleared(),
                      ),
                      child: const Text('Цэвэрлэх'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton(
                      onPressed: _canSave && _selected != null ? _onSave : null,
                      child: const Text('Хадгалах'),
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

/// Bottom sheet: бэлэн = tender + change (вэб `tulburTuluhModal`). Карт/данс: шууд төлөлт.
class _TulburConfirmSheet extends StatefulWidget {
  const _TulburConfirmSheet({
    required this.kind,
    required this.due,
  });

  final _PayKind kind;
  final double due;

  @override
  State<_TulburConfirmSheet> createState() => _TulburConfirmSheetState();
}

class _TulburConfirmSheetState extends State<_TulburConfirmSheet> {
  /// Гараар бичсэн түүхий тоо — таслалтай ('.') байж болно.
  /// Логик нь [TenderAmountInput]-д, энд зөвхөн төлөв.
  late String _digits;

  static const _sheetRadius = 28.0;

  @override
  void initState() {
    super.initState();
    // Төлөх дүнг БҮТНЭЭР нь (бутархайтай нь) урьдчилан бөглөнө. Өмнө нь
    // `due.ceil()` хийдэг байсан тул 12,345.67₮ дээр 12,346 гарч, үлдсэн
    // 0.33₮ нь "Хариулт" болж харагддаг байв.
    _digits = TenderAmountInput.exactDigits(widget.due);
  }

  double get _tender => TenderAmountInput.value(_digits);

  double get _hariult => (_tender - widget.due).clamp(0.0, double.infinity);

  bool get _tenderOk => _tender + 0.005 >= widget.due;

  String get _tenderDisplay => TenderAmountInput.display(_digits);

  void _tapKey(String key) {
    HapticFeedback.lightImpact();
    _press(key);
  }

  void _press(String key) {
    setState(() => _digits = TenderAmountInput.press(_digits, key));
  }

  void _addQuick(int add) {
    HapticFeedback.selectionClick();
    setState(() => _digits = TenderAmountInput.addQuick(_digits, add));
  }

  Widget _dragHandle(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 10, bottom: 6),
      child: Center(
        child: Container(
          width: 48,
          height: 5,
          decoration: BoxDecoration(
            color: cs.onSurfaceVariant.withValues(alpha: 0.35),
            borderRadius: BorderRadius.circular(100),
          ),
        ),
      ),
    );
  }

  BoxDecoration _sheetDecoration(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return BoxDecoration(
      color: cs.surface,
      borderRadius:
          const BorderRadius.vertical(top: Radius.circular(_sheetRadius)),
      border: Border(top: BorderSide(color: cs.outlineVariant)),
      boxShadow: [
        BoxShadow(
          color: cs.shadow.withValues(alpha: 0.12),
          blurRadius: 24,
          offset: const Offset(0, -4),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final pad = MediaQuery.paddingOf(context);
    final due = widget.due;
    final cs = Theme.of(context).colorScheme;

    final media = MediaQuery.of(context);
    final viewH = media.size.height;
    final viewW = media.size.width;
    final kb = media.viewInsets.bottom;
    final maxSheetH = (viewH * 0.92) - kb;
    final padH = viewW < 320 ? 10.0 : (viewW < 400 ? 14.0 : 20.0);
    final tenderFont =
        viewW < 300 ? 22.0 : (viewW < 360 ? 28.0 : (viewW < 420 ? 32.0 : 36.0));
    final titleSize = viewW < 340 ? 14.0 : 16.0;
    final numpadGap = viewW < 340 ? 3.0 : 5.0;
    final keyAspect = viewW < 340 ? 1.85 : (viewW < 400 ? 1.55 : 1.4);
    final keyFontMul = viewW < 340 ? 0.82 : 1.0;

    return Padding(
      padding: EdgeInsets.only(bottom: pad.bottom),
      child: ClipRRect(
        borderRadius:
            const BorderRadius.vertical(top: Radius.circular(_sheetRadius)),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: maxSheetH.clamp(200.0, viewH),
            maxWidth: viewW,
          ),
          child: DecoratedBox(
            decoration: _sheetDecoration(context),
            child: SingleChildScrollView(
              physics: const ClampingScrollPhysics(
                parent: BouncingScrollPhysics(),
              ),
              padding: EdgeInsets.fromLTRB(padH, 0, padH, 12 + kb * 0.02),
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _dragHandle(context),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Container(
                        padding: EdgeInsets.all(viewW < 340 ? 7 : 8),
                        decoration: BoxDecoration(
                          color: cs.primaryContainer.withValues(alpha: 0.55),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Icon(
                          Icons.payments_rounded,
                          color: cs.primary,
                          size: viewW < 340 ? 18 : 21,
                        ),
                      ),
                      SizedBox(width: viewW < 340 ? 8 : 12),
                      Flexible(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Бэлэн төлөлт',
                              style: TextStyle(
                                color: cs.onSurface,
                                fontWeight: FontWeight.w800,
                                fontSize: titleSize,
                                letterSpacing: -0.2,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  SizedBox(height: viewW < 340 ? 12 : 18),
                  Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 16, vertical: 14),
                    decoration: BoxDecoration(
                      color: cs.surfaceContainerHighest.withValues(alpha: 0.65),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: cs.outlineVariant),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Flexible(
                          flex: 2,
                          child: Text(
                            'Төлөх дүн',
                            style: TextStyle(
                              color: cs.onSurfaceVariant,
                              fontSize: viewW < 340 ? 12 : 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        Flexible(
                          flex: 3,
                          child: Text(
                            _fmtMnt(due),
                            textAlign: TextAlign.end,
                            overflow: TextOverflow.ellipsis,
                            maxLines: 1,
                            style: TextStyle(
                              color: cs.onSurface,
                              fontSize: viewW < 340 ? 14 : 17,
                              fontWeight: FontWeight.w800,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 220),
                    curve: Curves.easeOutCubic,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 16, vertical: 14),
                    decoration: BoxDecoration(
                      color: cs.surfaceContainerHighest.withValues(alpha: 0.45),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color: _tenderOk ? cs.primary : cs.error,
                        width: 1.5,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: cs.shadow.withValues(alpha: 0.06),
                          blurRadius: 16,
                          offset: const Offset(0, 4),
                        ),
                      ],
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            const SizedBox(width: 32),
                            Expanded(
                              child: Text(
                                'Дүн бичих',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: cs.onSurfaceVariant,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  letterSpacing: 0.5,
                                ),
                              ),
                            ),
                            // Товчлуурын хүснэгт 4×3 болж 'C' товч гарсан тул
                            // цэвэрлэх үйлдэл энд шилжив.
                            SizedBox(
                              width: 32,
                              height: 32,
                              child: IconButton(
                                tooltip: 'Цэвэрлэх',
                                padding: EdgeInsets.zero,
                                iconSize: 18,
                                onPressed: _digits.isEmpty
                                    ? null
                                    : () => _tapKey('C'),
                                icon: Icon(
                                  Icons.backspace_outlined,
                                  color: cs.error,
                                ),
                              ),
                            ),
                          ],
                        ),
                        AnimatedDefaultTextStyle(
                          duration: const Duration(milliseconds: 200),
                          style: TextStyle(
                            color: _tenderOk ? cs.onSurface : cs.error,
                            fontSize: tenderFont,
                            fontWeight: FontWeight.w800,
                            height: 1.05,
                            fontFeatures: const [
                              FontFeature.tabularFigures(),
                            ],
                          ),
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              _tenderDisplay,
                              textAlign: TextAlign.center,
                              maxLines: 1,
                            ),
                          ),
                        ),
                        if (!_tenderOk) ...[
                          const SizedBox(height: 8),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 200),
                    child: _hariult > 0
                        ? Container(
                            key: const ValueKey('change'),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 12,
                            ),
                            decoration: BoxDecoration(
                              color:
                                  cs.primaryContainer.withValues(alpha: 0.45),
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: cs.primary.withValues(alpha: 0.35),
                              ),
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  Icons.savings_outlined,
                                  size: viewW < 340 ? 18 : 20,
                                  color: cs.primary,
                                ),
                                SizedBox(width: viewW < 340 ? 6 : 8),
                                Expanded(
                                  child: Text(
                                    'Хариулт',
                                    style: TextStyle(
                                      color: cs.onSurface,
                                      fontWeight: FontWeight.w700,
                                      fontSize: viewW < 340 ? 13 : 14,
                                    ),
                                  ),
                                ),
                                Flexible(
                                  child: Text(
                                    _fmtMnt(_hariult),
                                    textAlign: TextAlign.end,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: cs.primary,
                                      fontSize: viewW < 340 ? 16 : 20,
                                      fontWeight: FontWeight.w800,
                                      fontFeatures: const [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          )
                        : const SizedBox(key: ValueKey('nochange'), height: 0),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Expanded(
                        child: _QuickAmountChip(
                          label: '+1,000',
                          onTap: () => _addQuick(1000),
                          compact: true,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _QuickAmountChip(
                          label: '+5,000',
                          onTap: () => _addQuick(5000),
                          compact: true,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _QuickAmountChip(
                          label: '+10,000',
                          onTap: () => _addQuick(10000),
                          compact: true,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _QuickAmountChip(
                          label: '+20,000',
                          onTap: () => _addQuick(20000),
                          compact: true,
                        ),
                      ),
                    ],
                  ),
                  SizedBox(height: viewW < 340 ? 12 : 16),
                  _numpad(
                    keyGap: numpadGap,
                    keyAspectRatio: keyAspect,
                    fontScale: keyFontMul,
                  ),
                  SizedBox(height: viewW < 340 ? 12 : 20),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(
                        flex: 2,
                        child: FilledButton(
                          style: FilledButton.styleFrom(
                            padding: EdgeInsets.symmetric(
                              vertical: viewW < 340 ? 14 : 18,
                              horizontal: 8,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(16),
                            ),
                          ),
                          onPressed: _tenderOk
                              ? () {
                                  HapticFeedback.mediumImpact();
                                  Navigator.pop(context, _tender);
                                }
                              : null,
                          child: Text(
                            'Төлөх',
                            textAlign: TextAlign.center,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: viewW < 340 ? 12 : 15,
                              height: 1.2,
                            ),
                          ),
                        ),
                      ),
                      SizedBox(width: viewW < 340 ? 8 : 12),
                      Expanded(
                        child: OutlinedButton(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: cs.onSurface,
                            side: BorderSide(color: cs.outlineVariant),
                            padding: EdgeInsets.symmetric(
                              vertical: viewW < 340 ? 14 : 16,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(16),
                            ),
                          ),
                          onPressed: () => Navigator.pop(context),
                          child: Text(
                            'Болих',
                            style: TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: viewW < 340 ? 13 : 14,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _numpad({
    double keyGap = 5,
    double keyAspectRatio = 1.35,
    double fontScale = 1,
  }) {
    // Тооны машины стандарт 4×3 байрлал. Өмнө нь зүүн талын багана
    // ['C','0','⌫'] байсан тул таслалын товч тавих зай байхгүй байв —
    // ингэснээр бутархай дүн ГАРААР ОРУУЛАХ БОЛОМЖГҮЙ байсан.
    const keys = <List<String>>[
      ['1', '2', '3'],
      ['4', '5', '6'],
      ['7', '8', '9'],
      ['.', '0', '⌫'],
    ];
    final hPad = EdgeInsets.symmetric(horizontal: keyGap);
    return Column(
      children: [
        for (final row in keys)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              children: [
                for (final k in row)
                  Expanded(
                    child: Padding(
                      padding: hPad,
                      child: _NumpadKey(
                        label: k,
                        onTap: () => _tapKey(k),
                        tone: k == '⌫'
                            ? _NumpadKeyTone.muted
                            : _NumpadKeyTone.normal,
                        aspectRatio: keyAspectRatio,
                        fontSize: 21 * fontScale,
                      ),
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

enum _NumpadKeyTone { normal, danger, muted }

class _NumpadKey extends StatelessWidget {
  const _NumpadKey({
    required this.label,
    required this.onTap,
    this.tone = _NumpadKeyTone.normal,
    this.fontSize = 22,
    this.aspectRatio = 1.35,
  });

  final String label;
  final VoidCallback onTap;
  final _NumpadKeyTone tone;
  final double fontSize;
  final double aspectRatio;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final Color bg;
    final Color fg;
    switch (tone) {
      case _NumpadKeyTone.danger:
        bg = cs.errorContainer;
        fg = cs.error;
        break;
      case _NumpadKeyTone.muted:
        bg = cs.surfaceContainerHighest.withValues(alpha: 0.85);
        fg = cs.onSurfaceVariant;
        break;
      case _NumpadKeyTone.normal:
        bg = cs.surfaceContainerHighest.withValues(alpha: 0.55);
        fg = cs.onSurface;
        break;
    }

    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(16),
      elevation: 0,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        splashColor: cs.primary.withValues(alpha: 0.12),
        highlightColor: cs.primary.withValues(alpha: 0.06),
        child: AspectRatio(
          aspectRatio: aspectRatio,
          child: Center(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                label,
                style: TextStyle(
                  fontSize: fontSize,
                  fontWeight: FontWeight.w700,
                  color: fg,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _QuickAmountChip extends StatelessWidget {
  const _QuickAmountChip({
    required this.label,
    required this.onTap,
    this.compact = false,
  });

  final String label;
  final VoidCallback onTap;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: cs.surfaceContainerHighest.withValues(alpha: 0.4),
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: EdgeInsets.symmetric(
            horizontal: compact ? 10 : 14,
            vertical: compact ? 8 : 10,
          ),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: cs.outlineVariant,
              width: 1,
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              color: cs.onSurface,
              fontWeight: FontWeight.w700,
              fontSize: compact ? 12 : 13,
            ),
          ),
        ),
      ),
    );
  }
}
