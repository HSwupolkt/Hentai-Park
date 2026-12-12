import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('non-scrollable site tabs ignore the theme start alignment',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(
          tabBarTheme: const TabBarThemeData(
            tabAlignment: TabAlignment.start,
          ),
        ),
        home: DefaultTabController(
          length: 3,
          child: Scaffold(
            appBar: AppBar(
              title: const Text('站点管理'),
              bottom: const TabBar(
                tabAlignment: TabAlignment.fill,
                tabs: [
                  Tab(text: '全部站点'),
                  Tab(text: '内置站点'),
                  Tab(text: '第三方站点'),
                ],
              ),
            ),
          ),
        ),
      ),
    );

    expect(tester.takeException(), isNull);
    expect(find.text('全部站点'), findsOneWidget);
    expect(find.text('内置站点'), findsOneWidget);
    expect(find.text('第三方站点'), findsOneWidget);
  });
}
