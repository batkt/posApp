import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../../models/auth_model.dart';
import '../../models/customer_model.dart';
import '../../models/locale_model.dart';
import '../../utils/app_snackbar.dart';
import '../../utils/mnt_amount_formatter.dart';
import 'purchase_list_screen.dart';

class CustomersScreen extends StatefulWidget {
  const CustomersScreen({super.key, this.showAppBar = true});

  /// False when shown inside [MainScreen] (shell already shows [customers_title]).
  final bool showAppBar;

  @override
  State<CustomersScreen> createState() => _CustomersScreenState();
}

class _CustomersScreenState extends State<CustomersScreen> {
  final TextEditingController _searchController = TextEditingController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      context.read<CustomerModel>().refresh();
    });
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Scaffold(
      appBar: widget.showAppBar
          ? AppBar(
              title: Consumer<LocaleModel>(
                builder: (context, localeModel, child) {
                  final l10n = AppLocalizations(localeModel.locale);
                  return Text(l10n.tr('customers_title'));
                },
              ),
              centerTitle: true,
            )
          : null,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Search + register entry: fixed header, list gets remaining space.
          Consumer<LocaleModel>(
            builder: (context, localeModel, child) {
              final l10n = AppLocalizations(localeModel.locale);
              return Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      controller: _searchController,
                      onChanged: (value) {
                        context.read<CustomerModel>().setSearchQuery(value);
                        setState(() {});
                      },
                      decoration: InputDecoration(
                        hintText: l10n.tr('search_customers'),
                        filled: true,
                        prefixIcon: const Icon(Icons.search_rounded),
                        suffixIcon: _searchController.text.isNotEmpty
                            ? IconButton(
                                tooltip: MaterialLocalizations.of(context)
                                    .deleteButtonTooltip,
                                icon: const Icon(Icons.clear_rounded),
                                onPressed: () {
                                  _searchController.clear();
                                  context
                                      .read<CustomerModel>()
                                      .setSearchQuery('');
                                  setState(() {});
                                },
                              )
                            : null,
                        border: const OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 10),
                    OutlinedButton.icon(
                      onPressed: () => _openCustomerRegisterSheet(context),
                      icon: const Icon(Icons.person_add_alt_1_rounded),
                      label: Text(l10n.tr('customer_register_section')),
                      style: OutlinedButton.styleFrom(
                        alignment: Alignment.centerLeft,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 14,
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],
                ),
              );
            },
          ),

          // Customer List
          Expanded(
            child: Consumer<CustomerModel>(
              builder: (context, customerModel, child) {
                if (customerModel.loadError != null && !customerModel.isLoading) {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            Icons.error_outline,
                            size: 48,
                            color: colorScheme.error,
                          ),
                          const SizedBox(height: 12),
                          Text(
                            customerModel.loadError!,
                            textAlign: TextAlign.center,
                            style: textTheme.bodyMedium?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(height: 16),
                          FilledButton(
                            onPressed: () => customerModel.refresh(),
                            child: const Text('Дахин ачаалах'),
                          ),
                        ],
                      ),
                    ),
                  );
                }

                if (customerModel.isLoading && customerModel.filteredCustomers.isEmpty) {
                  return const Center(child: CircularProgressIndicator());
                }

                final customers = customerModel.filteredCustomers;

                if (customers.isEmpty) {
                  return RefreshIndicator(
                    onRefresh: () => customerModel.refresh(),
                    child: ListView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      children: [
                        SizedBox(
                          height: MediaQuery.sizeOf(context).height * 0.35,
                          child: Center(
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(
                                  Icons.people_outline,
                                  size: 64,
                                  color: colorScheme.onSurfaceVariant,
                                ),
                                const SizedBox(height: 16),
                                Consumer<LocaleModel>(
                                  builder: (context, localeModel, child) {
                                    final l10n =
                                        AppLocalizations(localeModel.locale);
                                    return Text(
                                      l10n.tr('no_customers'),
                                      style: textTheme.bodyLarge?.copyWith(
                                        color: colorScheme.onSurfaceVariant,
                                      ),
                                    );
                                  },
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                }

                return RefreshIndicator(
                  onRefresh: () => customerModel.refresh(),
                  child: ListView.builder(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    itemCount: customers.length,
                    itemBuilder: (context, index) {
                      final customer = customers[index];
                      return _CustomerCard(
                        customer: customer,
                        onTap: () => _showCustomerDetails(context, customer),
                      );
                    },
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  void _showCustomerDetails(BuildContext context, Customer customer) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (context) => CustomerDetailsSheet(customer: customer),
    );
  }

  Future<void> _openCustomerRegisterSheet(BuildContext context) async {
    await showCustomerRegisterSheet(context);
  }
}

/// Opens the customer registration modal (`POST /khariltsagchBurtgeye`) and
/// returns `true` when a new customer is saved.
Future<bool?> showCustomerRegisterSheet(BuildContext context) {
  return showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    constraints: BoxConstraints(
      maxWidth: MediaQuery.sizeOf(context).width,
      maxHeight: MediaQuery.sizeOf(context).height * 0.92,
    ),
    builder: (ctx) {
      final mq = MediaQuery.of(ctx);
      return Padding(
        padding: EdgeInsets.only(bottom: mq.viewInsets.bottom),
        child: const _CustomerRegisterSheet(),
      );
    },
  );
}

/// Харилцагч бүртгэх · `POST /khariltsagchBurtgeye` (modal body).
class _CustomerRegisterSheet extends StatefulWidget {
  const _CustomerRegisterSheet();

  @override
  State<_CustomerRegisterSheet> createState() => _CustomerRegisterSheetState();
}

class _CustomerRegisterSheetState extends State<_CustomerRegisterSheet> {
  final _formKey = GlobalKey<FormState>();
  final _ovog = TextEditingController();
  final _ner = TextEditingController();
  final _utas = TextEditingController();
  final _register = TextEditingController();
  final _mail = TextEditingController();
  final _khayag = TextEditingController();

  /// `ААН` | `Иргэн` — matches web [khariltsagchiinTurul].
  String _khariltsagchiinTurul = 'ААН';
  /// `Худалдан авагч` | `Нийлүүлэгч` | `Ажилтан` — matches web [turul].
  String _businessTurul = 'Худалдан авагч';
  bool _submitting = false;

  // Харилцагчийн хөнгөлөлт (вэбийн `khunglukh*` талбарууд).
  bool _khunglukhEsekh = false;
  String _khunglukhTurul = Customer.discountTypeAmount;
  final _khunglukhUtga = TextEditingController();

  @override
  void dispose() {
    _ovog.dispose();
    _ner.dispose();
    _utas.dispose();
    _register.dispose();
    _mail.dispose();
    _khayag.dispose();
    _khunglukhUtga.dispose();
    super.dispose();
  }

  Future<void> _submit(BuildContext context) async {
    if (!_formKey.currentState!.validate()) return;
    final auth = context.read<AuthModel>();
    if (auth.posSession == null) {
      showAppSnackBar(context, 'Салбарын сесс олдсонгүй',
          variant: AppSnackVariant.error);
      return;
    }
    final model = context.read<CustomerModel>();
    setState(() => _submitting = true);
    final msg = await model.registerCustomer(
      khariltsagchiinTurul: _khariltsagchiinTurul,
      turul: _businessTurul,
      ovog: _khariltsagchiinTurul == 'Иргэн' && _ovog.text.trim().isNotEmpty
          ? _ovog.text.trim()
          : null,
      ner: _ner.text.trim(),
      utas: _utas.text.trim(),
      register: _register.text.trim().isEmpty ? null : _register.text.trim(),
      mail: _mail.text.trim().isEmpty ? null : _mail.text.trim(),
      khayag: _khayag.text.trim().isEmpty ? null : _khayag.text.trim(),
      khunglukhEsekh: _khunglukhEsekh,
      khunglukhTurul: _khunglukhTurul,
      khunglukhDun: _khunglukhEsekh &&
              _khunglukhTurul == Customer.discountTypeAmount
          ? _parseKhunglult(_khunglukhUtga.text)
          : 0,
      khunglukhKhuvi: _khunglukhEsekh &&
              _khunglukhTurul == Customer.discountTypePercent
          ? _parseKhunglult(_khunglukhUtga.text)
          : 0,
    );
    if (!mounted) return;
    setState(() => _submitting = false);
    if (msg == null) {
      _ovog.clear();
      _ner.clear();
      _utas.clear();
      _register.clear();
      _mail.clear();
      _khayag.clear();
      _khunglukhUtga.clear();
      setState(() {
        _khunglukhEsekh = false;
        _khunglukhTurul = Customer.discountTypeAmount;
      });
      showAppSnackBar(context, 'Амжилттай бүртгэгдлээ',
          variant: AppSnackVariant.success);
      if (context.mounted && Navigator.of(context).canPop()) {
        Navigator.of(context).pop(true);
      }
    } else {
      showAppSnackBar(context, msg, variant: AppSnackVariant.error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final auth = context.watch<AuthModel>();

    return Material(
      color: colorScheme.surface,
      child: Consumer<LocaleModel>(
        builder: (context, localeModel, _) {
          final l10n = AppLocalizations(localeModel.locale);
          return SingleChildScrollView(
            physics: const ClampingScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  l10n.tr('customer_register_section'),
                  style: textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 16),
                if (auth.posSession == null)
                  Text(
                    'Салбарын сесс олдсонгүй',
                    style: textTheme.bodyMedium?.copyWith(
                      color: colorScheme.error,
                    ),
                  )
                else
                  Form(
                    key: _formKey,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          l10n.tr('customer_legal_type_heading'),
                          style: textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 8),
                        SegmentedButton<String>(
                          segments: [
                            ButtonSegment(
                              value: 'Иргэн',
                              label: Padding(
                                padding:
                                    const EdgeInsets.symmetric(vertical: 8),
                                child: Text(l10n.tr('customer_type_irgen')),
                              ),
                            ),
                            ButtonSegment(
                              value: 'ААН',
                              label: Padding(
                                padding:
                                    const EdgeInsets.symmetric(vertical: 8),
                                child: Text(l10n.tr('customer_type_aan')),
                              ),
                            ),
                          ],
                          selected: {_khariltsagchiinTurul},
                          onSelectionChanged: (s) {
                            setState(() {
                              _khariltsagchiinTurul = s.first;
                              if (s.first == 'ААН') {
                                _ovog.clear();
                              }
                            });
                          },
                        ),
                        const SizedBox(height: 16),
                        Text(
                          l10n.tr('customer_business_turul_label'),
                          style: textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 8),
                        InputDecorator(
                          decoration: const InputDecoration(
                            filled: true,
                            border: OutlineInputBorder(),
                          ),
                          child: DropdownButtonHideUnderline(
                            child: DropdownButton<String>(
                              value: _businessTurul,
                              isExpanded: true,
                              items: [
                                DropdownMenuItem(
                                  value: 'Худалдан авагч',
                                  child: Text(
                                    l10n.tr('customer_turul_khudaldan'),
                                  ),
                                ),
                                DropdownMenuItem(
                                  value: 'Нийлүүлэгч',
                                  child: Text(
                                    l10n.tr('customer_turul_niiluulegch'),
                                  ),
                                ),
                                DropdownMenuItem(
                                  value: 'Ажилтан',
                                  child: Text(
                                    l10n.tr('customer_turul_ajiltan'),
                                  ),
                                ),
                              ],
                              onChanged: (v) {
                                if (v != null) {
                                  setState(() => _businessTurul = v);
                                }
                              },
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                        if (_khariltsagchiinTurul == 'Иргэн') ...[
                          TextFormField(
                            controller: _ovog,
                            decoration: InputDecoration(
                              labelText: l10n.tr('customer_field_ovog'),
                              filled: true,
                              border: const OutlineInputBorder(),
                            ),
                            validator: (v) {
                              final val = v?.trim() ?? '';
                              if (val.isEmpty) {
                                return 'Овог оруулна уу';
                              }
                              if (val.length < 2) {
                                return 'Овог доод тал нь 2 үсэгтэй байна';
                              }
                              return null;
                            },
                          ),
                          const SizedBox(height: 10),
                        ],
                        TextFormField(
                          controller: _ner,
                          decoration: InputDecoration(
                            labelText: _khariltsagchiinTurul == 'Иргэн'
                                ? l10n.tr('customer_field_ner')
                                : 'Байгууллагын нэр',
                            filled: true,
                            border: const OutlineInputBorder(),
                          ),
                          validator: (v) {
                            final val = v?.trim() ?? '';
                            if (val.isEmpty) {
                              return _khariltsagchiinTurul == 'Иргэн'
                                  ? 'Нэр оруулна уу'
                                  : 'Байгууллагын нэр оруулна уу';
                            }
                            if (val.length < 2) {
                              return _khariltsagchiinTurul == 'Иргэн'
                                  ? 'Нэр доод тал нь 2 үсэгтэй байна'
                                  : 'Байгууллагын нэр доод тал нь 2 үсэгтэй байна';
                            }
                            return null;
                          },
                        ),
                        const SizedBox(height: 10),
                        TextFormField(
                          controller: _utas,
                          keyboardType: TextInputType.phone,
                          maxLength: 8,
                          inputFormatters: [
                            FilteringTextInputFormatter.digitsOnly,
                            LengthLimitingTextInputFormatter(8),
                          ],
                          decoration: InputDecoration(
                            labelText: l10n.tr('customer_field_utas'),
                            counterText: '',
                            filled: true,
                            border: const OutlineInputBorder(),
                          ),
                          validator: (v) {
                            final val = v?.trim() ?? '';
                            if (val.isEmpty) {
                              return 'Утасны дугаар оруулна уу';
                            }
                            final digitsOnly = val.replaceAll(RegExp(r'\D'), '');
                            if (digitsOnly.length != 8) {
                              return 'Утасны дугаар яг 8 оронтой байх ёстой';
                            }
                            return null;
                          },
                        ),
                        const SizedBox(height: 10),
                        TextFormField(
                          controller: _register,
                          decoration: InputDecoration(
                            labelText: l10n.tr('customer_field_register'),
                            filled: true,
                            border: const OutlineInputBorder(),
                          ),
                          validator: (v) {
                            final val = v?.trim() ?? '';
                            if (val.isNotEmpty && val.length < 7) {
                              return 'Регистрийн дугаар доод тал нь 7 оронтой байна';
                            }
                            return null;
                          },
                        ),
                        const SizedBox(height: 10),
                        TextFormField(
                          controller: _mail,
                          keyboardType: TextInputType.emailAddress,
                          decoration: InputDecoration(
                            labelText: l10n.tr('customer_field_mail'),
                            filled: true,
                            border: const OutlineInputBorder(),
                          ),
                          validator: (v) {
                            final val = v?.trim() ?? '';
                            if (val.isNotEmpty &&
                                (!val.contains('@') || !val.contains('.'))) {
                              return 'Зөв и-мэйл хаяг оруулна уу';
                            }
                            return null;
                          },
                        ),
                        const SizedBox(height: 10),
                        TextFormField(
                          controller: _khayag,
                          maxLines: 2,
                          decoration: InputDecoration(
                            labelText: l10n.tr('customer_field_address'),
                            filled: true,
                            border: const OutlineInputBorder(),
                          ),
                        ),
                        const SizedBox(height: 16),
                        _KhunglultEditor(
                          enabled: _khunglukhEsekh,
                          type: _khunglukhTurul,
                          controller: _khunglukhUtga,
                          onEnabledChanged: (v) =>
                              setState(() => _khunglukhEsekh = v),
                          onTypeChanged: (v) =>
                              setState(() => _khunglukhTurul = v),
                        ),
                        const SizedBox(height: 20),
                        FilledButton.icon(
                          onPressed:
                              _submitting ? null : () => _submit(context),
                          icon: _submitting
                              ? const SizedBox(
                                  width: 20,
                                  height: 20,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : const Icon(Icons.save_rounded),
                          label: Text(l10n.tr('customer_register_save')),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// "1,500" / "1 500.5" мэтийг тоо болгоно (сөрөг ба NaN-ыг 0 болгоно).
double _parseKhunglult(String raw) {
  final cleaned = raw.replaceAll(RegExp(r'[^0-9.]'), '');
  final v = double.tryParse(cleaned) ?? 0;
  return v.isFinite && v > 0 ? v : 0;
}

/// Харилцагчийн хөнгөлөлт тохируулах хэсэг — вэбийн харилцагчийн маягтын
/// `khunglukhEsekh` / `khunglukhTurul` / `khunglukhDun` / `khunglukhKhuvi`
/// талбаруудтай яг ижил. Бүртгэх хуудас болон засах цонх хоёулаа үүнийг
/// ашиглана.
class _KhunglultEditor extends StatelessWidget {
  const _KhunglultEditor({
    required this.enabled,
    required this.type,
    required this.controller,
    required this.onEnabledChanged,
    required this.onTypeChanged,
  });

  final bool enabled;
  final String type;
  final TextEditingController controller;
  final ValueChanged<bool> onEnabledChanged;
  final ValueChanged<String> onTypeChanged;

  bool get _isPercent => type == Customer.discountTypePercent;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;

    return Container(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: cs.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            value: enabled,
            onChanged: onEnabledChanged,
            title: Text(
              'Хөнгөлөлттэй эсэх',
              style: tt.titleSmall?.copyWith(fontWeight: FontWeight.w600),
            ),
            subtitle: Text(
              'Асаавал касст энэ харилцагчийг сонгоход хөнгөлөлт автоматаар бодогдоно',
              style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
            ),
          ),
          if (enabled) ...[
            const SizedBox(height: 4),
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(
                  value: Customer.discountTypeAmount,
                  icon: Icon(Icons.payments_outlined, size: 18),
                  label: Text('Мөнгөн дүн'),
                ),
                ButtonSegment(
                  value: Customer.discountTypePercent,
                  icon: Icon(Icons.percent_rounded, size: 18),
                  label: Text('Хувь'),
                ),
              ],
              selected: {type},
              onSelectionChanged: (v) => onTypeChanged(v.first),
            ),
            const SizedBox(height: 10),
            TextFormField(
              controller: controller,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
              ],
              decoration: InputDecoration(
                labelText: _isPercent ? 'Хөнгөлөх хувь' : 'Хөнгөлөх дүн',
                suffixText: _isPercent ? '%' : '₮',
                filled: true,
                border: const OutlineInputBorder(),
              ),
              validator: (v) {
                if (!enabled) return null;
                final n = _parseKhunglult(v ?? '');
                if (n <= 0) {
                  return _isPercent
                      ? 'Хөнгөлөх хувь оруулна уу'
                      : 'Хөнгөлөх дүн оруулна уу';
                }
                if (_isPercent && n > 100) {
                  return 'Хувь 100-аас их байж болохгүй';
                }
                return null;
              },
            ),
          ],
        ],
      ),
    );
  }
}

/// Байгаа харилцагчийн хөнгөлөлтийг засах цонх · `PUT /khariltsagch/<id>`.
class _CustomerDiscountDialog extends StatefulWidget {
  const _CustomerDiscountDialog({required this.customer});

  final Customer customer;

  @override
  State<_CustomerDiscountDialog> createState() =>
      _CustomerDiscountDialogState();
}

class _CustomerDiscountDialogState extends State<_CustomerDiscountDialog> {
  final _formKey = GlobalKey<FormState>();
  late bool _enabled = widget.customer.discountEnabled;
  late String _type = widget.customer.discountType;
  late final TextEditingController _utga = TextEditingController(
    text: _initialValue(),
  );
  bool _saving = false;

  String _initialValue() {
    final c = widget.customer;
    final v = c.discountType == Customer.discountTypePercent
        ? c.discountPercent
        : c.discountAmount;
    if (v <= 0) return '';
    return v == v.roundToDouble()
        ? v.toStringAsFixed(0)
        : v.toStringAsFixed(2);
  }

  @override
  void dispose() {
    _utga.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);
    final n = _parseKhunglult(_utga.text);
    final msg = await context.read<CustomerModel>().updateCustomerDiscount(
          khariltsagchiinId: widget.customer.id,
          enabled: _enabled,
          type: _type,
          amount: _type == Customer.discountTypeAmount ? n : 0,
          percent: _type == Customer.discountTypePercent ? n : 0,
        );
    if (!mounted) return;
    setState(() => _saving = false);
    if (msg == null) {
      // Мэдэгдлийг цонх хаагдахААС ӨМНӨ гаргана — pop хийсний дараа энэ
      // `context` идэвхгүй болсон байх тул overlay олдохгүй.
      showAppSnackBar(context, 'Хөнгөлөлт хадгалагдлаа',
          variant: AppSnackVariant.success);
      Navigator.of(context).pop();
    } else {
      showAppSnackBar(context, msg, variant: AppSnackVariant.error);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Харилцагчийн хөнгөлөлт'),
      content: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: _KhunglultEditor(
            enabled: _enabled,
            type: _type,
            controller: _utga,
            onEnabledChanged: (v) => setState(() => _enabled = v),
            onTypeChanged: (v) => setState(() => _type = v),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          child: const Text('Болих'),
        ),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: _saving
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('Хадгалах'),
        ),
      ],
    );
  }
}

class _CustomerCard extends StatelessWidget {
  final Customer customer;
  final VoidCallback onTap;

  const _CustomerCard({
    required this.customer,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: colorScheme.outlineVariant.withValues(alpha: 0.6),
        ),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Top row: Avatar + Name + Type Chip pushed to top-right
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  CircleAvatar(
                    radius: 24,
                    backgroundColor: colorScheme.primaryContainer,
                    child: Text(
                      customer.initialsLetter,
                      style: textTheme.titleMedium?.copyWith(
                        color: colorScheme.primary,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          customer.name,
                          style: textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 2),
                        Row(
                          children: [
                            Icon(
                              Icons.phone_rounded,
                              size: 13,
                              color: colorScheme.onSurfaceVariant,
                            ),
                            const SizedBox(width: 4),
                            Flexible(
                              child: Text(
                                customer.phone,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: textTheme.bodySmall?.copyWith(
                                  color: colorScheme.onSurfaceVariant,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  _TypeChip(type: customer.type),
                  const SizedBox(width: 4),
                  Icon(
                    Icons.chevron_right_rounded,
                    color: colorScheme.onSurfaceVariant.withValues(alpha: 0.7),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Divider(
                height: 1,
                color: colorScheme.outlineVariant.withValues(alpha: 0.5),
              ),
              const SizedBox(height: 10),
              // Хоёр тэмдэглэгээ мөрийн өргөнийг ХУВААНА. Урьд нь чөлөөт
              // өргөнтэй байсан тул урт дүн ("12,345,678.90 ₮") эсвэл олон
              // захиалгатай харилцагч дээр нарийн дэлгэц дээр мөр халиад
              // шар/хар зураастай алдаа гардаг байв.
              Row(
                children: [
                  Expanded(
                    child: _StatBadge(
                      icon: Icons.shopping_bag_outlined,
                      label: 'Захиалга',
                      value: '${customer.totalPurchases} удаа',
                      colorScheme: colorScheme,
                      textTheme: textTheme,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _StatBadge(
                      icon: Icons.payments_outlined,
                      label: 'Нийт зарцуулсан',
                      value: MntAmountFormatter.formatTugrikSpaced(
                          customer.totalSpent),
                      colorScheme: colorScheme,
                      textTheme: textTheme,
                      isHighlight: true,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: _StatBadge(
                      icon: Icons.stars_rounded,
                      label: 'Бонус',
                      value: _onooText(customer.bonus),
                      colorScheme: colorScheme,
                      textTheme: textTheme,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _StatBadge(
                      icon: Icons.local_offer_outlined,
                      label: 'Хөнгөлөлт',
                      value: customer.discountLabel,
                      colorScheme: colorScheme,
                      textTheme: textTheme,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

String _onooText(double v) {
  final s = v % 1 == 0 ? v.toStringAsFixed(0) : v.toStringAsFixed(2);
  return '$s оноо';
}

class _TypeChip extends StatelessWidget {
  final CustomerType type;

  const _TypeChip({required this.type});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    Color color;
    String label;

    switch (type) {
      case CustomerType.vip:
        color = Colors.amber;
        label = 'VIP';
        break;
      case CustomerType.corporate:
        color = colorScheme.secondary;
        label = 'Байгууллага';
        break;
      case CustomerType.individual:
        color = colorScheme.primary;
        label = 'Хувь хүн';
        break;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withOpacity(0.1),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: color,
        ),
      ),
    );
  }
}

class _StatBadge extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;
  final ColorScheme colorScheme;
  final TextTheme textTheme;
  final bool isHighlight;

  const _StatBadge({
    required this.icon,
    required this.label,
    required this.value,
    required this.colorScheme,
    required this.textTheme,
    this.isHighlight = false,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: isHighlight
            ? colorScheme.primaryContainer.withValues(alpha: 0.4)
            : colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: isHighlight
              ? colorScheme.primary.withValues(alpha: 0.2)
              : colorScheme.outlineVariant.withValues(alpha: 0.4),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            icon,
            size: 15,
            color:
                isHighlight ? colorScheme.primary : colorScheme.onSurfaceVariant,
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.labelSmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                    fontSize: 10,
                  ),
                ),
                Text(
                  value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.labelMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                    color: isHighlight
                        ? colorScheme.primary
                        : colorScheme.onSurface,
                    fontFeatures: const [FontFeature.tabularFigures()],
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

class CustomerDetailsSheet extends StatelessWidget {
  final Customer customer;

  const CustomerDetailsSheet({super.key, required this.customer});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return DraggableScrollableSheet(
      initialChildSize: 0.6,
      minChildSize: 0.4,
      maxChildSize: 0.9,
      expand: false,
      builder: (context, scrollController) {
        return Container(
          padding: const EdgeInsets.all(24),
          child: SingleChildScrollView(
            controller: scrollController,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Handle
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: colorScheme.outline,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 24),

                // Header
                Row(
                  children: [
                    CircleAvatar(
                      radius: 40,
                      backgroundColor: colorScheme.primaryContainer,
                      child: Text(
                        customer.initialsLetter,
                        style: textTheme.headlineMedium?.copyWith(
                          color: colorScheme.primary,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            customer.name,
                            style: textTheme.headlineSmall?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 4),
                          _TypeChip(type: customer.type),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 24),

                // Contact Info
                _SectionTitle(title: 'Холбогдох мэдээлэл'),
                const SizedBox(height: 12),
                _InfoRow(
                  icon: Icons.phone,
                  label: 'Утас',
                  value: customer.phone,
                ),
                if (customer.email != null)
                  _InfoRow(
                    icon: Icons.email,
                    label: 'И-мэйл',
                    value: customer.email!,
                  ),
                if (customer.address != null)
                  _InfoRow(
                    icon: Icons.location_on,
                    label: 'Хаяг',
                    value: customer.address!,
                  ),
                const SizedBox(height: 24),

                // Stats
                _SectionTitle(title: 'Худалдан авалт'),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: _StatCard(
                        title: 'Нийт захиалга',
                        value: '${customer.totalPurchases}',
                        icon: Icons.shopping_bag,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: _StatCard(
                        title: 'Нийт зарцуулалт',
                        value: MntAmountFormatter.formatTugrik(customer.totalSpent),
                        icon: Icons.payments,
                      ),
                    ),
                  ],
                ),
                if (customer.creditLimit != null) ...[
                  const SizedBox(height: 12),
                  _StatCard(
                    title: 'Зээлийн лимит',
                    value: MntAmountFormatter.formatTugrik(customer.creditLimit!),
                    icon: Icons.credit_card,
                    subtitle:
                        'Үлдэгдэл: ${MntAmountFormatter.formatTugrik(customer.currentCredit ?? 0)}',
                  ),
                ],
                const SizedBox(height: 24),

                // Бонус
                _SectionTitle(title: 'Бонус'),
                const SizedBox(height: 12),
                _InfoRow(
                  icon: Icons.stars_rounded,
                  label: 'Хуримтлагдсан оноо',
                  value: _onooText(customer.bonus),
                ),
                const SizedBox(height: 24),

                // Хөнгөлөлт
                _SectionTitle(title: 'Хөнгөлөлт'),
                const SizedBox(height: 12),
                _InfoRow(
                  icon: Icons.local_offer_outlined,
                  label: customer.discountEnabled
                      ? (customer.discountType == Customer.discountTypePercent
                          ? 'Хөнгөлөх хувь'
                          : 'Хөнгөлөх дүн')
                      : 'Хөнгөлөлттэй эсэх',
                  value: customer.discountEnabled
                      ? customer.discountLabel
                      : 'Үгүй',
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: () => showDialog<void>(
                    context: context,
                    builder: (_) => ChangeNotifierProvider<CustomerModel>.value(
                      value: context.read<CustomerModel>(),
                      child: _CustomerDiscountDialog(customer: customer),
                    ),
                  ),
                  icon: const Icon(Icons.discount_outlined),
                  label: const Text('Хөнгөлөлт тохируулах'),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(double.infinity, 48),
                  ),
                ),
                const SizedBox(height: 24),

                // Actions
                FilledButton.icon(
                  onPressed: () {
                    final nav = Navigator.of(context);
                    final id = customer.id;
                    final name = customer.name;
                    nav.pop();
                    nav.push<void>(
                      MaterialPageRoute<void>(
                        builder: (ctx) => PurchaseListScreen(
                          khariltsagchiinId: id,
                          customerNameForTitle: name,
                        ),
                      ),
                    );
                  },
                  icon: const Icon(Icons.history),
                  label: Text(AppLocalizations.of(context).tr('purchase_history')),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(double.infinity, 48),
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () => _zasakh(context),
                        icon: const Icon(Icons.edit_outlined),
                        label: const Text('Засах'),
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(0, 48),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () => _ustgakh(context),
                        icon: const Icon(Icons.delete_outline),
                        label: const Text('Устгах'),
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(0, 48),
                          foregroundColor: _hasPurchasesOrTransactions
                              ? colorScheme.outline
                              : colorScheme.error,
                          side: BorderSide(
                            color: _hasPurchasesOrTransactions
                                ? colorScheme.outlineVariant
                                : colorScheme.error,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  bool get _hasPurchasesOrTransactions {
    return customer.totalPurchases > 0 ||
        customer.totalSpent > 0 ||
        (customer.currentCredit ?? 0) != 0 ||
        ((customer.raw['avlagaUldegdel'] as num?)?.toDouble() ?? 0) != 0 ||
        ((customer.raw['uglugUldegdel'] as num?)?.toDouble() ?? 0) != 0 ||
        customer.bonus > 0;
  }

  Future<void> _zasakh(BuildContext context) async {
    final model = context.read<CustomerModel>();
    final nav = Navigator.of(context);
    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (ctx) => ChangeNotifierProvider<CustomerModel>.value(
        value: model,
        child: _CustomerEditSheet(customer: customer),
      ),
    );
    if (ok == true) nav.pop();
  }

  Future<void> _ustgakh(BuildContext context) async {
    if (_hasPurchasesOrTransactions) {
      showAppSnackBar(
        context,
        'Уучлаарай, худалдан авалт эсвэл гүйлгээ хийгдсэн харилцагчийг устгах боломжгүй!',
        variant: AppSnackVariant.warning,
      );
      return;
    }

    final model = context.read<CustomerModel>();
    final nav = Navigator.of(context);
    final batlakh = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Харилцагч устгах'),
        content: Text('«${customer.name}» харилцагчийг устгах уу?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Үгүй'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Устгах'),
          ),
        ],
      ),
    );
    if (batlakh != true) return;
    final err = await model.deleteCustomerRemote(customer.id);
    if (err != null) {
      if (context.mounted) {
        showAppSnackBar(context, err, variant: AppSnackVariant.error);
      }
      return;
    }
    nav.pop();
    if (context.mounted) {
      showAppSnackBar(
        context,
        'Харилцагч устгагдлаа',
        variant: AppSnackVariant.success,
      );
    }
  }
}

/// Харилцагчийн үндсэн мэдээлэл засах (овог, нэр, утас, регистр, и-мэйл, хаяг).
class _CustomerEditSheet extends StatefulWidget {
  const _CustomerEditSheet({required this.customer});

  final Customer customer;

  @override
  State<_CustomerEditSheet> createState() => _CustomerEditSheetState();
}

class _CustomerEditSheetState extends State<_CustomerEditSheet> {
  late final TextEditingController _ovog;
  late final TextEditingController _ner;
  late final TextEditingController _utas;
  late final TextEditingController _register;
  late final TextEditingController _mail;
  late final TextEditingController _khayag;
  bool _khadgalj = false;

  String _r(String k) => (widget.customer.raw[k] ?? '').toString().trim();

  @override
  void initState() {
    super.initState();
    final c = widget.customer;
    _ovog = TextEditingController(text: _r('ovog'));
    _ner = TextEditingController(
        text: _r('ner').isNotEmpty ? _r('ner') : c.name);
    _utas = TextEditingController(text: c.phone == '—' ? '' : c.phone);
    _register = TextEditingController(text: _r('register'));
    _mail = TextEditingController(text: c.email ?? '');
    _khayag = TextEditingController(text: c.address ?? '');
  }

  @override
  void dispose() {
    for (final c in [_ovog, _ner, _utas, _register, _mail, _khayag]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _khadgalakh() async {
    final ner = _ner.text.trim();
    final utas = _utas.text.trim();
    if (ner.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Нэр оруулна уу')),
      );
      return;
    }
    // Бусад утасны дугаарыг хадгалж, зөвхөн эхнийхийг солино.
    final rawUtas = widget.customer.raw['utas'];
    final utasJagsaalt = <String>[
      if (utas.isNotEmpty) utas,
      if (rawUtas is List)
        ...rawUtas.skip(1).map((e) => e.toString()).where((e) => e.isNotEmpty),
    ];
    setState(() => _khadgalj = true);
    final err = await context.read<CustomerModel>().updateCustomerInfo(
      khariltsagchiinId: widget.customer.id,
      fields: {
        'ovog': _ovog.text.trim(),
        'ner': ner,
        'utas': utasJagsaalt,
        'register': _register.text.trim(),
        'mail': _mail.text.trim(),
        'khayag': _khayag.text.trim(),
      },
    );
    if (!mounted) return;
    setState(() => _khadgalj = false);
    if (err != null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Амжилттай хадгаллаа')),
    );
    Navigator.pop(context, true);
  }

  Widget _field(TextEditingController c, String label,
          {TextInputType? keyboard}) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: TextField(
          controller: c,
          keyboardType: keyboard,
          decoration: InputDecoration(
            labelText: label,
            border: const OutlineInputBorder(),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(
          20, 0, 20, MediaQuery.viewInsetsOf(context).bottom + 20),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Харилцагч засах',
              textAlign: TextAlign.center,
              style: Theme.of(context)
                  .textTheme
                  .titleLarge
                  ?.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 16),
            _field(_ovog, 'Овог'),
            _field(_ner, 'Нэр'),
            _field(_utas, 'Утас', keyboard: TextInputType.phone),
            _field(_register, 'Регистр'),
            _field(_mail, 'И-мэйл', keyboard: TextInputType.emailAddress),
            _field(_khayag, 'Хаяг'),
            FilledButton(
              onPressed: _khadgalj ? null : _khadgalakh,
              style: FilledButton.styleFrom(minimumSize: const Size(0, 48)),
              child: _khadgalj
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('Хадгалах'),
            ),
          ],
        ),
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  final String title;

  const _SectionTitle({required this.title});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Text(
      title,
      style: textTheme.titleMedium?.copyWith(
        fontWeight: FontWeight.w600,
        color: colorScheme.primary,
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;

  const _InfoRow({
    required this.icon,
    required this.label,
    required this.value,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        children: [
          Icon(
            icon,
            size: 20,
            color: colorScheme.primary,
          ),
          const SizedBox(width: 12),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
              Text(
                value,
                style: textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _StatCard extends StatelessWidget {
  final String title;
  final String value;
  final IconData icon;
  final String? subtitle;

  const _StatCard({
    required this.title,
    required this.value,
    required this.icon,
    this.subtitle,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                icon,
                size: 20,
                color: colorScheme.primary,
              ),
              const SizedBox(width: 8),
              Text(
                title,
                style: textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            value,
            style: textTheme.titleLarge?.copyWith(
              fontWeight: FontWeight.w700,
              color: colorScheme.onSurface,
            ),
          ),
          if (subtitle != null) ...[
            const SizedBox(height: 4),
            Text(
              subtitle!,
              style: textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
