// 版面截圖:用固定資料把三個畫面畫成 PNG(test/goldens/),方便不開程式就檢查版面。
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:poe2_price/engine.dart';
import 'package:poe2_price/main.dart';

Future<void> loadFont(String family, String path) async {
  final f = File(path);
  if (!f.existsSync()) return;
  final l = FontLoader(family)..addFont(Future.value(ByteData.view(f.readAsBytesSync().buffer)));
  await l.load();
}

Analysis sampleAnalysis() {
  const lines = ['增加 38% 護甲值', '增加 41% 閃避值', '+134 最大生命', '+2 所有投射物技能等級', '+27 力量', '+14% 冰冷抗性'];
  const tiers = [3, 2, 2, 2, 3, 7], maxes = [7, 7, 9, 3, 8, 8];
  final mods = [
    for (var i = 0; i < lines.length; i++)
      Mod(lines[i], lines[i], 'explicit', tiers[i])
        ..tierMax = maxes[i]
        ..candidates = [{'id': 'explicit.stat_$i', 'text': '', 'score': 1.0}]
  ];
  return Analysis({'rarity': 'rare', 'name': '', 'base_type': 'Jade Amulet', 'ilvl': 81, 'category': 'accessory.amulet', 'base_known': true}, mods,
      [Stat(mod: 3, id: 'explicit.stat_3', min: 2, why: '弓弩技能的核心詞綴'), Stat(mod: 2, id: 'explicit.stat_2', min: 113, why: 'T2 高階生命')],
      '+2 投射物技能等級配高生命,弓弩職業的熱門項鍊。', false, {});
}

PriceResult sampleResult() {
  const rows = [(2, 'chaos', 'Eagle Locket Bloodstone Amulet', 79), (5, 'chaos', 'Sol Gorget Solar Amulet', 81), (10, 'chaos', 'Rage Choker Stellar Amulet', 79), (15, 'chaos', 'Rune Scarab Gold Amulet', 80), (20, 'chaos', 'Plague Heart Bloodstone Amulet', 76), (1, 'divine', 'Gloom Heart Crimson Amulet', 83), (1, 'divine', 'Hate Braid Crimson Amulet', 79), (1, 'divine', 'Honour Charm Gold Amulet', 81), (2, 'divine', 'Hate Pendant Stellar Amulet', 81), (3, 'divine', 'Bramble Rosary Azure Amulet', 80)];
  const rates = {'exalted': 1.0, 'divine': 370.0, 'chaos': 21.0};
  return PriceResult([for (final (a, c, n, l) in rows) Listing(a, c, a * rates[c]!, n, l)], 32, 2, {3: 2, 2: 113}, [3, 2, 5],
      Verdict('1 神聖石', '200 崇高石', '中', '(示例)同條件多數開價 1–2 神聖石;你的生命和投射物等級屬於中上,但只有一條抗性。', '最便宜兩件可能是釣魚價'),
      'https://www.pathofexile.com/trade2', Map.of(rates), false);
}

void main() {
  testWidgets('layout screenshots', (t) async {
    for (final fam in ['PingFang TC', 'Roboto', '.SF NS', 'Menlo']) {
      await loadFont(fam, '/Library/Fonts/Arial Unicode.ttf');
    }
    await loadFont('MaterialIcons', Platform.environment['MATERIAL_ICONS'] ?? '');
    t.view.physicalSize = const Size(2240, 1560);
    t.view.devicePixelRatio = 2;
    final app = AppState(Directory.systemTemp)..cfg = {'key': 'x'};
    await t.pumpWidget(PriceApp(app));
    await t.pump();
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/1_home.png'));
    app
      ..analysis = sampleAnalysis()
      ..order = [3, 2]
      ..statusKey = 'adjust';
    app.refresh();
    await t.pump();
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/2_item.png'));
    app
      ..result = sampleResult()
      ..statusKey = 'done';
    app.refresh();
    await t.pump();
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/3_result.png'));
    final ctx = t.element(find.byType(Home));
    showDialog<bool>(context: ctx, builder: (_) => ClipPreview(app, File('test/sample_item.txt').readAsStringSync()));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/5_clip_confirm.png'));
    Navigator.of(ctx).pop();
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    await t.tap(find.text('設定'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/4_settings.png'));
  });
}
