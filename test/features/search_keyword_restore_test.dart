import 'package:daidai_app/core/network/api_endpoints.dart';
import 'package:daidai_app/core/network/dio_client.dart';
import 'package:daidai_app/features/envs/views/env_list_page.dart';
import 'package:daidai_app/features/logs/views/log_list_page.dart';
import 'package:daidai_app/features/scripts/views/script_list_page.dart';
import 'package:daidai_app/features/subscriptions/views/subscription_list_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/fake_http_adapter.dart';

/// APP #33：列表的 provider 是全局的，离开页面后关键词还在，搜索框却是新建的空框 ——
/// 列表被筛着、搜索框是空的，也没有清空按钮。返回页面时搜索框要显示生效中的关键词。
void main() {
  /// 每次请求的路径与 query，按到达顺序。
  late List<(String, Map<String, dynamic>)> requests;

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    FlutterSecureStorage.setMockInitialValues({});
    DioClient.instance.setBaseUrl('https://panel.test');
    requests = [];
    DioClient.instance.dio.httpClientAdapter = FakeHttpAdapter((options) {
      requests.add((options.path, Map.of(options.queryParameters)));
      return jsonResponse({'data': <Object>[], 'total': 0});
    });
  });

  Future<void> pumpFrames(WidgetTester tester, [int count = 20]) async {
    for (var i = 0; i < count; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
  }

  Future<ProviderContainer> newContainer(WidgetTester tester) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final container = ProviderContainer();
    addTearDown(container.dispose);
    return container;
  }

  /// provider 放在外面的 container 里，换掉 home 就等于离开 / 返回页面。
  Future<void> show(
    WidgetTester tester,
    ProviderContainer container,
    Widget home,
  ) async {
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(home: home),
      ),
    );
    await pumpFrames(tester);
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  }

  String searchText(WidgetTester tester) =>
      tester.widget<TextField>(find.byType(TextField)).controller!.text;

  final pages =
      <String, (Widget, String Function(ProviderContainer), IconData)>{
        '环境变量': (
          const EnvListPage(),
          (c) => c.read(envListProvider).keyword,
          Icons.clear,
        ),
        '日志': (
          const LogListPage(),
          (c) => c.read(logListProvider).keyword,
          Icons.cancel_rounded,
        ),
        '脚本': (
          const ScriptListPage(),
          (c) => c.read(scriptProvider).keyword,
          Icons.clear,
        ),
        '订阅': (
          const SubscriptionListPage(),
          (c) => c.read(subscriptionListProvider).keyword,
          Icons.clear,
        ),
      };

  for (final MapEntry(key: name, value: (page, keywordOf, clearIcon))
      in pages.entries) {
    testWidgets('$name：离开再返回，搜索框恢复生效中的关键词，并能清空', (tester) async {
      final container = await newContainer(tester);
      await show(tester, container, page);
      await tester.enterText(find.byType(TextField), 'JD');
      await tester.pump(const Duration(milliseconds: 350));
      await pumpFrames(tester);
      expect(keywordOf(container), 'JD');

      await show(tester, container, const SizedBox());
      await show(tester, container, page);
      expect(searchText(tester), 'JD');

      await tester.tap(find.byIcon(clearIcon));
      await tester.pump(const Duration(milliseconds: 400));
      await pumpFrames(tester);
      expect(searchText(tester), '');
      expect(keywordOf(container), '');

      await close(tester);
    });
  }

  for (final name in ['日志', '订阅']) {
    testWidgets('$name：防抖期内点清空，旧关键词不会再写回去', (tester) async {
      final (page, keywordOf, clearIcon) = pages[name]!;
      final container = await newContainer(tester);
      await show(tester, container, page);
      await tester.enterText(find.byType(TextField), 'JD');
      // 还在 300ms 防抖期内就点清空。
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(find.byIcon(clearIcon));
      await tester.pump(const Duration(milliseconds: 400));
      await pumpFrames(tester);

      expect(keywordOf(container), '');
      expect(requests.where((r) => r.$2['keyword'] == 'JD'), isEmpty);

      await close(tester);
    });
  }

  testWidgets('单任务日志页用自己的 provider：不带入「日志」标签页的关键词，也不改它', (tester) async {
    final container = await newContainer(tester);
    container.read(logListProvider.notifier).setKeyword('JD');
    // 与 app_router 的 /tasks/:id/logs 同样的嵌套作用域。
    await show(
      tester,
      container,
      ProviderScope(
        overrides: [logListProvider.overrideWith((ref) => LogListNotifier())],
        child: const LogListPage(taskId: 12, taskName: '京东签到'),
      ),
    );

    expect(searchText(tester), '');
    final taskQueries = requests.where(
      (r) => r.$1 == ApiEndpoints.logs && r.$2['task_id'] == '12',
    );
    expect(taskQueries, isNotEmpty);
    expect(taskQueries.every((r) => !r.$2.containsKey('keyword')), isTrue);
    expect(container.read(logListProvider).keyword, 'JD');

    await close(tester);
  });
}
