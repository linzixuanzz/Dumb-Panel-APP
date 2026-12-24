import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../core/network/dio_client.dart';
import '../../../core/network/api_endpoints.dart';
import '../../../core/network/sse_client.dart';
import '../../../core/theme/design_tokens.dart';
import '../../../shared/models/subscription.dart';
import '../../../shared/utils/api_utils.dart';
import '../../../shared/utils/duration_utils.dart';
import '../../../shared/utils/log_background.dart';
import '../../../shared/utils/log_line_buffer.dart';
import '../../../shared/utils/time_utils.dart';
import '../../../shared/widgets/app_circle_add_button.dart';
import '../../../shared/widgets/app_back_button.dart';
import '../../../shared/widgets/app_card.dart';
import '../../../shared/widgets/app_large_title_header.dart';
import '../../../shared/widgets/app_pill_button.dart';
import '../../../shared/widgets/app_notice.dart';
import '../../../shared/widgets/app_snack.dart';
import '../../../shared/widgets/app_state_views.dart';
import '../../../shared/widgets/fullscreen_log_scaffold.dart';
import '../utils/subscription_auth.dart';

// ── Provider ──

final subscriptionListProvider =
    StateNotifierProvider<SubscriptionListNotifier, SubscriptionListState>((
      ref,
    ) {
      return SubscriptionListNotifier();
    });

class SubscriptionListState {
  final List<Subscription> items;
  final bool loading;
  final String keyword;
  final String? error;

  const SubscriptionListState({
    this.items = const [],
    this.loading = false,
    this.keyword = '',
    this.error,
  });

  SubscriptionListState copyWith({
    List<Subscription>? items,
    bool? loading,
    String? keyword,
    String? error,
  }) {
    return SubscriptionListState(
      items: items ?? this.items,
      loading: loading ?? this.loading,
      keyword: keyword ?? this.keyword,
      error: error,
    );
  }
}

class SubscriptionListNotifier extends StateNotifier<SubscriptionListState> {
  /// [dio] **仅供测试注入**，生产路径不传，仍然走 `DioClient` 单例。
  /// 单例的 baseUrl 会随切换面板被改写，所以这里不在构造时把它存下来。
  SubscriptionListNotifier({Dio? dio})
    : _injectedDio = dio,
      super(const SubscriptionListState());

  final Dio? _injectedDio;

  Dio get _dio => _injectedDio ?? DioClient.instance.dio;

  Future<void> load() async {
    state = state.copyWith(loading: true);
    try {
      final dio = _dio;
      // 面板把 page_size 卡在 100：`if pageSize < 1 || pageSize > 100 { pageSize = 20 }`
      // （server/handler/subscription.go:139-141）。原来这里写 200，超限后被**静默**
      // 回落到 20 —— 订阅超过 20 条，第 21 条起在 APP 上根本看不见，而且没有任何报错。
      // 100 是面板允许的上限；超过 100 条订阅还需要真正的分页，另计。
      final params = <String, dynamic>{'page': 1, 'page_size': 100};
      if (state.keyword.isNotEmpty) params['keyword'] = state.keyword;
      final resp = await dio.get(
        ApiEndpoints.subscriptions,
        queryParameters: params,
      );
      final paginated = extractPaginated(resp.data);
      final items = paginated.items
          .map((e) => Subscription.fromJson(e))
          .toList();
      state = state.copyWith(items: items, loading: false, error: null);
    } catch (e) {
      state = state.copyWith(
        loading: false,
        error: extractListErrorMessage(e, '加载订阅失败'),
      );
    }
  }

  void setKeyword(String keyword) {
    state = state.copyWith(keyword: keyword);
    load();
  }

  Future<void> toggle(int id, bool enabled) async {
    final dio = _dio;
    if (enabled) {
      await dio.put(ApiEndpoints.subscriptionEnable(id));
    } else {
      await dio.put(ApiEndpoints.subscriptionDisable(id));
    }
    await load();
  }

  Future<void> pull(Subscription sub) async {
    final dio = _dio;
    if (sub.type != sub.normalizedType) {
      await dio.put(
        ApiEndpoints.subscriptionById(sub.id),
        data: {'type': sub.normalizedType},
      );
    }
    await dio.put(ApiEndpoints.subscriptionPull(sub.id));
    await load();
  }

  Future<void> stopPull(int id) async {
    await _dio.put(ApiEndpoints.subscriptionPullStop(id));
    await load();
  }

  Future<void> delete(int id) async {
    await _dio.delete(ApiEndpoints.subscriptionById(id));
    await load();
  }

  Future<void> create(Map<String, dynamic> data) async {
    await _dio.post(ApiEndpoints.subscriptions, data: data);
    await load();
  }

  Future<void> update(int id, Map<String, dynamic> data) async {
    await _dio.put(ApiEndpoints.subscriptionById(id), data: data);
    await load();
  }
}

// ── Page ──

class SubscriptionListPage extends ConsumerStatefulWidget {
  const SubscriptionListPage({super.key});

  @override
  ConsumerState<SubscriptionListPage> createState() =>
      _SubscriptionListPageState();
}

class _SubscriptionListPageState extends ConsumerState<SubscriptionListPage> {
  final _searchController = TextEditingController();
  Timer? _debounce;

  /// 面板已有的 SSH 密钥。订阅表单里的密钥下拉靠它。
  ///
  /// 面板**没有**独立的 SSH 密钥页面：`/ssh-keys` 的 5 条路由是订阅页的子功能
  /// （web/src/views/subscriptions/index.vue:1350-1365 就是订阅表单里的一个下拉）。
  /// 所以 APP 这边也只做「选一把已有的密钥」，不做密钥管理页 —— 那会做出一个
  /// 面板自己都没有的页面。
  List<SshKeyOption> _sshKeys = const [];

  /// 拉不到密钥列表时给用户的解释。`/ssh-keys` 挂了 RequireAdmin
  /// （server/handler/ssh_key.go:108），非管理员必然 403 —— 这种时候必须说清
  /// 「你没权限看密钥」，而不是甩一个空下拉让人以为面板里没配过密钥。
  String? _sshKeyLoadError;

  /// 正在进行的加载，避免连开两次表单打两次请求。
  Future<void>? _sshKeyLoading;
  bool _sshKeysLoaded = false;

  @override
  void initState() {
    super.initState();
    // subscriptionListProvider 是全局的，返回页面时关键词可能还在生效：搜索框要把它显示出来（APP #33）。
    _searchController.text = ref.read(subscriptionListProvider).keyword;
    Future.microtask(() => ref.read(subscriptionListProvider.notifier).load());
    // 提前拉一次，用户点「新建」时下拉通常已经就绪。
    unawaited(_ensureSshKeys());
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  /// 保证 SSH 密钥列表已加载。成功过就不再重复请求；失败过则允许下次重试。
  Future<void> _ensureSshKeys() {
    if (_sshKeysLoaded) {
      return Future<void>.value();
    }
    return _sshKeyLoading ??= _loadSshKeys();
  }

  Future<void> _loadSshKeys() async {
    try {
      final response = await DioClient.instance.dio.get(ApiEndpoints.sshKeys);
      final keys = parseSshKeys(response.data);
      if (!mounted) {
        return;
      }
      setState(() {
        _sshKeys = keys;
        _sshKeyLoadError = null;
        _sshKeysLoaded = true;
      });
    } catch (error) {
      if (!mounted) {
        return;
      }
      final status = error is DioException
          ? error.response?.statusCode
          : null;
      setState(() {
        _sshKeys = const [];
        _sshKeyLoadError = status == 403
            ? '只有管理员能查看 SSH 密钥，请改用 Access Token 或让管理员代为配置。'
            : _extractRequestErrorMessage(error, '加载 SSH 密钥失败');
      });
    } finally {
      _sshKeyLoading = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(subscriptionListProvider);
    final p = context.palette;
    // 二级页面没有悬浮底栏，这里读到的是系统安全区 + 16。
    final listBottom = AppSpacing.listBottomOf(context);

    return Scaffold(
      body: Padding(
        padding: EdgeInsets.only(top: MediaQuery.of(context).padding.top + 12),
        child: Column(
          children: [
            // Header：返回头 + 大标题（v2.0 次级页面统一写法）
            AppLargeTitleHeader(
              title: '订阅管理',
              leading: const AppBackButton(),
              actions: [AppCircleAddButton(onTap: () => _showCreateDialog())],
              padding: const EdgeInsets.fromLTRB(8, 0, 16, 16),
            ),

            // Search
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: SizedBox(
                height: 44,
                child: TextField(
                  controller: _searchController,
                  decoration: InputDecoration(
                    hintText: '搜索订阅...',
                    prefixIcon: Icon(Icons.search, size: 18, color: p.text3),
                    filled: true,
                    fillColor: p.fill,
                    // 与 app_theme 的输入框一致：灰色填充、无描边，聚焦时一圈强调色。
                    // 三处圆角同值是聚焦动画的硬要求。
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(AppRadius.md),
                      borderSide: BorderSide.none,
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(AppRadius.md),
                      borderSide: BorderSide.none,
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(AppRadius.md),
                      borderSide: BorderSide(
                        color: p.accent,
                        width: AppBorderWidth.focus,
                      ),
                    ),
                    contentPadding: const EdgeInsets.symmetric(vertical: 12),
                    isDense: true,
                    suffixIcon: _searchController.text.isNotEmpty
                        ? IconButton(
                            icon: Icon(Icons.clear, size: 16, color: p.text3),
                            onPressed: () {
                              // 先掐掉没触发的防抖，否则旧关键词会在清空之后写回去。
                              _debounce?.cancel();
                              _searchController.clear();
                              ref
                                  .read(subscriptionListProvider.notifier)
                                  .setKeyword('');
                            },
                          )
                        : null,
                  ),
                  style: const TextStyle(fontSize: 14),
                  onChanged: (v) {
                    setState(() {});
                    _debounce?.cancel();
                    _debounce = Timer(const Duration(milliseconds: 300), () {
                      ref.read(subscriptionListProvider.notifier).setKeyword(v);
                    });
                  },
                ),
              ),
            ),
            const SizedBox(height: 12),

            // List
            Expanded(
              child: RefreshIndicator(
                color: p.accent,
                onRefresh: () =>
                    ref.read(subscriptionListProvider.notifier).load(),
                child: state.loading && state.items.isEmpty
                    ? ListView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        children: [
                          const SizedBox(height: 120),
                          Center(
                            child: CircularProgressIndicator(color: p.accent),
                          ),
                        ],
                      )
                    // SubscriptionListState 一直有 error 字段，但从来没有被渲染过：
                    // 拿不到数据和真的没有订阅是两回事，必须先判 error。
                    : state.error != null && state.items.isEmpty
                    ? ListView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        children: [
                          AppErrorView(
                            title: '订阅加载失败',
                            message: state.error!,
                            onRetry: () => ref
                                .read(subscriptionListProvider.notifier)
                                .load(),
                          ),
                        ],
                      )
                    : state.items.isEmpty
                    ? ListView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        children: [
                          const SizedBox(height: 100),
                          Icon(
                            Icons.sync_disabled,
                            size: 56,
                            color: p.text3,
                          ),
                          const SizedBox(height: 12),
                          Center(
                            child: Text(
                              '暂无订阅',
                              style: TextStyle(color: p.text2),
                            ),
                          ),
                        ],
                      )
                    : ListView.builder(
                        padding: EdgeInsets.fromLTRB(20, 0, 20, listBottom),
                        itemCount: state.items.length,
                        itemBuilder: (_, i) {
                          final sub = state.items[i];
                          return _SubCard(
                            sub: sub,
                            onPull: () => _doPull(sub),
                            onStopPull: () => _doStopPull(sub),
                            onLogs: () => _openLogs(sub),
                            onToggle: () => _doToggle(sub),
                            onDelete: () => _confirmDelete(sub),
                            onEdit: () => _showEditDialog(sub),
                          );
                        },
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 启用/禁用原来是直接内联调 notifier 的裸 await，没有任何 catch。
  /// 收紧 validateStatus 后 4xx 会抛异常，必须在这里兜住并提示。
  Future<void> _doToggle(Subscription sub) async {
    try {
      await ref
          .read(subscriptionListProvider.notifier)
          .toggle(sub.id, !sub.enabled);
    } catch (error) {
      if (!mounted) {
        return;
      }
      AppSnack.error(context, _extractRequestErrorMessage(error, '修改订阅状态失败'));
    }
  }

  Future<void> _doPull(Subscription sub) async {
    try {
      await ref.read(subscriptionListProvider.notifier).pull(sub);
      if (!mounted) {
        return;
      }
      AppSnack.success(context, '已触发拉取');
      context.push('/subscriptions/${sub.id}/pull-stream');
    } catch (error) {
      final message = _extractRequestErrorMessage(error, '拉取失败');
      if (!mounted) {
        return;
      }
      if (message.contains('拉取中')) {
        // 服务端拒了这次请求，但用户想要的结果（有拉取在跑、能看日志）本来就已经成立，
        // 下一行紧接着就跳进实时日志页。所以这里不表态：既不报红也不算成功。
        AppSnack.show(context, '该订阅已在拉取中');
        context.push('/subscriptions/${sub.id}/pull-stream');
        return;
      }
      AppSnack.error(context, message);
    }
  }

  Future<void> _doStopPull(Subscription sub) async {
    try {
      await ref.read(subscriptionListProvider.notifier).stopPull(sub.id);
      if (!mounted) {
        return;
      }
      AppSnack.success(context, '已停止拉取');
    } catch (error) {
      if (!mounted) {
        return;
      }
      AppSnack.error(context, _extractRequestErrorMessage(error, '停止拉取失败'));
    }
  }

  void _openLogs(Subscription sub) {
    context.push('/subscriptions/${sub.id}/logs', extra: sub.name);
  }

  Future<void> _confirmDelete(Subscription sub) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('删除订阅'),
        content: Text('确定要删除「${sub.name}」吗？'),
        actions: [
          Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 44,
                  child: OutlinedButton(
                    onPressed: () => Navigator.pop(dialogContext, false),
                    child: const Text('取消'),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: SizedBox(
                  height: 44,
                  child: AppPillButton(
                    label: '删除',
                    variant: AppPillVariant.danger,
                    expand: true,
                    height: 44,
                    onPressed: () => Navigator.pop(dialogContext, true),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
    if (confirm == true) {
      try {
        await ref.read(subscriptionListProvider.notifier).delete(sub.id);
        if (!mounted) {
          return;
        }
        AppSnack.success(context, '订阅已删除');
      } catch (error) {
        if (!mounted) {
          return;
        }
        AppSnack.error(context, _extractRequestErrorMessage(error, '删除订阅失败'));
      }
    }
  }

  Future<void> _showCreateDialog() async {
    final nameC = TextEditingController();
    final urlC = TextEditingController();
    final branchC = TextEditingController();
    final subPathC = TextEditingController();
    final scheduleC = TextEditingController();
    final saveDirC = TextEditingController();
    final aliasC = TextEditingController();
    final whitelistC = TextEditingController();
    final blacklistC = TextEditingController();
    final dependOnC = TextEditingController();
    final hookScriptC = TextEditingController();
    final auth = _AuthFormState.create();
    String selectedType = 'git-repo';
    bool forceOverwrite = true;

    // 先把密钥列表拿到手再开弹窗。弹窗内容是 StatefulBuilder 闭包，请求回来时
    // 用外层 setState 刷不到它，而在闭包里存 setSheetState 又会在弹窗关掉之后
    // 变成对已卸载 Element 调 setState。开之前 await 一次最省心：
    // initState 里已经预热过，绝大多数情况下这里是立即返回的。
    await _ensureSshKeys();
    if (!mounted) {
      return;
    }

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useRootNavigator: true,
      builder: (ctx) {
        final navigator = Navigator.of(ctx);
        // 原来这里提前取了一个 rootMessenger，为的是弹窗 pop 之后还能弹提示，
        // 顺带避开 async gap。AppSnack 收的是 context 而不是 messenger，所以改成
        // 一律传页面自己的 context（不是弹窗的 ctx）：ctx 在 pop 之后就废了，而页面
        // context 往上找到的仍然是同一个根 ScaffoldMessenger，效果与原来一致；
        // async gap 那一半则由每处 await 后已有的 mounted 判断兜住。
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            final theme = Theme.of(ctx);
            final bottomInset = MediaQuery.of(ctx).viewInsets.bottom;
            return SizedBox(
              height: MediaQuery.of(ctx).size.height * 0.75,
              child: Padding(
                padding: EdgeInsets.only(bottom: bottomInset),
                child: Column(
                  children: [
                    // 固定标题
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          '新建订阅',
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ),
                    // 可滚动表单
                    Expanded(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            TextField(
                              controller: nameC,
                              decoration: const InputDecoration(
                                labelText: '名称',
                              ),
                            ),
                            const SizedBox(height: 12),
                            Row(
                              children: [
                                const Text(
                                  '类型  ',
                                  style: TextStyle(fontSize: 13),
                                ),
                                ...['git-repo', 'single-file'].map((t) {
                                  final label = t == 'git-repo'
                                      ? 'Git 仓库'
                                      : '单文件';
                                  return Padding(
                                    padding: const EdgeInsets.only(right: 8),
                                    child: ChoiceChip(
                                      label: Text(
                                        label,
                                        style: const TextStyle(fontSize: 12),
                                      ),
                                      selected: selectedType == t,
                                      onSelected: (_) =>
                                          setSheetState(() => selectedType = t),
                                      visualDensity: VisualDensity.compact,
                                    ),
                                  );
                                }),
                              ],
                            ),
                            const SizedBox(height: 12),
                            TextField(
                              controller: urlC,
                              decoration: InputDecoration(
                                labelText: selectedType == 'single-file'
                                    ? '文件 URL'
                                    : '仓库地址',
                              ),
                            ),
                            const SizedBox(height: 12),
                            if (selectedType != 'single-file') ...[
                              TextField(
                                controller: branchC,
                                decoration: const InputDecoration(
                                  labelText: '分支',
                                  hintText: '默认分支 (留空使用默认)',
                                ),
                              ),
                              const SizedBox(height: 12),
                              TextField(
                                controller: subPathC,
                                decoration: const InputDecoration(
                                  labelText: '指定子目录',
                                  hintText: '逗号分隔多个，留空拉取全部',
                                ),
                              ),
                              const SizedBox(height: 12),
                            ],
                            TextField(
                              controller: scheduleC,
                              decoration: const InputDecoration(
                                labelText: '定时拉取',
                                hintText: 'cron 表达式 (留空不自动拉取)',
                              ),
                            ),
                            const SizedBox(height: 12),
                            TextField(
                              controller: saveDirC,
                              decoration: const InputDecoration(
                                labelText: '保存目录',
                                hintText: '保存到 scripts 下的子目录',
                              ),
                            ),
                            const SizedBox(height: 12),
                            TextField(
                              controller: aliasC,
                              decoration: const InputDecoration(
                                labelText: '别名',
                                hintText: '目录/文件别名',
                              ),
                            ),
                            const SizedBox(height: 12),
                            TextField(
                              controller: whitelistC,
                              decoration: const InputDecoration(
                                labelText: '白名单',
                                hintText: '文件名/路径白名单 (逗号分隔)',
                              ),
                            ),
                            const SizedBox(height: 12),
                            TextField(
                              controller: blacklistC,
                              decoration: const InputDecoration(
                                labelText: '黑名单',
                                hintText: '文件名/路径黑名单 (逗号分隔)',
                              ),
                            ),
                            const SizedBox(height: 12),
                            TextField(
                              controller: dependOnC,
                              decoration: const InputDecoration(
                                labelText: '依赖说明',
                                hintText: '订阅依赖、过滤说明或迁移信息',
                              ),
                            ),
                            if (selectedType != 'single-file') ...[
                              const SizedBox(height: 16),
                              Row(
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        const Text(
                                          '覆盖本地修改',
                                          style: TextStyle(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          forceOverwrite
                                              ? '拉取时覆盖本地修改'
                                              : '拉取时保留本地修改的文件',
                                          style: TextStyle(
                                            fontSize: 11,
                                            color: context.palette.text2,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  Switch(
                                    value: forceOverwrite,
                                    onChanged: (v) =>
                                        setSheetState(() => forceOverwrite = v),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 12),
                              TextField(
                                controller: hookScriptC,
                                maxLines: 3,
                                decoration: const InputDecoration(
                                  labelText: '拉取后钩子',
                                  hintText: '拉取成功后执行的 Shell 命令',
                                  alignLabelWithHint: true,
                                ),
                              ),
                              const SizedBox(height: 8),
                              const _HookScriptHint(),
                              _SubscriptionAuthFields(
                                state: auth,
                                sshKeys: _sshKeys,
                                sshKeyLoadError: _sshKeyLoadError,
                                onChanged: () => setSheetState(() {}),
                              ),
                            ],
                            const SizedBox(height: 16),
                          ],
                        ),
                      ),
                    ),
                    // 固定底部按钮
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
                      child: Column(
                        children: [
                          SizedBox(
                            width: double.infinity,
                            height: 44,
                            child: FilledButton(
                              onPressed: () async {
                                if (nameC.text.trim().isEmpty) return;
                                // 面板对鉴权字段有两条硬校验，本地先拦一道，
                                // 省掉一个「点保存 → 等一个来回 → 看到同一句话」。
                                final authError = auth.validate(selectedType);
                                if (authError != null) {
                                  // 校验没过不是「出错」，用 warn 不报红。
                                  // 顶掉上一条：用户改完还会再点一次提交，不然新提示
                                  // 得排在旧提示后面等 4 秒才露脸。
                                  AppSnack.warn(
                                    context,
                                    authError,
                                    replaceCurrent: true,
                                  );
                                  return;
                                }
                                try {
                                  await ref
                                      .read(subscriptionListProvider.notifier)
                                      .create({
                                        'name': nameC.text.trim(),
                                        'type': selectedType,
                                        'url': urlC.text.trim(),
                                        'branch': branchC.text.trim(),
                                        'sub_path': subPathC.text.trim(),
                                        'schedule': scheduleC.text.trim(),
                                        'save_dir': saveDirC.text.trim(),
                                        'alias': aliasC.text.trim(),
                                        'whitelist': whitelistC.text.trim(),
                                        'blacklist': blacklistC.text.trim(),
                                        'depend_on': dependOnC.text.trim(),
                                        'hook_script': hookScriptC.text.trim(),
                                        'force_overwrite': forceOverwrite,
                                        ...auth.payload(selectedType),
                                      });
                                  if (!mounted) {
                                    return;
                                  }
                                  navigator.pop();
                                  AppSnack.success(context, '订阅已创建');
                                } catch (error) {
                                  if (!mounted) {
                                    return;
                                  }
                                  AppSnack.error(
                                    context,
                                    _extractRequestErrorMessage(
                                      error,
                                      '创建订阅失败',
                                    ),
                                  );
                                }
                              },
                              child: const Text('创建'),
                            ),
                          ),
                          const SizedBox(height: 8),
                          SizedBox(
                            width: double.infinity,
                            height: 44,
                            child: OutlinedButton(
                              onPressed: () => Navigator.of(ctx).pop(),
                              child: const Text('取消'),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
      // 鉴权那两个输入框是本次新加的，关弹窗时释放掉。
      // 其余控制器是既有代码就没释放的，不在本次改动范围内一并动。
    ).whenComplete(auth.dispose);
  }

  Future<void> _showEditDialog(Subscription sub) async {
    final nameC = TextEditingController(text: sub.name);
    final urlC = TextEditingController(text: sub.url);
    final branchC = TextEditingController(text: sub.branch);
    final subPathC = TextEditingController(text: sub.subPath ?? '');
    final scheduleC = TextEditingController(text: sub.schedule);
    final saveDirC = TextEditingController(text: sub.saveDir);
    final aliasC = TextEditingController(text: sub.alias);
    final whitelistC = TextEditingController(text: sub.whitelist);
    final blacklistC = TextEditingController(text: sub.blacklist);
    final dependOnC = TextEditingController(text: sub.dependOn);
    final hookScriptC = TextEditingController(text: sub.hookScript);
    final auth = _AuthFormState.edit(sub);
    String selectedType = sub.normalizedType;
    bool forceOverwrite = sub.forceOverwrite ?? true;

    await _ensureSshKeys();
    if (!mounted) {
      auth.dispose();
      return;
    }

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useRootNavigator: true,
      builder: (ctx) {
        final navigator = Navigator.of(ctx);
        // 原来这里提前取了一个 rootMessenger，为的是弹窗 pop 之后还能弹提示，
        // 顺带避开 async gap。AppSnack 收的是 context 而不是 messenger，所以改成
        // 一律传页面自己的 context（不是弹窗的 ctx）：ctx 在 pop 之后就废了，而页面
        // context 往上找到的仍然是同一个根 ScaffoldMessenger，效果与原来一致；
        // async gap 那一半则由每处 await 后已有的 mounted 判断兜住。
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            final theme = Theme.of(ctx);
            final bottomInset = MediaQuery.of(ctx).viewInsets.bottom;
            return SizedBox(
              height: MediaQuery.of(ctx).size.height * 0.75,
              child: Padding(
                padding: EdgeInsets.only(bottom: bottomInset),
                child: Column(
                  children: [
                    // 固定标题
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          '编辑订阅',
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ),
                    // 可滚动表单
                    Expanded(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            TextField(
                              controller: nameC,
                              decoration: const InputDecoration(
                                labelText: '名称',
                              ),
                            ),
                            const SizedBox(height: 12),
                            Row(
                              children: [
                                const Text(
                                  '类型  ',
                                  style: TextStyle(fontSize: 13),
                                ),
                                ...['git-repo', 'single-file'].map((t) {
                                  final label = t == 'git-repo'
                                      ? 'Git 仓库'
                                      : '单文件';
                                  return Padding(
                                    padding: const EdgeInsets.only(right: 8),
                                    child: ChoiceChip(
                                      label: Text(
                                        label,
                                        style: const TextStyle(fontSize: 12),
                                      ),
                                      selected: selectedType == t,
                                      onSelected: (_) =>
                                          setSheetState(() => selectedType = t),
                                      visualDensity: VisualDensity.compact,
                                    ),
                                  );
                                }),
                              ],
                            ),
                            const SizedBox(height: 12),
                            TextField(
                              controller: urlC,
                              decoration: InputDecoration(
                                labelText: selectedType == 'single-file'
                                    ? '文件 URL'
                                    : '仓库地址',
                              ),
                            ),
                            const SizedBox(height: 12),
                            if (selectedType != 'single-file') ...[
                              TextField(
                                controller: branchC,
                                decoration: const InputDecoration(
                                  labelText: '分支',
                                  hintText: '默认分支 (留空使用默认)',
                                ),
                              ),
                              const SizedBox(height: 12),
                              TextField(
                                controller: subPathC,
                                decoration: const InputDecoration(
                                  labelText: '指定子目录',
                                  hintText: '逗号分隔多个，留空拉取全部',
                                ),
                              ),
                              const SizedBox(height: 12),
                            ],
                            TextField(
                              controller: scheduleC,
                              decoration: const InputDecoration(
                                labelText: '定时拉取',
                                hintText: 'cron 表达式 (留空不自动拉取)',
                              ),
                            ),
                            const SizedBox(height: 12),
                            TextField(
                              controller: saveDirC,
                              decoration: const InputDecoration(
                                labelText: '保存目录',
                                hintText: '保存到 scripts 下的子目录',
                              ),
                            ),
                            const SizedBox(height: 12),
                            TextField(
                              controller: aliasC,
                              decoration: const InputDecoration(
                                labelText: '别名',
                                hintText: '目录/文件别名',
                              ),
                            ),
                            const SizedBox(height: 12),
                            TextField(
                              controller: whitelistC,
                              decoration: const InputDecoration(
                                labelText: '白名单',
                                hintText: '文件名/路径白名单 (逗号分隔)',
                              ),
                            ),
                            const SizedBox(height: 12),
                            TextField(
                              controller: blacklistC,
                              decoration: const InputDecoration(
                                labelText: '黑名单',
                                hintText: '文件名/路径黑名单 (逗号分隔)',
                              ),
                            ),
                            const SizedBox(height: 12),
                            TextField(
                              controller: dependOnC,
                              decoration: const InputDecoration(
                                labelText: '依赖说明',
                                hintText: '订阅依赖、过滤说明或迁移信息',
                              ),
                            ),
                            if (selectedType != 'single-file') ...[
                              const SizedBox(height: 16),
                              Row(
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        const Text(
                                          '覆盖本地修改',
                                          style: TextStyle(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          forceOverwrite
                                              ? '拉取时覆盖本地修改'
                                              : '拉取时保留本地修改的文件',
                                          style: TextStyle(
                                            fontSize: 11,
                                            color: context.palette.text2,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  Switch(
                                    value: forceOverwrite,
                                    onChanged: (v) =>
                                        setSheetState(() => forceOverwrite = v),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 12),
                              TextField(
                                controller: hookScriptC,
                                maxLines: 3,
                                decoration: const InputDecoration(
                                  labelText: '拉取后钩子',
                                  hintText: '拉取成功后执行的 Shell 命令',
                                  alignLabelWithHint: true,
                                ),
                              ),
                              const SizedBox(height: 8),
                              const _HookScriptHint(),
                              _SubscriptionAuthFields(
                                state: auth,
                                sshKeys: _sshKeys,
                                sshKeyLoadError: _sshKeyLoadError,
                                onChanged: () => setSheetState(() {}),
                              ),
                            ],
                            const SizedBox(height: 16),
                          ],
                        ),
                      ),
                    ),
                    // 固定底部按钮
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
                      child: Row(
                        children: [
                          Expanded(
                            child: OutlinedButton(
                              onPressed: () => Navigator.of(ctx).pop(),
                              style: OutlinedButton.styleFrom(
                                minimumSize: const Size(0, 44),
                              ),
                              child: const Text('关闭'),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: FilledButton(
                              onPressed: () async {
                                final authError = auth.validate(selectedType);
                                if (authError != null) {
                                  // 校验没过不是「出错」，用 warn 不报红。
                                  // 顶掉上一条：用户改完还会再点一次提交，不然新提示
                                  // 得排在旧提示后面等 4 秒才露脸。
                                  AppSnack.warn(
                                    context,
                                    authError,
                                    replaceCurrent: true,
                                  );
                                  return;
                                }
                                try {
                                  await ref
                                      .read(subscriptionListProvider.notifier)
                                      .update(sub.id, {
                                        'name': nameC.text.trim(),
                                        'type': selectedType,
                                        'url': urlC.text.trim(),
                                        'branch': branchC.text.trim(),
                                        'sub_path': subPathC.text.trim(),
                                        'schedule': scheduleC.text.trim(),
                                        'save_dir': saveDirC.text.trim(),
                                        'alias': aliasC.text.trim(),
                                        'whitelist': whitelistC.text.trim(),
                                        'blacklist': blacklistC.text.trim(),
                                        'depend_on': dependOnC.text.trim(),
                                        'hook_script': hookScriptC.text.trim(),
                                        'force_overwrite': forceOverwrite,
                                        ...auth.payload(selectedType),
                                      });
                                  if (!mounted) {
                                    return;
                                  }
                                  navigator.pop();
                                  AppSnack.success(context, '订阅已保存');
                                } catch (error) {
                                  if (!mounted) {
                                    return;
                                  }
                                  AppSnack.error(
                                    context,
                                    _extractRequestErrorMessage(
                                      error,
                                      '保存订阅失败',
                                    ),
                                  );
                                }
                              },
                              style: FilledButton.styleFrom(
                                minimumSize: const Size(0, 44),
                              ),
                              child: const Text('保存'),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    ).whenComplete(auth.dispose);
  }
}

// ── 鉴权表单 ──

/// 「仓库鉴权」那一段的可变状态。新建 / 编辑两个弹窗共用一份。
class _AuthFormState {
  _AuthFormState.create()
    : type = SubscriptionAuthType.none,
      sshKeyId = null,
      usernameC = TextEditingController(),
      tokenC = TextEditingController(),
      hasExistingToken = false,
      isEdit = false;

  _AuthFormState.edit(Subscription sub)
    : type = parseSubscriptionAuthType(sub.authType),
      sshKeyId = sub.sshKeyId,
      usernameC = TextEditingController(text: sub.authUsername),
      // token 框永远从空开始：面板不下发明文（AuthToken 的 json tag 是 `-`），
      // 预填一串假的星号只会让用户以为自己看到了真 token。
      tokenC = TextEditingController(),
      hasExistingToken = sub.hasAuthToken,
      isEdit = true;

  SubscriptionAuthType type;
  int? sshKeyId;
  final TextEditingController usernameC;
  final TextEditingController tokenC;
  final bool hasExistingToken;
  final bool isEdit;

  void dispose() {
    usernameC.dispose();
    tokenC.dispose();
  }

  String? validate(String subType) => validateSubscriptionAuth(
    subType: subType,
    authType: type,
    sshKeyId: sshKeyId,
    authToken: tokenC.text,
    isEdit: isEdit,
    hasExistingToken: hasExistingToken,
  );

  Map<String, dynamic> payload(String subType) => buildSubscriptionAuthPayload(
    subType: subType,
    authType: type,
    sshKeyId: sshKeyId,
    authUsername: usernameC.text,
    authToken: tokenC.text,
  );
}

/// 订阅表单里的「仓库鉴权」区块。
///
/// 与面板 Web（views/subscriptions/index.vue:1325-1417）字段一致：
/// 三选一的方式 + SSH 密钥下拉 + Token 用户名 + Token。
/// 只对 Git 仓库显示 —— 单文件订阅走的是直链下载，面板保存时也会把这几个字段清掉。
class _SubscriptionAuthFields extends StatelessWidget {
  const _SubscriptionAuthFields({
    required this.state,
    required this.sshKeys,
    required this.sshKeyLoadError,
    required this.onChanged,
  });

  final _AuthFormState state;
  final List<SshKeyOption> sshKeys;
  final String? sshKeyLoadError;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    // 面板给的 ssh_key_id 可能指向一把当前用户看不到（非管理员）或已被删除的
    // 密钥。这时候不能把下拉的值强行落到列表第一项上 —— 那等于替用户换了一把
    // 密钥。值置空、另给一行说明，让用户自己决定重选还是保持不动。
    final selectableId = sshKeys.any((key) => key.id == state.sshKeyId)
        ? state.sshKeyId
        : null;
    final hasDanglingKey = state.sshKeyId != null && selectableId == null;
    final keyError = sshKeyLoadError;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 16),
        const Align(
          alignment: Alignment.centerLeft,
          child: Text(
            '仓库鉴权',
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
          ),
        ),
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerLeft,
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final option in SubscriptionAuthType.values)
                ChoiceChip(
                  label: Text(
                    subscriptionAuthTypeLabel(option),
                    style: const TextStyle(fontSize: 12),
                  ),
                  selected: state.type == option,
                  onSelected: (_) {
                    state.type = option;
                    onChanged();
                  },
                  visualDensity: VisualDensity.compact,
                ),
            ],
          ),
        ),
        const SizedBox(height: 6),
        Align(
          alignment: Alignment.centerLeft,
          child: Text(
            '私有仓库推荐使用权限更可控的 Token；公开仓库留空即可。',
            style: TextStyle(fontSize: 11, color: context.surfaces.mutedText),
          ),
        ),
        if (state.type == SubscriptionAuthType.ssh) ...[
          const SizedBox(height: 12),
          if (keyError != null)
            AppNotice(color: context.palette.warn, text: keyError)
          else if (sshKeys.isEmpty)
            AppNotice(
              color: context.palette.warn,
              text: '面板里还没有 SSH 密钥。请先在面板 Web 端的订阅页添加，或改用 Access Token。',
            )
          else
            DropdownButtonFormField<int?>(
              initialValue: selectableId,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'SSH 密钥'),
              items: [
                const DropdownMenuItem<int?>(value: null, child: Text('未选择')),
                ...sshKeys.map(
                  (key) => DropdownMenuItem<int?>(
                    value: key.id,
                    child: Text(key.name, overflow: TextOverflow.ellipsis),
                  ),
                ),
              ],
              onChanged: (value) {
                state.sshKeyId = value;
                onChanged();
              },
            ),
          if (hasDanglingKey) ...[
            const SizedBox(height: 6),
            Text(
              '当前订阅绑定的密钥 #${state.sshKeyId} 不在可选列表里（可能已被删除，或你没有查看权限）。',
              style: TextStyle(fontSize: 11, color: context.surfaces.mutedText),
            ),
          ],
        ],
        if (state.type == SubscriptionAuthType.token) ...[
          const SizedBox(height: 12),
          TextField(
            controller: state.usernameC,
            decoration: const InputDecoration(
              labelText: '鉴权用户名',
              hintText: '留空默认 x-access-token（GitHub 适用）',
              helperText: 'GitHub 留空；Gitee 填用户名；GitLab 可填 oauth2 或 private-token。',
              helperMaxLines: 2,
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: state.tokenC,
            obscureText: true,
            decoration: InputDecoration(
              labelText: 'Access Token',
              hintText: state.hasExistingToken
                  ? '留空则保持当前已保存的 Token'
                  : '粘贴 Git 平台访问令牌',
              helperText: state.hasExistingToken
                  ? '面板不会回传已保存的 Token。不需要更换就保持留空。'
                  : '建议使用仅有仓库读取权限的 Token。',
              helperMaxLines: 2,
            ),
          ),
        ],
      ],
    );
  }
}

// ── Card ──

class _SubCard extends StatelessWidget {
  final Subscription sub;
  final VoidCallback onPull;
  final VoidCallback onStopPull;
  final VoidCallback onLogs;
  final VoidCallback onToggle;
  final VoidCallback onDelete;
  final VoidCallback onEdit;

  const _SubCard({
    required this.sub,
    required this.onPull,
    required this.onStopPull,
    required this.onLogs,
    required this.onToggle,
    required this.onDelete,
    required this.onEdit,
  });

  // 拉取中=蓝(info)、已启用=绿(success)、已禁用=灰。原先「已启用」是
  // primary 淡底 + 写死的 Emerald 深绿字，主色换蓝后互相打架。
  // 徽章：底是状态色的淡底，字用对应的墨色。
  Color _statusBg(AppPalette p) {
    if (sub.isPulling) {
      return p.tint(p.accent);
    }
    if (sub.enabled) {
      return p.tint(p.ok);
    }
    return p.fill;
  }

  Color _statusFg(AppPalette p) {
    if (sub.isPulling) {
      return p.accentInk;
    }
    if (sub.enabled) {
      return p.okInk;
    }
    return p.text2;
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return AppCard(
      onTap: onEdit,
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Column(
        children: [
          // Top row: name + status
          Row(
            children: [
              // 卡片圆点：「已启用」= success 绿。第 0 期已经把同一张卡右侧的
              // 状态徽章（_statusBg/_statusFg）改成绿了，圆点却还留着蓝，
              // 同一张卡里两个元件对「已启用」各说各话，这里补齐。
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: sub.enabled ? p.ok : p.text3,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  sub.name,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: _statusBg(p),
                  // 10px 微徽章。原值 4，全库这一类统一走 sm。
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                ),
                child: Text(
                  sub.statusText,
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    color: _statusFg(p),
                  ),
                ),
              ),
            ],
          ),
          // URL
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Row(
              children: [
                Text(
                  '仓库：',
                  style: TextStyle(
                    fontSize: 12,
                    color: p.text2,
                  ),
                ),
                Expanded(
                  child: Text(
                    sub.url.isNotEmpty ? sub.url : sub.typeLabel,
                    style: TextStyle(
                      fontSize: 12,
                      color: p.text2,
                      fontFamily: 'monospace',
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 6),

          // Bottom: last pull + actions
          Container(
            padding: const EdgeInsets.only(top: 6),
            decoration: BoxDecoration(
              border: Border(
                top: BorderSide(
                  color: p.separator,
                ),
              ),
            ),
            child: Row(
              children: [
                // APP #23 ②：原来文字不可收缩，360dp 屏上把右侧 4 个按钮挤出卡片，删除点不到。
                // 文字让位（单行省略），4 个 44dp 按钮始终完整可点。
                Expanded(
                  child: Text(
                    sub.lastPullAt != null
                        ? '上次拉取：${formatTimeCn(sub.lastPullAt, short: true)}'
                        : '尚未拉取',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      color: p.text2,
                    ),
                  ),
                ),
                _SmallIconBtn(
                  icon: sub.isPulling ? Icons.stop : Icons.sync,
                  onTap: sub.isPulling ? onStopPull : onPull,
                  color: sub.isPulling ? p.err : p.accent,
                ),
                const SizedBox(width: 4),
                _SmallIconBtn(
                  icon: Icons.receipt_long_outlined,
                  onTap: onLogs,
                  color: p.accent,
                ),
                const SizedBox(width: 4),
                _SmallIconBtn(
                  icon: sub.enabled ? Icons.pause : Icons.play_arrow,
                  onTap: onToggle,
                ),
                const SizedBox(width: 4),
                _SmallIconBtn(
                  icon: Icons.delete_outline,
                  onTap: onDelete,
                  color: p.err,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SmallIconBtn extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;
  final Color? color;

  const _SmallIconBtn({required this.icon, required this.onTap, this.color});

  @override
  Widget build(BuildContext context) {
    // 原本是 Padding(all: 6) 包 18dp 图标 = 30dp 命中区，是全库最小的几处之一，
    // 而这个组件有 4 个调用点（订阅卡片上的编辑/日志/拉取/删除，彼此挨得很近）。
    // 用 SizedBox 撑到 44 并让图标居中：图标视觉尺寸不变，只是不再需要瞄准。
    // opaque 是必须的，否则图标笔画之间的透明像素不响应点击。
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: SizedBox(
        width: AppTapTarget.min,
        height: AppTapTarget.min,
        child: Center(
          child: Icon(icon, size: 18, color: color ?? context.palette.text3),
        ),
      ),
    );
  }
}

class _HookScriptHint extends StatelessWidget {
  const _HookScriptHint();

  @override
  Widget build(BuildContext context) {
    return AppNotice(
      color: context.palette.accent,
      text: '钩子会在订阅拉取成功后执行，适合安装依赖、移动文件或触发通知；这里填写的是 Shell 命令，留空则不执行。',
    );
  }
}

class SubscriptionLogsPage extends ConsumerStatefulWidget {
  final int subscriptionId;
  final String? subscriptionName;

  const SubscriptionLogsPage({
    super.key,
    required this.subscriptionId,
    this.subscriptionName,
  });

  @override
  ConsumerState<SubscriptionLogsPage> createState() =>
      _SubscriptionLogsPageState();
}

class _SubscriptionLogsPageState extends ConsumerState<SubscriptionLogsPage> {
  static const int _pageSize = 20;

  List<Map<String, dynamic>> _logs = [];
  bool _loading = true;
  int _page = 1;
  int _total = 0;
  Color? _logBackgroundColor;

  @override
  void initState() {
    super.initState();
    Future.microtask(() async {
      _logBackgroundColor = await loadPanelLogBackgroundColor();
      await _load();
    });
  }

  Future<void> _load({int? page}) async {
    final targetPage = page ?? _page;
    setState(() => _loading = true);
    try {
      final response = await DioClient.instance.dio.get(
        ApiEndpoints.subscriptionLogs(widget.subscriptionId),
        queryParameters: {'page': targetPage, 'page_size': _pageSize},
      );
      final paginated = extractPaginated(response.data);
      if (!mounted) {
        return;
      }
      setState(() {
        _logs = paginated.items;
        _total = paginated.total;
        _page = targetPage;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) {
        return;
      }
      setState(() => _loading = false);
    }
  }

  void _showLogDetail(Map<String, dynamic> log) {
    final content = log['content']?.toString() ?? '';
    final lines = content.replaceAll('\r\n', '\n').split('\n');
    if (lines.isNotEmpty && lines.last.isEmpty) {
      lines.removeLast();
    }
    final logStatus = log['status'];
    final success = logStatus == 0 || logStatus == 'success';
    final failed = logStatus == 1 || logStatus == 'failed';
    // 拿不到耗时（老记录没这个字段、null、负数）就整段不写。直接看原始值，
    // 不拿格式化结果去比占位符：formatDurationSeconds 的占位是 ASCII「-」，
    // 比错一个字符副标题就会出现「耗时 -」。
    final rawDur = log['duration'];
    final dur = rawDur is num && rawDur.isFinite && rawDur >= 0
        ? formatDurationSeconds(rawDur)
        : null;
    final time = log['created_at']?.toString();
    final parsedTime = time == null ? null : DateTime.tryParse(time);
    final subParts = <String>[
      if (parsedTime != null)
        formatTimeCn(parsedTime)
      else if (time != null && time.isNotEmpty)
        time,
      if (dur != null) '耗时 $dur',
    ];

    Navigator.of(context, rootNavigator: true).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => _StaticFullscreenLogPage(
          title: (widget.subscriptionName?.trim().isNotEmpty ?? false)
              ? '${widget.subscriptionName} 拉取详情'
              : '订阅拉取日志详情',
          subtitle: subParts.join(' · '),
          statusLabel: success
              ? '成功'
              : failed
              ? '失败'
              : '已结束',
          statusTone: success
              ? FullscreenLogTone.success
              : failed
              ? FullscreenLogTone.failed
              : FullscreenLogTone.neutral,
          lines: lines,
          configuredBackgroundColor: _logBackgroundColor,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    // 二级页面没有悬浮底栏，这里读到的是系统安全区 + 16。
    final listBottom = AppSpacing.listBottomOf(context);
    final totalPages = ((_total + _pageSize - 1) ~/ _pageSize).clamp(
      1,
      1 << 20,
    );
    final title = (widget.subscriptionName?.trim().isNotEmpty ?? false)
        ? '${widget.subscriptionName} 拉取日志'
        : '拉取日志';

    return Scaffold(
      body: Padding(
        padding: EdgeInsets.only(top: MediaQuery.of(context).padding.top + 12),
        child: Column(
          children: [
            // 返回头 + 大标题（v2.0 次级页面统一写法；原来是 AppBar）
            AppLargeTitleHeader(
              title: title,
              leading: const AppBackButton(),
              padding: const EdgeInsets.fromLTRB(8, 0, 16, 0),
            ),
            Expanded(
              child: RefreshIndicator(
                color: p.accent,
                onRefresh: () => _load(page: _page),
                child: _loading && _logs.isEmpty
                    ? ListView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        children: [
                          const SizedBox(height: 120),
                          Center(
                            child: CircularProgressIndicator(color: p.accent),
                          ),
                        ],
                      )
                    : _logs.isEmpty
                    ? ListView(
                        children: [
                          const SizedBox(height: 100),
                          Center(
                            child: Text(
                              '暂无拉取日志',
                              style: TextStyle(color: p.text2),
                            ),
                          ),
                        ],
                      )
                    : ListView.builder(
                        padding: EdgeInsets.fromLTRB(20, 16, 20, listBottom),
                        itemCount: _logs.length,
                        itemBuilder: (_, index) {
                          final log = _logs[index];
                          // 面板 SubLog.Status 目前只有 0 成功 / 1 失败
                          // （server/service/subscription.go:95-101 就是这么算的）。
                          // 但 Web 端注释里已经在说「不给 SubLog.Status 加『已终止』，
                          // 前端自己打本地标记」（views/subscriptions/index.vue:740），
                          // 说明第三个值是有可能出现的。所以这里不写
                          // `status == 0 ? 成功 : 失败` —— 那会把任何新值一律说成失败。
                          final logStatus = (log['status'] as num?)?.toInt();
                          final success = logStatus == 0;
                          final failed = logStatus == 1;
                          final time = DateTime.tryParse(
                            log['created_at']?.toString() ?? '',
                          );
                          final preview = _subscriptionLogPreview(log);

                          return AppCard(
                            onTap: () => _showLogDetail(log),
                            margin: const EdgeInsets.only(bottom: 10),
                            padding: const EdgeInsets.all(14),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 4,
                                      ),
                                      decoration: BoxDecoration(
                                        color: success
                                            ? p.tint(p.ok)
                                            : failed
                                            ? p.tint(p.err)
                                            : p.fill,
                                        borderRadius: BorderRadius.circular(
                                          AppRadius.pill,
                                        ),
                                      ),
                                      child: Text(
                                        success
                                            ? '成功'
                                            : failed
                                            ? '失败'
                                            : '未知(${logStatus ?? '-'})',
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w700,
                                          // 淡底上的字用墨色。
                                          color: success
                                              ? p.okInk
                                              : failed
                                              ? p.errInk
                                              : p.text2,
                                        ),
                                      ),
                                    ),
                                    const Spacer(),
                                    Text(
                                      // 原写法是裸秒，且拿不到 duration 时假造一个
                                      // 「0.0s」。而 `0s` 现在是有确切含义的（任务刚
                                      // 开始跑，服务端把耗时重置为 0），拿它兜底等于
                                      // 把「不知道」说成「跑了 0 秒」。
                                      formatDurationSeconds(
                                        log['duration'] as num?,
                                      ),
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: p.text2,
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 10),
                                Text(
                                  preview,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  time != null ? formatTimeCn(time) : '',
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: p.text3,
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
              ),
            ),
            if (_total > _pageSize)
              SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
                  child: Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: _page > 1
                              ? () => _load(page: _page - 1)
                              : null,
                          child: const Text('上一页'),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Text(
                        '第 $_page / $totalPages 页',
                        style: TextStyle(
                          fontSize: 12,
                          color: p.text2,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: FilledButton(
                          onPressed: _page < totalPages
                              ? () => _load(page: _page + 1)
                              : null,
                          child: const Text('下一页'),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

// ── Pull Stream Page ──

class SubscriptionPullStreamPage extends ConsumerStatefulWidget {
  final int subscriptionId;
  const SubscriptionPullStreamPage({super.key, required this.subscriptionId});

  @override
  ConsumerState<SubscriptionPullStreamPage> createState() =>
      _SubscriptionPullStreamPageState();
}

class _SubscriptionPullStreamPageState
    extends ConsumerState<SubscriptionPullStreamPage> {
  final _sseClient = SseClient();
  final _log = LogLineBuffer();
  bool _done = false;
  String _statusLabel = '实时输出';
  FullscreenLogTone _statusTone = FullscreenLogTone.running;
  String? _statusMessage;
  String? _errorMessage;
  Color? _logBackgroundColor;

  /// 流没等到结果就断了（timeout、连接被掐）：拉取在面板上不随断流停下。
  static const _streamLostMessage = '日志流已断开，拉取可能仍在进行';

  /// 面板每次拉取最后写的收尾行（service/subscription.go
  /// ExecuteSubscriptionPull）：`[完成] 耗时 x 秒, 状态: 成功|失败`。
  static final _finishLine = RegExp(r'^\[完成\].*状态:\s*(成功|失败)$');

  /// 每次拉取的第一行（`[开始拉取] 名称 (类型)`），往回找停止请求时到这
  /// 里为止，不把上一次拉取的内容算进来。
  static const _startPrefix = '[开始拉取]';

  /// 用户点停止时面板先广播的一行（handler/subscription.go StopPull），
  /// 记进了广播历史，中途打开或重连回放都看得到。
  static const _stopRequestLine = '[停止请求] 正在终止当前拉取任务...';

  /// 从正文末尾读出这次拉取的结果，读不到返回 null。
  ///
  /// 收尾行是面板在结束信号前写的最后一行，只看末尾几行：再往前的可能是
  /// 拉取前指令的输出，碰巧长得像也不能算。closed 时结束信号连同最后几行
  /// 一起被丢是常事，这时就是读不到，调用方只说「已结束」，不猜成败。
  (String, FullscreenLogTone)? _outcomeFromLog() {
    final end = _log.length;
    final start = end > 3 ? end - 3 : 0;
    for (var i = end - 1; i >= start; i--) {
      final match = _finishLine.firstMatch(_log.lineAt(i).trim());
      if (match == null) continue;
      if (match.group(1) == '成功') {
        return ('拉取完成', FullscreenLogTone.success);
      }
      return _wasStopped(i)
          ? ('已停止', FullscreenLogTone.neutral)
          : ('拉取失败', FullscreenLogTone.failed);
    }
    return null;
  }

  /// 收尾行在 [finishIndex] 的这次失败是不是用户停的。
  ///
  /// 停止时的错误行并不总是「[错误] 拉取已停止」：单文件订阅 curl 被杀后
  /// 面板还会拿已取消的 ctx 再跑一次 wget，错误是 exec 原文（如 context
  /// canceled）；sparse-checkout 会包一层「… 失败: 拉取已停止」。所以先
  /// 看紧挨着的错误行带不带「拉取已停止」，再往回找停止请求那一行。只找
  /// 收尾行之前的：停止请求在收尾之后才到，说明拉取在那之前已经自己失败
  /// 了。
  bool _wasStopped(int finishIndex) {
    if (finishIndex > 0) {
      final error = _log.lineAt(finishIndex - 1).trim();
      if (error.startsWith('[错误]') && error.contains('拉取已停止')) {
        return true;
      }
    }
    for (var i = finishIndex - 1; i >= 0; i--) {
      final line = _log.lineAt(i).trim();
      if (line == _stopRequestLine) return true;
      if (line.startsWith(_startPrefix)) return false;
    }
    return false;
  }

  @override
  void initState() {
    super.initState();
    Future.microtask(() async {
      final color = await loadPanelLogBackgroundColor();
      if (mounted) {
        setState(() => _logBackgroundColor = color);
      }
    });
    _connectStream();
  }

  void _connectStream() {
    _sseClient.close();
    _sseClient.connect(
      path: ApiEndpoints.subscriptionPullStream(widget.subscriptionId),
      autoReconnect: true,
      onEvent: (event) {
        if (!mounted) return;
        if (event.event == 'done') {
          if (event.data == 'reconnect') {
            setState(() {
              _done = false;
              _errorMessage = null;
              _statusLabel = '实时输出';
              _statusTone = FullscreenLogTone.running;
            });
            return;
          }
          setState(() {
            _done = true;
            if (event.data == 'not_running' && _log.isEmpty) {
              _statusMessage = '当前没有正在运行的拉取任务';
              _statusLabel = '未在运行';
              _statusTone = FullscreenLogTone.neutral;
              return;
            }
            switch (event.data) {
              // 这几个都是「拉取已经返回」，但都不带成败：面板不管拉取成没成
              // 都照常 broadcaster.done()，finished 也可能是拉错了地址、被
              // 用户停了。closed 是结束信号被丢（64 格订阅通道塞满）后通道
              // 被关，也不是谁停的。not_running 是正文已有内容时面板很快重启
              // 回来、新进程里没有这次拉取（panel-contract.md「面板关停时的
              // 结束事件」），不能落到下面回吐协议原文的兜底。
              // 结果只认面板写进日志的收尾行，读不到就只说「已结束」。
              case 'finished':
              case 'finished-late':
              case 'closed':
              case 'not_running':
                final (label, tone) =
                    _outcomeFromLog() ?? ('已结束', FullscreenLogTone.neutral);
                _statusLabel = label;
                _statusTone = tone;
              // 面板 5 分钟没等到新输出就收流，大仓库克隆这时可能还在跑：
              // 这是断流，不是拉取的结果。
              case 'timeout':
                _statusLabel = '连接已断开';
                _statusTone = FullscreenLogTone.failed;
                _errorMessage = _streamLostMessage;
              case 'failed':
                _statusLabel = '拉取失败';
                _statusTone = FullscreenLogTone.failed;
              case 'cancelled':
                _statusLabel = '已停止';
                _statusTone = FullscreenLogTone.neutral;
              default:
                _statusLabel = event.data.isEmpty ? '已结束' : event.data;
                _statusTone = FullscreenLogTone.neutral;
            }
          });
          return;
        }
        final lines = event.data.replaceAll('\r\n', '\n').split('\n');
        if (lines.isNotEmpty && lines.last.isEmpty) {
          lines.removeLast();
        }
        if (lines.isNotEmpty) {
          _log.append(lines);
        }
      },
      onDone: () {
        // 正常收尾时面板一定先发 done 帧（上面已经置了 _done）。没收到就断了，
        // 是代理或网络把连接掐了，拉取不随断流停下，不能说成「拉取完成」。
        if (!mounted || _done) return;
        setState(() {
          _done = true;
          _errorMessage = _streamLostMessage;
          _statusLabel = '连接已断开';
          _statusTone = FullscreenLogTone.failed;
        });
      },
      onError: (error) {
        if (!mounted) return;
        final msg = error is SseAuthFailure ? error.message : '拉取日志连接已断开';
        setState(() {
          _done = true;
          _errorMessage = msg;
          _statusLabel = error is SseAuthFailure ? '登录已失效' : '连接已断开';
          _statusTone = FullscreenLogTone.failed;
        });
      },
    );
  }

  @override
  void dispose() {
    _sseClient.close();
    _log.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FullscreenLogScaffold(
      title: '订阅拉取日志',
      subtitle: '订阅 #${widget.subscriptionId}',
      statusLabel: _statusLabel,
      statusTone: _statusTone,
      buffer: _log,
      loading: false,
      // 断线原因放进 errorMessage：只写进空态文案的话，正文有日志时就看不见。
      emptyMessage: _errorMessage != null
          ? '没有收到拉取日志'
          : _statusMessage ?? (_done ? '无日志内容' : '等待拉取输出...'),
      errorMessage: _errorMessage,
      configuredBackgroundColor: _logBackgroundColor,
    );
  }
}

class _StaticFullscreenLogPage extends StatefulWidget {
  final String title;
  final String subtitle;
  final String statusLabel;
  final FullscreenLogTone statusTone;
  final List<String> lines;
  final Color? configuredBackgroundColor;

  const _StaticFullscreenLogPage({
    required this.title,
    required this.subtitle,
    required this.statusLabel,
    required this.statusTone,
    required this.lines,
    this.configuredBackgroundColor,
  });

  @override
  State<_StaticFullscreenLogPage> createState() =>
      _StaticFullscreenLogPageState();
}

class _StaticFullscreenLogPageState extends State<_StaticFullscreenLogPage> {
  late final LogLineBuffer _log = LogLineBuffer()..replaceAll(widget.lines);

  @override
  void dispose() {
    _log.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FullscreenLogScaffold(
      title: widget.title,
      subtitle: widget.subtitle,
      statusLabel: widget.statusLabel,
      statusTone: widget.statusTone,
      buffer: _log,
      loading: false,
      follow: false,
      emptyMessage: '(无日志内容)',
      configuredBackgroundColor: widget.configuredBackgroundColor,
    );
  }
}

String _extractRequestErrorMessage(dynamic error, String fallback) =>
    extractErrorMessage(error, fallback);

String _subscriptionLogPreview(Map<String, dynamic> log) {
  final content = log['content']?.toString() ?? '';
  for (final line in content.split('\n')) {
    final trimmed = line.trim();
    if (trimmed.isNotEmpty) {
      return trimmed;
    }
  }
  return '(无日志内容)';
}