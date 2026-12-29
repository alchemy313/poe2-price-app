// PoE2 估價小幫手:介面與平台功能(截圖、剪貼簿、全域快捷鍵、設定存檔)。
// 版式照官方集市:冷黑底、純黑面板、深灰條列、棕色頁籤、深藍搜尋鈕。
import 'dart:convert';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hotkey_manager/hotkey_manager.dart';
import 'package:path_provider/path_provider.dart';
import 'package:screen_capturer/screen_capturer.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:window_manager/legacy.dart';

import 'engine.dart';
import 'knowledge.dart';
import 'strings.dart';

// ---- 配色(取自官方集市)
const cBg = Color(0xFF0E1115), cPanel = Color(0xF20A0A0A), cRow = Color(0xFF1E2124), cRow2 = Color(0xFF14171A);
const cLine = Color(0xFF2E3237), cTxt = Color(0xFFE2E2E2), cDim = Color(0xFFA6A6A6), cFaint = Color(0xFF6A6D70);
const cTan = Color(0xFFA38D6D), cCream = Color(0xFFFFF8E1), cGold = Color(0xFFE9CF9F);
const cBrown = Color(0xFF5A3806), cBrownHi = Color(0xFF8A5609), cNavy = Color(0xFF0F304D), cNavyHi = Color(0xFF4C4C7D);
const cMod = Color(0xFF8888FF), cRare = Color(0xFFFFFF77), cUnique = Color(0xFFAF6025);
const cGood = Color(0xFF7FBF7A), cWarn = Color(0xFFD9A441), cBad = Color(0xFFC8553D);
// 字體:Windows 用微軟雅黑 UI(筆畫比正黑體粗、小字清楚,繁簡都有),macOS 用蘋方。
const fallbackFonts = ['Microsoft YaHei UI', 'Microsoft YaHei', 'PingFang SC', 'PingFang TC', 'Microsoft JhengHei UI', 'Segoe UI'];
final String? baseFont = Platform.isWindows ? 'Microsoft YaHei UI' : null;
// Windows 上小字容易發糊,整體放大一成
final double textScale = Platform.isWindows ? 1.1 : 1.0;

final navKey = GlobalKey<NavigatorState>(); // 讓快捷鍵觸發的動作也能跳出視窗

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await windowManager.ensureInitialized();
  await hotKeyManager.unregisterAll();
  final dir = await getApplicationSupportDirectory();
  final app = AppState(dir);
  await app.load();
  windowManager.waitUntilReadyToShow(
    const WindowOptions(size: Size(1120, 780), minimumSize: Size(760, 560), center: true, backgroundColor: cBg, title: 'PoE2 估價小幫手'),
    () async {
      await windowManager.show();
      await windowManager.setAlwaysOnTop(true);
    },
  );
  runApp(PriceApp(app));
  app.bindHotkeys();
}

// ============================================================ 狀態
class AppState extends ChangeNotifier {
  AppState(this.dir) {
    engine = Engine(cacheDir: Directory('${dir.path}/cache'), setting: (k) => cfg[k] ?? '');
  }

  final Directory dir;
  late final Engine engine;
  Map<String, String> cfg = {};
  List<String> leagueList = [defaultLeague];

  bool busy = false;
  int step = 0; // 1–4:目前進行到哪個階段
  Analysis? analysis;
  List<int> order = [];
  PriceResult? result;
  AppError? error;
  String statusKey = 'ready';
  bool showAll = false;
  bool useReq = true; // 搜尋時要不要限制需求等級
  bool useBase = true; // 搜尋時要不要鎖定同底材

  bool get hans => cfg['lang'] == 'zh-Hans';
  String t(String k, [Map<String, Object?> args = const {}]) {
    var s = (strings[k] ?? [k, k])[hans ? 1 : 0];
    args.forEach((a, v) => s = s.replaceAll('{$a}', '$v'));
    return s;
  }

  File get _file => File('${dir.path}/config.json');

  Future<void> load() async {
    try {
      cfg = (jsonDecode(await _file.readAsString()) as Map).map((k, v) => MapEntry('$k', '$v'));
    } catch (_) {
      cfg = {};
    }
    engine.leagues().then((l) {
      leagueList = l;
      notifyListeners();
    });
  }

  Future<void> saveCfg(Map<String, String> next) async {
    cfg = next;
    await dir.create(recursive: true);
    await _file.writeAsString(const JsonEncoder.withIndent(' ').convert(cfg));
    notifyListeners();
  }

  Future<void> setLang(String l) => saveCfg({...cfg, 'lang': l});

  // ---- 快捷鍵
  HotKey hotkey(String which) {
    try {
      final s = cfg['hk_$which'];
      if (s != null && s.isNotEmpty) return HotKey.fromJson(jsonDecode(s) as Map<String, dynamic>);
    } catch (_) {}
    return HotKey(key: which == 'shot' ? PhysicalKeyboardKey.f8 : PhysicalKeyboardKey.f9, scope: HotKeyScope.system);
  }

  Future<void> bindHotkeys() async {
    try {
      await hotKeyManager.unregisterAll();
      await hotKeyManager.register(hotkey('shot'), keyDownHandler: (_) => capture());
      await hotKeyManager.register(hotkey('clip'), keyDownHandler: (_) => fromClipboard());
    } catch (_) {} // 註冊不了(被占用或沒權限)就只用按鈕
  }

  // ---- 輸入
  void _fail(AppError e) {
    busy = false;
    step = 0;
    error = e;
    statusKey = 'failed';
    notifyListeners();
  }

  Future<void> _analyze({Uint8List? image, String mime = 'png', String? text}) async {
    if (busy) return;
    busy = true;
    error = null;
    analysis = null;
    result = null;
    order = [];
    showAll = false;
    useReq = true;
    useBase = true;
    engine.resetUsage();
    step = 1;
    statusKey = 's1';
    notifyListeners();
    windowManager.show();
    try {
      final a = await engine.analyze(image: image, mime: mime, text: text, progress: (s) {
        step = s;
        statusKey = 's$s';
        notifyListeners();
      });
      analysis = a;
      order = [for (final s in a.stats) s.mod];
      busy = false;
      step = 0;
      statusKey = 'adjust';
      notifyListeners();
      if (cfg['auto'] == '1') search();
    } on AppError catch (e) {
      _fail(e);
    } catch (e) {
      _fail(AppError('other', '$e'));
    }
  }

  bool _confirming = false;

  Future<void> fromClipboard() async {
    if (busy || _confirming) return;
    final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text ?? '';
    if (text.trim().length < 20) return _fail(AppError('clip'));
    // 先把剪貼簿裡的內容排好給使用者看,確認了才花錢估價
    final ctx = navKey.currentContext;
    if (ctx != null) {
      _confirming = true;
      try {
        await windowManager.show();
        await windowManager.focus();
      } catch (_) {}
      // ignore: use_build_context_synchronously
      final ok = await showDialog<bool>(context: ctx, builder: (_) => ClipPreview(this, text));
      _confirming = false;
      if (ok != true) return;
    }
    await _analyze(text: text);
  }

  Future<void> fromFile() async {
    if (busy) return;
    final f = await openFile(acceptedTypeGroups: [const XTypeGroup(label: 'Image', extensions: ['png', 'jpg', 'jpeg', 'webp'])]);
    if (f == null) return;
    final ext = f.name.split('.').last.toLowerCase();
    await _analyze(image: await f.readAsBytes(), mime: ext == 'jpg' ? 'jpeg' : ext);
  }

  Future<void> capture() async {
    if (busy) return;
    final path = '${Directory.systemTemp.path}/poe2_price_shot.png';
    try {
      if (Platform.isMacOS && !await screenCapturer.isAccessAllowed()) {
        await screenCapturer.requestAccess();
        return _fail(AppError('shot'));
      }
      await windowManager.hide();
      final f = File(path);
      if (f.existsSync()) f.deleteSync();
      final data = await screenCapturer.capture(mode: CaptureMode.region, imagePath: path, copyToClipboard: false, silent: true);
      await windowManager.show();
      final bytes = data?.imageBytes ?? (f.existsSync() ? await f.readAsBytes() : null);
      if (bytes == null || bytes.isEmpty) {
        statusKey = 'ready';
        notifyListeners();
        return; // 使用者按 Esc 取消
      }
      await _analyze(image: bytes);
    } catch (e) {
      await windowManager.show();
      _fail(AppError('shot', '$e'));
    }
  }

  // ---- 調整優先級
  void edit(String op, int i) {
    if (busy) return;
    if (op == 'add') {
      order.add(i);
    } else if (op == 'del') {
      order.remove(i);
    } else {
      final k = order.indexOf(i), j = op == 'up' ? k - 1 : k + 1;
      if (j >= 0 && j < order.length) {
        final x = order[k];
        order[k] = order[j];
        order[j] = x;
      }
    }
    notifyListeners();
  }

  Future<void> search() async {
    final a = analysis;
    if (busy || a == null) return;
    busy = true;
    error = null;
    step = 3;
    statusKey = 's3';
    notifyListeners();
    try {
      result = await engine.evaluate(a, List.of(order), useReq: useReq, useBase: useBase, progress: (s) {
        step = s;
        statusKey = 's$s';
        notifyListeners();
      });
      busy = false;
      step = 0;
      statusKey = 'done';
      notifyListeners();
    } on AppError catch (e) {
      _fail(e);
    } catch (e) {
      _fail(AppError('other', '$e'));
    }
  }

  void refresh() => notifyListeners();

  void reset() {
    if (busy) return;
    analysis = null;
    result = null;
    order = [];
    error = null;
    statusKey = 'ready';
    notifyListeners();
  }

  String money(double? ex) {
    if (ex == null) return '?';
    final d = result?.rates['divine'] ?? 370;
    return ex >= d ? '${(ex / d).toStringAsFixed(2)} ${t('u_div')}' : '${ex.round()} ${t('u_ex')}';
  }
}

String hotkeyLabel(HotKey h) {
  const names = {HotKeyModifier.control: 'Ctrl', HotKeyModifier.alt: 'Alt', HotKeyModifier.shift: 'Shift', HotKeyModifier.meta: 'Cmd', HotKeyModifier.fn: 'Fn'};
  String key;
  try {
    key = h.logicalKey.keyLabel;
  } catch (_) {
    key = h.physicalKey.debugName ?? '?';
  }
  return [...?h.modifiers?.map((m) => names[m] ?? m.name), key.toUpperCase()].join('+');
}

// ============================================================ 介面
class PriceApp extends StatelessWidget {
  const PriceApp(this.app, {super.key});
  final AppState app;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      navigatorKey: navKey,
      title: 'PoE2 估價小幫手',
      theme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: cBg,
        fontFamily: baseFont,
        fontFamilyFallback: fallbackFonts,
        textTheme: const TextTheme(bodyMedium: TextStyle(fontSize: 13, color: cTxt, height: 1.45)),
        colorScheme: const ColorScheme.dark(primary: cGold, surface: Color(0xFF0A0A0A)),
        scrollbarTheme: const ScrollbarThemeData(thumbColor: WidgetStatePropertyAll(cLine), thickness: WidgetStatePropertyAll(6)),
        tooltipTheme: const TooltipThemeData(decoration: BoxDecoration(color: Colors.black, border: Border.fromBorderSide(BorderSide(color: cLine))), textStyle: TextStyle(color: cTxt, fontSize: 12)),
      ),
      builder: (context, child) => MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)), child: child!),
      home: ListenableBuilder(listenable: app, builder: (context, _) => Home(app)),
    );
  }
}

class Home extends StatelessWidget {
  const Home(this.app, {super.key});
  final AppState app;

  @override
  Widget build(BuildContext context) {
    final t = app.t;
    return Scaffold(
      body: Column(children: [
        // 頂部:標題 + 狀態
        Container(
          color: Colors.black,
          padding: const EdgeInsets.fromLTRB(18, 10, 18, 10),
          child: Row(children: [
            Text(t('title'), style: const TextStyle(color: cGold, fontSize: 17, fontWeight: FontWeight.w700, letterSpacing: 2)),
            const Spacer(),
            if (app.busy) const Padding(padding: EdgeInsets.only(right: 8), child: SizedBox(width: 12, height: 12, child: CircularProgressIndicator(strokeWidth: 1.6, color: cGold))),
            Text(t(app.statusKey), style: TextStyle(color: app.statusKey == 'failed' ? cBad : cTan, fontSize: 12.5)),
          ]),
        ),
        // 三個入口:做成一般按鈕(不是頁籤),按了就執行
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 14, 18, 12),
          child: Row(children: [
            ActionBtn(icon: Icons.crop_free, label: t('a_shot'), hotkey: hotkeyLabel(app.hotkey('shot')), primary: true, onTap: app.busy ? null : app.capture),
            const SizedBox(width: 8),
            ActionBtn(icon: Icons.content_paste, label: t('a_clip'), hotkey: hotkeyLabel(app.hotkey('clip')), onTap: app.busy ? null : app.fromClipboard),
            const SizedBox(width: 8),
            ActionBtn(icon: Icons.image_outlined, label: t('a_file'), onTap: app.busy ? null : app.fromFile),
            const Spacer(),
            ActionBtn(label: app.hans ? '繁體' : '简体', small: true, onTap: () => app.setLang(app.hans ? 'zh-Hant' : 'zh-Hans')),
            const SizedBox(width: 8),
            ActionBtn(icon: Icons.settings, label: t('settings'), small: true, onTap: () => showDialog(context: context, builder: (_) => SettingsDialog(app))),
          ]),
        ),
        // 內容面板
        Expanded(
          child: Container(
            margin: const EdgeInsets.fromLTRB(18, 0, 18, 16),
            decoration: BoxDecoration(color: cPanel, border: Border.all(color: cRow)),
            child: LayoutBuilder(builder: (context, c) {
              final left = SingleChildScrollView(padding: const EdgeInsets.all(14), child: ItemPane(app));
              final right = SingleChildScrollView(padding: const EdgeInsets.all(14), child: ResultPane(app));
              if (c.maxWidth < 820) return SingleChildScrollView(child: Column(children: [ItemPane(app).pad(14), ResultPane(app).pad(14)]));
              return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(flex: 46, child: left), Expanded(flex: 54, child: right)]);
            }),
          ),
        ),
      ]),
    );
  }
}

extension on Widget {
  Widget pad(double v) => Padding(padding: EdgeInsets.all(v), child: this);
}

/// 一般按鈕:有邊框、有按下去的感覺;主要動作用深藍底,快捷鍵顯示在右邊的小格裡。
class ActionBtn extends StatefulWidget {
  const ActionBtn({super.key, this.icon, required this.label, this.hotkey, this.onTap, this.primary = false, this.small = false});
  final IconData? icon;
  final String label;
  final String? hotkey;
  final VoidCallback? onTap;
  final bool primary, small;
  @override
  State<ActionBtn> createState() => _ActionBtnState();
}

class _ActionBtnState extends State<ActionBtn> {
  bool hover = false, down = false;
  @override
  Widget build(BuildContext context) {
    final off = widget.onTap == null;
    final bg = off
        ? cRow2
        : widget.primary
            ? (down ? const Color(0xFF0B243A) : (hover ? const Color(0xFF16446F) : cNavy))
            : (down ? const Color(0xFF101214) : (hover ? const Color(0xFF2A2E33) : cRow));
    final edge = off ? cRow : (widget.primary ? cNavyHi : (hover ? cBrownHi : cLine));
    final fg = off ? cFaint : (widget.primary || hover ? Colors.white : cTxt);
    return MouseRegion(
      cursor: off ? SystemMouseCursors.basic : SystemMouseCursors.click,
      onEnter: (_) => setState(() => hover = true),
      onExit: (_) => setState(() => hover = down = false),
      child: GestureDetector(
        onTapDown: (_) => setState(() => down = true),
        onTapUp: (_) => setState(() => down = false),
        onTapCancel: () => setState(() => down = false),
        onTap: widget.onTap,
        child: Container(
          padding: EdgeInsets.symmetric(horizontal: widget.small ? 12 : 16, vertical: widget.small ? 7 : 9),
          decoration: BoxDecoration(color: bg, border: Border.all(color: edge), borderRadius: BorderRadius.circular(4), boxShadow: off || down ? null : const [BoxShadow(color: Colors.black54, blurRadius: 3, offset: Offset(0, 1))]),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            if (widget.icon != null) Padding(padding: const EdgeInsets.only(right: 7), child: Icon(widget.icon, size: widget.small ? 15 : 17, color: fg)),
            Text(widget.label, style: TextStyle(color: fg, fontSize: widget.small ? 13 : 14, fontWeight: FontWeight.w700)),
            if (widget.hotkey != null)
              Container(
                margin: const EdgeInsets.only(left: 10),
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                decoration: BoxDecoration(color: Colors.black38, borderRadius: BorderRadius.circular(3), border: Border.all(color: Colors.white24)),
                child: Text(widget.hotkey!, style: TextStyle(color: off ? cFaint : cGold, fontSize: 12, fontWeight: FontWeight.w700)),
              ),
          ]),
        ),
      ),
    );
  }
}

/// 區塊標題:小方塊 + 字,像集市的「Type Filters」。
class Section extends StatelessWidget {
  const Section(this.title, {super.key, this.trailing});
  final String title;
  final Widget? trailing;
  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 6),
      child: Row(children: [
        Container(width: 9, height: 9, decoration: BoxDecoration(border: Border.all(color: cTxt, width: 1.5)), child: Center(child: Container(width: 3, height: 3, color: cTxt))),
        const SizedBox(width: 8),
        Text(title, style: const TextStyle(color: cCream, fontSize: 13, fontWeight: FontWeight.w700, letterSpacing: 1)),
        const SizedBox(width: 10),
        const Expanded(child: Divider(color: cRow, height: 1)),
        if (trailing != null) Padding(padding: const EdgeInsets.only(left: 10), child: trailing!),
      ]),
    );
  }
}

/// 一條深灰色的列。
class Bar extends StatelessWidget {
  const Bar({super.key, required this.child, this.color = cRow, this.pad = const EdgeInsets.symmetric(horizontal: 10, vertical: 6)});
  final Widget child;
  final Color color;
  final EdgeInsets pad;
  @override
  Widget build(BuildContext context) => Container(margin: const EdgeInsets.only(bottom: 2, left: 17), padding: pad, color: color, child: child);
}

/// 小方格按鈕(像集市的 MIN / MAX 格)。
class Cell extends StatelessWidget {
  const Cell(this.label, {super.key, this.onTap, this.color = cDim, this.bg = const Color(0xFF0A0A0A), this.tip});
  final String label;
  final VoidCallback? onTap;
  final Color color, bg;
  final String? tip;
  @override
  Widget build(BuildContext context) {
    Widget w = Container(
      margin: const EdgeInsets.only(left: 2),
      constraints: const BoxConstraints(minWidth: 26, minHeight: 24),
      padding: const EdgeInsets.symmetric(horizontal: 6),
      alignment: Alignment.center,
      color: bg,
      child: Text(label, style: TextStyle(color: color, fontSize: 12, fontWeight: FontWeight.w700)),
    );
    if (onTap != null) w = MouseRegion(cursor: SystemMouseCursors.click, child: GestureDetector(onTap: onTap, child: w));
    return tip == null ? w : Tooltip(message: tip!, child: w);
  }
}

class WideBtn extends StatelessWidget {
  const WideBtn({super.key, required this.label, this.icon, this.onTap, this.navy = true});
  final String label;
  final IconData? icon;
  final VoidCallback? onTap;
  final bool navy;
  @override
  Widget build(BuildContext context) {
    final off = onTap == null;
    return MouseRegion(
      cursor: off ? SystemMouseCursors.basic : SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 8),
          decoration: BoxDecoration(color: off ? cRow2 : (navy ? cNavy : cBrown), border: Border.all(color: off ? cRow : (navy ? cNavyHi : cBrownHi))),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            if (icon != null) Padding(padding: const EdgeInsets.only(right: 7), child: Icon(icon, size: 15, color: off ? cFaint : cTxt)),
            Text(label, style: TextStyle(color: off ? cFaint : cTxt, fontSize: 13, fontWeight: FontWeight.w700, letterSpacing: 1.5)),
          ]),
        ),
      ),
    );
  }
}

// ------------------------------------------------------------ 左欄:裝備與屬性
class ItemPane extends StatelessWidget {
  const ItemPane(this.app, {super.key});
  final AppState app;

  @override
  Widget build(BuildContext context) {
    final t = app.t, a = app.analysis;
    if (a == null) {
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Section(t('how')),
        for (final (key, name, desc) in [
          (hotkeyLabel(app.hotkey('shot')), t('a_shot'), t('how_shot')),
          (hotkeyLabel(app.hotkey('clip')), t('a_clip'), t('how_clip')),
          ('—', t('a_file'), t('how_file')),
        ])
          Bar(
            pad: const EdgeInsets.all(0),
            child: Row(children: [
              Container(width: 150, padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9), child: Text(name, style: const TextStyle(fontWeight: FontWeight.w700))),
              Expanded(child: Text(desc, style: const TextStyle(color: cDim, fontSize: 12.5))),
              Cell(key, color: cGold),
            ]),
          ),
        const SizedBox(height: 10),
        Padding(padding: const EdgeInsets.only(left: 17), child: Text(t('note_win'), style: const TextStyle(color: cFaint, fontSize: 12))),
      ]);
    }
    final it = a.item, rar = '${it['rarity'] ?? 'normal'}';
    final nameColor = {'rare': cRare, 'unique': cUnique, 'magic': cMod}[rar] ?? cTxt;
    final headBg = {'rare': const Color(0xFF33300F), 'unique': const Color(0xFF3A2410), 'magic': const Color(0xFF191C3D)}[rar] ?? cRow;
    final shownName = '${it['name'] ?? ''}'.isNotEmpty ? '${it['name']}' : '${it['rare_name'] ?? ''}';
    final name = [if (shownName.isNotEmpty) shownName, '${it['base_type'] ?? t('unknown')}'].join('\n');
    final why = {for (final s in a.stats) s.mod: s.why};
    final rest = [for (var i = 0; i < a.mods.length; i++) if (!app.order.contains(i)) i];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Section(t('item')),
      Bar(color: headBg, pad: const EdgeInsets.symmetric(horizontal: 10, vertical: 8), child: Text(name, textAlign: TextAlign.center, style: TextStyle(color: nameColor, fontSize: 16, fontWeight: FontWeight.w700, letterSpacing: .8, height: 1.3))),
      Bar(
        color: cRow2,
        child: Column(children: [
          Text('${t('rar_$rar')}${it['ilvl'] != null ? ' · ${t('ilvl')} ${it['ilvl']}' : ''}', style: const TextStyle(color: cDim, fontSize: 12)),
          if (a.summary.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 3), child: Text(a.summary, textAlign: TextAlign.center, style: const TextStyle(color: cTan, fontSize: 12.5))),
        ]),
      ),
      const SizedBox(height: 10),
      if (a.defence != null) ...[
        Padding(
          padding: const EdgeInsets.only(left: 17, bottom: 2),
          child: Row(children: [
            for (final e in a.defence!.values.entries)
              Expanded(
                child: Container(
                  margin: const EdgeInsets.only(right: 2),
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                  color: cRow,
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(t(e.key), style: const TextStyle(color: cTan, fontSize: 12, letterSpacing: 1)),
                    Text('${e.value}', style: const TextStyle(color: cGold, fontSize: 18, fontWeight: FontWeight.w700)),
                  ]),
                ),
              ),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.only(left: 17, bottom: 2),
          child: Text(a.defence!.normalized ? t('def_q20', {'q': a.defence!.quality}) : t('def_base'), style: const TextStyle(color: cFaint, fontSize: 12)),
        ),
        const SizedBox(height: 8),
      ],
      if (a.dps != null) ...[
        Padding(
          padding: const EdgeInsets.only(left: 17, bottom: 2),
          child: Row(children: [
            for (final (k, v) in [('pdps', a.dps!.pdps), ('edps', a.dps!.edps), ('dps', a.dps!.dps)])
              Expanded(
                child: Container(
                  margin: const EdgeInsets.only(right: 2),
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                  color: cRow,
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(t(k), style: const TextStyle(color: cTan, fontSize: 12, letterSpacing: 1)),
                    Text(v.toStringAsFixed(1), style: TextStyle(color: k == 'dps' ? cGold : cTxt, fontSize: 18, fontWeight: FontWeight.w700)),
                  ]),
                ),
              ),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.only(left: 17, bottom: 2),
          child: Text(
              a.dps!.normalized
                  ? t('q20', {'q': a.dps!.quality, 'raw': a.dps!.pdpsRaw.toStringAsFixed(1)})
                  : t('dps_formula', {'aps': a.dps!.aps}),
              style: const TextStyle(color: cFaint, fontSize: 12)),
        ),
        const SizedBox(height: 8),
      ],
      if (rar != 'unique')
        Bar(
          color: cRow2,
          pad: const EdgeInsets.fromLTRB(10, 0, 2, 0),
          child: Row(children: [
            Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: Text('${t('base')} ${it['base_type'] ?? ''}', style: const TextStyle(fontWeight: FontWeight.w700))),
            const SizedBox(width: 10),
            Expanded(
                child: Text(it['base_known'] != true ? t('base_unknown') : (app.useBase ? t('base_on') : t('base_off')),
                    style: TextStyle(color: it['base_known'] == true && app.useBase ? cTan : cFaint, fontSize: 12))),
            if (it['base_known'] == true && !app.busy)
              Cell(app.useBase ? '✕' : '＋', onTap: () {
                app.useBase = !app.useBase;
                app.refresh();
              }),
          ]),
        ),
      if (it['req_level'] is num)
        Bar(
          color: cRow2,
          pad: const EdgeInsets.fromLTRB(10, 0, 2, 0),
          child: Row(children: [
            Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: Text('${t('req')} ${it['req_level']}', style: const TextStyle(fontWeight: FontWeight.w700))),
            const SizedBox(width: 10),
            Expanded(
                child: Text(
                    Engine.reqCap(it) == null ? t('req_end') : (app.useReq ? t('req_on', {'n': Engine.reqCap(it)}) : t('req_off')),
                    style: TextStyle(color: Engine.reqCap(it) != null && app.useReq ? cTan : cFaint, fontSize: 12))),
            if (Engine.reqCap(it) != null && !app.busy)
              Cell(app.useReq ? '✕' : '＋', onTap: () {
                app.useReq = !app.useReq;
                app.refresh();
              }),
          ]),
        ),
      if (it['req_level'] is num) const SizedBox(height: 10),
      Section(t('valuable')),
      if (app.order.isEmpty) Bar(color: cRow2, child: Text(t('none'), style: const TextStyle(color: cFaint, fontSize: 12.5))),
      for (final (n, i) in app.order.indexed)
        Bar(
          pad: const EdgeInsets.fromLTRB(0, 0, 0, 0),
          child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
            Container(width: 28, constraints: const BoxConstraints(minHeight: 34), alignment: Alignment.center, color: cBrown, child: Text('${n + 1}', style: const TextStyle(color: cCream, fontWeight: FontWeight.w700))),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(a.mods[i].text, style: const TextStyle(fontWeight: FontWeight.w700)),
                  if ((why[i] ?? '').isNotEmpty) Text(why[i]!, style: const TextStyle(color: cTan, fontSize: 12)),
                ]),
              ),
            ),
            TierCell(a.mods[i], app),
            if (!app.busy) ...[
              Cell('▲', onTap: () => app.edit('up', i)),
              Cell('▼', onTap: () => app.edit('down', i)),
              Cell('✕', onTap: () => app.edit('del', i)),
            ],
            const SizedBox(width: 2),
          ]),
        ),
      if (rest.isNotEmpty) ...[
        const SizedBox(height: 10),
        Section(t('others')),
        for (final i in rest)
          Bar(
            color: cRow2,
            pad: const EdgeInsets.fromLTRB(10, 0, 2, 0),
            child: Row(children: [
              Expanded(child: Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: Text(a.mods[i].text, style: TextStyle(color: cMod.withValues(alpha: .75))))),
              TierCell(a.mods[i], app),
              if (app.engine.searchable(a, i) != null)
                (app.busy ? const SizedBox() : Cell('＋', onTap: () => app.edit('add', i)))
              else
                Cell(t('na'), color: cFaint),
            ]),
          ),
      ],
      const SizedBox(height: 14),
      Padding(
        padding: const EdgeInsets.only(left: 17),
        child: Row(children: [
          WideBtn(label: app.result == null ? t('go') : t('again'), icon: Icons.search, onTap: app.busy ? null : app.search),
          const SizedBox(width: 6),
          WideBtn(label: t('another'), navy: false, onTap: app.busy ? null : app.reset),
        ]),
      ),
      Padding(padding: const EdgeInsets.only(left: 17, top: 8), child: Text(t('edit'), style: const TextStyle(color: cFaint, fontSize: 12))),
    ]);
  }
}

class TierCell extends StatelessWidget {
  const TierCell(this.m, this.app, {super.key});
  final Mod m;
  final AppState app;
  @override
  Widget build(BuildContext context) {
    if (m.tier == null) return const SizedBox();
    final mx = m.tierMax ?? 0;
    final g = mx > 0 ? tierGoodness(m.tier!, mx) : 0.0;
    final top = m.tier == 1, hi = g >= .7; // 1.0:T1 最好
    return Cell('T${m.tier}${mx > 0 ? '/$mx' : ''}', color: top ? Colors.black : (hi ? cGold : cDim), bg: top ? cGold : const Color(0xFF0A0A0A), tip: app.t('tier_tip'));
  }
}

// ------------------------------------------------------------ 右欄:流程、結論、集市
class ResultPane extends StatelessWidget {
  const ResultPane(this.app, {super.key});
  final AppState app;

  @override
  Widget build(BuildContext context) {
    final t = app.t, r = app.result, a = app.analysis;
    final doneSteps = r != null ? 4 : (a != null ? 2 : 0);
    final children = <Widget>[
      // 流程
      Padding(
        padding: const EdgeInsets.only(left: 17, bottom: 10),
        child: Row(children: [
          for (var n = 1; n <= 4; n++) ...[
            if (n > 1) const Padding(padding: EdgeInsets.symmetric(horizontal: 6), child: Text('›', style: TextStyle(color: cFaint))),
            Text('$n  ${t('p$n')}',
                style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: .6,
                    color: app.busy && app.step == n ? cCream : (n <= doneSteps || (app.busy && n < app.step) ? cGold : cFaint))),
          ],
        ]),
      ),
      if (app.error != null) ErrorBox(app),
      Section(t('verdict')),
    ];
    if (r == null) {
      children.add(Bar(color: cRow2, pad: const EdgeInsets.all(14), child: Text(a == null ? t('wait_0') : t('wait_v'), style: const TextStyle(color: cFaint))));
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children);
    }
    final ps = [for (final l in r.listings) if (l.exalted != null) l.exalted!]..sort();
    double? median;
    if (ps.isNotEmpty) {
      final p = ps.take(10).toList(), m = p.length ~/ 2;
      median = p.length.isOdd ? p[m] : (p[m - 1] + p[m]) / 2;
    }
    Widget box(String label, String value, {Color color = cGold, double size = 22, int flex = 10}) => Expanded(
        flex: flex,
        child: Container(
            margin: const EdgeInsets.only(right: 2),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            color: cRow,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(label, style: const TextStyle(color: cTan, fontSize: 12, letterSpacing: 1)),
              Text(value, style: TextStyle(color: color, fontSize: size, fontWeight: FontWeight.w700)),
            ])));
    final v = r.verdict;
    if (v != null) {
      final cc = {'高': cGood, '中': cWarn, '低': cBad}[v.confidence] ?? cDim;
      children.add(Padding(
          padding: const EdgeInsets.only(left: 17, bottom: 2),
          child: IntrinsicHeight(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [box(t('list'), v.listPrice, size: 24, flex: 12), box(t('quick'), v.quickPrice, color: cTxt, size: 19), box(t('conf'), v.confidence.isEmpty ? '?' : v.confidence, color: cc, size: 19, flex: 6)]))));
      children.add(Bar(color: cRow2, pad: const EdgeInsets.all(10), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(v.reason),
        if (v.warning.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: Text('※ ${v.warning}', style: const TextStyle(color: cWarn, fontSize: 12.5))),
      ])));
    } else if (ps.isNotEmpty) {
      children.add(Padding(
          padding: const EdgeInsets.only(left: 17, bottom: 2),
          child: Row(children: [box(t('third'), app.money(ps[ps.length > 2 ? 2 : ps.length - 1])), box(t('median'), app.money(median), color: cTxt, size: 19), box(t('cheapest'), app.money(ps.first), color: cTxt, size: 19)])));
    } else {
      children.add(Bar(color: cRow2, pad: const EdgeInsets.all(14), child: Text(t('nolist'), style: const TextStyle(color: cDim))));
    }
    // 集市
    final shown = app.showAll ? r.listings : r.listings.take(8).toList();
    children.addAll([
      const SizedBox(height: 12),
      Section(t('market'), trailing: Text('${t('tries', {'n': r.tries})} · ${t('found', {'n': r.total})}', style: const TextStyle(color: cDim, fontSize: 12))),
      if ((r.order.isNotEmpty || r.eqUsed.isNotEmpty || r.reqMax != null || r.base != null || r.baseDropped) && a != null)
        Padding(
          padding: const EdgeInsets.only(left: 17, bottom: 4),
          child: Wrap(spacing: 2, runSpacing: 2, children: [
            if (r.base != null)
              Container(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3), color: cRow, child: Text('${t('base')}  ${r.base}', style: const TextStyle(fontSize: 12, color: cGold, fontWeight: FontWeight.w700))),
            if (r.baseDropped)
              Container(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3), foregroundDecoration: BoxDecoration(border: Border.all(color: cRow)), child: Text(t('base_dropped'), style: const TextStyle(fontSize: 12, color: cWarn))),
            if (r.reqMax != null)
              Container(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3), color: cRow, child: Text(t('req_chip', {'n': r.reqMax}), style: const TextStyle(fontSize: 12, color: cGold, fontWeight: FontWeight.w700))),
            for (final e in r.eqUsed.entries)
              Container(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3), color: cRow, child: Text('${t(e.key)}  ≥ ${e.value}', style: const TextStyle(fontSize: 12, color: cGold, fontWeight: FontWeight.w700))),
            for (final (n, i) in r.order.indexed)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                color: r.used.containsKey(i) ? cRow : Colors.transparent,
                foregroundDecoration: r.used.containsKey(i) ? null : BoxDecoration(border: Border.all(color: cRow)),
                child: Text.rich(TextSpan(children: [
                  TextSpan(text: '${n + 1}  ', style: const TextStyle(color: cGold, fontWeight: FontWeight.w700)),
                  TextSpan(text: '${a.mods[i].text}${r.used[i] != null ? '  ≥ ${r.used[i]}' : ''}', style: TextStyle(color: r.used.containsKey(i) ? cTxt : cFaint, decoration: r.used.containsKey(i) ? null : TextDecoration.lineThrough)),
                ]), style: const TextStyle(fontSize: 12)),
              ),
          ]),
        ),
      for (final (n, l) in shown.indexed)
        Bar(
          color: cRow2,
          pad: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
          child: Row(children: [
            SizedBox(width: 22, child: Text('${n + 1}', textAlign: TextAlign.right, style: const TextStyle(color: cFaint, fontSize: 12))),
            const SizedBox(width: 10),
            SizedBox(width: 110, child: Text(l.amount == null ? '?' : '${_trim(l.amount!)} ${strings.containsKey('cur_${l.currency}') ? t('cur_${l.currency}') : (l.currency ?? '?')}', style: const TextStyle(color: cGold, fontWeight: FontWeight.w700))),
            SizedBox(width: 86, child: Text(app.money(l.exalted), style: const TextStyle(color: cDim, fontSize: 12.5))),
            Expanded(child: Text(l.name, overflow: TextOverflow.ellipsis)),
            if (l.ar != null || l.ev != null || l.es != null)
              Padding(padding: const EdgeInsets.only(right: 10), child: Text([if ((l.ar ?? 0) > 0) '${t('ar')} ${l.ar}', if ((l.ev ?? 0) > 0) '${t('ev')} ${l.ev}', if ((l.es ?? 0) > 0) '${t('es')} ${l.es}'].join(' · '), style: const TextStyle(color: cTan, fontSize: 12))),
            if (l.dps != null) Padding(padding: const EdgeInsets.only(right: 10), child: Text('${(l.pdps ?? 0).round()} + ${(l.edps ?? 0).round()} = ${l.dps!.round()}', style: const TextStyle(color: cTan, fontSize: 12))),
            Text('${l.ilvl ?? ''}', style: const TextStyle(color: cFaint, fontSize: 12)),
          ]),
        ),
      if (r.listings.isEmpty) Bar(color: cRow2, pad: const EdgeInsets.all(14), child: Text(t('nolist'), style: const TextStyle(color: cDim))),
      const SizedBox(height: 8),
      Padding(
        padding: const EdgeInsets.only(left: 17),
        child: Row(children: [
          if (r.listings.length > 8) WideBtn(label: app.showAll ? t('less') : t('more', {'n': r.listings.length}), navy: false, onTap: () {
            app.showAll = !app.showAll;
            app.refresh();
          }),
          const Spacer(),
          WideBtn(label: t('open'), icon: Icons.open_in_new, onTap: () => launchUrl(Uri.parse(r.url), mode: LaunchMode.externalApplication)),
        ]),
      ),
      Padding(
        padding: const EdgeInsets.only(left: 17, top: 10),
        child: Text(t('rates', {'s': r.rateLive ? t('live') : t('manual'), 'd': _trim(r.rates['divine']!), 'c': _trim(r.rates['chaos']!)}), style: const TextStyle(color: cFaint, fontSize: 12)),
      ),
      Padding(
        padding: const EdgeInsets.only(left: 17, top: 3),
        child: Text(
            '${r.instant ? '${t('instant_note')} · ' : ''}${t('tokens', {
                  'i': app.engine.usage[0] + app.engine.usage[1],
                  'c': app.engine.usage[1],
                  'o': app.engine.usage[2],
                  'usd': ((app.engine.usage[0] * 0.3 + app.engine.usage[1] * 0.006 + app.engine.usage[2] * 1.2) / 1e6).toStringAsFixed(4)
                })}',
            style: const TextStyle(color: cFaint, fontSize: 12)),
      ),
    ]);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children);
  }
}

String _trim(num v) => v == v.roundToDouble() ? v.round().toString() : v.toString();

class ErrorBox extends StatefulWidget {
  const ErrorBox(this.app, {super.key});
  final AppState app;
  @override
  State<ErrorBox> createState() => _ErrorBoxState();
}

class _ErrorBoxState extends State<ErrorBox> {
  bool open = false;
  @override
  Widget build(BuildContext context) {
    final app = widget.app, e = app.error!;
    final key = strings.containsKey('err_${e.code}') ? 'err_${e.code}' : 'err_other';
    return Container(
      margin: const EdgeInsets.only(left: 17, bottom: 12),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(color: const Color(0xFF1A0F0E), border: Border.all(color: const Color(0xFF4A1F1A))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text.rich(TextSpan(children: [
          TextSpan(text: '${app.t('failed')}  ', style: const TextStyle(color: Color(0xFFD98A7C), fontWeight: FontWeight.w700)),
          TextSpan(text: app.t(key)),
        ])),
        if (e.detail.isNotEmpty)
          GestureDetector(
            onTap: () => setState(() => open = !open),
            child: Padding(padding: const EdgeInsets.only(top: 5), child: Text('${open ? '▾' : '▸'} ${app.t('detail')}', style: const TextStyle(color: cFaint, fontSize: 12))),
          ),
        if (open) SelectableText(e.detail, style: const TextStyle(color: cDim, fontSize: 12, fontFamily: 'Menlo', fontFamilyFallback: ['Consolas', 'monospace'])),
      ]),
    );
  }
}

// ------------------------------------------------------------ 剪貼簿內容確認
/// 把遊戲裡 Ctrl+C 複製出來的文字排成裝備浮窗的樣子:名稱列、分隔線、屬性置中。
class ClipPreview extends StatelessWidget {
  const ClipPreview(this.app, this.text, {super.key});
  final AppState app;
  final String text;

  static final _sep = RegExp(r'^\s*-{4,}\s*$');
  static final _tag = RegExp(r'\s*\((implicit|rune|enchant|crafted|fractured|desecrated|augmented)\)\s*', caseSensitive: false);
  static final _label = RegExp(r'^([^:：]{1,14})[:：]\s*(.*)$');

  @override
  Widget build(BuildContext context) {
    final t = app.t;
    final sections = <List<String>>[[]];
    for (final raw in text.replaceAll('\r', '').split('\n')) {
      final line = raw.trim();
      if (_sep.hasMatch(line)) {
        if (sections.last.isNotEmpty) sections.add([]);
      } else if (line.isNotEmpty) {
        sections.last.add(line);
      }
    }
    if (sections.last.isEmpty) sections.removeLast();
    // 第一段是標頭:物品類別、稀有度、名稱
    final head = sections.isEmpty ? <String>[] : sections.first;
    var rarity = '';
    final names = <String>[], meta = <String>[];
    for (final l in head) {
      final m = _label.firstMatch(l);
      if (m != null) {
        if (RegExp('rarity|稀有度', caseSensitive: false).hasMatch(m[1]!)) rarity = m[2]!.toLowerCase();
        meta.add(l);
      } else {
        names.add(l);
      }
    }
    final isUnique = RegExp('unique|傳奇|传奇').hasMatch(rarity), isRare = RegExp('rare|稀有').hasMatch(rarity), isMagic = RegExp('magic|魔法').hasMatch(rarity);
    final nameColor = isUnique ? cUnique : (isRare ? cRare : (isMagic ? cMod : cTxt));
    final headBg = isUnique ? const Color(0xFF3A2410) : (isRare ? const Color(0xFF33300F) : (isMagic ? const Color(0xFF191C3D) : cRow));

    Widget line(String l) {
      final tag = _tag.firstMatch(l)?.group(1);
      final body = l.replaceAll(_tag, ' ').trim();
      final m = _label.firstMatch(body);
      final isProp = m != null && m[2]!.isNotEmpty;
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 1.5),
        child: Text.rich(
          TextSpan(children: [
            if (isProp) ...[
              TextSpan(text: '${m[1]}:', style: const TextStyle(color: cDim)),
              TextSpan(text: ' ${m[2]}', style: const TextStyle(color: cTxt, fontWeight: FontWeight.w700)),
            ] else if (m != null)
              TextSpan(text: body, style: const TextStyle(color: cDim))
            else
              TextSpan(text: body, style: const TextStyle(color: cMod)),
            if (tag != null) TextSpan(text: '  $tag', style: const TextStyle(color: cFaint, fontSize: 12)),
          ]),
          textAlign: TextAlign.center,
        ),
      );
    }

    return Dialog(
      backgroundColor: const Color(0xFF0A0A0A),
      shape: const RoundedRectangleBorder(side: BorderSide(color: cLine)),
      insetPadding: const EdgeInsets.all(24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Container(color: Colors.black, padding: const EdgeInsets.fromLTRB(16, 11, 16, 11), child: Text(t('clip_title'), style: const TextStyle(color: cGold, fontSize: 15, fontWeight: FontWeight.w700, letterSpacing: 2))),
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
              child: Container(
                decoration: BoxDecoration(color: const Color(0xFF0E1013), border: Border.all(color: nameColor.withValues(alpha: .45))),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Container(
                    color: headBg,
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    child: Text(names.isEmpty ? '?' : names.join('\n'), textAlign: TextAlign.center, style: TextStyle(color: nameColor, fontSize: 16, fontWeight: FontWeight.w700, height: 1.3)),
                  ),
                  if (meta.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: Text(meta.join('  ·  '), textAlign: TextAlign.center, style: const TextStyle(color: cFaint, fontSize: 12))),
                  for (final s in sections.skip(1)) ...[
                    Padding(padding: const EdgeInsets.symmetric(horizontal: 36, vertical: 6), child: Container(height: 1, color: nameColor.withValues(alpha: .35))),
                    for (final l in s) Padding(padding: const EdgeInsets.symmetric(horizontal: 12), child: line(l)),
                  ],
                  const SizedBox(height: 10),
                ]),
              ),
            ),
          ),
          Padding(padding: const EdgeInsets.fromLTRB(16, 4, 16, 0), child: Text(t('clip_hint'), style: const TextStyle(color: cFaint, fontSize: 12))),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
            child: Row(mainAxisAlignment: MainAxisAlignment.end, children: [
              WideBtn(label: t('cancel'), navy: false, onTap: () => Navigator.pop(context, false)),
              const SizedBox(width: 6),
              WideBtn(label: t('clip_ok'), icon: Icons.check, onTap: () => Navigator.pop(context, true)),
            ]),
          ),
        ]),
      ),
    );
  }
}

// ------------------------------------------------------------ 設定
class SettingsDialog extends StatefulWidget {
  const SettingsDialog(this.app, {super.key});
  final AppState app;
  @override
  State<SettingsDialog> createState() => _SettingsState();
}

class _SettingsState extends State<SettingsDialog> {
  late Map<String, String> d = {...widget.app.cfg};
  final keyCtl = TextEditingController(), sessCtl = TextEditingController();
  late final divCtl = TextEditingController(text: d['divine'] ?? '370'), chaosCtl = TextEditingController(text: d['chaos'] ?? '21');
  late final modelCtl = TextEditingController(text: d['model'] ?? defaultModel);
  late HotKey shot = widget.app.hotkey('shot'), clip = widget.app.hotkey('clip');
  String? recording;
  String err = '';

  AppState get app => widget.app;

  Widget row(String label, Widget control, {String hint = ''}) => Bar(
        pad: EdgeInsets.zero,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            SizedBox(width: 180, child: Padding(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8), child: Text(label, style: const TextStyle(fontWeight: FontWeight.w700)))),
            Expanded(child: Container(color: const Color(0xFF0A0A0A), margin: const EdgeInsets.all(2), child: control)),
          ]),
          if (hint.isNotEmpty) Container(color: cRow2, padding: const EdgeInsets.fromLTRB(10, 3, 10, 5), child: Text(hint, style: const TextStyle(color: cFaint, fontSize: 12))),
        ]),
      );

  Widget field(TextEditingController c, {bool secret = false, String hint = '', bool number = false}) => TextField(
        controller: c,
        obscureText: secret,
        keyboardType: number ? const TextInputType.numberWithOptions(decimal: true) : null,
        style: const TextStyle(fontSize: 13, color: Colors.white),
        cursorColor: cGold,
        decoration: InputDecoration(isDense: true, border: InputBorder.none, contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8), hintText: hint, hintStyle: const TextStyle(color: cFaint, fontSize: 12.5)),
      );

  Widget seg(String key, List<(String, String)> opts, {String fallback = ''}) {
    final cur = d[key] ?? fallback;
    return Row(children: [
      for (final (v, label) in opts)
        Expanded(
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              onTap: () {
                setState(() => d[key] = v);
                if (key == 'lang') app.setLang(v); // 語言一選就生效
              },
              child: Container(
                margin: const EdgeInsets.only(right: 2),
                padding: const EdgeInsets.symmetric(vertical: 7),
                alignment: Alignment.center,
                decoration: BoxDecoration(color: cur == v ? cBrown : cRow, border: Border.all(color: cur == v ? cBrownHi : cRow)),
                child: Text(label, style: TextStyle(color: cur == v ? cCream : cDim, fontSize: 12.5, fontWeight: FontWeight.w700)),
              ),
            ),
          ),
        ),
    ]);
  }

  Widget drop(String key, List<String> items, String fallback) {
    final cur = items.contains(d[key]) ? d[key]! : (items.contains(fallback) ? fallback : items.first);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: DropdownButton<String>(
        value: cur,
        isExpanded: true,
        isDense: true,
        underline: const SizedBox(),
        dropdownColor: cRow,
        style: const TextStyle(fontSize: 13, color: cTxt, fontFamilyFallback: fallbackFonts),
        iconEnabledColor: cDim,
        padding: const EdgeInsets.symmetric(vertical: 7),
        items: [for (final x in items) DropdownMenuItem(value: x, child: Text(x))],
        onChanged: (v) => setState(() => d[key] = v ?? cur),
      ),
    );
  }

  Widget keyRow(String which, HotKey hk) => recording == which
      ? Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Row(children: [
            Expanded(child: Text(app.t('press'), style: const TextStyle(color: cGold, fontSize: 12.5))),
            SizedBox(height: 26, child: HotKeyRecorder(onHotKeyRecorded: (h) => setState(() {
                  if (which == 'shot') {
                    shot = h;
                  } else {
                    clip = h;
                  }
                  recording = null;
                }))),
          ]),
        )
      : Row(children: [
          Expanded(child: Padding(padding: const EdgeInsets.symmetric(horizontal: 8), child: Text(hotkeyLabel(hk), style: const TextStyle(color: cGold, fontWeight: FontWeight.w700)))),
          Cell(app.t('change'), color: cTxt, bg: cRow, onTap: () => setState(() => recording = which)),
        ]);

  Future<void> save() async {
    if (hotkeyLabel(shot) == hotkeyLabel(clip)) return setState(() => err = app.t('same'));
    final next = {...app.cfg, ...d};
    if (keyCtl.text.trim().isNotEmpty) next['key'] = keyCtl.text.trim();
    if (sessCtl.text.trim().isNotEmpty) next['sess'] = sessCtl.text.trim();
    next['divine'] = divCtl.text.trim().isEmpty ? '370' : divCtl.text.trim();
    next['chaos'] = chaosCtl.text.trim().isEmpty ? '21' : chaosCtl.text.trim();
    next['model'] = d['model_mode'] == 'custom' && modelCtl.text.trim().isNotEmpty ? modelCtl.text.trim() : defaultModel;
    next['hk_shot'] = jsonEncode(shot.toJson());
    next['hk_clip'] = jsonEncode(clip.toJson());
    await app.saveCfg(next);
    await app.bindHotkeys();
    app.statusKey = 'saved';
    if (app.error?.code == 'no_key' && next['key']!.isNotEmpty) app.error = null;
    app.refresh();
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final t = app.t;
    final hasKey = (app.cfg['key'] ?? '').isNotEmpty, hasSess = (d['sess'] ?? '').isNotEmpty;
    return Dialog(
      backgroundColor: const Color(0xFF0A0A0A),
      shape: const RoundedRectangleBorder(side: BorderSide(color: cLine)),
      insetPadding: const EdgeInsets.all(24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 620),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Container(color: Colors.black, padding: const EdgeInsets.fromLTRB(16, 11, 16, 11), decoration: null, child: Text(t('settings'), style: const TextStyle(color: cGold, fontSize: 15, fontWeight: FontWeight.w700, letterSpacing: 2))),
          Container(height: 2, color: cBrownHi),
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(14, 12, 16, 8),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Section(t('g_ai')),
                row(t('f_key'), field(keyCtl, secret: true, hint: hasKey ? t('kept') : t('paste')), hint: t('h_key')),
                row(t('f_model'), seg('model_mode', [('', defaultModel), ('custom', t('custom'))])),
                if (d['model_mode'] == 'custom') row(t('f_model2'), field(modelCtl)),
                const SizedBox(height: 10),
                Section(t('g_key')),
                row(t('f_shot'), keyRow('shot', shot)),
                row(t('f_clip'), keyRow('clip', clip)),
                const SizedBox(height: 10),
                Section(t('g_ui')),
                row(t('f_lang'), seg('lang', [('zh-Hant', '繁體中文'), ('zh-Hans', '简体中文')], fallback: 'zh-Hant')),
                row(t('f_auto'), seg('auto', [('', t('auto0')), ('1', t('auto1'))])),
                const SizedBox(height: 10),
                Section(t('g_tr')),
                row(t('f_league'), drop('league', app.leagueList, defaultLeague)),
                row(t('f_status'), seg('status', [('securable', t('o_sec')), ('online', t('o_on')), ('any', t('o_any'))], fallback: 'securable')),
                row(t('f_div'), field(divCtl, number: true)),
                row(t('f_chaos'), field(chaosCtl, number: true)),
                row(
                    t('f_sess'),
                    Row(children: [
                      Expanded(child: field(sessCtl, secret: true, hint: hasSess ? t('kept') : '')),
                      if (hasSess) Cell(t('clear'), color: cTxt, bg: cRow, onTap: () => setState(() => d['sess'] = '')),
                    ]),
                    hint: t('h_sess')),
              ]),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 14),
            child: Row(children: [
              Expanded(child: Text(err.isNotEmpty ? err : t('kb', {'d': knowledgeDate, 'p': knowledgePatch}), style: TextStyle(color: err.isNotEmpty ? cBad : cFaint, fontSize: err.isNotEmpty ? 12.5 : 11.5))),
              WideBtn(label: t('cancel'), navy: false, onTap: () => Navigator.pop(context)),
              const SizedBox(width: 6),
              WideBtn(label: t('save'), onTap: save),
            ]),
          ),
        ]),
      ),
    );
  }
}
