// 估價引擎:DeepSeek 讀裝備 → 比對集市詞綴 → 查詞綴階級 → AI 標出有價值的屬性
// → 按優先級搜官方集市 → AI 下結論。不依賴 Flutter,可以單獨用 dart 跑。
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'knowledge.dart';

const tradeApi = 'https://www.pathofexile.com/api/trade2';
const userAgent = 'poe2-price-tool/0.2 (personal use)';
const defaultModel = 'deepseek-flash';
const defaultLeague = 'Conquerors of Wraeclast';

const categories = [
  'weapon.claw', 'weapon.dagger', 'weapon.onesword', 'weapon.oneaxe', 'weapon.onemace', 'weapon.spear',
  'weapon.flail', 'weapon.twosword', 'weapon.twoaxe', 'weapon.twomace', 'weapon.warstaff', 'weapon.talisman',
  'weapon.bow', 'weapon.crossbow', 'weapon.wand', 'weapon.sceptre', 'weapon.staff',
  'armour.helmet', 'armour.chest', 'armour.gloves', 'armour.boots', 'armour.quiver', 'armour.shield',
  'armour.focus', 'armour.buckler', 'accessory.amulet', 'accessory.belt', 'accessory.ring',
  'jewel', 'flask.life', 'flask.mana', 'flask.charm',
];
const equipKeys = ['dps', 'pdps', 'edps', 'ar', 'ev', 'es', 'spirit'];
const kindGroups = {
  'explicit': ['explicit'], 'implicit': ['implicit'], 'rune': ['rune'], 'enchant': ['enchant'],
  'desecrated': ['desecrated', 'explicit'], 'fractured': ['fractured', 'explicit'], 'crafted': ['crafted', 'explicit'],
};
const _armourSub = ['str', 'dex', 'int', 'str_dex', 'str_int', 'dex_int'];
/// poe2db 上每個裝備類別的總覽頁:用來把中文底材名對成英文
const classPages = <String, String>{
  'accessory.amulet': 'Amulets', 'accessory.ring': 'Rings', 'accessory.belt': 'Belts',
  'armour.chest': 'Body_Armours', 'armour.helmet': 'Helmets', 'armour.gloves': 'Gloves', 'armour.boots': 'Boots',
  'armour.shield': 'Shields', 'armour.buckler': 'Bucklers', 'armour.focus': 'Foci', 'armour.quiver': 'Quivers',
  'weapon.crossbow': 'Crossbows', 'weapon.bow': 'Bows', 'weapon.wand': 'Wands', 'weapon.staff': 'Staves',
  'weapon.warstaff': 'Quarterstaves', 'weapon.sceptre': 'Sceptres', 'weapon.spear': 'Spears',
  'weapon.onemace': 'One_Hand_Maces', 'weapon.twomace': 'Two_Hand_Maces', 'weapon.onesword': 'One_Hand_Swords',
  'weapon.twosword': 'Two_Hand_Swords', 'weapon.oneaxe': 'One_Hand_Axes', 'weapon.twoaxe': 'Two_Hand_Axes',
  'weapon.dagger': 'Daggers', 'weapon.claw': 'Claws', 'weapon.flail': 'Flails', 'weapon.talisman': 'Talismans',
};
final tierPages = <String, List<String>>{
  'accessory.amulet': ['Amulets'], 'accessory.ring': ['Rings'], 'accessory.belt': ['Belts'],
  'armour.chest': [for (final x in _armourSub) 'Body_Armours_$x'],
  'armour.helmet': [for (final x in _armourSub) 'Helmets_$x'],
  'armour.gloves': [for (final x in _armourSub) 'Gloves_$x'],
  'armour.boots': [for (final x in _armourSub) 'Boots_$x'],
  'armour.shield': ['Shields_str', 'Shields_str_dex', 'Shields_str_int'], 'armour.buckler': ['Bucklers'],
  'armour.focus': ['Foci'], 'armour.quiver': ['Quivers'],
  'weapon.crossbow': ['Crossbows'], 'weapon.bow': ['Bows'], 'weapon.wand': ['Wands'], 'weapon.staff': ['Staves'],
  'weapon.warstaff': ['Quarterstaves'], 'weapon.sceptre': ['Sceptres'], 'weapon.spear': ['Spears'],
  'weapon.onemace': ['One_Hand_Maces'], 'weapon.twomace': ['Two_Hand_Maces'], 'weapon.onesword': ['One_Hand_Swords'],
  'weapon.twosword': ['Two_Hand_Swords'], 'weapon.oneaxe': ['One_Hand_Axes'], 'weapon.twoaxe': ['Two_Hand_Axes'],
  'weapon.dagger': ['Daggers'], 'weapon.claw': ['Claws'], 'weapon.flail': ['Flails'], 'weapon.talisman': ['Talismans'],
};

/// 介面看得懂的錯誤:code 對應白話訊息,detail 是原始技術細節。
class AppError implements Exception {
  AppError(this.code, [this.detail = '']);
  final String code;
  final String detail;
  @override
  String toString() => 'AppError($code): $detail';
}

class Mod {
  Mod(this.raw, this.en, this.kind, this.tier);
  String raw, en, kind;
  int? tier, tierMax;
  double? value;
  int? block; // 在裝備浮窗裡屬於第幾個詞綴區塊(由上到下)
  List<List<double>> rolls = []; // 進階顯示裡每個數值的可能範圍,例如 84(65-84) → [65, 84]
  List<Map<String, dynamic>> candidates = [];
  String get text => raw.isNotEmpty ? raw : en;
}

class Stat {
  Stat({required this.mod, this.id, this.min, this.importance = 2, this.why = ''});
  int mod;
  String? id;
  num? min;
  int importance;
  String why;
  Stat copy() => Stat(mod: mod, id: id, min: min, importance: importance, why: why);
  Map<String, dynamic> toJson() => {'mod': mod, 'id': id, 'min': min, 'importance': importance, 'why': why};
}

/// 防具的護甲 / 閃避 / 能量護盾,算法和官方集市一致(用真實掛單對過,誤差 ±1):
/// 一律換算成 20% 品質,品質是乘算。底材決定有哪幾種防禦、基礎值多高。
class Defence {
  Defence(this.ar, this.ev, this.es, this.quality, this.raw);
  final int ar, ev, es, quality;
  final Map<String, int> raw; // 裝備上印的原始數值
  bool get normalized => quality < 20;
  Map<String, int> get values => {if (ar > 0) 'ar': ar, if (ev > 0) 'ev': ev, if (es > 0) 'es': es};

  static Defence? from(Map<String, dynamic> item) {
    final c = '${item['category']}';
    if (!c.startsWith('armour.') || c == 'armour.quiver') return null;
    final p = (item['props'] as Map?) ?? const {};
    final q = ((item['quality'] as num?) ?? 0).toInt().clamp(0, 100);
    final k = q < 20 ? 1.2 / (1 + q / 100) : 1.0;
    int v(String key) => ((p[key] as num?) ?? 0).round();
    final raw = {'ar': v('ar'), 'ev': v('ev'), 'es': v('es')};
    if (raw.values.every((x) => x <= 0)) return null;
    return Defence((raw['ar']! * k).round(), (raw['ev']! * k).round(), (raw['es']! * k).round(), q, raw);
  }
}

class Analysis {
  Analysis(this.item, this.mods, this.stats, this.summary, this.useName, this.equipment);
  Map<String, dynamic> item;
  List<Mod> mods;
  List<Stat> stats; // AI 認為有價值的屬性,已按優先級排好
  String summary;
  bool useName;
  Map<String, dynamic> equipment;
  WeaponDps? dps; // 武器才有
  Defence? defence; // 防具才有
}

class Listing {
  Listing(this.amount, this.currency, this.exalted, this.name, this.ilvl, {this.pdps, this.edps, this.dps});
  num? amount;
  String? currency;
  double? exalted;
  String name;
  int? ilvl;
  double? pdps, edps, dps; // 集市算好的 DPS(武器才有)
  int? ar, ev, es; // 集市算好的防禦值(防具才有)
}

/// 武器 DPS,算法和官方集市一致(用真實掛單逐件對過):
///   物理 DPS = (物理下限 + 上限) / 2 × 每秒攻擊次數,品質不到 20% 的先換算成 20%(品質是乘算);
///   元素 DPS = 火、冰、電各自平均值相加 × 每秒攻擊次數,不受品質影響;
///   總 DPS = 物理 + 元素(混沌傷害只算進總 DPS)。
class WeaponDps {
  WeaponDps(this.pdps, this.edps, this.dps, this.pdpsRaw, this.quality, this.aps);
  final double pdps, edps, dps, pdpsRaw, aps;
  final int quality;
  bool get normalized => quality < 20 && pdpsRaw > 0;

  static double _r(double v) => (v * 100).round() / 100;

  static WeaponDps? from(Map<String, dynamic> item) {
    final w = item['weapon'];
    if (w is! Map) return null;
    final aps = (w['aps'] as num?)?.toDouble();
    if (aps == null || aps <= 0) return null;
    List<double>? pair(dynamic v) => (v is List && v.length >= 2 && v[0] is num && v[1] is num) ? [(v[0] as num).toDouble(), (v[1] as num).toDouble()] : null;
    final q = ((item['quality'] as num?) ?? 0).toInt().clamp(0, 100);
    final ph = pair(w['phys']);
    var pdps = 0.0, raw = 0.0;
    if (ph != null) {
      raw = (ph[0] + ph[1]) / 2 * aps;
      final k = q < 20 ? 1.2 / (1 + q / 100) : 1.0; // 集市把品質補到 20% 再算
      pdps = ((ph[0] * k).round() + (ph[1] * k).round()) / 2 * aps;
    }
    var ele = 0.0, chaos = 0.0;
    for (final k in ['fire', 'cold', 'lightning']) {
      final e = pair(w[k]);
      if (e != null) ele += (e[0] + e[1]) / 2;
    }
    final c = pair(w['chaos']);
    if (c != null) chaos = (c[0] + c[1]) / 2;
    final edps = ele * aps;
    if (pdps == 0 && edps == 0 && chaos == 0) return null;
    return WeaponDps(_r(pdps), _r(edps), _r(pdps + edps + chaos * aps), _r(raw), q, aps);
  }
}

class Verdict {
  Verdict(this.listPrice, this.quickPrice, this.confidence, this.reason, this.warning);
  String listPrice, quickPrice, confidence, reason, warning;
}

class PriceResult {
  PriceResult(this.listings, this.total, this.tries, this.used, this.order, this.verdict, this.url, this.rates, this.rateLive);
  List<Listing> listings;
  int total, tries;
  Map<int, num?> used; // 屬性索引 → 實際用的下限
  List<int> order; // 這次搜尋的優先級
  Verdict? verdict;
  String url;
  Map<String, double> rates;
  bool rateLive;
  Map<String, num> eqUsed = {}; // 實際用的數值條件:pdps / edps / dps / ar / ev / es → 下限
  int? reqMax; // 需求等級上限(練級裝才有)
  String? base; // 搜尋時鎖定的底材(沒鎖就是 null)
  bool baseDropped = false; // 同底材找不到,退回同類別
  bool instant = false; // 掛單是不是都可直接購買(是的話價格就是真的)
}

final _num = RegExp(r'[-+]?\d+(?:\.\d+)?');
final _tag = RegExp(r'\[[^\]|]*\|([^\]]*)\]');
final _rollRange = RegExp(r'(-?\d+(?:\.\d+)?)\(\s*(-?\d+(?:\.\d+)?)\s*[-–—]\s*(-?\d+(?:\.\d+)?)\s*\)');
final _notAMod = RegExp(r'物品等級|物品等级|Item Level|^品質|^品质|^Quality|^需求|^Requires|^等級[:：]|^Level[:：]', caseSensitive: false); // 屬性欄、需求欄不是詞綴
final _insideDefence = RegExp(r'increased (Armour|Evasion|Energy Shield)|to Armour|to Evasion Rating|to maximum Energy Shield', caseSensitive: false); // 這些已經算進防具的防禦值
final _insideDps = RegExp(r'increased Physical Damage|Adds .* Damage|increased Attack Speed', caseSensitive: false); // 這些已經算進武器 DPS
final _range = RegExp(r'\(\s*(-?\d+(?:\.\d+)?)\s*[—–-]\s*(-?\d+(?:\.\d+)?)\s*\)|(-?\d+(?:\.\d+)?)');

String cleanTags(String t) => t.replaceAllMapped(_tag, (m) => m[1]!).replaceAll('[', '').replaceAll(']', '');

String norm(String text) {
  var t = cleanTags(text).replaceAll(_num, '#').replaceAll('+#', '#');
  return t.replaceAll(RegExp(r'\s+'), ' ').trim().toLowerCase();
}

/// 兩段文字的相似度 0–1(編輯距離)。
const _stopWords = {'to', 'of', 'the', 'a', 'an', 'with', 'your', 'you'};

/// 用詞相同就算同一句(「# spirit」和「# to spirit」),給模型翻譯時漏掉的小詞留餘地。
double wordSimilarity(String a, String b) {
  Set<String> words(String s) => s.split(RegExp(r'[^a-z#%]+')).where((w) => w.isNotEmpty && !_stopWords.contains(w)).toSet();
  final x = words(a), y = words(b);
  if (x.isEmpty || y.isEmpty) return 0;
  return x.intersection(y).length / x.union(y).length;
}

/// 兩句話是不是「換了一個關鍵詞」:各自都有對方沒有的詞(生命 ↔ 盛怒)。這種長得像但不是同一條詞綴。
bool swappedWord(String a, String b) {
  Set<String> stems(String s) => s.split(RegExp(r'[^a-z#%]+')).where((w) => w.isNotEmpty && !_stopWords.contains(w)).map((w) => w.length > 5 ? w.substring(0, 5) : w).toSet();
  final x = stems(a), y = stems(b);
  return x.difference(y).isNotEmpty && y.difference(x).isNotEmpty;
}

/// 階級好壞 0–1:T1(最好)= 1,最低階接近 0。
double tierGoodness(int tier, int tierMax) => tierMax <= 0 ? 0 : ((tierMax - tier + 1) / tierMax).clamp(0.0, 1.0);

/// 中文詞綴的正規化:去掉數值範圍和空白,數字換成 #,簡體常用字轉成繁體寫法不處理(只給繁中用)。
String normZh(String text) {
  var t = cleanTags(text).replaceAllMapped(_rollRange, (x) => x[1]!).replaceAll(_num, '#').replaceAll('+#', '#');
  return t.replaceAll(RegExp(r'\\s+'), '').replaceAll('所有', '全部').toLowerCase();
}

double similarity(String a, String b) {
  if (a == b) return 1;
  if (a.isEmpty || b.isEmpty) return 0;
  var prev = List<int>.generate(b.length + 1, (i) => i);
  var cur = List<int>.filled(b.length + 1, 0);
  for (var i = 1; i <= a.length; i++) {
    cur[0] = i;
    final ca = a.codeUnitAt(i - 1);
    for (var j = 1; j <= b.length; j++) {
      final cost = ca == b.codeUnitAt(j - 1) ? 0 : 1;
      cur[j] = min(min(prev[j] + 1, cur[j - 1] + 1), prev[j - 1] + cost);
    }
    final t = prev;
    prev = cur;
    cur = t;
  }
  return 1 - prev[b.length] / max(a.length, b.length);
}

class Engine {
  Engine({required this.cacheDir, required this.setting, http.Client? client}) : _http = client ?? http.Client();

  final Directory cacheDir;
  final String Function(String key) setting; // 讀設定:沒有就回空字串
  final http.Client _http;
  Map<String, List<List<String>>>? _stats; // 組別 → [id, 原文, 正規化]
  final Map<String, List<String>> _alts = {};
  Map<String, List<List<String>>> _statsZh = {}; // 繁中集市的詞綴表(編號和國際服相同):組別 → [id, 正規化中文] // 詞綴 ID → 同一句話的所有 ID(本地版 / 全域版)

  String get league => setting('league').isEmpty ? defaultLeague : setting('league');
  String get _langName => setting('lang') == 'zh-Hans' ? '简体中文' : '繁體中文';

  // ------------------------------------------------------------ HTTP
  Future<dynamic> _json(String url, {Object? body, Map<String, String>? headers, int retries = 3, Duration timeout = const Duration(seconds: 60)}) async {
    final h = <String, String>{'User-Agent': userAgent, 'Accept': 'application/json', ...?headers};
    final uri = Uri.parse(url);
    final sess = setting('sess');
    if (sess.isNotEmpty && uri.host == 'www.pathofexile.com') h['Cookie'] = 'POESESSID=$sess'; // 登入狀態只送給官方集市
    for (var attempt = 0; ; attempt++) {
      http.Response r;
      try {
        if (body != null) {
          h['Content-Type'] = 'application/json';
          r = await _http.post(uri, headers: h, body: jsonEncode(body)).timeout(timeout);
        } else {
          r = await _http.get(uri, headers: h).timeout(timeout);
        }
      } catch (e) {
        if (attempt < retries - 1) {
          await Future.delayed(const Duration(seconds: 2));
          continue;
        }
        throw AppError('net', '$url: $e');
      }
      final text = utf8.decode(r.bodyBytes, allowMalformed: true);
      if (r.statusCode == 200) return jsonDecode(text);
      if (r.statusCode == 429 && attempt < retries - 1) {
        final wait = int.tryParse(r.headers['retry-after'] ?? '') ?? 10;
        if (wait <= 30) {
          await Future.delayed(Duration(seconds: wait + 1));
          continue;
        }
      }
      final detail = 'HTTP ${r.statusCode} ${uri.host}${uri.path}: ${text.length > 400 ? text.substring(0, 400) : text}';
      if (uri.host.contains('deepseek')) {
        if (r.statusCode == 401) throw AppError('bad_key', detail);
        if (r.statusCode == 402) throw AppError('no_money', detail);
        if (r.statusCode == 429) throw AppError('rate', detail);
        if (r.statusCode == 400 || r.statusCode == 404) throw AppError('model', detail);
        throw AppError('other', detail);
      }
      if (r.statusCode == 429) throw AppError('rate', detail);
      throw AppError('trade', detail);
    }
  }

  Future<dynamic> _cached(String name, String url, {Duration maxAge = const Duration(days: 1)}) async {
    final f = File('${cacheDir.path}/$name');
    if (f.existsSync() && DateTime.now().difference(f.lastModifiedSync()) < maxAge) {
      try {
        return jsonDecode(await f.readAsString());
      } catch (_) {}
    }
    final data = await _json(url);
    await cacheDir.create(recursive: true);
    await f.writeAsString(jsonEncode(data));
    return data;
  }

  Future<List<String>> leagues() async {
    try {
      final d = await _cached('leagues.json', '$tradeApi/data/leagues');
      return [for (final x in d['result']) x['id'] as String];
    } catch (_) {
      return [defaultLeague, 'HC $defaultLeague', 'Standard', 'Hardcore'];
    }
  }

  // ------------------------------------------------------------ DeepSeek
  /// 這次估價到目前為止花的 token:[輸入(未命中快取), 輸入(命中快取), 輸出(含思考), 其中思考]
  final usage = <int>[0, 0, 0, 0];
  void resetUsage() => usage.fillRange(0, 4, 0);

  /// 每一步要不要讓模型「思考」。思考按輸出計費(輸出價格是輸入的 4 倍),是最大的開銷。
  /// 可用環境變數覆寫(測試對比用),例如 POE2_EFFORT=read:high,pick:high,verdict:high
  String _effortFor(String stage) {
    final o = Platform.environment['POE2_EFFORT'] ?? '';
    for (final part in o.split(',')) {
      final kv = part.split(':');
      if (kv.length == 2 && kv[0] == stage) return kv[1];
    }
    return const {'read': 'none', 'reread': 'high', 'pick': 'low', 'verdict': 'low'}[stage] ?? 'low';
  }

  Future<dynamic> _deepseek(List<Map<String, dynamic>> messages, {bool wantJson = true, int maxTokens = 16000, String stage = 'pick'}) async {
    final key = setting('key');
    if (key.isEmpty) throw AppError('no_key');
    final model = setting('model').isEmpty ? defaultModel : setting('model');
    final effort = _effortFor(stage);
    var last = '';
    for (var attempt = 0; attempt < 2; attempt++) {
      final r = await _json('https://api.deepseek.com/chat/completions',
          body: {
            'model': model,
            'messages': messages,
            'max_tokens': attempt == 0 ? maxTokens : maxTokens * 2,
            // 第一次照設定的思考強度;沒拿到可用答案時,第二次改用預設(完整思考)再試
            if (attempt == 0 && effort == 'none') 'thinking': {'type': 'disabled'},
            if (attempt == 0 && effort != 'none' && effort != 'high') 'reasoning_effort': effort,
            if (wantJson && attempt == 0) 'response_format': {'type': 'json_object'},
          },
          headers: {'Authorization': 'Bearer $key'},
          timeout: const Duration(seconds: 180));
      final u = (r['usage'] as Map?) ?? const {};
      final hit = (u['prompt_cache_hit_tokens'] as num?)?.toInt() ?? 0;
      usage[0] += ((u['prompt_tokens'] as num?)?.toInt() ?? 0) - hit;
      usage[1] += hit;
      usage[2] += (u['completion_tokens'] as num?)?.toInt() ?? 0;
      usage[3] += ((u['completion_tokens_details'] as Map?)?['reasoning_tokens'] as num?)?.toInt() ?? 0;
      if (Platform.environment['POE2_DEBUG'] != null) {
        stderr.writeln('  [call $stage effort=${attempt == 0 ? effort : 'high(retry)'}] prompt=${u['prompt_tokens']} cached=$hit out=${u['completion_tokens']} think=${(u['completion_tokens_details'] as Map?)?['reasoning_tokens']}');
      }
      final choice = r['choices'][0] as Map;
      final text = '${choice['message']['content'] ?? ''}'.trim();
      last = 'finish_reason=${choice['finish_reason']} usage=${jsonEncode(r['usage'])} content=${text.length > 300 ? text.substring(0, 300) : text}';
      if (text.isEmpty) continue;
      if (!wantJson) return text;
      final m = RegExp(r'\{.*\}', dotAll: true).firstMatch(text);
      if (m == null) continue;
      try {
        return jsonDecode(m[0]!);
      } catch (_) {
        continue;
      }
    }
    throw AppError('ai_empty', last);
  }

  String get _readPrompt => '''
You read a Path of Exile 2 item. The game client may be in Traditional Chinese, Simplified Chinese or English.
Return ONE JSON object, nothing else:
{
 "rarity": "normal|magic|rare|unique",
 "name": "English name if unique, else empty string",
 "base_type": "English base type exactly as in the game, e.g. Gemini Crossbow",
 "base_type_raw": "the base type exactly as written on the item, in the item's own language",
 "category": "one of: ${categories.join(', ')}",
 "ilvl": number or null,
 "req_level": number or null,        // the "Requires: Level N" / 需求: 等級 N line, NOT the item level
 "quality": number or null,
 "corrupted": true/false,
 "props": {"ar": number|null, "ev": number|null, "es": number|null, "spirit": number|null},
 "weapon": null, or for weapons {"phys": [min, max]|null, "fire": [min, max]|null, "cold": [min, max]|null, "lightning": [min, max]|null, "chaos": [min, max]|null, "aps": number|null, "crit": number|null, "reload": number|null},
 "mods": [{"raw": "the line exactly as shown", "en": "the same line in the official English game wording, numbers kept", "block": number, "kind": "implicit|explicit|rune|enchant|desecrated|fractured|crafted", "tier": number or null}]
}
"block": modifier lines come in groups separated by horizontal divider lines (in copied text: lines of dashes).
Number the groups that contain modifiers 1, 2, 3... from top to bottom and give each line its group number.
The header, the properties (item level, quality, damage, armour...) and the requirements are NOT modifiers:
never list a line like "Crossbow: Item Level 53" or "Requires: Level 48".
Rules: list EVERY modifier line, in the order shown. Translate names and modifier lines to the official English
wording used by the game, do not paraphrase (for example "+48 to Spirit", "+134 to maximum Life", "+24% to
Cold Resistance", "25% increased Movement Speed", "+2 to Level of all Projectile Skills"). props are the numbers printed on the item (armour=ar, evasion=ev,
energy shield=es). For weapons copy the damage ranges and Attacks per Second EXACTLY as printed in the
properties block into "weapon" (an "Elemental Damage" line lists several ranges: the colour tells the element —
orange/red fire, blue cold, yellow lightning; if unsure put them in any elemental slot). Do NOT compute DPS.
Use null when a value is not visible.
RARITY: decide it from the colour of the name bar, not from the name. Rare = yellow name, two lines (a random
two-word name such as "Foe Core" above the base type). Unique = orange/brown name. Magic = blue, one line.
A random two-word name is NEVER a unique; for rare and magic items "name" must be the empty string.
TOOLTIP ORDER on weapons and armour, blocks separated by lines: properties (quality, damage, armour...),
requirements, then rune/socket bonuses (kind "rune", usually plain white text), then the implicit modifier
(kind "implicit", a single block of its own), then the explicit modifiers (kind "explicit", the last block).
ADVANCED DISPLAY: a value may be followed by its possible range in brackets, e.g. "84(65-84)%". Keep that in
"raw", but in "en" write only the rolled value ("84% increased Physical Damage").
"tier" is the modifier tier ONLY if the item states it (for example
"(Tier: 3)", "階級: 3", "T3"); otherwise null. Never guess a tier.
If this is not a PoE2 item, return {"error": "reason"}.''';

  /// 讀裝備:先不思考(便宜),結果不像話才思考重讀。
  final _readCache = <int, String>{}; // 同一張圖 / 同一段文字讀過就不再花錢重讀

  Future<Map<String, dynamic>> _read(List<Map<String, dynamic>> messages) async {
    final key = Object.hash(jsonEncode(messages).hashCode, setting('model'));
    final hit = _readCache[key];
    if (hit != null) return jsonDecode(hit) as Map<String, dynamic>;
    final item = await _readFresh(messages);
    _readCache[key] = jsonEncode(item);
    return item;
  }

  Future<Map<String, dynamic>> _readFresh(List<Map<String, dynamic>> messages) async {
    var item = await _deepseek(messages, stage: 'read') as Map<String, dynamic>;
    if (item['error'] == null && _effortFor('read') == 'none' && _readLooksWrong(item)) {
      item = await _deepseek(messages, stage: 'reread') as Map<String, dynamic>;
    }
    if (item['error'] != null) throw AppError('no_item', '${item['error']}');
    return item;
  }

  Future<Map<String, dynamic>> readItemImage(Uint8List bytes, {String mime = 'png'}) => _read([
        {
          'role': 'user',
          'content': [
            {'type': 'text', 'text': 'This is a screenshot of an item tooltip.\n$_readPrompt'},
            {'type': 'image_url', 'image_url': {'url': 'data:image/$mime;base64,${base64Encode(bytes)}', 'detail': 'original'}},
          ],
        }
      ]);

  Future<Map<String, dynamic>> readItemText(String text) => _read([
        {'role': 'system', 'content': 'This is item text copied from the game with Ctrl+C.\n$_readPrompt'},
        {'role': 'user', 'content': text.length > 6000 ? text.substring(0, 6000) : text},
      ]);

  // ------------------------------------------------------------ 集市詞綴比對
  Future<Map<String, List<List<String>>>> statIndex() async {
    if (_stats != null) return _stats!;
    final d = await _cached('stats.json', '$tradeApi/data/stats');
    final idx = <String, List<List<String>>>{};
    for (final g in d['result']) {
      idx[g['id']] = [for (final e in g['entries']) [e['id'] as String, e['text'] as String, norm(e['text'] as String)]];
    }
    // 集市裡同一句詞綴常有兩個 ID(武器、防具上的「本地」版和全域版),文字一樣分不出來:搜尋時兩個都算
    for (final entry in idx.entries) {
      final byText = <String, List<String>>{};
      for (final e in entry.value) {
        byText.putIfAbsent(e[2].replaceAll(' (local)', ''), () => []).add(e[0]);
      }
      for (final ids in byText.values) {
        if (ids.length > 1) {
          for (final id in ids) {
            _alts[id] = ids;
          }
        }
      }
    }
    try {
      final z = await _cached('stats_tw.json', 'https://pathofexile.tw/api/trade2/data/stats', maxAge: const Duration(days: 3));
      final known = {for (final g in idx.values) for (final e in g) e[0]};
      _statsZh = {
        for (final g in z['result'])
          '${g['id']}': [for (final e in g['entries']) if (known.contains(e['id'])) ['${e['id']}', normZh('${e['text']}')]]
      };
    } catch (_) {
      _statsZh = {}; // 抓不到就只用英文比對
    }
    return _stats = idx;
  }

  void _candidates(Mod m, Map<String, List<List<String>>> idx, {int k = 5}) {
    final target = norm(m.en);
    final nums = [for (final x in _num.allMatches(m.en)) double.parse(x[0]!)];
    m.value = nums.isEmpty ? null : nums.reduce((a, b) => a + b) / nums.length;
    final scored = <Map<String, dynamic>>[];
    for (final grp in kindGroups[m.kind] ?? const ['explicit']) {
      for (final e in idx[grp] ?? const <List<String>>[]) {
        final n = e[2];
        if ((n.length - target.length).abs() > max(14, target.length ~/ 2)) continue;
        final lev = similarity(n, target), w = wordSimilarity(n, target) * 0.97;
        var s = lev > w ? lev : w;
        if (s < 1 && swappedWord(n, target)) s *= 0.8; // 只差一個關鍵詞的,多半是另一條詞綴
        if (s >= 0.6) scored.add({'id': e[0], 'text': e[1], 'score': (s * 1000).round() / 1000});
      }
    }
    // 裝備上的中文原文直接對繁中詞綴表:不經過 AI 翻譯,對得上就比英文那條更可信
    if (m.raw.isNotEmpty && RegExp(r'[\u4e00-\u9fff]').hasMatch(m.raw)) {
      final zh = normZh(m.raw);
      final names = {for (final g in idx.values) for (final e in g) e[0]: e[1]};
      for (final grp in kindGroups[m.kind] ?? const ['explicit']) {
        for (final e in _statsZh[grp] ?? const <List<String>>[]) {
          if ((e[1].length - zh.length).abs() > 6) continue;
          final sc = similarity(e[1], zh);
          if (sc < 0.8) continue;
          final score = (sc * 1000).round() / 1000 + 0.001; // 同分時中文原文優先
          final old = scored.indexWhere((x) => x['id'] == e[0]);
          if (old >= 0) {
            if ((scored[old]['score'] as num) < score) scored[old]['score'] = score;
          } else {
            scored.add({'id': e[0], 'text': names[e[0]] ?? e[0], 'score': score});
          }
        }
      }
    }
    scored.sort((a, b) => (b['score'] as num).compareTo(a['score'] as num));
    m.candidates = scored.take(k).toList();
  }

  // ------------------------------------------------------------ 詞綴階級
  Future<Map<String, dynamic>> tierTable(String? category) async {
    final pages = tierPages[category];
    if (pages == null) return {};
    final f = File('${cacheDir.path}/tiers_${category!.replaceAll('.', '_')}.json');
    if (f.existsSync() && DateTime.now().difference(f.lastModifiedSync()) < const Duration(days: 30)) {
      try {
        return jsonDecode(await f.readAsString()) as Map<String, dynamic>;
      } catch (_) {}
    }
    final groups = <String, Map<String, Set<String>>>{};
    await Future.wait(pages.map((page) async {
      try {
        final r = await _http.get(Uri.parse('https://poe2db.tw/us/$page'), headers: {'User-Agent': 'Mozilla/5.0'}).timeout(const Duration(seconds: 40));
        final html = utf8.decode(r.bodyBytes, allowMalformed: true);
        final i = html.indexOf('new ModsView(');
        if (i < 0) return;
        final start = i + 'new ModsView('.length;
        final data = _decodeJsonPrefix(html, start);
        for (final m in (data['normal'] as List? ?? const [])) {
          final fam = '${(m['ModFamilyList'] as List? ?? const []).join('/')}|${m['ModGenerationTypeID']}';
          final level = int.tryParse('${m['Level']}') ?? 0;
          for (final line in '${m['str'] ?? ''}'.split(RegExp(r'<br\s*/?>'))) {
            final text = line.replaceAll(RegExp(r'<[^>]+>'), '').replaceAll('&ndash;', '—').trim();
            if (text.isEmpty) continue;
            final lo = <double>[], hi = <double>[];
            for (final x in _range.allMatches(text)) {
              final a = x[1] != null ? double.parse(x[1]!) : double.parse(x[3]!);
              final b = x[2] != null ? double.parse(x[2]!) : a;
              lo.add(min(a, b));
              hi.add(max(a, b));
            }
            final tmpl = norm(text.replaceAll(_range, '#'));
            groups.putIfAbsent(tmpl, () => {}).putIfAbsent(fam, () => {}).add(jsonEncode([level, lo, hi]));
          }
        }
      } catch (_) {} // 抓不到這一頁就少這一頁
    }));
    final table = <String, dynamic>{};
    groups.forEach((tmpl, fams) {
      final best = fams.values.reduce((a, b) => a.length >= b.length ? a : b); // 同一句可能出現在多個詞綴族,取階級最完整的
      final rows = [for (final s in best) jsonDecode(s) as List]..sort((a, b) => (a[0] as int).compareTo(b[0] as int));
      table[tmpl] = rows;
    });
    if (table.isNotEmpty) {
      await cacheDir.create(recursive: true);
      await f.writeAsString(jsonEncode(table));
    }
    return table;
  }

  /// 從字串的某個位置解出一個完整的 JSON 物件(後面還有別的內容也沒關係)。
  Map<String, dynamic> _decodeJsonPrefix(String s, int start) {
    var depth = 0, inStr = false, esc = false;
    for (var i = start; i < s.length; i++) {
      final c = s.codeUnitAt(i);
      if (inStr) {
        if (esc) {
          esc = false;
        } else if (c == 0x5c) {
          esc = true;
        } else if (c == 0x22) {
          inStr = false;
        }
      } else if (c == 0x22) {
        inStr = true;
      } else if (c == 0x7b) {
        depth++;
      } else if (c == 0x7d) {
        depth--;
        if (depth == 0) return jsonDecode(s.substring(start, i + 1)) as Map<String, dynamic>;
      }
    }
    return {};
  }

  /// 中文底材名 → 英文:查 poe2db 的繁中 / 簡中類別頁(每個類別抓一次,存 30 天)。
  Future<String?> _baseFromChinese(String? category, String raw) async {
    final page = classPages[category];
    if (page == null || raw.isEmpty) return null;
    for (final lang in ['tw', 'cn']) {
      final f = File('${cacheDir.path}/bases_${lang}_$page.json');
      Map<String, dynamic> map = {};
      if (f.existsSync() && DateTime.now().difference(f.lastModifiedSync()) < const Duration(days: 30)) {
        try {
          map = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
        } catch (_) {}
      }
      if (map.isEmpty) {
        try {
          final r = await _http.get(Uri.parse('https://poe2db.tw/$lang/$page'), headers: {'User-Agent': 'Mozilla/5.0'}).timeout(const Duration(seconds: 40));
          final html = utf8.decode(r.bodyBytes, allowMalformed: true);
          for (final m in RegExp(r'<a[^>]*class="[^"]*whiteitem[^"]*"[^>]*href="([^"]+)"[^>]*>([^<]{1,30})</a>').allMatches(html)) {
            map[m[2]!.trim()] = Uri.decodeComponent(m[1]!).replaceAll('_', ' ');
          }
          if (map.isNotEmpty) {
            await cacheDir.create(recursive: true);
            await f.writeAsString(jsonEncode(map));
          }
        } catch (_) {}
      }
      final hit = map[raw.trim()];
      if (hit != null) return '$hit';
    }
    return null;
  }

  /// 對照集市的物品清單:名字不是已知傳奇的,就不是傳奇(AI 有時會把稀有裝備的隨機名字當成傳奇)。
  Future<void> _fixIdentity(Map<String, dynamic> item) async {
    try {
      final d = await _cached('items.json', '$tradeApi/data/items', maxAge: const Duration(days: 3));
      final uniques = <String>{};
      final bases = <String, String>{}; // 小寫 → 集市上的正式寫法
      for (final g in d['result']) {
        for (final e in g['entries']) {
          if (e['name'] != null && (e['flags']?['unique'] == true)) uniques.add('${e['name']}'.toLowerCase());
          if (e['type'] != null) bases['${e['type']}'.toLowerCase()] = '${e['type']}';
        }
      }
      // 底材名要和集市的寫法完全一致才能拿來搜;對不上就找最像的,差太多就不鎖底材
      var base = '${item['base_type'] ?? ''}'.trim();
      var known = bases[base.toLowerCase()];
      if (known == null) {
        // AI 沒翻成集市認得的英文:拿裝備上的原文去查對照表
        for (final raw in {'${item['base_type_raw'] ?? ''}'.trim(), base}) {
          if (raw.isEmpty || !RegExp(r'[^\x00-\x7F]').hasMatch(raw)) continue;
          final en = await _baseFromChinese(item['category'] as String?, raw);
          if (en != null) {
            base = en;
            known = bases[en.toLowerCase()];
            if (known != null) break;
          }
        }
      }
      if (known == null && base.isNotEmpty) {
        var best = 0.0;
        for (final e in bases.entries) {
          final sc = similarity(e.key, base.toLowerCase());
          if (sc > best) {
            best = sc;
            known = e.value;
          }
        }
        if (best < 0.85) known = null;
      }
      item['base_known'] = known != null;
      if (known != null) item['base_type'] = known;
      final name = '${item['name'] ?? ''}'.trim();
      if (item['rarity'] == 'unique' && !uniques.contains(name.toLowerCase())) {
        item['rarity'] = 'rare';
        item['rare_name'] = name;
        item['name'] = '';
      } else if (item['rarity'] != 'unique' && name.isNotEmpty) {
        item['rare_name'] = name;
        item['name'] = '';
      }
    } catch (_) {}
  }

  /// 用「區塊順序 + 集市的詞綴分組」決定每一行是符文、固定詞綴還是隨機詞綴,不靠模型猜。
  /// 裝備浮窗由上到下固定是:符文 / 附魔 → 固定詞綴 → 隨機詞綴(最後一塊)。
  void _fixKinds(List<Mod> mods, Map<String, List<List<String>>> idx) {
    final blocks = <int>[];
    for (final m in mods) {
      if (m.block == null) return; // 模型沒給區塊:保留它自己的判斷
      if (!blocks.contains(m.block)) blocks.add(m.block!);
    }
    if (blocks.isEmpty) return;
    Set<String> texts(String g) => {for (final e in idx[g] ?? const <List<String>>[]) e[2].replaceAll(' (local)', '')};
    final imp = texts('implicit'), rune = texts('rune'), ench = texts('enchant');
    for (var b = 0; b < blocks.length; b++) {
      final lines = [for (final m in mods) if (m.block == blocks[b]) m];
      if (b == blocks.length - 1) {
        for (final m in lines) {
          if (!const ['explicit', 'desecrated', 'fractured', 'crafted'].contains(m.kind)) m.kind = 'explicit';
        }
        continue;
      }
      final n = [for (final m in lines) norm(m.en.replaceAllMapped(_rollRange, (x) => x[1]!))];
      final inImp = n.where(imp.contains).length, inRune = n.where(rune.contains).length, inEnch = n.where(ench.contains).length;
      final lastBefore = b == blocks.length - 2;
      String kind;
      if (blocks.length >= 3) {
        kind = lastBefore ? 'implicit' : (inEnch > inRune ? 'enchant' : 'rune'); // 三塊以上:緊貼隨機詞綴的那塊是固定詞綴
      } else if (inImp > 0 && inRune == 0) {
        kind = 'implicit';
      } else if (inRune > 0 && inImp == 0) {
        kind = 'rune';
      } else if (inEnch > 0 && inImp == 0 && inRune == 0) {
        kind = 'enchant';
      } else {
        continue; // 分不出來:保留模型的判斷
      }
      for (final m in lines) {
        // 符文和附魔的數值是固定的;帶「(下限-上限)」範圍的一定是固定詞綴
        m.kind = (kind != 'implicit' && m.rolls.isNotEmpty) ? 'implicit' : kind;
      }
    }
  }

  /// 不思考讀出來的結果像不像話;不像話就讓模型思考後重讀一次。
  bool _readLooksWrong(Map<String, dynamic> item) {
    final mods = (item['mods'] as List?) ?? const [];
    if (mods.isEmpty) return true;
    final blocks = {for (final m in mods) m['block']};
    final last = mods.where((m) => m['block'] == mods.last['block']).length;
    if (last > 7) return true; // 隨機詞綴最多 6 條(加褻瀆 7 條)
    if (blocks.contains(null)) return true;
    if ('${item['category']}'.startsWith('weapon.') && (item['weapon'] is! Map || item['weapon']['aps'] == null)) return true;
    if ('${item['base_type'] ?? ''}'.trim().isEmpty) return true;
    return false;
  }

  Future<void> _addTiers(Map<String, dynamic> item, List<Mod> mods) async {
    Map<String, dynamic> table = {};
    try {
      table = await tierTable(item['category'] as String?);
    } catch (_) {}
    for (final m in mods) {
      if (const ['rune', 'enchant', 'implicit'].contains(m.kind)) {
        m.tier = null;
        continue;
      }
      final rows = table[norm(m.en)] as List?;
      m.tierMax = rows?.length;
      if (m.tier != null && m.tier! > 0) continue; // 裝備上自己有寫,就用它的
      m.tier = null;
      if (rows == null) continue;
      final nums = [for (final x in _num.allMatches(m.en)) double.parse(x[0]!)];
      if (m.rolls.isNotEmpty) {
        // 裝備上直接寫了數值範圍:範圍一樣的那一階就是它
        for (var n = 0; n < rows.length && m.tier == null; n++) {
          final lo = (rows[n][1] as List).cast<num>(), hi = (rows[n][2] as List).cast<num>();
          if (lo.length != m.rolls.length) continue;
          var same = true;
          for (var j = 0; j < lo.length; j++) {
            if ((lo[j] - m.rolls[j][0]).abs() > 0.01 || (hi[j] - m.rolls[j][1]).abs() > 0.01) same = false;
          }
          if (same) m.tier = rows.length - n; // 1.0 的階級:T1 最好
        }
        if (m.tier != null) continue;
      }
      for (var n = 0; n < rows.length; n++) {
        final lo = (rows[n][1] as List).cast<num>(), hi = (rows[n][2] as List).cast<num>();
        if (lo.length != nums.length) continue;
        var ok = true;
        for (var j = 0; j < nums.length; j++) {
          if (nums[j] < lo[j] - 0.01 || nums[j] > hi[j] + 0.01) ok = false;
        }
        if (ok) {
          m.tier = rows.length - n; // 1.0 的階級:T1 最好
          break;
        }
      }
    }
  }

  // ------------------------------------------------------------ 第一段:解析
  String? searchable(Analysis a, int i) {
    for (final s in a.stats) {
      if (s.mod == i && s.id != null) return s.id;
    }
    final c = a.mods[i].candidates;
    return c.isNotEmpty && (c.first['score'] as num) >= 0.8 ? c.first['id'] as String : null;
  }

  Future<Analysis> analyze({Uint8List? image, String mime = 'png', String? text, Map<String, dynamic>? item, bool useAi = true, void Function(int step)? progress}) async {
    progress?.call(1);
    item ??= text != null ? await readItemText(text) : await readItemImage(image!, mime: mime);
    final mods = <Mod>[
      for (final m in (item['mods'] as List? ?? const []))
        Mod('${m['raw'] ?? ''}', '${m['en'] ?? m['raw'] ?? ''}', '${m['kind'] ?? 'explicit'}', m['tier'] is num ? (m['tier'] as num).toInt() : null)
          ..block = m['block'] is num ? (m['block'] as num).toInt() : null
    ];
    mods.removeWhere((m) => _notAMod.hasMatch(m.raw) || _notAMod.hasMatch(m.en) || m.text.trim().isEmpty);
    for (final m in mods) {
      // 「84(65-84)」這種進階顯示:範圍記下來(查階級用),英文句子只留實際數值
      final src = _rollRange.hasMatch(m.en) ? m.en : (_rollRange.hasMatch(m.raw) ? m.raw : '');
      m.rolls = [for (final x in _rollRange.allMatches(src)) [double.parse(x[2]!), double.parse(x[3]!)]..sort()];
      m.en = m.en.replaceAllMapped(_rollRange, (x) => x[1]!);
    }
    await _fixIdentity(item);
    final wd = WeaponDps.from(item);
    if (wd != null) {
      item['props'] = {...((item['props'] as Map?) ?? const {}), 'pdps': wd.pdps, 'edps': wd.edps, 'dps': wd.dps};
    }
    final df = Defence.from(item);
    if (df != null) {
      item['props'] = {...((item['props'] as Map?) ?? const {}), ...df.values, 'defence_at_quality': 20};
    }
    final idx = await statIndex();
    _fixKinds(mods, idx);
    for (final m in mods) {
      _candidates(m, idx);
    }
    await _addTiers(item, mods);
    progress?.call(2);
    _category = item['category'] as String?;
    Map<String, dynamic> plan;
    if (useAi) {
      plan = await _deepseek([
        {'role': 'system', 'content': _pickPrompt},
        {
          'role': 'user',
          'content': jsonEncode({
            'item': {for (final e in item.entries) if (!const ['mods', 'weapon', 'rare_name', 'corrupted'].contains(e.key) && e.value != null) e.key: e.value},
            'mods': [
              for (var i = 0; i < mods.length; i++)
                {
                  'i': i,
                  'en': mods[i].en,
                  'kind': mods[i].kind,
                  if (mods[i].tier != null) 'tier': mods[i].tier,
                  if (mods[i].tier != null && (mods[i].tierMax ?? 0) > 0) 'tier_count': mods[i].tierMax,
                  if (mods[i].tier != null && (mods[i].tierMax ?? 0) > 0) 'tier_quality': _tierQuality(mods[i].tier!, mods[i].tierMax!),
                  'searchable': mods[i].candidates.isNotEmpty && (mods[i].candidates.first['score'] as num) >= 0.8,
                }
            ],
          })
        },
      ], stage: 'pick') as Map<String, dynamic>;
    } else {
      plan = {
        'use_name': item['rarity'] == 'unique',
        'equipment': {},
        'summary': '',
        'stats': [
          for (var i = 0; i < mods.length; i++)
            if (mods[i].candidates.isNotEmpty && (mods[i].candidates.first['score'] as num) >= 0.9 && mods[i].value != null && mods[i].kind != 'rune')
              {'mod': i, 'id': mods[i].candidates.first['id'], 'min': _minFor(mods[i].value!), 'importance': 2, 'why': ''}
        ].take(4).toList(),
      };
    }
    final stats = <Stat>[];
    for (final s in (plan['stats'] as List? ?? const [])) {
      final i = s['mod'];
      if (i is! int || i < 0 || i >= mods.length || stats.any((x) => x.mod == i)) continue;
      stats.add(Stat(mod: i, id: s['id'] as String?, min: s['min'] as num?, importance: (s['importance'] as num?)?.toInt() ?? 2, why: '${s['why'] ?? ''}'));
    }
    return Analysis(item, mods, stats, '${plan['summary'] ?? ''}', plan['use_name'] == true, (plan['equipment'] as Map?)?.cast<String, dynamic>() ?? {})..dps = wd
      ..defence = df;
  }

  /// T1 最好。mx 是這條詞綴總共有幾階。
  String _tierQuality(int t, int mx) {
    final g = tierGoodness(t, mx);
    return t <= 1 ? 'top' : (g >= 0.7 ? 'high' : (g >= 0.4 ? 'mid' : 'low'));
  }

  num _minFor(double v) => v <= 5 ? v.floor() : (v * 0.85).floor();

  String? _category; // 目前這件裝備的部位,決定帶哪一段知識

  String get _pickPrompt => '''
You are an expert Path of Exile 2 trader pricing an item on the official trade site.
Below is the item with ALL its modifiers (each has an index "i"). Use your knowledge of the game and the MARKET
KNOWLEDGE to judge which modifiers make this item valuable and rank them. Return ONE JSON object:
{
 "use_name": true/false,   // true only for uniques
 "stats": [{"mod": i, "importance": 1-3, "why": "≤16 字"}],
 "summary": "一句話:這件裝備值錢在哪裡,適合誰用"
}
Rules:
- "stats" lists ONLY the key modifiers that decide the price, in PRIORITY order, most valuable first: usually
  1-3 entries, never more than 4. Too many conditions return no listings. Skip filler mods.
  importance 3 = core, 2 = important, 1 = minor (first to drop if too few results).
- The program turns your choices into search filters itself (it knows the stat ids and sets the minimum to
  about 85-90% of the roll). A modifier with "searchable": false can still be listed if it is valuable.
- "tier" / "tier_count" / "tier_quality": in PoE2 1.0 TIER 1 IS THE BEST, larger numbers are weaker. Trust
  "tier_quality" (top / high / mid / low). A low tier modifier is rarely a price driver even if its roll is at
  the top of its own range. Mention the tier in "why" when it matters.
- Weapons: the program computes DPS itself (item.props pdps / edps / dps, same formula as the trade site) and
  ALWAYS filters by DPS. Do NOT list modifiers already inside DPS (increased physical damage, added damage,
  attack speed). List only what DPS does not capture: skill levels, critical hit chance / damage,
  "% increased Elemental Damage with Attacks", spirit and similar. An empty list is fine for a plain weapon.
- Armour pieces (body, helmet, gloves, boots, shield, focus): the program reads the base type and the armour /
  evasion / energy shield values (item.props ar / ev / es, normalised to 20% quality like the trade site) and
  ALWAYS filters by them. Do NOT list the modifiers already inside those values ("% increased Armour / Evasion
  / Energy Shield" and flat "+# to Armour / Evasion Rating / maximum Energy Shield" on the piece itself). Judge
  whether the defence is high for its base and say so in "summary"; list what the defence values do not capture.
- Uniques: use_name true, and list only the 1-2 rolls that matter (or none).
- A modifier is valuable when popular builds want it on THIS slot; say in "why" which kind of build pays for
  it. If nothing on the item is in demand, return few or no stats and say so in "summary".

${knowledgeFor(_category)}
Write "why" and "summary" in $_langName. League: $league.''';

  // ------------------------------------------------------------ 第二段:搜集市 + 結論
  Map<String, dynamic> _query(Analysis a, List<Stat> stats, bool useName, Map<String, dynamic> equipment, String status, {int? reqMax, bool sameBase = false}) {
    Map<String, dynamic> one(String id, num? min) => {'id': id, if (min != null) 'value': {'min': min}};
    final q = <String, dynamic>{
      'status': {'option': status},
      'stats': [
        {
          'type': 'and',
          'filters': [
            for (final s in stats)
              if (!_alts.containsKey(s.id)) one(s.id!, s.min)
          ]
        },
        // 有本地版 / 全域版兩個 ID 的:符合其中一個就算
        for (final s in stats)
          if (_alts.containsKey(s.id))
            {
              'type': 'count',
              'value': {'min': 1},
              'filters': [for (final id in _alts[s.id]!) one(id, s.min)]
            },
      ],
    };
    final filters = <String, dynamic>{};
    final name = '${a.item['name'] ?? ''}';
    if (useName && name.isNotEmpty) {
      q['name'] = name;
      if ('${a.item['base_type'] ?? ''}'.isNotEmpty) q['type'] = a.item['base_type'];
    } else {
      if (sameBase) q['type'] = a.item['base_type']; // 只找同一種底材
      final tf = <String, dynamic>{};
      if (categories.contains(a.item['category'])) tf['category'] = {'option': a.item['category']};
      if (const ['rare', 'magic', 'normal'].contains(a.item['rarity'])) tf['rarity'] = {'option': 'nonunique'};
      if (tf.isNotEmpty) filters['type_filters'] = {'filters': tf};
    }
    final eq = <String, dynamic>{
      for (final k in equipKeys)
        if (equipment[k] is Map && equipment[k]['min'] is num) k: {'min': equipment[k]['min']}
    };
    if (eq.isNotEmpty) filters['equipment_filters'] = {'filters': eq};
    if (reqMax != null) {
      filters['req_filters'] = {
        'filters': {
          'lvl': {'max': reqMax}
        }
      };
    }
    if (filters.isNotEmpty) q['filters'] = filters;
    return {'query': q, 'sort': {'price': 'asc'}};
  }

  Future<Map<String, double>> _liveRates() async {
    if (setting('sess').isEmpty) return {};
    final out = <String, double>{};
    try {
      for (final cur in ['divine', 'chaos']) {
        final r = await _json('$tradeApi/exchange/poe2/${Uri.encodeComponent(league)}',
            body: {
              'query': {'status': {'option': 'online'}, 'have': ['exalted'], 'want': [cur]},
              'sort': {'have': 'asc'},
              'engine': 'new'
            },
            retries: 1);
        final ratios = <double>[];
        for (final row in ((r['result'] as Map?)?.values ?? const []).take(8)) {
          for (final o in row['listing']['offers']) {
            ratios.add((o['exchange']['amount'] as num) / (o['item']['amount'] as num));
          }
        }
        if (ratios.length >= 3) {
          ratios.sort();
          out[cur] = (ratios[ratios.length ~/ 2] * 100).round() / 100;
        }
        await Future.delayed(const Duration(milliseconds: 1200));
      }
    } catch (_) {
      return {}; // 格式或權限有變就退回手動匯率
    }
    return out;
  }

  /// 需求等級怎麼用:練級裝(需求 < 65 級)只和「差不多等級就能穿」的比——同樣的數值,低等級能用的更值錢。
  /// 需求 65 級以上、或物品等級 68 以上的算終局裝,不設上限。
  static int? reqCap(Map<String, dynamic> item) {
    final r = (item['req_level'] as num?)?.toInt();
    final ilvl = (item['ilvl'] as num?)?.toInt();
    if (ilvl != null && ilvl >= 68) return null; // 物品等級高的是終局裝(飾品的需求等級本來就低),不設上限
    return (r == null || r <= 0 || r >= 65) ? null : r + 3;
  }

  Future<PriceResult> evaluate(Analysis a, List<int> order, {bool useAi = true, bool useReq = true, bool useBase = true, void Function(int step)? progress}) async {
    progress?.call(3);
    _category = a.item['category'] as String?;
    final status = setting('status').isEmpty ? 'securable' : setting('status');
    final rates = <String, double>{
      'exalted': 1,
      'divine': double.tryParse(setting('divine')) ?? 370,
      'chaos': double.tryParse(setting('chaos')) ?? 21,
    };
    final live = await _liveRates();
    rates.addAll(live);
    final valid = {for (final g in (await statIndex()).values) for (final e in g) e[0]};
    final old = {for (final s in a.stats) s.mod: s};
    var stats = <Stat>[];
    for (var n = 0; n < order.length; n++) {
      final i = order[n];
      final id = searchable(a, i);
      if (id == null || !valid.contains(id)) continue;
      final s = (old[i]?.copy() ?? Stat(mod: i))..id = id;
      if (s.min == null && a.mods[i].value != null) s.min = _minFor(a.mods[i].value!);
      stats.add(s);
    }
    var useName = a.useName && '${a.item['name'] ?? ''}'.isNotEmpty;
    var equipment = Map<String, dynamic>.from(a.equipment);
    final wd = a.dps;
    final target = <String, num>{}; // 這件裝備自己的數值:武器比 DPS,防具比護甲 / 閃避 / 能量護盾
    if (!useName) {
      if (wd != null) {
        // 物理或元素佔六成以上就比那一種,否則比總 DPS
        final k = wd.pdps >= wd.dps * 0.6 ? 'pdps' : (wd.edps >= wd.dps * 0.6 ? 'edps' : 'dps');
        target[k] = {'pdps': wd.pdps, 'edps': wd.edps, 'dps': wd.dps}[k]!;
      } else if (a.defence != null) {
        target.addAll(a.defence!.values);
      }
      if (target.isNotEmpty) equipment = {for (final e in target.entries) e.key: {'min': (e.value * 0.9).floor()}}; // 下限先取 90%
    }
    final lg = Uri.encodeComponent(league);
    Map<String, dynamic> r = {};
    var tries = 0;
    // 結果太少(< 8 件)就放寬;太多(> 150 件)最便宜的那些多半是雜物,就收緊。
    // 收緊的順序:先把下限提到裝備的實際數值,再依階級高低把其他屬性一條條加進來。
    final extras = [
      for (var i = 0; i < a.mods.length; i++)
        if (!order.contains(i) && a.mods[i].tier != null && (a.mods[i].tierMax ?? 0) > 0 && a.mods[i].value != null && searchable(a, i) != null && valid.contains(searchable(a, i)) && !(a.dps != null && _insideDps.hasMatch(a.mods[i].en)) && !(a.defence != null && _insideDefence.hasMatch(a.mods[i].en)) && tierGoodness(a.mods[i].tier!, a.mods[i].tierMax!) >= 0.5) i // 低階詞綴不拿來收緊
    ]..sort((x, y) => tierGoodness(a.mods[y].tier!, a.mods[y].tierMax!).compareTo(tierGoodness(a.mods[x].tier!, a.mods[x].tierMax!)));
    int? reqMax = useReq && !useName ? reqCap(a.item) : null;
    var sameBase = useBase && !useName && a.item['base_known'] == true;
    var baseDropped = false;
    final auto = <int>[];
    Map<String, dynamic>? good; // 上一次「件數夠」的結果,收緊過頭時退回來
    List<Stat>? goodStats;
    var tightened = false, exact = false;
    for (var round = 0; round < 10; round++) {
      try {
        r = (await _json('$tradeApi/search/poe2/$lg', body: _query(a, stats, useName, equipment, status, reqMax: reqMax, sameBase: sameBase))) as Map<String, dynamic>;
      } on AppError catch (e) {
        if (useName && e.detail.contains('Unknown')) {
          useName = false; // 名稱或底材對不上,改用類別搜
          continue;
        }
        rethrow;
      }
      tries++;
      final total = (r['total'] as num?)?.toInt() ?? 0;
      if (total >= 8 && total <= 150) break;
      if (total > 150) {
        good = r;
        goodStats = [for (final s in stats) s.copy()];
        if (useName) break; // 傳奇裝備按名稱搜,件數多是正常的
        if (!exact) {
          exact = true;
          var changed = false;
          for (final s in stats) {
            final v = a.mods[s.mod].value;
            if (v != null && (s.min == null || s.min! < v.floor())) {
              s.min = v.floor();
              changed = true;
            }
          }
          for (final e in target.entries) {
            if ((equipment[e.key]?['min'] as num? ?? 0) < (e.value * 0.97).floor()) {
              equipment[e.key] = {'min': (e.value * 0.97).floor()};
              changed = true;
            }
          }
          if (changed) {
            tightened = true;
            await Future.delayed(const Duration(milliseconds: 2200));
            continue;
          }
        }
        if (extras.isEmpty || stats.length >= 5) break;
        final i = extras.removeAt(0);
        stats.add(Stat(mod: i, id: searchable(a, i), min: _minFor(a.mods[i].value!), importance: 1));
        auto.add(i);
        tightened = true;
        await Future.delayed(const Duration(milliseconds: 2200));
        continue;
      }
      // total < 8
      if (useName && total == 0) {
        useName = false; // 按名字一件都沒有:當成一般裝備,改用類別搜
        await Future.delayed(const Duration(milliseconds: 2200));
        continue;
      }
      if (tightened && good != null) {
        r = good; // 收緊過頭了,用上一次的結果
        stats = goodStats!;
        break;
      }
      if (stats.isEmpty && equipment.isEmpty && reqMax == null) {
        if (sameBase && total == 0) {
          sameBase = false; // 同底材一件都沒有:最後才放棄底材,改成同類別
          baseDropped = true;
          await Future.delayed(const Duration(milliseconds: 2200));
          continue;
        }
        break;
      }
      await Future.delayed(const Duration(milliseconds: 2200));
      final req = (a.item['req_level'] as num?)?.toInt() ?? 0;
      if (reqMax != null && reqMax < req + 12) {
        reqMax = reqMax + 5; // 先把等級範圍放寬一點
        continue;
      }
      if (stats.isNotEmpty && (round.isEven || stats.length <= 1)) {
        for (final s in stats) {
          if (s.min != null && s.min! > 5) s.min = (s.min! * 0.85).floor(); // 技能等級這類小數值不放寬
        }
        for (final v in equipment.values) {
          if (v is Map && v['min'] is num) v['min'] = ((v['min'] as num) * 0.9).floor();
        }
      } else if (stats.isNotEmpty) {
        stats = stats.sublist(0, stats.length - 1); // 拿掉優先級最低的
      } else {
        equipment = {};
      }
    }
    final usedOrder = [...order, for (final i in auto) if (stats.any((s) => s.mod == i)) i];
    final ids = ((r['result'] as List?) ?? const []).take(20).toList();
    final listings = <Listing>[];
    for (var i = 0; i < ids.length; i += 10) {
      final f = await _json('$tradeApi/fetch/${ids.skip(i).take(10).join(',')}?query=${r['id']}');
      for (final x in (f['result'] as List? ?? const [])) {
        if (x == null) continue;
        final p = (x['listing']['price'] as Map?) ?? const {};
        final it = x['item'] as Map;
        final cur = p['currency'] as String?;
        final amt = p['amount'] as num?;
        final ext = (it['extended'] as Map?) ?? const {};
        listings.add(Listing(amt, cur, (amt != null && rates[cur] != null) ? amt * rates[cur]! : null,
            '${(it['name'] ?? '').toString().isEmpty ? '' : '${it['name']} '}${it['typeLine'] ?? ''}', (it['ilvl'] as num?)?.toInt(),
            pdps: (ext['pdps'] as num?)?.toDouble(), edps: (ext['edps'] as num?)?.toDouble(), dps: (ext['dps'] as num?)?.toDouble())
          ..ar = (ext['ar'] as num?)?.toInt()
          ..ev = (ext['ev'] as num?)?.toInt()
          ..es = (ext['es'] as num?)?.toInt());
      }
      await Future.delayed(const Duration(milliseconds: 600));
    }
    // 集市按原幣別排序,混著崇高石和混沌石時順序會亂:統一換算後重排
    listings.sort((x, y) => (x.exalted ?? double.infinity).compareTo(y.exalted ?? double.infinity));
    Verdict? verdict;
    if (listings.isNotEmpty && useAi) {
      progress?.call(4);
      final v = await _deepseek([
        {'role': 'system', 'content': _verdictPrompt(rates, status == 'securable')},
        {
          'role': 'user',
          'content': jsonEncode({
            'item': a.item,
            'why_valuable': a.summary,
            'compared_with': sameBase ? 'listings of the SAME base type (${a.item['base_type']})' : 'listings of the same item class, any base',
            if (reqMax != null) 'compared_only_with_items_requiring_level_at_most': reqMax,
            if (a.dps != null) 'my_weapon_dps': {'pdps': a.dps!.pdps, 'edps': a.dps!.edps, 'dps': a.dps!.dps, 'compared_by': target.keys.toList()},
            if (a.defence != null) 'my_defence_at_20_quality': a.defence!.values,
            'valuable_mods': [for (final s in stats) {...s.toJson(), 'text': a.mods[s.mod].en, 'tier': a.mods[s.mod].tier, 'tier_count': a.mods[s.mod].tierMax}],
            'searches_tried': tries,
            'search_was': tightened ? 'tightened because too many matches' : (tries > 1 ? 'relaxed because too few matches' : 'first try'),
            'total_matching': r['total'],
            'listings_cheapest_first': [for (final l in listings.take(12)) {'amount': l.amount, 'currency': l.currency, 'exalted': l.exalted, 'name': l.name, 'ilvl': l.ilvl, if (l.dps != null) 'pdps': l.pdps, if (l.dps != null) 'edps': l.edps, if (l.dps != null) 'dps': l.dps, if (l.ar != null) 'ar': l.ar, if (l.ev != null) 'ev': l.ev, if (l.es != null) 'es': l.es}],
          })
        },
      ], stage: 'verdict') as Map<String, dynamic>;
      verdict = Verdict('${v['list_price'] ?? '?'}', '${v['quick_price'] ?? '?'}', '${v['confidence'] ?? ''}'.trim(), '${v['reason'] ?? ''}', '${v['warning'] ?? ''}');
    }
    return PriceResult(listings, (r['total'] as num?)?.toInt() ?? 0, tries, {for (final s in stats) s.mod: s.min}, usedOrder, verdict,
        'https://www.pathofexile.com/trade2/search/poe2/$lg/${r['id'] ?? ''}', rates, live.isNotEmpty)
      ..eqUsed = {for (final e in equipment.entries) if (e.value is Map && e.value['min'] is num) e.key: e.value['min'] as num}
      ..reqMax = reqMax
      ..base = sameBase ? '${a.item['base_type']}' : null
      ..baseDropped = baseDropped
      ..instant = status == 'securable';
  }

  String _verdictPrompt(Map<String, double> rates, bool instant) => '''
你是流亡黯道 2 的交易老手。根據下面這件裝備和官方集市上條件相近、由低到高的掛單,給出定價。只回一個 JSON 物件:
{
 "list_price": "建議掛價,數字加貨幣,例如 1.5 神聖石",
 "quick_price": "想快賣的價格,同樣格式",
 "confidence": "高" 或 "中" 或 "低",
 "reason": "不超過 60 字:掛單價位分佈,我的裝備和它們比好在哪、差在哪(指出具體詞綴)",
 "warning": "不超過 30 字的提醒,沒有就給空字串"
}
${instant ? '''這些全是「可直接購買」的掛單:買家不用賣家同意就能立刻買走,所以每一筆都是真實有效的價格,不存在釣魚價,不要提醒釣魚或假價。
最便宜的幾件就是真實的市場底價:買家會先買走最便宜的。和我同等或更好的裝備掛多少,我就不可能賣得比它貴。
warning 只在樣本太少、或條件放寬 / 收緊過導致不太可比時才寫。''' : '''這些掛單需要賣家同意才能成交,是開價不是成交價;最便宜的一兩件常常是假價或已賣出。
最便宜的五件裡有四件扎堆的價位才可信,孤零零的低價要提醒。'''}
階級:T1 最好,數字越大越差。如果比我好很多的裝備都掛得很便宜,就直說這件不值錢,不要硬給高價。
匯率:1 神聖石 = ${rates['divine']} 崇高石,1 混沌石 = ${rates['chaos']} 崇高石。
文字一律用$_langName;confidence 只能是 高 / 中 / 低 這三個字之一。

${knowledgeForVerdict(_category)}''';
}
