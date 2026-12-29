// 引擎自測:不呼叫 DeepSeek,用固定的裝備資料走一遍「比對詞綴 → 階級 → 搜集市」。
import 'dart:convert';
import 'dart:io';
import 'package:poe2_price/engine.dart';

Future<void> main(List<String> args) async {
  final e = Engine(cacheDir: Directory('${Directory.systemTemp.path}/poe2_price_smoke'), setting: (k) => '');
  final item = jsonDecode(File(args[0]).readAsStringSync()) as Map<String, dynamic>;
  final a = await e.analyze(item: item, useAi: false, progress: (s) => stdout.writeln('step $s'));
  for (var i = 0; i < a.mods.length; i++) {
    final m = a.mods[i];
    stdout.writeln('${m.en} | T${m.tier}/${m.tierMax} | ${m.candidates.isEmpty ? '-' : '${m.candidates.first['text']} ${m.candidates.first['score']}'} | searchable=${e.searchable(a, i) != null}');
  }
  stdout.writeln('ai-stats: ${a.stats.map((s) => '${s.mod}>=${s.min}').join(', ')}');
  if (args.length > 1) return;
  final r = await e.evaluate(a, [3, 2], useAi: false, progress: (s) => stdout.writeln('step $s'));
  stdout.writeln('total ${r.total} tries ${r.tries} used ${r.used} url ${r.url.substring(0, 80)}');
  for (final l in r.listings.take(5)) {
    stdout.writeln('${l.amount} ${l.currency} ≈ ${l.exalted} ex | ${l.name} | ilvl ${l.ilvl}');
  }
  exit(0);
}
