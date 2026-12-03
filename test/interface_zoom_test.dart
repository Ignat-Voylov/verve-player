import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:verve/app_settings.dart';
import 'package:verve/widgets/interface_zoom.dart';

// Проверка области попадания при масштабе интерфейса. Нижняя панель
// (и правый край) должны нажиматься при любом масштабе: раньше при
// значениях ниже 100 % вёрстка оказывалась больше окна, и нажатия
// отбрасывались вместе с областью за пределами экрана.
void main() {
  testWidgets('bottom control stays tappable at every scale', (tester) async {
    final settings = AppSettings()..setUiScale(1.25);
    var tapped = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: InterfaceZoom(
          settings: settings,
          child: Scaffold(
            body: Stack(
              children: [
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => tapped++,
                    child: Container(height: 64, color: Colors.red),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    var rect = tester.getRect(find.byType(GestureDetector).last);
    await tester.tapAt(rect.center);
    expect(tapped, 1, reason: '125%');

    settings.setUiScale(1.5);
    await tester.pump();
    rect = tester.getRect(find.byType(GestureDetector).last);
    await tester.tapAt(rect.center);
    expect(tapped, 2, reason: '150%');

    settings.setUiScale(0.75);
    await tester.pump();
    rect = tester.getRect(find.byType(GestureDetector).last);
    await tester.tapAt(rect.center);
    expect(tapped, 3, reason: '75%');
  });
}
