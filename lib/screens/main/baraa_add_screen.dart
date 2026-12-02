import 'dart:io';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../../models/auth_model.dart';
import '../../models/category_model.dart';
import '../../models/inventory_model.dart';
import '../../models/locale_model.dart';
import '../../services/category_service.dart';
import '../../services/product_service.dart';
import '../../theme/app_theme.dart';
import '../../utils/mnt_amount_formatter.dart';
import '../../widgets/barcode_scan_sheet.dart';
import '../../widgets/category_picker_section.dart';
import '../../utils/app_snackbar.dart';
import '../../utils/form_scroll.dart';
import '../../widgets/measure_unit_field.dart';

/// One row of web `Form.List` / `aguulakh.buuniiUneJagsaalt` (`buuniiToo`, `buuniiUne`).
class _BuuniiTierCtrls {
  _BuuniiTierCtrls({String too = '', String une = ''})
      : too = TextEditingController(text: too),
        une = TextEditingController(text: une);

  final TextEditingController too;
  final TextEditingController une;

  void dispose() {
    too.dispose();
    une.dispose();
  }
}

class BaraaAddScreen extends StatefulWidget {
  const BaraaAddScreen({super.key});

  @override
  State<BaraaAddScreen> createState() => _BaraaAddScreenState();
}

class _BaraaAddScreenState extends State<BaraaAddScreen> {
  static final _productApi = ProductService();
  static final _categoryApi = CategoryService();
  bool _saving = false;
  final _formKey = GlobalKey<FormState>();

  File? _selectedImage;
  bool _checkingBbns = false;
  String? _bbnsFoundName;

  List<Category> _categoryList = [];
  bool _loadingCategories = false;
  Category? _selectedCategory;
  String? _selectedSubcategory;

  late final TextEditingController _ner;
  late final TextEditingController _bogino;
  late final TextEditingController _code;
  late final TextEditingController _barCode;
  late final TextEditingController _khemjikh;
  late final TextEditingController _angilal;
  late final TextEditingController _niitUne;
  late final TextEditingController _urtugUne;
  late final TextEditingController _uldegdel;
  late final TextEditingController _negKhairtsag;

  bool _idevkhteiEsekh = true;
  bool _noatBodohEsekh = true;
  bool _nhatBodohEsekh = false;
  bool _shirkheglekhEsekh = false;
  bool _buuniiUneEsekh = false;
  final List<_BuuniiTierCtrls> _buuniiTiers = [];

  @override
  void initState() {
    super.initState();
    _ner = TextEditingController();
    _bogino = TextEditingController();
    _code = TextEditingController();
    _barCode = TextEditingController();
    _khemjikh = TextEditingController();
    _angilal = TextEditingController();
    _niitUne = TextEditingController();
    _urtugUne = TextEditingController();
    _uldegdel = TextEditingController();
    _negKhairtsag = TextEditingController();
  }

  bool _categoriesLoaded = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_categoriesLoaded) {
      _categoriesLoaded = true;
      _loadCategories();
    }
  }

  Future<void> _loadCategories() async {
    final authModel = Provider.of<AuthModel>(context, listen: false);
    final baiguullagiinId = authModel.posSession?.baiguullagiinId ?? '';
    if (baiguullagiinId.isEmpty) return;

    setState(() => _loadingCategories = true);
    final res =
        await _categoryApi.getCategories(baiguullagiinId: baiguullagiinId);
    if (!mounted) return;
    setState(() {
      _loadingCategories = false;
      if (res.success) {
        _categoryList = res.categories;
      }
    });
  }

  void _disposeBuuniiTiers() {
    for (final c in _buuniiTiers) {
      c.dispose();
    }
    _buuniiTiers.clear();
  }

  void _addBuuniiTier() {
    setState(() => _buuniiTiers.add(_BuuniiTierCtrls()));
  }

  void _removeBuuniiTier(int index) {
    if (index < 0 || index >= _buuniiTiers.length) return;
    setState(() {
      _buuniiTiers[index].dispose();
      _buuniiTiers.removeAt(index);
    });
  }

  @override
  void dispose() {
    _ner.dispose();
    _bogino.dispose();
    _code.dispose();
    _barCode.dispose();
    _khemjikh.dispose();
    _angilal.dispose();
    _niitUne.dispose();
    _urtugUne.dispose();
    _uldegdel.dispose();
    _negKhairtsag.dispose();
    _disposeBuuniiTiers();
    super.dispose();
  }

  double _parseDoubleLoose(String s) {
    final t = s.replaceAll(RegExp(r'[,\s]'), '');
    if (t.isEmpty) return 0;
    return double.tryParse(t) ?? 0;
  }

  int _parseIntLoose(String s) {
    final t = s.replaceAll(RegExp(r'[,\s]'), '');
    if (t.isEmpty) return 0;
    return int.tryParse(t) ?? 0;
  }

  List<Map<String, dynamic>> _collectBuuniiTiersPayload() {
    final out = <Map<String, dynamic>>[];
    for (final c in _buuniiTiers) {
      final t = _parseIntLoose(c.too.text);
      final u = _parseDoubleLoose(c.une.text);
      if (t > 0 && u > 0) {
        out.add({'buuniiToo': t, 'buuniiUne': u});
      }
    }
    return out;
  }

  /// Same rules as web `baraaBurtgekh.js` `validateForm` (tier qty ascending, price descending vs retail).
  bool _validateBuuniiTiers(
    double retail,
    List<Map<String, dynamic>> tiers,
    AppLocalizations l10n,
  ) {
    if (tiers.isEmpty) {
      showAppSnackBar(context, l10n.tr('baraa_buunii_empty'));
      return false;
    }
    for (var i = 0; i < tiers.length; i++) {
      final t = tiers[i]['buuniiToo'] as int;
      final u = (tiers[i]['buuniiUne'] as num).toDouble();
      if (retail <= u) {
        showAppSnackBar(context, l10n.tr('baraa_buunii_retail_gt'));
        return false;
      }
      if (i > 0) {
        final pt = tiers[i - 1]['buuniiToo'] as int;
        final pu = (tiers[i - 1]['buuniiUne'] as num).toDouble();
        if (pt >= t) {
          showAppSnackBar(context, l10n.tr('baraa_buunii_too_ascend'));
          return false;
        }
        if (pu <= u) {
          showAppSnackBar(context, l10n.tr('baraa_buunii_une_descend'));
          return false;
        }
      }
    }
    return true;
  }

  Future<void> _lookupBbnsBarcode(String barcode) async {
    final trimmed = barcode.trim();
    if (trimmed.length < 5) return;
    setState(() {
      _checkingBbns = true;
      _bbnsFoundName = null;
    });
    final res = await _productApi.searchBbnsBarcode(trimmed);
    if (!mounted) return;
    setState(() {
      _checkingBbns = false;
      if (res.found && res.ner != null && res.ner!.isNotEmpty) {
        _bbnsFoundName = res.ner;
        if (_ner.text.trim().isEmpty) {
          _ner.text = res.ner!;
        }
      }
    });
  }

  Future<void> _pickImage(ImageSource source) async {
    try {
      final picker = ImagePicker();
      final picked = await picker.pickImage(
        source: source,
        maxWidth: 1200,
        maxHeight: 1200,
        imageQuality: 85,
      );
      if (picked != null) {
        setState(() {
          _selectedImage = File(picked.path);
        });
      }
    } catch (e) {
      debugPrint('Image pick error: $e');
    }
  }

  Future<void> _onSave() async {
    // Dismiss the keyboard up front — otherwise the first tap on this button
    // while a field is still focused can just close the keyboard instead of
    // triggering the save, requiring a second tap.
    FocusScope.of(context).unfocus();
    if (!validateAndScrollToError(_formKey)) return;
    final session = context.read<AuthModel>().posSession;
    if (session == null) return;
    final baigId = session.baiguullagiinId;
    final salbId = session.salbariinId;

    final l10n = AppLocalizations.of(context);
    final niit = _parseDoubleLoose(_niitUne.text);
    final urtug = _parseDoubleLoose(_urtugUne.text);
    final ul = _parseIntLoose(_uldegdel.text);
    final negK = _parseIntLoose(_negKhairtsag.text);

    if (_shirkheglekhEsekh && negK < 1) {
      showAppSnackBar(context, l10n.tr('baraa_pcs_per_box_required'));
      return;
    }

    var buuniiPayload = <Map<String, dynamic>>[];
    if (_buuniiUneEsekh) {
      buuniiPayload = _collectBuuniiTiersPayload();
      if (!_validateBuuniiTiers(niit, buuniiPayload, l10n)) return;
    }

    setState(() => _saving = true);

    String? zurgiinId;
    if (_selectedImage != null) {
      zurgiinId = await _productApi.uploadProductImage(_selectedImage!);
      if (!mounted) return;
      if (zurgiinId == null || zurgiinId.isEmpty) {
        setState(() => _saving = false);
        showAppSnackBar(
          context,
          'Зураг хуулахад алдаа гарлаа',
          variant: AppSnackVariant.error,
        );
        return;
      }
    }

    final body = <String, dynamic>{
      'baiguullagiinId': baigId,
      'salbariinId': salbId,
      'ajiltan': session.ajiltanPayload,
      'ner': _ner.text.trim(),
      'boginoNer': _bogino.text.trim().isEmpty ? null : _bogino.text.trim(),
      'code': _code.text.trim().isEmpty ? null : _code.text.trim(),
      'barCode': _barCode.text.trim().isEmpty ? null : _barCode.text.trim(),
      'khemjikhNegj':
          _khemjikh.text.trim().isEmpty ? null : _khemjikh.text.trim(),
      'angilal': _angilal.text.trim().isEmpty ? null : _angilal.text.trim(),
      'zurgiinId': zurgiinId,
      'niitUne': niit,
      'urtugUne': urtug,
      'uldegdel': ul,
      'idevkhteiEsekh': _idevkhteiEsekh,
      'noatBodohEsekh': _noatBodohEsekh,
      'nhatBodohEsekh': _nhatBodohEsekh,
      'shirkheglekhEsekh': _shirkheglekhEsekh,
      'buuniiUneEsekh': _buuniiUneEsekh,
      'buuniiUneJagsaalt': buuniiPayload,
    };
    if (negK > 0) {
      body['negKhairtsaganDahiShirhegiinToo'] = negK;
    } else {
      body['negKhairtsaganDahiShirhegiinToo'] = null;
    }
    body.removeWhere((k, v) => v == null);

    final r = await _productApi.createAguulakh(fields: body);
    if (!mounted) return;
    setState(() => _saving = false);

    if (!r.success) {
      showAppSnackBar(context, r.error ?? l10n.tr('staff_admin_save_failed'), variant: AppSnackVariant.error);
      return;
    }

    await context.read<InventoryModel>().refreshInventory(force: true);
    if (!mounted) return;
    Navigator.pop(context);

    showAppSnackBar(context, l10n.tr('baraa_saved'), variant: AppSnackVariant.success);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colorScheme = Theme.of(context).colorScheme;

    return Scaffold(
      backgroundColor: colorScheme.surface,
      appBar: AppBar(
        title: const Text('Шинэ бүтээгдэхүүн'),
        backgroundColor: colorScheme.surface,
      ),
      bottomNavigationBar: SafeArea(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: BoxDecoration(
            color: colorScheme.surface,
            border: Border(
              top: BorderSide(
                color: colorScheme.outlineVariant.withValues(alpha: 0.5),
              ),
            ),
          ),
          child: Row(
            children: [
              Expanded(
                child: FilledButton.tonal(
                  onPressed: _saving ? null : () => Navigator.of(context).pop(),
                  style: FilledButton.styleFrom(
                    backgroundColor: colorScheme.surfaceContainerHighest,
                    foregroundColor: colorScheme.onSurfaceVariant,
                    minimumSize: const Size.fromHeight(50),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  child: const Text(
                    'Болих',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton(
                  onPressed: _saving ? null : _onSave,
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(50),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  child: _saving
                      ? const SizedBox(
                          width: 22,
                          height: 22,
                          child: CircularProgressIndicator(
                            strokeWidth: 2.5,
                            color: Colors.white,
                          ),
                        )
                      : const Text(
                          'Хадгалах',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                ),
              ),
            ],
          ),
        ),
      ),
      body: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => FocusScope.of(context).unfocus(),
        child: SingleChildScrollView(
          // Гар нээлттэй үед доод талын "Хадгалах" товч халхлагдаж байсан —
          // жагсаалтыг доош чирэхэд гар хаагдана.
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: EdgeInsets.fromLTRB(
            20,
            16,
            20,
            32 + MediaQuery.of(context).viewInsets.bottom * 0.15,
          ),
          child: _EditForm(
            l10n: l10n,
            formKey: _formKey,
            selectedImage: _selectedImage,
            checkingBbns: _checkingBbns,
            bbnsFoundName: _bbnsFoundName,
            categoryList: _categoryList,
            loadingCategories: _loadingCategories,
            selectedCategory: _selectedCategory,
            selectedSubcategory: _selectedSubcategory,
            onPickImage: _pickImage,
            onRemoveImage: () => setState(() => _selectedImage = null),
            onLookupBbns: _lookupBbnsBarcode,
            onApplyBbnsName: () {
              if (_bbnsFoundName != null && _bbnsFoundName!.isNotEmpty) {
                _ner.text = _bbnsFoundName!;
              }
            },
            onSelectCategory: (cat) {
              setState(() {
                _selectedCategory = cat;
                _selectedSubcategory = null;
                if (cat != null) {
                  _angilal.text = cat.angilal;
                }
              });
            },
            onSelectSubcategory: (sub) {
              setState(() {
                _selectedSubcategory = sub;
                if (sub != null && sub.isNotEmpty) {
                  _bogino.text = sub;
                }
              });
            },
            ner: _ner,
            bogino: _bogino,
            code: _code,
            barCode: _barCode,
            khemjikh: _khemjikh,
            angilal: _angilal,
            niitUne: _niitUne,
            urtugUne: _urtugUne,
            uldegdel: _uldegdel,
            negKhairtsag: _negKhairtsag,
            buuniiTiers: _buuniiTiers,
            idevkhtei: _idevkhteiEsekh,
            noat: _noatBodohEsekh,
            nhat: _nhatBodohEsekh,
            shirkheg: _shirkheglekhEsekh,
            buunii: _buuniiUneEsekh,
            onIdevkhtei: (v) => setState(() => _idevkhteiEsekh = v),
            onNoat: (v) => setState(() => _noatBodohEsekh = v),
            onNhat: (v) => setState(() => _nhatBodohEsekh = v),
            onShirkheg: (v) => setState(() {
              _shirkheglekhEsekh = v;
              if (!v) {
                _negKhairtsag.clear();
              }
            }),
            onBuunii: (v) => setState(() {
              _buuniiUneEsekh = v;
              if (!v) {
                _disposeBuuniiTiers();
              } else if (_buuniiTiers.isEmpty) {
                _buuniiTiers.add(_BuuniiTierCtrls());
              }
            }),
            onAddBuuniiTier: _addBuuniiTier,
            onRemoveBuuniiTier: _removeBuuniiTier,
          ),
        ),
      ),
    );
  }
}

class _EditForm extends StatelessWidget {
  const _EditForm({
    required this.l10n,
    required this.formKey,
    required this.selectedImage,
    required this.checkingBbns,
    required this.bbnsFoundName,
    required this.categoryList,
    required this.loadingCategories,
    required this.selectedCategory,
    required this.selectedSubcategory,
    required this.onPickImage,
    required this.onRemoveImage,
    required this.onLookupBbns,
    required this.onApplyBbnsName,
    required this.onSelectCategory,
    required this.onSelectSubcategory,
    required this.ner,
    required this.bogino,
    required this.code,
    required this.barCode,
    required this.khemjikh,
    required this.angilal,
    required this.niitUne,
    required this.urtugUne,
    required this.uldegdel,
    required this.negKhairtsag,
    required this.buuniiTiers,
    required this.idevkhtei,
    required this.noat,
    required this.nhat,
    required this.shirkheg,
    required this.buunii,
    required this.onIdevkhtei,
    required this.onNoat,
    required this.onNhat,
    required this.onShirkheg,
    required this.onBuunii,
    required this.onAddBuuniiTier,
    required this.onRemoveBuuniiTier,
  });

  final AppLocalizations l10n;
  final GlobalKey<FormState> formKey;
  final File? selectedImage;
  final bool checkingBbns;
  final String? bbnsFoundName;
  final List<Category> categoryList;
  final bool loadingCategories;
  final Category? selectedCategory;
  final String? selectedSubcategory;
  final Function(ImageSource) onPickImage;
  final VoidCallback onRemoveImage;
  final Function(String) onLookupBbns;
  final VoidCallback onApplyBbnsName;
  final Function(Category?) onSelectCategory;
  final Function(String?) onSelectSubcategory;
  final TextEditingController ner;
  final TextEditingController bogino;
  final TextEditingController code;
  final TextEditingController barCode;
  final TextEditingController khemjikh;
  final TextEditingController angilal;
  final TextEditingController niitUne;
  final TextEditingController urtugUne;
  final TextEditingController uldegdel;
  final TextEditingController negKhairtsag;
  final List<_BuuniiTierCtrls> buuniiTiers;
  final bool idevkhtei;
  final bool noat;
  final bool nhat;
  final bool shirkheg;
  final bool buunii;
  final ValueChanged<bool> onIdevkhtei;
  final ValueChanged<bool> onNoat;
  final ValueChanged<bool> onNhat;
  final ValueChanged<bool> onShirkheg;
  final ValueChanged<bool> onBuunii;
  final VoidCallback onAddBuuniiTier;
  final void Function(int index) onRemoveBuuniiTier;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return Form(
      key: formKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            l10n.tr('baraa_edit'),
            style: tt.titleMedium?.copyWith(
              fontWeight: FontWeight.w800,
              color: colorScheme.primary,
            ),
          ),
          const SizedBox(height: 12),

          // --- Redesigned Premium Image Picker Card ---
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color:
                  colorScheme.surfaceContainerHighest.withValues(alpha: 0.35),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: colorScheme.outlineVariant.withValues(alpha: 0.5),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.image_outlined,
                        size: 18, color: colorScheme.primary),
                    const SizedBox(width: 8),
                    Text(
                      'Барааны зураг',
                      style: tt.labelLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: colorScheme.onSurface,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                if (selectedImage != null)
                  Stack(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: Image.file(
                          selectedImage!,
                          width: double.infinity,
                          height: 170,
                          fit: BoxFit.cover,
                        ),
                      ),
                      Positioned(
                        top: 8,
                        right: 8,
                        child: Row(
                          children: [
                            CircleAvatar(
                              backgroundColor:
                                  Colors.black.withValues(alpha: 0.7),
                              radius: 16,
                              child: IconButton(
                                padding: EdgeInsets.zero,
                                icon: const Icon(Icons.camera_alt,
                                    size: 16, color: Colors.white),
                                tooltip: 'Зураг солих',
                                onPressed: () =>
                                    onPickImage(ImageSource.camera),
                              ),
                            ),
                            const SizedBox(width: 6),
                            CircleAvatar(
                              backgroundColor:
                                  Colors.black.withValues(alpha: 0.7),
                              radius: 16,
                              child: IconButton(
                                padding: EdgeInsets.zero,
                                icon: const Icon(Icons.delete,
                                    size: 16, color: Colors.redAccent),
                                tooltip: 'Зураг устгах',
                                onPressed: onRemoveImage,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  )
                else
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                        vertical: 18, horizontal: 12),
                    decoration: BoxDecoration(
                      color: colorScheme.surface,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color:
                            colorScheme.outlineVariant.withValues(alpha: 0.4),
                      ),
                    ),
                    child: Column(
                      children: [
                        Icon(Icons.add_a_photo_outlined,
                            size: 36, color: colorScheme.primary),
                        const SizedBox(height: 6),
                        Text(
                          'Зураг сонгох эсвэл камераар авах',
                          style: tt.bodySmall?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        const SizedBox(height: 12),
                        Wrap(
                          spacing: 10,
                          runSpacing: 8,
                          alignment: WrapAlignment.center,
                          children: [
                            ElevatedButton.icon(
                              onPressed: () => onPickImage(ImageSource.camera),
                              icon: const Icon(Icons.camera_alt_outlined,
                                  size: 16),
                              label: const Text('Камераар'),
                              style: ElevatedButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(20),
                                ),
                              ),
                            ),
                            OutlinedButton.icon(
                              onPressed: () => onPickImage(ImageSource.gallery),
                              icon: const Icon(Icons.photo_library_outlined,
                                  size: 16),
                              label: const Text('Цомгоос'),
                              style: OutlinedButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(20),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 14),

          TextFormField(
            onTapOutside: (_) => FocusScope.of(context).unfocus(),
            controller: ner,
            decoration: InputDecoration(
              labelText: l10n.tr('baraa_name'),
              border: const OutlineInputBorder(),
            ),
            validator: (v) {
              if (v == null || v.trim().isEmpty) {
                return l10n.tr('baraa_name_required');
              }
              return null;
            },
          ),
          const SizedBox(height: 10),
          TextFormField(
            onTapOutside: (_) => FocusScope.of(context).unfocus(),
            controller: bogino,
            decoration: InputDecoration(
              labelText: l10n.tr('baraa_bogino'),
              border: const OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 10),
          TextFormField(
            onTapOutside: (_) => FocusScope.of(context).unfocus(),
            controller: code,
            // Тоон гар автоматаар нээгдэнэ. `digitsOnly` формат ЗОРИУДААР
            // нэмэхгүй — зарим байгууллагын код/баркод үсэг агуулдаг бөгөөд
            // скайнераас/хуулж тавихад тэдгээр нь хэвээр орох ёстой.
            keyboardType: TextInputType.number,
            decoration: InputDecoration(
              labelText: l10n.tr('baraa_code'),
              border: const OutlineInputBorder(),
            ),
            // /baraaBurtgeye backend талд заавал шаарддаг тул энд бас
            // шалгана — эс тэгвээс сервер талд алдаа буцна.
            validator: (v) {
              if (v == null || v.trim().isEmpty) {
                return l10n.tr('baraa_name_required');
              }
              return null;
            },
          ),
          const SizedBox(height: 10),

          // --- Barcode Section with Scanner Button & BBNS lookup ---
          TextFormField(
            onTapOutside: (_) => FocusScope.of(context).unfocus(),
            controller: barCode,
            // Тоон гар автоматаар нээгдэнэ. `digitsOnly` формат ЗОРИУДААР
            // нэмэхгүй — зарим байгууллагын код/баркод үсэг агуулдаг бөгөөд
            // скайнераас/хуулж тавихад тэдгээр нь хэвээр орох ёстой.
            keyboardType: TextInputType.number,
            onChanged: (v) {
              if (v.trim().length >= 8) {
                onLookupBbns(v.trim());
              }
            },
            decoration: InputDecoration(
              labelText: l10n.tr('baraa_barcode'),
              border: const OutlineInputBorder(),
              suffixIcon: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (checkingBbns)
                    const Padding(
                      padding: EdgeInsets.all(12.0),
                      child: SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    ),
                  IconButton(
                    icon: const Icon(Icons.qr_code_scanner,
                        color: AppColors.primary),
                    tooltip: 'Баркод уншуулах',
                    onPressed: () async {
                      final scanned = await showBarcodeScanSheet(context);
                      if (scanned != null && scanned.trim().isNotEmpty) {
                        barCode.text = scanned.trim();
                        onLookupBbns(scanned.trim());
                      }
                    },
                  ),
                ],
              ),
            ),
          ),
          if (bbnsFoundName != null && bbnsFoundName!.isNotEmpty) ...[
            const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: Colors.green.shade50,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: Colors.green.shade200),
              ),
              child: Row(
                children: [
                  const Icon(Icons.check_circle_outline,
                      size: 16, color: Colors.green),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'ББНС: $bbnsFoundName',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: Colors.green,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: onApplyBbnsName,
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    child: const Text(
                      'Нэр авах',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: Colors.green,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 12),
          CategoryPickerSection(
            categoryList: categoryList,
            loadingCategories: loadingCategories,
            selectedCategory: selectedCategory,
            selectedSubcategory: selectedSubcategory,
            angilal: angilal,
            bogino: bogino,
            onSelectCategory: onSelectCategory,
            onSelectSubcategory: onSelectSubcategory,
          ),
          const SizedBox(height: 10),
          // Хайж сонгох + гараас бичих. Нэгжийн бичиглэл зөрвөл
          // хайрцаг/жингийн логик буруу ажилладаг тул сонголтоор жигдрүүлнэ.
          MeasureUnitField(
            controller: khemjikh,
            label: l10n.tr('baraa_khemjikh'),
            // Тухайн байгууллагад аль хэдийн хэрэглэгдсэн нэгжүүд ч
            // жагсаалтад орно.
            existingUnits: context
                .read<InventoryModel>()
                .inventory
                .map((e) => e.product.khemjikhNegj ?? '')
                .where((u) => u.trim().isNotEmpty),
          ),
          const SizedBox(height: 10),
          TextFormField(
            onTapOutside: (_) => FocusScope.of(context).unfocus(),
            controller: niitUne,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [MntThousandsInputFormatter()],
            decoration: InputDecoration(
              labelText: l10n.tr('baraa_sell_price'),
              border: const OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 10),
          TextFormField(
            onTapOutside: (_) => FocusScope.of(context).unfocus(),
            controller: urtugUne,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [MntThousandsInputFormatter()],
            decoration: InputDecoration(
              labelText: l10n.tr('baraa_urtug'),
              border: const OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 10),
          TextFormField(
            onTapOutside: (_) => FocusScope.of(context).unfocus(),
            controller: uldegdel,
            keyboardType: TextInputType.number,
            decoration: InputDecoration(
              labelText: l10n.tr('baraa_uldegdel'),
              border: const OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 8),
          SwitchListTile(
            value: noat,
            onChanged: onNoat,
            title: Text(l10n.tr('baraa_flag_noat')),
            contentPadding: EdgeInsets.zero,
          ),
          SwitchListTile(
            value: idevkhtei,
            onChanged: onIdevkhtei,
            title: Text(l10n.tr('baraa_flag_idevkhtei')),
            contentPadding: EdgeInsets.zero,
          ),
          SwitchListTile(
            value: shirkheg,
            onChanged: onShirkheg,
            title: Text(l10n.tr('baraa_flag_shirkheg')),
            contentPadding: EdgeInsets.zero,
          ),
          if (shirkheg) ...[
            const SizedBox(height: 4),
            TextFormField(
              onTapOutside: (_) => FocusScope.of(context).unfocus(),
              controller: negKhairtsag,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                labelText: l10n.tr('baraa_pcs_per_box'),
                border: const OutlineInputBorder(),
              ),
              validator: (v) {
                if (!shirkheg) return null;
                final n = int.tryParse(
                  (v ?? '').replaceAll(RegExp(r'[,\s]'), ''),
                );
                if (n == null || n < 1) {
                  return l10n.tr('baraa_pcs_per_box_required');
                }
                return null;
              },
            ),
          ],
          SwitchListTile(
            value: nhat,
            onChanged: onNhat,
            title: Text(l10n.tr('baraa_flag_nhat')),
            contentPadding: EdgeInsets.zero,
          ),
          SwitchListTile(
            value: buunii,
            onChanged: onBuunii,
            title: Text(l10n.tr('baraa_flag_buunii')),
            contentPadding: EdgeInsets.zero,
          ),
          if (buunii) ...[
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: FilledButton.tonalIcon(
                onPressed: onAddBuuniiTier,
                icon: const Icon(Icons.add_rounded, size: 20),
                label: Text(l10n.tr('baraa_buunii_add_tier')),
              ),
            ),
            const SizedBox(height: 8),
            ...List<Widget>.generate(buuniiTiers.length, (i) {
              final c = buuniiTiers[i];
              return Padding(
                key: ObjectKey(c),
                padding: const EdgeInsets.only(bottom: 10),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: TextFormField(
                        onTapOutside: (_) => FocusScope.of(context).unfocus(),
                        controller: c.too,
                        keyboardType: TextInputType.number,
                        decoration: InputDecoration(
                          labelText: l10n.tr('baraa_buunii_qty'),
                          border: const OutlineInputBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextFormField(
                        onTapOutside: (_) => FocusScope.of(context).unfocus(),
                        controller: c.une,
                        keyboardType: const TextInputType.numberWithOptions(
                            decimal: true),
                        inputFormatters: [MntThousandsInputFormatter()],
                        decoration: InputDecoration(
                          labelText: l10n.tr('baraa_buunii_price'),
                          border: const OutlineInputBorder(),
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip:
                          MaterialLocalizations.of(context).deleteButtonTooltip,
                      onPressed: () => onRemoveBuuniiTier(i),
                      icon: Icon(
                        Icons.delete_outline_rounded,
                        color: colorScheme.error,
                      ),
                    ),
                  ],
                ),
              );
            }),
          ],
        ],
      ),
    );
  }
}
