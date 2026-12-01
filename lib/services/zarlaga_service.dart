import '../models/cart_model.dart';
import 'api_service.dart';

/// Нэг барааны зарлагын мөр (тоо / өртөг / зарах үнэ).
class ZarlagaMur {
  ZarlagaMur({
    required this.product,
    required this.too,
    required this.urtugUne,
    required this.zarakhUne,
    this.useKhudaldakhUne = false,
  });

  final Product product;
  double too;
  double urtugUne;
  double zarakhUne;
  bool useKhudaldakhUne;

  double get unitPrice => useKhudaldakhUne ? zarakhUne : urtugUne;

  double get dun => too * unitPrice;

  /// posBack `/baraaniiGuilgeeKhiie` → `baraanuud[]` (вэбийн `zarlaga/index.js`-тэй ижил).
  Map<String, dynamic> toJson(String salbariinId) => {
        if (product.id.isNotEmpty) '_id': product.id,
        'barCode': product.barCode ?? '',
        'code': product.code ?? product.sku ?? '',
        'ner': product.name,
        'ognooniiMedeelelBurtgekhEsekh': product.ognooniiMedeelelBurtgekhEsekh,
        'shirkheglekhEsekh': product.shirkheglekhEsekh,
        'tsuvraliinDugaartaiEsekh': false,
        'too': too,
        'urtugUne': urtugUne,
        'zarakhUne': zarakhUne,
        'niitUne': double.parse(dun.toStringAsFixed(2)),
        'salbariinId': salbariinId,
        'zarlagdsanSalbariinId': salbariinId,
      };
}

class ZarlagaResult {
  const ZarlagaResult._(this.success, this.error);
  factory ZarlagaResult.ok() => const ZarlagaResult._(true, null);
  factory ZarlagaResult.fail(String e) => ZarlagaResult._(false, e);
  final bool success;
  final String? error;
}

/// Барааны зарлага — вэб `POST /baraaniiGuilgeeKhiie`.
/// Акт (`act`) эсвэл Бусад зарлага (`busadZarlaga`) төрлөөр агуулахын үлдэгдэл хасна.
class ZarlagaService {
  ZarlagaService({ApiService? api}) : _api = api ?? posApiService;

  final ApiService _api;

  Future<ZarlagaResult> baraaniiGuilgeeKhiie({
    required String baiguullagiinId,
    required String salbariinId,
    required Map<String, dynamic> ajiltan,
    required String turul, // 'act' | 'busadZarlaga'
    required DateTime ognoo,
    required List<ZarlagaMur> muruud,
    String? khariltsagchiinId,
    String? khariltsagchiinNer,
    String? tailbar,
  }) async {
    final niitDun = muruud.fold<double>(0, (a, m) => a + m.dun);
    final body = <String, dynamic>{
      'ajiltan': {'id': ajiltan['id'], 'ner': ajiltan['ner']},
      'baiguullagiinId': baiguullagiinId,
      'salbariinId': salbariinId,
      if (khariltsagchiinId != null && khariltsagchiinId.isNotEmpty)
        'khariltsagchiinId': khariltsagchiinId,
      if (khariltsagchiinNer != null && khariltsagchiinNer.isNotEmpty)
        'khariltsagchiinNer': khariltsagchiinNer,
      'niitDun': double.parse(niitDun.toStringAsFixed(2)),
      'turul': turul,
      if (tailbar != null && tailbar.trim().isNotEmpty)
        'tailbar': tailbar.trim(),
      'ognoo': ognoo.toIso8601String(),
      'baraanuud': muruud.map((m) => m.toJson(salbariinId)).toList(),
    };

    try {
      final response = await _api.post<dynamic>(
        '/baraaniiGuilgeeKhiie',
        body: body,
        parser: (d) => d,
      );
      if (response.success &&
          response.data?.toString().contains('Amjilttai') == true) {
        return ZarlagaResult.ok();
      }
      return ZarlagaResult.fail(
        response.message ??
            response.data?.toString() ??
            'Зарлага бүртгэхэд алдаа гарлаа',
      );
    } catch (e) {
      return ZarlagaResult.fail(e.toString());
    }
  }
}
