// 完整流程自測:用已儲存的金鑰,拿一段裝備文字跑「讀屬性 → 判斷價值 → 搜集市 → 結論」。
import 'dart:convert';
import 'dart:io';
import 'package:poe2_price/engine.dart';

Future<void> main(List<String> args) async {
  final dir = '${Platform.environment['HOME']}/Library/Application Support/app.poe2price.poe2Price';
  final cfg = (jsonDecode(File('$dir/config.json').readAsStringSync()) as Map).map((k, v) => MapEntry('$k', '$v'));
  final e = Engine(cacheDir: Directory('$dir/cache'), setting: (k) => cfg[k] ?? '');
  const text = '物品類別: 項鍊\n稀有度: 稀有\n災厄 頸飾\n翠玉護身符\n--------\n需求:\n等級: 56\n--------\n物品等級: 81\n--------\n+27 敏捷 (implicit)\n--------\n增加 38% 護甲值\n增加 41% 閃避值\n+134 最大生命\n+2 所有投射物技能等級\n+27 力量\n+14% 冰冷抗性';
  String? text2;
  final sw = Stopwatch()..start();
  try {
    if (args.isNotEmpty && args[0].endsWith('.txt')) {
      text2 = File(args[0]).readAsStringSync();
      args = [];
    }
    final a = args.isEmpty
        ? await e.analyze(text: text2 ?? text, progress: (s) => stdout.writeln('[${sw.elapsed.inSeconds}s] step $s'))
        : await e.analyze(image: File(args[0]).readAsBytesSync(), mime: args[0].toLowerCase().endsWith('png') ? 'png' : 'jpeg', progress: (s) => stdout.writeln('[${sw.elapsed.inSeconds}s] step $s'));
    stdout.writeln('[${sw.elapsed.inSeconds}s] raw=${a.item['base_type_raw']} known=${a.item['base_known']} ${a.item['rarity']} ${a.item['base_type']} ${a.item['category']} ilvl ${a.item['ilvl']}');
    for (var i = 0; i < a.mods.length; i++) {
      stdout.writeln('  $i ${a.mods[i].kind} | ${a.mods[i].raw} | ${a.mods[i].en} | T${a.mods[i].tier}/${a.mods[i].tierMax} | ${a.mods[i].candidates.isEmpty ? '-' : '${a.mods[i].candidates.first['text']} ${a.mods[i].candidates.first['score']}'}');
    }
    stdout.writeln('summary: ${a.summary}');
    stdout.writeln('TOKENS after analyze [in, cached, out, think]: ${e.usage}');
    for (final s in a.stats) {
      stdout.writeln('  pick mod ${s.mod} id=${s.id} min=${s.min} imp=${s.importance} why=${s.why}');
    }
    final r = await e.evaluate(a, [for (final s in a.stats) s.mod], progress: (s) => stdout.writeln('[${sw.elapsed.inSeconds}s] step $s'));
    stdout.writeln('[${sw.elapsed.inSeconds}s] total ${r.total} tries ${r.tries} used ${r.used} order ${r.order} listings ${r.listings.length}');
    for (final l in r.listings.take(10)) {
      stdout.writeln('   ${l.amount} ${l.currency} ≈ ${l.exalted?.round()} ex | ${l.name} | ilvl ${l.ilvl} | p${l.pdps} e${l.edps} = ${l.dps} | ar ${l.ar} ev ${l.ev} es ${l.es}');
    }
    stdout.writeln('weapon: ${a.item['weapon']} quality ${a.item['quality']} | DPS p=${a.dps?.pdps} e=${a.dps?.edps} total=${a.dps?.dps} | defence ${a.defence?.values} raw ${a.defence?.raw} | filters ${r.eqUsed} | req ${a.item['req_level']} -> max ${r.reqMax} | base ${r.base} dropped ${r.baseDropped}');
    stdout.writeln('TOKENS total [in, cached, out, think]: ${e.usage}  cost≈\$${((e.usage[0] * 0.3 + e.usage[1] * 0.006 + e.usage[2] * 1.2) / 1e6).toStringAsFixed(5)} (peak price)');
    final v = r.verdict;
    stdout.writeln('verdict: ${v?.listPrice} | ${v?.quickPrice} | ${v?.confidence} | ${v?.reason} | ${v?.warning}');
  } on AppError catch (x) {
    stdout.writeln('AppError ${x.code}: ${x.detail}');
  }
  exit(0);
}
