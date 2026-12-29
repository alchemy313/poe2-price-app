// 產生程式圖示:畫一張 1024×1024 的 PNG(test/goldens/icon.png),再由 tool/make_icons.sh 轉成各平台需要的尺寸。
import 'dart:math';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class IconPainter extends CustomPainter {
  @override
  void paint(Canvas c, Size s) {
    final w = s.width;
    // 底:圓角深色方塊(四周留邊,符合 macOS 圖示的比例)
    final box = RRect.fromRectAndRadius(Rect.fromLTWH(w * .098, w * .098, w * .804, w * .804), Radius.circular(w * .18));
    c.drawRRect(box, Paint()..shader = ui.Gradient.linear(Offset(0, w * .1), Offset(0, w * .9), const [Color(0xFF1B1F25), Color(0xFF07080A)]));
    c.drawRRect(box, Paint()..shader = ui.Gradient.radial(Offset(w * .5, w * .42), w * .5, const [Color(0x40E9CF9F), Color(0x00000000)]));
    c.drawRRect(box.deflate(w * .012), Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = w * .016
      ..shader = ui.Gradient.linear(Offset(0, w * .1), Offset(w, w * .9), const [Color(0xFFE9CF9F), Color(0xFF8A5609), Color(0xFF5A3806)], const [0, .5, 1]));

    // 中間:一顆切面寶石(六邊形切工)
    final cx = w * .5, cy = w * .47, r = w * .235;
    Offset p(double deg, double k) => Offset(cx + r * k * cos(deg * pi / 180), cy + r * k * sin(deg * pi / 180));
    final outer = [for (var i = 0; i < 6; i++) p(-90 + i * 60.0, 1)];
    final inner = [for (var i = 0; i < 6; i++) p(-90 + i * 60.0, .52)];
    const facet = [Color(0xFFFFF1C9), Color(0xFFE9CF9F), Color(0xFFB98F3D), Color(0xFF8A5609), Color(0xFFA9792A), Color(0xFFD9B86A)];
    for (var i = 0; i < 6; i++) {
      final j = (i + 1) % 6;
      c.drawPath(Path()..addPolygon([outer[i], outer[j], inner[j], inner[i]], true), Paint()..color = facet[i]);
    }
    c.drawPath(Path()..addPolygon(inner, true), Paint()..shader = ui.Gradient.linear(inner[0], inner[3], const [Color(0xFFFFF8E1), Color(0xFFD9B86A)]));
    final edge = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = w * .006
      ..color = const Color(0xFF3A2504)
      ..strokeJoin = StrokeJoin.round;
    c.drawPath(Path()..addPolygon(outer, true), edge);
    c.drawPath(Path()..addPolygon(inner, true), edge);
    for (var i = 0; i < 6; i++) {
      c.drawLine(outer[i], inner[i], edge);
    }
    // 下方:三條由短到長的橫條,代表由低到高的掛單價
    for (var i = 0; i < 3; i++) {
      final bw = w * (.16 + i * .09), y = w * (.765 + i * .0) ;
      final x0 = cx - w * .23 + i * w * .005;
      final rect = RRect.fromRectAndRadius(Rect.fromLTWH(cx - bw / 2, w * (.745 + i * .042), bw, w * .022), Radius.circular(w * .011));
      c.drawRRect(rect, Paint()..color = Color.lerp(const Color(0xFF8A5609), const Color(0xFFE9CF9F), i / 2)!);
      x0.isNaN || y.isNaN; // (保留變數,無作用)
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

void main() {
  testWidgets('icon', (t) async {
    t.view.physicalSize = const Size(1024, 1024);
    t.view.devicePixelRatio = 1;
    await t.pumpWidget(Center(child: RepaintBoundary(child: SizedBox(width: 1024, height: 1024, child: CustomPaint(painter: IconPainter())))));
    await expectLater(find.byType(RepaintBoundary).first, matchesGoldenFile('goldens/icon.png'));
  });
}
