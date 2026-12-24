import 'dart:async';
import 'dart:convert';

import 'package:daidai_app/core/auth/token_refresher.dart';
import 'package:daidai_app/core/network/api_endpoints.dart';
import 'package:daidai_app/core/network/dio_client.dart';
import 'package:daidai_app/core/network/sse_client.dart';
import 'package:daidai_app/core/storage/secure_storage.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../../support/fake_http_adapter.dart';
import '../../support/fake_sse_http_client.dart';

/// SSE 走 `package:http`，**完全不经过 dio 与 AuthInterceptor**。
/// 改造前这里的 401 只会弹一句「认证失败」，不续期 ——
/// 而「开着实时日志看任务跑半小时」正是 access token 过期的高发场景。
///
/// 这组用例钉的是：401 → 续期 → 带新 token 重连 → 用户无感；
/// 以及「不能无限重试」和「额度要还」这两条边界。
void main() {
  const streamPath = '/api/v1/logs/1/stream';
  const refreshPath = ApiEndpoints.refresh;

  late int sessionExpiredCalls;

  setUp(() async {
    // 凭据按面板分片后（issue #13，v1.3.7）key 带 scope，裸 key 会一律读成 null。
    // setBaseUrl 必须排在写 token 之前 —— 它就是切 scope 的地方。
    FlutterSecureStorage.setMockInitialValues({});
    DioClient.instance.setBaseUrl('https://panel.test');
    await SecureStorage.saveTokens(
      accessToken: 'access-old',
      refreshToken: 'refresh-1',
    );
    TokenRefresher.instance.resetForTest();
    sessionExpiredCalls = 0;
    TokenRefresher.instance.onSessionExpired = () => sessionExpiredCalls++;
  });

  tearDown(() => TokenRefresher.instance.resetForTest());

  test('401 → 续期 → 带新 token 重连 → 事件照常送达，页面看不到任何错误', () async {
    final refreshAdapter = FakeHttpAdapter(
      (_) => jsonResponse({'access_token': 'access-new'}),
    );
    final httpClient = FakeSseHttpClient((request) {
      if (request.headers['Authorization'] == 'Bearer access-new') {
        return sseResponse('data: 第一行\n\nevent: done\ndata: finished\n\n');
      }
      return emptyResponse(401);
    });

    final client = SseClient(
      httpClientFactory: () => httpClient,
      rawDioFactory: () => dioWithAdapter(refreshAdapter),
    );

    final events = <SseEvent>[];
    final errors = <dynamic>[];
    var reconnects = 0;

    await client.connect(
      path: streamPath,
      onEvent: events.add,
      onError: errors.add,
      onReconnect: () => reconnects++,
    );
    await Future<void>.delayed(const Duration(milliseconds: 200));

    expect(httpClient.requests.length, 2, reason: '原连接 + 续期后重连各一次');
    expect(httpClient.requests.first.authorization, 'Bearer access-old');
    expect(httpClient.requests.last.authorization, 'Bearer access-new');
    expect(refreshAdapter.countOf(refreshPath), 1);
    expect(await SecureStorage.getAccessToken(), 'access-new');
    expect(events.map((e) => e.data), containsAll(<String>['第一行', 'finished']));
    expect(errors, isEmpty, reason: '续期成功就该是无感的，页面不该收到任何错误');
    expect(sessionExpiredCalls, 0, reason: '续期成功不能把用户踢去登录页');
    expect(
      reconnects,
      1,
      reason: '服务端会重放整段历史，页面必须收到 onReconnect 才能去重',
    );

    client.close();
  });

  test('重连后又 401：不再续期，抛 SseAuthFailure 并清会话', () async {
    // 突变验证锚点：删掉 sse_client.dart 里 `_refreshRetryUsed` 的判断，
    // 就会变成 401 → 续期 → 401 → 续期的无限循环，
    // 下面的「刷新只有一次、连接只有两次」会同时红。
    final refreshAdapter = FakeHttpAdapter(
      (_) => jsonResponse({'access_token': 'access-new'}),
    );
    final httpClient = FakeSseHttpClient((_) => emptyResponse(401));

    final client = SseClient(
      httpClientFactory: () => httpClient,
      rawDioFactory: () => dioWithAdapter(refreshAdapter),
    );

    final errors = <dynamic>[];
    await client.connect(
      path: streamPath,
      onEvent: (_) {},
      onError: errors.add,
    );
    await Future<void>.delayed(const Duration(milliseconds: 200));

    expect(refreshAdapter.countOf(refreshPath), 1, reason: '不能反复续期');
    expect(httpClient.requests.length, 2, reason: '原连接 + 一次重连，不能有第三次');
    expect(errors.single, isA<SseAuthFailure>());
    expect(sessionExpiredCalls, 1, reason: '会话确实死了，要走和 REST 一样的跳登录页');
    expect(await SecureStorage.getAccessToken(), isNull);
    expect(await SecureStorage.getRefreshToken(), isNull);

    client.close();
  });

  test('refresh token 也过期：不重连，直接判会话失效', () async {
    final refreshAdapter = FakeHttpAdapter(
      (_) => jsonResponse({'error': 'refresh token 也过期了'}, status: 401),
    );
    final httpClient = FakeSseHttpClient((_) => emptyResponse(401));

    final client = SseClient(
      httpClientFactory: () => httpClient,
      rawDioFactory: () => dioWithAdapter(refreshAdapter),
    );

    final errors = <dynamic>[];
    await client.connect(
      path: streamPath,
      onEvent: (_) {},
      onError: errors.add,
    );
    await Future<void>.delayed(const Duration(milliseconds: 200));

    expect(httpClient.requests.length, 1, reason: '续期都失败了就不该再连');
    expect(errors.single, isA<SseAuthFailure>());
    expect(sessionExpiredCalls, 1);
    expect(await SecureStorage.getAccessToken(), isNull);

    client.close();
  });

  test('一次成功连接之后续期额度归还：第二次过期还能再续一次', () async {
    // 这条钉的是「用户挂着日志看两小时」的场景：
    // 长连接会反复重连（服务端 done:reconnect / 超时），
    // 额度不还的话一次会话只允许续期一次，第二次过期就直接掉线。
    var refreshCount = 0;
    final refreshAdapter = FakeHttpAdapter((_) {
      refreshCount++;
      return jsonResponse({'access_token': 'access-$refreshCount'});
    });

    // ⚠️ 这个假 client 必须按**第几次连接**回，不能按 token 回。
    // 本场景里第 1、2 次连接带的是同一个 access-old（1s 后重连时本地 token
    // 还没换），但要求的响应不同：第 1 次 200 + done:reconnect，第 2 次才 401。
    // 按 token 分支的话第 2 次会拿到和第 1 次一样的 done:reconnect，
    // 于是每秒重连一次、永远等不到 401，一次续期都不会发生。
    const reconnectFrame = 'event: done\ndata: reconnect\n\n';
    var connectCount = 0;
    final httpClient = FakeSseHttpClient((_) {
      connectCount++;
      switch (connectCount) {
        case 1: // access-old 连上，服务端要求重连
        case 3: // 第一次续期后连上，服务端再次要求重连
          return sseResponse(reconnectFrame);
        case 2: // 重连时 access-old 已过期
        case 4: // 重连时 access-1 也过期了 —— 全靠额度归还才能再续一次
          return emptyResponse(401);
        default:
          return sseResponse('data: 第二次续期后的日志\n\n');
      }
    });

    final client = SseClient(
      httpClientFactory: () => httpClient,
      rawDioFactory: () => dioWithAdapter(refreshAdapter),
    );

    final events = <SseEvent>[];
    final errors = <dynamic>[];
    await client.connect(
      path: streamPath,
      autoReconnect: true,
      onEvent: events.add,
      onError: errors.add,
    );
    // done:reconnect 的重连固定延迟 1s，这里要跨过两轮。
    await Future<void>.delayed(const Duration(milliseconds: 3000));

    expect(refreshCount, 2, reason: '两次过期就该续两次，不能只允许一次');
    expect(refreshAdapter.countOf(refreshPath), 2);
    // 这条列表才是「额度确实归还了」的证据：删掉 sse_client.dart 里
    // 那句 `_refreshRetryUsed = false`，第 4 次连接的 401 会直接判会话失效，
    // 列表只剩 4 条、最后一条是 access-1，且 errors 里会多出一个 SseAuthFailure。
    expect(
      httpClient.requests.map((r) => r.authorization).toList(),
      <String>[
        'Bearer access-old',
        'Bearer access-old', // 1s 后重连，此时本地 token 还没换
        'Bearer access-1',
        'Bearer access-1', // 同上，重连时本地还是上一次续到的 token
        'Bearer access-2',
      ],
    );
    expect(events.map((e) => e.data), contains('第二次续期后的日志'));
    expect(errors, isEmpty);
    expect(sessionExpiredCalls, 0);

    client.close();
  }, timeout: const Timeout(Duration(seconds: 30)));

  test('页面已经 close()：续期回来后不再重连', () async {
    // 没有代号（_generation）的话，close() 之后排在续期回调里的重连
    // 会照样连上去，页面已经销毁却还在收日志。
    final releaseRefresh = Completer<void>();
    final refreshAdapter = FakeHttpAdapter((_) async {
      await releaseRefresh.future;
      return jsonResponse({'access_token': 'access-new'});
    });
    final httpClient = FakeSseHttpClient((_) => emptyResponse(401));

    final client = SseClient(
      httpClientFactory: () => httpClient,
      rawDioFactory: () => dioWithAdapter(refreshAdapter),
    );

    final errors = <dynamic>[];
    final pending = client.connect(
      path: streamPath,
      onEvent: (_) {},
      onError: errors.add,
    );
    await Future<void>.delayed(const Duration(milliseconds: 50));
    client.close();
    releaseRefresh.complete();
    await pending.timeout(const Duration(seconds: 5));
    await Future<void>.delayed(const Duration(milliseconds: 200));

    expect(httpClient.requests.length, 1, reason: '关掉之后不该再建连接');
    expect(errors, isEmpty, reason: '页面已经没了，不该再往上抛提示');
  });

  test('非 401 的 HTTP 错误会告诉页面原因，而不是装成一条空流', () async {
    // 改造前 404 会被当成空的 SSE 流解析完，用户看到的是「连接结束」。
    final httpClient = FakeSseHttpClient((_) => emptyResponse(404));
    // 404 走不到续期，不需要注入刷新用的 dio。
    final client = SseClient(httpClientFactory: () => httpClient);

    final errors = <dynamic>[];
    await client.connect(
      path: streamPath,
      onEvent: (_) {},
      onError: errors.add,
    );

    expect(errors.single.toString(), contains('404'));
    expect(errors.single, isNot(isA<SseAuthFailure>()));

    client.close();
  });

  test('正常的流不碰续期逻辑', () async {
    final refreshAdapter = FakeHttpAdapter(
      (_) => jsonResponse({'access_token': 'access-new'}),
    );
    const body = 'data: 一\n\ndata: 二\n\nevent: done\ndata: finished\n\n';
    final httpClient = FakeSseHttpClient((_) => sseResponse(body));

    final client = SseClient(
      httpClientFactory: () => httpClient,
      rawDioFactory: () => dioWithAdapter(refreshAdapter),
    );

    final events = <SseEvent>[];
    await client.connect(path: streamPath, onEvent: events.add);
    await Future<void>.delayed(const Duration(milliseconds: 100));

    expect(events.map((e) => e.data).toList(), ['一', '二', 'finished']);
    expect(events.last.event, 'done');
    expect(refreshAdapter.requests, isEmpty);
    expect(await SecureStorage.getAccessToken(), 'access-old');

    client.close();
  });

  // APP #32：以前每条 data 行单独回调一次，页面分不清「空行」和「行尾换行」，空行全丢。
  group('按 SSE 规范整帧派发', () {
    /// 用 [stream] 当响应体连一次，返回收到的事件、错误和 onDone 次数。
    Future<(List<SseEvent>, List<dynamic>, int)> run(
      Stream<List<int>> Function() stream, {
      bool autoReconnect = false,
    }) async {
      final httpClient = FakeSseHttpClient(
        (_) => http.StreamedResponse(stream(), 200),
      );
      final client = SseClient(httpClientFactory: () => httpClient);
      final events = <SseEvent>[];
      final errors = <dynamic>[];
      var doneCount = 0;
      await client.connect(
        path: streamPath,
        autoReconnect: autoReconnect,
        onEvent: events.add,
        onError: errors.add,
        onDone: () => doneCount++,
      );
      await Future<void>.delayed(const Duration(milliseconds: 100));
      client.close();
      return (events, errors, doneCount);
    }

    Stream<List<int>> body(String text) => Stream.value(utf8.encode(text));

    test('同一帧多条 data 行用 \\n 拼接，空 data 行保留', () async {
      final (events, _, doneCount) = await run(
        () => body('data: a\ndata: \ndata: b\ndata: \n\ndata: \ndata: \n\n'),
      );
      expect(events.map((e) => e.data), ['a\n\nb\n', '\n']);
      expect(doneCount, 1);
    });

    test('一帧被拆成很多个网络分片：仍然只派发一次', () async {
      final bytes = utf8.encode('data: 第一行\ndata: \ndata: 第三行\n\n');
      final (events, _, _) = await run(
        () => Stream.fromIterable(bytes.map((byte) => [byte])),
      );
      expect(events.map((e) => e.data), ['第一行\n\n第三行']);
    });

    test('裸 \\r 留在行尾，不跨帧拼接；心跳注释不产生事件', () async {
      final (events, _, _) = await run(
        () => body('data: 10%\r\n\n: ping\n\ndata: 20%\ndata: \n\n'),
      );
      expect(events.map((e) => e.data), ['10%\r', '20%\n']);
    });

    test('done 的空载荷照样派发，事件名不带到下一帧', () async {
      final (events, _, _) = await run(
        () => body('event: done\ndata: \n\ndata: x\n\n'),
      );
      expect(events.map((e) => (e.event, e.data)), [('done', ''), (null, 'x')]);
    });

    test('流结束时没等到空行的残留帧也派发，且在 onDone 之前', () async {
      final (events, _, doneCount) = await run(
        () => body('data: a\ndata: b\n'),
      );
      expect(events.map((e) => e.data), ['a\nb']);
      expect(doneCount, 1);
    });

    test('中途断线：已收全的行先派发，再报错', () async {
      final (events, errors, _) = await run(() async* {
        yield utf8.encode('data: a\ndata: b\nda');
        throw Exception('连接被重置');
      });
      expect(events.map((e) => e.data), ['a\nb']);
      expect(errors, hasLength(1));
    });

    test('done: reconnect 派发后立即停止，同一分片里后面的帧不再处理', () async {
      final (events, _, doneCount) = await run(
        () => body('event: done\ndata: reconnect\n\ndata: 不该出现\n\n'),
        autoReconnect: true,
      );
      expect(events.map((e) => e.data), ['reconnect']);
      expect(doneCount, 0);
    });

    test('残留帧恰好是 done: reconnect：去重连，不当成连接结束', () async {
      final (events, _, doneCount) = await run(
        () => body('event: done\ndata: reconnect\n'),
        autoReconnect: true,
      );
      expect(events.map((e) => e.data), ['reconnect']);
      expect(doneCount, 0);
    });

    test('页面在回调里 close()：同一分片里后面的帧不再派发', () async {
      final httpClient = FakeSseHttpClient(
        (_) => sseResponse('data: 一\n\ndata: 二\n\n'),
      );
      final client = SseClient(httpClientFactory: () => httpClient);
      final events = <String>[];
      await client.connect(
        path: streamPath,
        onEvent: (event) {
          events.add(event.data);
          client.close();
        },
      );
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(events, ['一']);
    });
  });
}
