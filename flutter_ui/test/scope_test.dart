import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:guokit_im/guokit_im.dart';
import 'package:guokit_im_ui/guokit_im_ui.dart';

GuokitIm _im() => GuokitIm(ImConfig(
  baseUrl: 'http://127.0.0.1:1',
  tokenProvider: () async => ImToken('t', DateTime.now().toUtc().add(const Duration(days: 1))),
  store: MemoryImStore(),
  disconnectInBackground: false,
));

void main() {
  testWidgets('皮肤默认取宿主主色，GuokitImUi.theme 覆盖宿主扩展', (tester) async {
    late ImUiResolvedTheme resolved;
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.teal),
        extensions: const [ImUiTheme(bubbleRadius: 20, avatarSize: 36)],
      ),
      home: GuokitImUi(
        im: _im(),
        theme: const ImUiTheme(bubbleRadius: 8),
        child: Builder(builder: (context) {
          resolved = GuokitImUi.themeOf(context);
          return const SizedBox();
        }),
      ),
    ));
    final scheme = ColorScheme.fromSeed(seedColor: Colors.teal);
    expect(resolved.myBubbleColor, scheme.primary);
    expect(resolved.bubbleRadius, 8);
    expect(resolved.avatarSize, 36);
  });

  testWidgets('不在 GuokitImUi 下面取配置会报错', (tester) async {
    Object? error;
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (context) {
      try {
        GuokitImUi.of(context);
      } catch (e) {
        error = e;
      }
      return const SizedBox();
    })));
    expect(error, isA<FlutterError>());
  });
}
