# Widget 构建约定

> Flutter widget 的真实写法与样式现状。**「样式现状」一节记录的是反模式**，
> 但它是当前 96% 界面的实际形态，改动前必须知道。

---

## Widget 类型选择（全库一致）

| 场景 | 用什么 | 例 |
|---|---|---|
| 页面，需要读 provider + 本地状态 | `ConsumerStatefulWidget` / `ConsumerState` | `task_list_page.dart:25`、`env_list_page.dart:240` |
| 页面，只读 provider 无本地状态 | `ConsumerWidget` | `app.dart:7`（全库仅此一处） |
| 页面，完全不碰 provider | `StatefulWidget` | `panel_log_page.dart:15`、`sponsor_page.dart:14`、`log_stream_page.dart:18` |
| 纯展示子组件 | `StatelessWidget` | `_NavItem`（`main_scaffold.dart:135`）、`TaskCronList`（`task_cron_list.dart:5`） |

全库 99 个 widget class。**未使用** `flutter_hooks`、`HookWidget`、`ConsumerStatefulWidget` 之外的任何变体。

### 构造函数写法

```dart
// lib/shared/widgets/task_cron_list.dart:5-15
class TaskCronList extends StatelessWidget {
  final List<String> expressions;      // 全部 final 字段前置
  final bool compact;
  final bool numbered;

  const TaskCronList({
    super.key,                          // 统一用 super.key，不写 Key? key
    required this.expressions,          // 必填用 required
    this.compact = false,               // 可选给默认值，不用可空
    this.numbered = true,
  });
```

私有子组件不传 `key`：

```dart
// lib/shared/widgets/main_scaffold.dart:142-148
const _NavItem({
  required this.icon,
  required this.activeIcon,
  required this.label,
  required this.isActive,
  required this.onTap,
});
```

---

## 私有子组件：写在同一个文件里

仓库现状是**同文件私有 class**，不是拆成独立文件：

- `_TaskCard` / `_MetaChip` → `task_list_page.dart:1580 / 2702`
- `_EnvCard` / `_HeaderChipButton` → `env_list_page.dart:1907 / 749`
- `_LoginLogsTab` / `_SessionsTab` / `_IpWhitelistTab` / `_TwoFaTab` / `_VerifyCodeInput`
  → 全部在 `security_page.dart`（1249 行）
- `_FileTreeItem` / `_ScriptVersionSheet` → 全部在 `script_list_page.dart`（2887 行）。
  脚本「调试运行」v3.0 起是独立页面 `ScriptDebugLogPage`（`script_debug_log_page.dart`，路由 `/scripts/debug-log`），
  原来同文件的 `_ScriptDebugRunSheet` 已删

只有 `dashboard` / `app_lock` / `login` 三个 feature 有 `widgets/` 目录。

> **指引**：新增子组件时，若该组件**只服务当前页面**且不超过 ~150 行，按现状写同文件私有 class；
> 若可能被第二个页面用到，直接放 `lib/shared/widgets/`（那里目前只有 2 个文件，非常缺）。

---

## 样式：组件层已建立并接线（第 1 期完成）

### 圆角：五档，取值已拍板固定

`lib/core/theme/design_tokens.dart` 的 `AppRadius`：

| 档 | 值 | 角色 |
|---|---|---|
| `control` | 4 | **控件**（Checkbox 方框等尺寸恒定的东西） |
| `sm` | 8 | 图标底板、微徽章 |
| `md` | 12 | 输入框、内嵌块、按钮 |
| `lg` | 16（v3.0 起；v1.x / v2.0 是 14） | 卡片 |
| `pill` | 999 | chip、进度条 |

改造前是 **11 种散装取值**（4/8/9/10/12/14/16/18/20/24/999，其中 9 和 24 各只出现一次
——那是手滑不是设计）。现在 `lib/` 下活代码里 `Radius.circular(<字面量>)` **一处不剩**。

> **硬规则**：
> 1. 新代码只能用这五个名字，**禁止新增第六档**，也禁止写字面量。
> 2. `control` 与 `sm` 值不同源：`control` 描述**控件**（尺寸恒定，半径就是半宽的比例，
>    18dp 的 Checkbox 上 4 占 22%、8 占 44% 已接近圆）；`sm/md/lg/pill` 描述**表面**
>    （尺寸由内容撑开）。两者不同量纲，不要互相替代。
> 3. 取值经用户拍板**保持当前值不变**——11 种收敛成 5 种的一致性收益已经拿到，
>    再压绝对值只产生「不一样」不产生「更干净」。要改必须重新拍板。
>
> v3.0（Nordic Calm）重新拍板过一次：`lg` 14 → 16，v2.0 加的 `card / cardSm / tile` 三档也换了取值
> （`design_tokens.dart:11-37`，见下文「v3.0 设计令牌与共享组件」）。第 1 条现在的意思是：只用这八个名字，
> 不加第九个、不写字面量（v3.0 审查里分段滑块写过 `circular(9)`，已改成 `AppRadius.md - _inset`）。
> ⚠️ 上面「活代码一处不剩」已不成立：`task_detail_sheet.dart:620` 的日志尾巴块写着 `circular(16)`（v2.0 起就有，v3.0 没改），
> 改到那里时换成 `AppRadius.lg` / `cardSm`。

### ⚠️ `AppSpacing` 有同名档位，是最容易误删的一处

`AppRadius` 与 `AppSpacing` 都有 `xs / xl / xxl` 这类名字。`AppRadius` 的三个已在
第 1 期删除（零引用），但 **`AppSpacing.xs` / `AppSpacing.xl` 有 4 处在用**
（`dashboard_page`、`sponsor_page`、`app_buttons` ×2、`app_state_views`）。

删档位前必须区分是哪个类，只按 `\b(xs|xl|xxl)\b` 搜会连坐。

### 卡片与提示条：走组件，不要内联 `BoxDecoration`

| 组件 | 调用点 | 用途 |
|---|---|---|
| `AppCard` | **46** | 一切「卡片形」表面（有底色 + 圆角，通常有边框） |
| `AppNotice` | **11** | 淡底提示条（帮助说明、错误提示、模式横幅） |
| `AppLoadingView` / `AppEmptyView` / `AppErrorView` | 各 3~4 | 列表三态 |

`BoxDecoration(` 从改造前的 **134 处降到 76 处**，剩下的是真正不该用 AppCard 的：
`BoxShape.circle` 的圆钮与状态点、微徽章 / chip、图标底板、单边描边的分隔线，
以及两处 `AnimatedContainer` + `Matrix4` 左滑操作（`AppCard` 不接
`duration/curve/transform`）。

`boxShadow` 与 `LinearGradient` 全库**均为 0**。扁平化不靠投影和渐变分层，
靠 1px 边框 + 底色差。（第 1 期的数字。v2.0 起底栏与分段滑块有投影，v3.0 又给白色浮层卡、分组列表加了 `softShadow`，
现在 `lib/` 里 5 个文件写 `boxShadow`；新加投影取 `AppSurfaces.softShadow / tabBarShadow`（分段滑块那份还是内联的），见下文「v3.0 设计令牌」。）

#### `AppCard` 有一处容易被当成手滑的实现细节

有交互分支（传了 `onTap`/`onLongPress`）走 `DecoratedBox > Material > InkWell > Padding`，
`Padding` 在 `bordered` 时会**额外加 1dp**：

```dart
final effectivePadding = bordered
    ? padding.add(const EdgeInsets.all(AppBorderWidth.hairline))
    : padding;
```

因为无交互分支走 `Container(padding:, decoration:)`，而 `Container` 在有 `decoration`
时会把 `border.dimensions` 并进内边距（`_paddingIncludingDecoration`），
`DecoratedBox` 不会。不补这 1dp，同一个 `padding:` 参数在两个分支给出不同结果。
**删掉它会凭空改变所有交互卡的尺寸。**

> 同一个机制也解释了：`Container(padding: all(20), decoration: 带 border)` 的内容
> 实际内缩是 **21dp** 不是 20dp。算裁切/对齐几何时要记得。

### 颜色来源：`AppColors` 静态常量，不是 `ColorScheme`

> ⚠️ **本节是 v1.x 的记录，表里的取值是 v3.0 之前的。** v3.0 把 `AppColors` 整体换成了 Nordic Calm 取值
> （`primary` `#2B5BEE`、`success` `#15803D`、`danger` = `red500` `#DC2626`、`slate*` 换成暖石色，`app_theme.dart:10-76`），
> 类注释写明：这些常量按浅色底调，放到深色卡片上当文字只有 3.1~3.5:1，**界面颜色一律走 `context.palette`**，
> `AppColors` 只留给终端、编辑器这类自带底色的固定配色。新代码按下文「v3.0 设计令牌与共享组件」写。

`lib/core/theme/app_theme.dart` 定义了主色 + Slate 色板
（`AppColors.primary = #409EFF`、`slate50`…`slate950`、`red500`、`blue500`…）。
主色已在第 0 期 R4 与面板 v3.0.0 的 `--el-color-primary` 对齐，
浅/深变体取 Element Plus 的 `primary-light-9` / `primary-dark-2`。

> ⚠️ **主色现在是蓝色**，与 `AppColors.blue500 (#3B82F6)` / `blue600 (#2563EB)` 很接近。
> 主色换蓝后，历史上那些用主色表达「成功 / 已启用」的地方与「运行中 / 进行中」撞了色，
> 现已在 `AppColors` 里补上真实语义色并逐处改用：

| 语义 | 常量 | 取值 | 用途 |
|---|---|---|---|
| 成功 / 已启用 / 已安装 | `success` / `successDark` / `successLight` | `#67C23A` / `#529B2E` / `#F0F9EB` | 状态圆点、深色前景 / 浅色前景 / 浅色淡底 |
| 运行中 / 进行中 / 信息 | `info` / `infoDark` / `infoLight` | 等同 `primary` / `primaryDark` / `primaryLight` | 同上 |
| 失败 / 危险 | `danger` / `dangerDark` / `dangerLight` | 等同 `red500` / `red600` / `red100` | 同上 |
| 排队中 / 警告 | `warning` | 等同 `amber500` | — |
| 已禁用 / 中性 | `neutral` | 等同 `slate500` | 徽章前景 |

> 绿色三兄弟取面板 Element Plus 的 `--el-color-success` / `success-dark-2` / `success-light-9`，
> 与主色同源；红 / 琥珀只建立语义别名，视觉不变。
>
> **状态判断处一律用上表的语义名**，不要再直接挑 `primary` / `blue500` 当状态色，
> 也不要写裸 `Color(0xFF...)`。`primary` 只用于「品牌 / 选中 / 焦点 / 下拉刷新」这类主色语义。

页面**直接引用 `AppColors.xxx`**，而不是 `Theme.of(context).colorScheme.xxx`。
两种写法在同一个文件里混用，例如 `main_scaffold.dart:71` 用 `AppColors.slate900`，
`:154` 用 `Theme.of(context).colorScheme.onSurfaceVariant`。

> 设计令牌已落在 `lib/core/theme/design_tokens.dart`。新代码请：
> 1. 圆角 / 间距 / 描边宽度走 `AppRadius` / `AppSpacing` / `AppBorderWidth`，**不写裸数值**；
> 2. 明暗分支走 `AppSurfaces.of(context)`，**不再手写 `isLight ? A : B`**；
> 3. 卡片用 `AppCard`、提示条用 `AppNotice`、列表三态用
>    `AppLoadingView` / `AppEmptyView` / `AppErrorView`；
> 4. 必须用固定色时统一走 `AppColors`，**不要写裸 `Color(0xFF...)`**；
> 5. 不要新增第六档圆角。

#### 第 2 条的例外：复刻件（v3.0 起已无在用实例）

「复刻件」指的是：因为 Dart 私有类 import 不到，只能在另一个文件里照抄一份的同款组件。
这类组件可以沿用 `isLight ? A : B`，好让两份逐字相同。

历史上唯一的一对是 `more_page.dart` 的 `_SettingsItem` 与 `about_page.dart` 的 `_LinkItem`
（v1.3.7 / APP issue #12）。v2.0 起两页的行都直接拼 `AppGroupedRow` + `AppIconTile`，
`more_page.dart` 只转发到 `SettingsPage`，这两个类已不存在，例外目前没有适用对象。

新代码不要再造复刻件：可能被第二个页面用到的行，放进 `lib/shared/widgets/`。
行里放的不是 `AppIconTile`（头像、首字母圆等）时，尺寸用 `AppGroupedRow.leadingWidth`，
不要抄数字——关于页、赞助页的头像就是按这条改的（v3.0.0，`grouped_row_avatar_test`）。

### 前景色：淡底走 `tintFg`，实底走 `solidFg`，两者明暗方向**相反**

> v3.0 改了系数：`tintFg` 22%、`solidBg` 35%、`tintBg` alpha 20 / 32、`tintBorder` 52 / 84（`design_tokens.dart:225-239`）。
> 下面的 20% / 40% 推导与对比度数字是 v1.x 色板下量的，没有按 v3.0 重算。新代码里状态色当文字优先用
> `palette.*Ink`（见下文「v3.0 设计令牌」）；`tintFg` / `solidBg` / `solidFg` 现在只有 `AppNotice`、`AppSnack`、
> `app_buttons.dart` 三个共享组件在用。

```dart
// 淡底（withAlpha 的徽章 / chip / 提示条）
Color tintFg(Color c) => isLight ? Color.lerp(c, Colors.black, 0.2)! : c;

// 实底（SnackBar 这类整块着色的背景）
Color solidBg(Color c) => isLight ? Color.lerp(c, Colors.black, 0.4)! : c;
Color get solidFg      => isLight ? Colors.white : AppColors.slate950;
```

**为什么必须用它们**：`tintBg()` 浅色模式是 `withAlpha(18)`，若调用方拿**同一个满强度色**
当前景，数学上对比度封顶约 2.6:1。绿色更糟（`success` 亮度高，只有 2.13:1），
`warning` 是 2.04:1。套上 `tintFg` 后分别升到 3.93 / 3.27 / 3.14:1。

**为什么 20% 这个系数**：`Color.lerp(c, black, 0.2)` 逐字节复现了 `primaryDark` / `successDark`
——Element Plus 的 `dark-2` 定义就是 `mix($color, black, 20%)`，两个常量当初就是抄它的。
所以 `tintFg` 不会分裂出第二种深蓝 / 深绿。

**为什么 `solidBg` 明暗方向相反**：SnackBar 的默认底是 `inverseSurface`（与页面相反）。
若照 `tintFg` 那样深色返回原色，浅色那支深绿 `#3E7423` 摆到 `slate950` 页面上只有
2.42:1，连非文字的 3:1 都不到。且 20% 的 `dark-2` 配方在**实底**上不够用
（白字压 `successDark` 只有 3.45:1），必须压到 40%。

> ⚠️ **淡底前景不要二次加深**：有些 `_statusFg()` 函数浅色模式**已经返回 `*Dark`**
> （`backup_page`、`task/dep/subscription` 的状态色）。对它们再套 `tintFg` 会得到
> `#29659F` 这种过深的颜色。套之前先确认调用方传的是满强度色。

> **已知未达标（不是本期引入的）**：按 WCAG 对 10px 加粗文字的真实要求 4.5:1，
> `primary` 3.93 / `success` 3.27 / `warning` 3.14 仍不够，只有 `danger` 5.05 过线。
> 补齐需要加深 `AppColors` 的全局常量，用户已决定**保持与面板 Element Plus 一致、不加深**。

---

## v3.0 设计令牌与共享组件（Nordic Calm，APP v3.0 起；新代码一律按这一节写）

v2.0 立下的名字（`AppPalette`、`AppRadius.card`、`AppText` 等，契约见归档任务 `11-24-app-ui-refresh-proposal/wave-a-handoff.md`）
没有变；v3.0（`176b460`，Nordic Calm 改版）换了取值，v3.0 审查修复又补了几条约定。这里只记规则、实际取值和坑。
**取值以 `lib/core/theme/` 为准**，改了令牌就同步改这里。

### 令牌

**色板**：只用 `context.palette`（`AppPalette` ThemeExtension，`app_palette.dart:108-162`，由 `design_tokens.dart` 导出）。

| 令牌 | 浅色 | 深色 | 用途 |
|---|---|---|---|
| `bg` | `#F6F6F3` | `#121316` | 页面底 |
| `card` / `card2` | `#FFFFFF` / `#EFECE6` | `#1B1D21` / `#25282E` | 卡片 / 卡内次级块。`card2` 也是全局输入框的默认填充（`app_theme.dart:166-167`） |
| `fill` | `#1C1917` 8% | 白 14% | 分段底槽、搜索框、次要按钮、底栏选中态 |
| `thumb` | `#FFFFFF`（带投影） | `#5A606B`（无投影，对 `card2` 底槽 2.34:1） | 分段滑块 |
| `text` / `text2` / `text3` | `#1C1917` / `#68625D` / `#A8A29E` | `#F5F5F4` / `#A8A29E` / `#78716C` | 正文 / 次要 / 弱化 |
| `separator` | `#1C1917` 7% | 白 8% | 发丝分隔线 |
| `accent` `ok` `err` `warn` `purple` | `#2B5BEE` `#15803D` `#DC2626` `#D97706` `#6D5BD0` | `#6C93FF` `#22C55E` `#F87171` `#FBBF24` `#A78BFA` | 状态实色：图标、圆点、图表、进度条、实色底 |
| `accentInk` … `purpleInk` | `#224BC9` `#147538` `#C81E1E` `#9A5200` `#5845BC` | 与实色同值 | 状态色**当文字** |
| `onStatus` | `#FFFFFF` | `#121316`（与 `bg` 同值） | 状态实色底上的前景，见下 |
| `primaryBtnBg` / `primaryBtnFg` | `#2B5BEE` / `#FFFFFF` | 同左（两套同值） | 钴蓝主按钮（5.48:1） |
| `glass` / `glassBorder` | 白 88% / `#1C1917` 7% | `#1B1D21` 88% / 白 8% | 悬浮底栏、顶栏毛玻璃 |

- 淡底用 `palette.tint(色)`（浅 9% / 深 16%，`app_palette.dart:167`）。
- **状态色当文字一律用墨色 `*Ink`**（`test/core/theme/app_palette_test.dart` 钉住对 `card` / `bg` ≥ 4.5:1）；实色只给图标、圆点、
  图表、进度条和实色底。不再新增 `AppColors.*`、`Color(0x…)`、`Colors.*`（插画色、编辑器 / 日志内容色例外，要注释）。

**`onStatus`：状态实色底上的前景**（`app_palette.dart:89-95`）

- 浅色白、深色深墨 `#121316`。深色的五个状态色都提亮了，白字压上去只有 1.7~2.9:1（红底按钮 2.77:1），换深墨后 ≥ 6.4:1。
- **只给粗体短标签和图标**：红底确认按钮的文字、实色徽章的数字、`AppIconTile(solid: true)` 的图标。浅色 `warn` 实底配白只有
  3.19:1（测试对这一组按非文字 3:1 放行），所以浅色 warn 实底上只放图标；要放文字就另定前景，或改用 tint 底配 `warnInk`。
- **钴蓝主按钮不用它**：`primaryBtnBg` 两套都是 `#2B5BEE`，上面配 `primaryBtnFg`（白）；深墨压 `#2B5BEE` 只有 3.39:1。
- 主题层跟着它走（`app_theme.dart`）：`ColorScheme` 的 `onPrimary / onSecondary / onError`（`:91`、`:93`、`:100`）、Checkbox 选中的勾
  （`checkboxTheme.checkColor`，`:268-271`）、Switch 打开时的滑块（`switchTheme.thumbColor`，`:247-256`，关闭态仍是白）。
  靠 `onPrimary` / `onError` 画前景的 M3 组件（Badge、DatePicker 选中日等）深色下都是深墨。页面单独给 Switch 传
  `thumbColor` / `activeThumbColor` 时，打开态也要用 `onStatus`。
- 已知未处理：`sliderTheme.thumbColor` 仍是白（`:284-288`），深色下压 accent 轨道 2.89:1；浅色关闭态 Switch 的白滑块压在 8% `fill`
  轨道上（v2.0 起如此）。

**🔴 底色取自状态色的实心按钮，必须显式写 `foregroundColor`**

- 主题里 `FilledButton` / `ElevatedButton` 的前景是 `primaryBtnFg`（`app_theme.dart:181-201`，两套都是白），那是给钴蓝底配的。
  `FilledButton.styleFrom(backgroundColor: palette.err)` 不写前景，深色下就是白字压提亮的红，只有 2.77:1。
- 实色底写 `foregroundColor: palette.onStatus`，淡底（`palette.tint(...)`）写对应的墨色。拿 `palette.accent` 当底（深色是提亮的
  `#6C93FF`）同样配 `onStatus`；要的是钴蓝主按钮就用 `primaryBtnBg` + 主题默认前景。
- 守护测试 `test/core/theme/status_button_foreground_test.dart`：扫描整个 `lib/`（先剥掉注释和字符串），`*.styleFrom(` / `ButtonStyle(`
  的 `backgroundColor` 里出现 `.accent / .ok / .err / .warn / .purple`（含 `*Ink` 与 `tint(...)`、三元式）而同一个调用没写
  `foregroundColor`，就红。现有的点：`env_list_page` 4 处、`log_list_page` 3 处、`settings_page` 1 处、`task_list_page` 2 处，改这些页时别删。
- 深色下的实测对比度另有 `test/core/theme/dark_mode_contrast_test.dart`（日志 / 变量页的红底删除按钮、替换导入、更新弹窗、视图编辑器）。

**其余令牌**（`lib/core/theme/design_tokens.dart`）

| 类 | 取值 | 位置 |
|---|---|---|
| `AppRadius` | `control 4`、`sm 8`、`md 12`、`lg 16`、`pill 999`；`card 20`（区块大卡、分组列表、底部弹层顶角、对话框）、`cardSm 16`（双列小卡、行级卡）、`tile 11`（按 46dp 方块定，`AppIconTile` 按 `tile * size / 46` 缩，34dp 时约 8.1） | `:11-37` |
| `AppText` | `largeTitle 23 / w600`、`section 15 / w600`、`cardTitle 16 / w600`、`body 15 / w400`、`caption 13`、`meta 11.5 / w500`；最高字重 w600；数字用 `AppText.tabular(style)` | `:77-129` |
| `AppSpacing` | `xxs 4`、`xs 6`、`sm 8`、`md 12`、`lg 16`、`xl 20`、`xxl 24`；`pageHorizontal 20`；兜底 `listBottom 108` | `:40-60` |
| `AppTabBarMetrics` | 胶囊高 58、离底至少 10、左右 20 | `:63-74` |
| `AppMotion` | `fast 120`、`normal 220`、`sheet 340`、`slide 360` ms；`spring = Cubic(0.22, 1.0, 0.36, 1.0)`（不再末段回弹） | `:132-149` |
| `AppSurfaces` | `cardBorder`（浅 5% 暖黑 / 深 8% 白）；`softShadow`（白色浮层卡、分组列表）；`tabBarShadow`（悬浮底栏专用：浅 `0x140F172A` / 深 `0x47000000`，blur 28、spread −6、offset (0, 10)） | `:184-212` |

- 动效：时长走 `AppMotion.of(context, d)`（减少动画时为 0），判断用 `AppMotion.reduce(context)`；唯一例外是「按住运行」的进度条（功能性）。
- 明暗：`themeModeProvider`（本机键 `app_theme_mode`），`main.dart` 在 `runApp` 前 `ThemeModeNotifier.preload()`。
- 明暗分支的投影收进 `AppSurfaces`：底栏用 `context.surfaces.tabBarShadow`（`main_scaffold.dart:216-217`），不在页面里手写
  `isLight ? A : B`。分段滑块浅色那份投影还写在 `app_segmented.dart:76-84`，没收进令牌。
- Tab 页底部留白：`AppSpacing.listBottomOf(context)`（在 ListView 外面读），不要写死。

### 共享组件（`lib/shared/widgets/`）
`AppLargeTitleHeader`（含 `.sliver`）、`AppGlassCircleButton`、`AppGroupedList` / `AppGroupedRow`、`AppIconTile`、`AppSegmented<T>`、`AppPillButton`（primary / secondary / danger）、`NotchedCard`、`HoldToRunButton`、`showAppSheet`（默认 `CupertinoSheetRoute`，`fullHeight: false` 回落 `showModalBottomSheet`）、`FullscreenLogScaffold`（全屏日志页外壳，见下）。页面优先拼这些，不要再各写一份胶囊 / 分组卡 / 日志页。

| 组件 | 公开尺寸 / 约定 | 位置 |
|---|---|---|
| `AppGroupedRow` | 行尺寸的唯一真源：`hPad 16`、`gap 12`、`leadingWidth = AppIconTile.defaultSize`（34）、`textStart = hPad + leadingWidth + gap`（62）、`minHeight 52`。分隔线左端 = `textStart`（没有 leading 时是 `hPad`），右端 = 行宽 − `hPad` | `app_grouped_list.dart:117-135`、`:141`、`:217-233` |
| `AppIconTile` | `static const defaultSize = 34`，构造默认值引用它；实色与浅底的圆角都按 `AppRadius.tile * size / 46` 缩（同组混排、选中态切实色时外形不跳）；实色底上的图标用 `onStatus` | `app_icon_tile.dart:12-43` |
| `AppSegmented` | 整个控件占 `AppTapTarget.min`（44），每段点按区铺满这 44；看得见的底槽 `trackHeight = 38`（公开），滑块内缩 3、圆角 `AppRadius.md - _inset` 与底槽同心。测试 key：`app-segmented-track` / `app-segmented-thumb` | `app_segmented.dart:5-29`、`:43-75` |
| `HoldToRunButton` | `radius`（默认 `AppRadius.pill`；与 `AppPillButton` 同处一个位置、状态一变就互换时传 `AppRadius.md`）。`width` / `height` 只是名义尺寸，外面给紧约束时按实际约束布局：图标圆按实际高度算（`h − 14`，夹在 24~38），离左边与离上下一样远（`(h − icon) / 2`，胶囊时与左端半圆同心）。测试 key：`hold-to-run-progress` / `hold-to-run-icon` | `hold_to_run_button.dart:6-33`、`:97-105` |
| `NotchedCard` | `defaultNotchSize` 208×82、`defaultNotchGap` 12、`defaultSlotSize` 196×70（缺口减间隙，就是嵌入组件实际拿到的紧约束）。往缺口里放东西按 `defaultSlotSize` 给尺寸，别靠嵌入组件自己的默认值（常用任务卡 `favorite_task_cards.dart:255-281`） | `notched_card.dart:40-57` |

- 上千行的懒加载列表不要直接用 `AppGroupedList`（它一次建完所有行）：参照变量页，组头 + 行摊平给 `ListView.builder`，传 `showSeparator`。
  **行的内边距、文字起点、分隔线一律引用 `AppGroupedRow.hPad / gap / leadingWidth / textStart / minHeight`，不要抄数字**：v3.0 把
  18 / 36 / 14 改成 16 / 34 / 12 时，抄了数字的变量页、任务页「所有任务」、日志列表三处全错开了（现已改成引用常量）。
  这三处的分组容器还没补 `cardBorder` 描边与 `softShadow`，外观与 `AppGroupedList` 仍有差别（要另定首尾行的描边方案）。

### `FullscreenLogScaffold`：全屏日志页外壳（v3.0 起）

`lib/shared/widgets/fullscreen_log_scaffold.dart`。七个日志页都用它（清单见下文「日志正文」）：页面只持有 `LogLineBuffer`、状态文案和
按钮回调，正文（`LogView`）、页内搜索、首处报错、复制、护眼暗底、底栏都在壳里。

- **`errorMessage`**（`String?`，`:359-364`）：去掉首尾空白后非空时，在顶栏 / 搜索栏下方、正文上方显示一条整宽提示（`_buildErrorBanner`，
  `:1313`）：错误图标 + 13 号字、不限行数不截断，底色 `tint(err)`，字用 `errInk` 经 `logTheme.readable` 保证 ≥ 4.5:1，带
  `Semantics(liveRegion)`，key `fullscreen-log-error-banner`。日志空不空都显示，`emptyMessage` 照常居中。断线、接口失败这类原因放这里，
  不要只塞进状态胶囊（96dp 宽、单行省略）或 `emptyMessage`（日志非空时看不见）。
- **`menuBusy`**（默认 false，`:382-386`）：菜单里发起的慢操作（下载原始日志、兜底查任务命令）在跑时，`⋮`（key `fullscreen-log-menu`）
  换成 18×18 小转圈，菜单照样能点开、复制等项照常可用。**只做反馈、不兼任锁**，防重入靠页面自己的状态位。`openScriptBusy` 同理：
  「跳脚本」芯片图标换成转圈，且不响应点击。
- **`enableAccountFilter`**（默认 false，v3.0.2，面板 issue #211）：日志里出现至少两个 `conc` 账号前缀 `[变量名#序号] ` 时，在顶栏 / 搜索栏下方
  显示「全部 #1 #2 …」。**只给 `LogStreamPage` 和 `TaskLiveLogPage` 开**，别的日志里碰巧长成这样的行不是账号。默认「全部」；`desi` 没有标记，不猜。
  - 匹配规则 `_accountTagPattern` 与面板 `web/src/utils/ansi.ts` 的 `ACCOUNT_TAG_PATTERN` 逐字一致，改一边要同步另一边。
  - **先按裸 `\r` 拆段再认账号**（`_accountPartsOf`）：服务端给每个以 `\n` 或裸 `\r` 结尾的片段各加一次前缀，而历史日志只按 `\n` 切行，
    进度条会让几个账号挤在同一行。只看行首会把别人的结果算到第一个账号头上。同一行里同一账号只留最后一段（等同终端覆盖）。
  - 选中后正文、搜索、首处报错用单独的 `LogLineBuffer`（`_shownBuffer`）；行数、复制、下载仍是完整日志。行号与「已定位至第 N 行」按当前账号的内容数。
  - 扫描是增量的（`_syncAccounts` 记 `generation` 与已扫到的绝对行号），账号条放进 `_bufferSignature`：没有新序号时逐行追加不整页重建、不重扫。
  - 搜索打开且键盘以上剩余高度不足 `_accountBarMinHeight`（300dp，手机横屏）时账号条先让位，选中不变；否则正文被挤到 0 高并溢出。
  - 源缓冲区丢过开头时给 `LogView` 传 `earlierTruncated: true`：只说「更早的部分未显示」，不给行数（丢掉的行里有多少属于这个账号已经数不出来）。
  - **已知限制**：一次性 `replaceAll` 超过一万行时，只出现在已裁掉开头里的账号没有胶囊；若只剩一个序号，账号条不出现。
  - 测试按 Key 找：`fullscreen-log-account-bar`、`fullscreen-log-account-all`、`fullscreen-log-account-<序号>`。
- **复制提示在点击那一刻现算**（`_copyAll`，`:710`）：`buffer.droppedCount > 0` 时一律「已复制最近 N 行」（N = `buffer.length`），
  传了 `truncatedCopyHint` 就接成「已复制最近 N 行，<hint>」；没截断才用 `copySuccessToast ?? '日志已复制到剪贴板'`。底栏芯片与菜单里的
  复制项截断后也写「复制最近 N 行」。页面**不要在 build 时算截断文案传进来**：流式追加不重建页面，build 时算的文案到点击时早过期了。
- **底栏工具芯片只在缩成图标时才带 `Tooltip`**（`:1793`，同 `AppChipButton`：带字形态再套一层，TalkBack 会读两遍）。底栏按宽度分四档
  依次把芯片缩成 44dp 图标、收起「复制」（`_buildFooterRow`，`:1461`），最窄一档也放不下才横向滚动，「首处报错」始终在最左。
  **测试按 Key 找，不要 `find.byTooltip('复制全部')`**（带字形态找不到）：`fullscreen-log-first-error` / `fullscreen-log-copy` /
  `fullscreen-log-open-script`；主按钮 `fullscreen-log-stop` / `fullscreen-log-rerun`；状态胶囊 `fullscreen-log-status-pill`；
  搜索计数 `fullscreen-log-search-count`。
- 顶栏「护眼暗底」按钮只在底色本来是浅色时出现（深色主题且面板没配色、或面板配了深色日志底时隐藏，`:1542`）；`⋮` 菜单里的
  「独立护眼暗底 (#14161A)」一直在。深色主题下的页面测试要切它，改用浅色主题或走菜单。
- 首处报错与搜索命中由 `FullscreenLogIndex`（`:175`）随追加增量维护，每行最多判两次，搜索不设命中上限。报错判定
  `looksLikeLogErrorLine`（`:147`）的关键词是共享常量 `kLogErrorKeywords`（`lib/shared/utils/log_error_keywords.dart`），与面板
  `attentionErrorKeywords`、日志列表的 `pickLogErrorLine` 逐项一致（含 `fail` / `timeout` / `refused` / `not found` / 超时 / 拒绝 /
  不存在），改表要同步改面板；`log_error_line_test` 钉住两边一致。`pickLogErrorLine` 也像面板（#187）一样跳过 conc / desi 的账号说明行
  （`[按账号并发]` / `[指定账号]` 开头），退回最后一条非空行时不拿它顶上。比那两处多一步先抹「没出错」的写法（它们只看失败日志，这里每份都判）：
  带引号的键、`k=v`、带下划线的键、对象字面量里的一项、Node 多行对象里缩进且小写开头的属性行（`  error: null,`、`  errorCode: 0,`）、
  单独的计数词（可带 count 后缀）加 0（`Errors: 0`、`failCount: 0`、`超时 0 次`）、超时配置（`timeout: 30`、`"timeout": 30000,`、
  `超时时间：30 秒`，数后面紧跟分隔符或行尾才算）不算；不带引号或大写开头的「异常名: 0 / null / None / False」（`KeyError: 0`、
  `    KeyError: 0`）、`timeout of 5000ms exceeded` 算报错。计数里的 0 紧挨着冒号、逗号、小数点时不算「0 个」：行首整点时间
  （`08:00:00 ERROR …`、`08:00 失败`）、`ERROR: 00:00:05 …`、`1,000 errors` 照样算报错。
- 日志表面配色 `resolveLogSurfaceTheme`（`log_background.dart:204`）保证 `mutedForeground` 压在日志底与栏底上都 ≥ 4.5:1
  （`kLogMinTextContrast`；面板配了偏灰的底时用 `ensureLogContrast` 朝前景色挪，默认底上原样不动）；压在半透明填充（搜索框、胶囊）上的
  文字用 `LogSurfaceTheme.readable(color, on: 合成后的实色)` 再校一次。

### 踩过的坑（v2.0 / v3.0 实测）
- **全局输入框是灰色填充**：放进白色卡片里的 `TextField` 要 `filled: false`，否则白卡套灰块（登录页、脚本查找条都踩过）。
- **v3.0 起输入框默认填充是不透明的 `card2`**：放进 `card2` / `surfaces.subtle` 底的容器里会融成一片、看不出哪里能点。二选一：给输入框传
  `fillColor: palette.card`，或者把容器改成 `card` 底（视图编辑器的规则卡片就是这么修的，`task_view_sheets.dart:536-539`）。
- **Flutter 3.27 起默认开启深链路由**：启动 Intent 里的 URI 会被推给 GoRouter。桌面小组件用 `daidai://…`，所以 `AndroidManifest.xml` 里保持 `flutter_deeplinking_enabled = false`，入口统一由 `IntegrationService` 解析。
- **面板没有 `GET /tasks/:id`**：按 id 取任务用 `shared/api/task_lookup.dart` 的 `fetchTaskById`（拉 `GET /tasks?all=1` 再找），不要自己拼单条接口。
- **`MissingPluginException` 不是 `PlatformException` 的子类**：调插件（尤其 local_auth）时两个都要接，否则网页版 / 测试环境会冒未捕获异常。
- **验 Flutter web 构建时先清 Service Worker 缓存**（CDP `Storage.clearDataForOrigin` + `Network.setCacheDisabled`），否则浏览器继续跑旧的 `main.dart.js`，会把已修的问题误判成没修。网页版刷新会丢登录态，每轮要重新登录。

## 对话框与浮层

全库 `showDialog` / `showModalBottomSheet` / `AlertDialog` 合计 **133 处 / 18 文件**，
没有统一封装，每处自己写 `AlertDialog` 或 `showModalBottomSheet`。

> 这个数字**在涨**（改造期记的是 127 处 / 17 文件）。没有封装意味着每新增一个弹窗就多一份
> 圆角 / 按钮高度 / 取消文案的自由发挥，涨的是后面统一时要改的量。新增弹窗前先看看
> `script_list_page.dart`（23 处）那几个 `showDialog` 是不是已经有能抄的形状。

`app_theme.dart:211-227` 给了 `bottomSheetTheme`（顶部 20 圆角）和 `dialogTheme`（20 圆角），
这部分因为走的是 Material 组件，**是少数真正生效的主题配置**。

---

## 用户提示：统一走 `AppSnack`

改造前 7 个文件里各自定义了**逐字相同**的私有 `_showMessage`（8 份，含
`script_list_page.dart` 里的两份）。第 0 期 R4 把它们收敛成
`lib/shared/widgets/app_snack.dart`：

第 1 期提交 4 给它加了语义色调 `AppSnackTone{neutral, success, error, warning}`，
各页面按语义留 2~4 行委托：

```dart
// 中性告知（用户主动取消、空结果等），配色与第 0 期完全一致
void _showMessage(String message) => AppSnack.show(context, message);

// 成功 / 失败 / 警告
void _showSuccess(String message) => AppSnack.success(context, message);
void _showError(String message) => AppSnack.error(context, message);
void _showWarning(String message) => AppSnack.warn(context, message);

// 需要覆盖上一条提示时（应用锁设置页），三个快捷方法都支持：
AppSnack.error(context, message, replaceCurrent: true);
```

规则：

- **失败必须用 `error`**，不能再让「保存失败」和「保存成功」长得一样。
- 用户主动取消、"暂无可清理内容" 这类**不表态**的提示留 `neutral`。
- 校验没过 / 平台不支持 / 部分成功用 `warning`，不要一律报红。
- 没有 `info`：蓝色已被 `AppColors.info` 占去表示「运行中」，提示条不再占用。
- 底色前景一律走 `AppSurfaces.solidBg / solidFg`，禁止在调用点自己挑颜色。
- 版式（`floating` + margin + 圆角）只在 `AppSnack` 里定，**不要**再加
  `SnackBarThemeData`，两边同时配会互相盖。

> `main_scaffold.dart` 的「5 秒内再按一次返回键退出」在提交 4 里**一并迁到了
> `AppSnack.show(replaceCurrent: true, duration: 5s)`**。它本不在这一提交的范围内，
> 但提交 4 把 `AppSnack` 的版式改成了 `floating`，不迁它就会变成全 App 唯一一条
> 还是通栏方块的提示条 —— 而它恰恰是出现频率最高的之一。
> **一般规则：本提交造成的不一致，在本提交里修掉，不推给 backlog。**
>
> **v1.3.1 起全库零裸调用。** 曾经的 111 处（14 个文件）已全部迁完，
> 现在 `showSnackBar(` 只剩 `app_snack.dart` 自己那 2 处：一处在文档注释里、
> 一处是 `AppSnack` 的实现本体。**新代码一律走 `AppSnack`，不要开新的裸调用。**

### 迁移时最容易踩的一个坑

不少调用点原本会提前把 messenger 存下来规避 async gap：

```dart
final rootMessenger = ScaffoldMessenger.of(context);   // 弹窗 builder 里
...
rootMessenger.showSnackBar(...);
```

`AppSnack` 收的是 `BuildContext` 不是 messenger，所以这个变量迁完会变成未使用。
**删掉它，改传页面自身的 `context`**（不是弹窗的 `ctx`）——`ScaffoldMessenger.maybeOf`
解析到的是同一个根 messenger，弹窗 pop 之后照样能弹。前提是每个 `await` 之后
有 `if (!mounted) return;` 兜住。

两处特别容易多出 `use_build_context_synchronously` 告警：

- **`StatefulBuilder(builder: (context, setState))` 的 `context` 参数会遮蔽 `State.context`**，
  在那个闭包里直接用 `context`，分析器会认为外层的 `mounted` 检查「与它无关」。
- **`build(BuildContext context)` 的形参同理**，不被视为 `State.context`。

两种情况的解法都是：把提示调用挪进一个 State 方法（或走文件已有的
`_showSuccess` / `_showError` 私有转发器），让 `context` 解析到 `State.context`。

错误文案统一经 `extractErrorMessage(error, fallback)`（`shared/utils/api_utils.dart:44`）提取后端 `error`/`message` 字段：

```dart
// lib/features/tasks/views/task_list_page.dart —— 全部任务操作失败的漏斗，
// 批量操作 / 排序保存 / 停止 / 启停 / 复制 / 置顶 / 删除七条路径共用
Future<void> _showActionError(dynamic error, String fallback) async {
  _showError(_extractTaskError(error, fallback));
}
String _extractTaskError(dynamic error, String fallback) => extractErrorMessage(error, fallback);
```

### ⚠️ 弹层会盖住页面的 SnackBar：弹层不关时，失败原因必须写回弹层

`showModalBottomSheet(useRootNavigator: true)` 的弹层是根 Navigator 上的一条路由，`AppSnack` 挂在页面的
`ScaffoldMessenger` 上——SnackBar 整块落在弹层**下面**，一个字都露不出来（v1.3.5 widget 测试量过几何：
snack (0,528)-(800,600) 完全落在 sheet (0,244)-(800,600) 之内）。所以：

- 失败时弹层**不关**（免得用户重填）的入口，原因必须写回弹层内：新建弹层写变量名输入框的 `nameError`（`errorText`），
  详情弹层写头部下方的 `sheetError`（`AppNotice(color: palette.err, icon: Icons.error_outline, text: sheetError!, accentText: true)`，`env_list_page.dart:2175-2180`）。
- **一个弹层一个错误槽**：详情弹层的「置顶」「标为重要」「启用 / 禁用」「保存」失败都写进同一个 `sheetError`。
  不要同一个弹层里有的写回、有的只发 SnackBar（v1.3.5 遗留的正是这种不一致，v1.4.0 收口）。
- `AppSnack.error(context, message)` 照旧发：用户把弹层关掉之后才露出来，与本页其它失败提示一致。
- 写回前判 `ctx.mounted`（弹层自己的 context，不是 `State.mounted`）：请求没回来之前用户可以把弹层划走，
  再 `setSheetState` 就是对已卸载的 Element 调 `setState`。

成功分支怎么关弹层，见下文「`BuildContext` 跨异步使用」。

---

## 空状态 vs 错误态：全部列表已区分（v1.3.1 补齐）

所有列表在「有错误且列表为空」时显示原因 + 重试按钮（`AppErrorView`），
不再一律显示「暂无数据」。

> ⚠️ **别用 `grep 'final String? error'` 判断某个列表修好了没有**——会有假阳性。
> `SubscriptionListState` 与 `DashboardData` 曾长期处于「字段在、`catch` 里也 set 了、
> 但整个 build 一次都没读过」的状态：症状和完全没做一样，却更容易被误判为已修。
> **判据是 build 里有没有把它接到 `AppErrorView`。**

> 新增列表 provider **必须**带 `error` 字段，并把「真的没有数据」与「拿不到数据」区分开。
> 错误文案走 `extractListErrorMessage`（不是 `extractErrorMessage`）——后者在后端没返回
> `error`/`message` 时会退回 `DioException.message`，那是英文
> （"The connection errored: Failed host lookup..."），而错误态是摊在屏幕中央给用户看的。

---

## 可点区域：最小 44dp，用约束补而不是加 padding

令牌是 `AppTapTarget.min = 44`（`core/theme/design_tokens.dart`）。

取 44 而不是 Material 规范的 48：全库多数图标按钮原本在 30–36dp 档，一律抬到 48 会把
列表行、导航栏、批量操作条整体撑高，密度损失明显；44 已经越过 iOS HIG 的 44×44 与
WCAG 2.2 AA 的 24×24 两条线。**不要再引入第二个尺寸档。**

**做法：加约束，不加 padding。** 这样命中区变大而视觉尺寸不变：

```dart
// ✅ IconButton / PopupMenuButton：改 constraints
constraints: const BoxConstraints(
  minWidth: AppTapTarget.min,
  minHeight: AppTapTarget.min,
),

// ✅ 自定义按钮：SizedBox 撑开 + Center 居中
GestureDetector(
  behavior: HitTestBehavior.opaque,   // 少了它，图标笔画之间的透明像素不响应点击
  onTap: onTap,
  child: SizedBox(
    width: AppTapTarget.min,
    height: AppTapTarget.min,
    child: Center(child: Icon(icon, size: 18)),
  ),
)

// ✅ 有背景/边框的胶囊按钮：ConstrainedBox 包住，Container 加 alignment
ConstrainedBox(
  constraints: const BoxConstraints(minHeight: AppTapTarget.min),
  child: Container(alignment: Alignment.center, padding: ..., child: ...),
)
```

**已有的共享组件，不要再手写一遍**：

| 组件 | 用途 | 替代的写法 |
|---|---|---|
| `AppBackButton` | 页面头部返回 | `GestureDetector(onTap: context.pop, child: Icon(arrow_back_ios, size: 20))` |
| `AppCircleAddButton` | 头部右上角圆形「新建」 | 32dp 的 `Container` + `BoxDecoration(circle)` + `Icon(add)` |
| `AppChipButton(compact: true)` | 页头放不下时的「只显示图标」胶囊（文字进 `Tooltip`，44dp 命中区） | 窄屏下硬塞带字胶囊 |

### 360dp 窄屏的三条规矩（APP #21 / #23，v1.4.3）

44dp 命中区（见上一节）让每个按钮都变宽了，一排按钮在 360dp 上很容易放不下；超出父级的那一截**看得见却点不中**。

- **列表页页头**：标题 `Flexible` + 单行省略；按钮区用 `LayoutBuilder` 按当前 `textScaler` 算带字形态要多宽
  （`AppChipButton.fullWidth` / `measureTextWidth`），放不下就整排切 `compact`。不要用 `Row(spaceBetween)` 把标题和一排按钮硬塞在一行。
  环境变量页、任务页已按此修；其余页头标题本来就是 `Expanded`，由 `page_header_narrow_test.dart` 守着。
- **卡片底部「文字 + 一排图标按钮」**：文字必须 `Expanded` + 单行省略，**不能用 `Spacer` 顶**（订阅卡片「上次拉取」曾把删除按钮推出卡片 171px）。
- **左滑按钮**：宽度按卡片实际宽度均分（宽屏 52dp、最小 44dp），拖动上限与吸附阈值用同一个总宽；加按钮前先算 360dp 下放不放得下。
  已知：卡片宽 < 约 302dp（屏宽 < 320dp）时 6 个按钮仍会溢出，未处理。
- **随列表滚走的头部**（依赖页的计数卡 / 运行时面板 / 筛选条）放进列表第 0 项，加载 / 出错 / 空态 / 有数据四种状态都带上，下拉刷新才不断；
  但**操作按钮不能跟着滚走**——「批量卸载 (N)」固定在标题行下方，否则往下滑勾选时按钮已经不在屏幕上。

### 几个具体的坑

- **`constraints: const BoxConstraints()` 不是「用默认值」，是「取消默认值」。**
  `IconButton` 默认有 48×48，传空约束等于把它清零，命中区退化成图标本身
  （`task_list_page` 的分组菜单曾因此只有 18dp）。要改小就写明具体数值，别传空的。
- **`VisualDensity.compact` 是 −2 档（48→40）**，仍然不达标。改用
  `VisualDensity(horizontal: -1, vertical: -1)` 拿到 44——直接删掉 `compact` 会让每行长高 8dp。
- **卡片已经贴着高度下限时，别撑大里面的勾选框**，改成整卡 `onTap`
  （任务页、环境变量页本来就是这样）。依赖列表的 24dp 勾选框就是这么处理的。
- **`materialTapTargetSize: shrinkWrap` + `SizedBox` 紧约束会叠加**，
  36×36 会被压到 24dp，比看上去更糟。

---

## 日志正文：`LogView` + `LogLineBuffer`（#10 建立，APP #15 补逐行追加路径，v3.0 起全部日志页接入）

v3.0 起所有日志页都经 `FullscreenLogScaffold`（见上文）用这一套，每页持有一个 `LogLineBuffer`：

| 页面 | 文件 | 正文怎么进缓冲区 | `follow` |
|---|---|---|---|
| 任务实时日志 `TaskLiveLogPage` | `tasks/views/task_list_page.dart` | live-logs 快照 → SSE 逐行 `append`、重连去重（见 [hook-guidelines.md](./hook-guidelines.md)「实时日志页」） | 跟随 |
| 日志详情 `LogStreamPage` | `logs/views/log_stream_page.dart` | 已结束：详情正文一次 `replaceAll`；运行中：先清空，SSE 逐行 `append`、重连去重 | 运行中跟随；已结束按账户偏好「定位到底部」，只在加载时定一次 |
| 面板日志 `PanelLogPage` | `system/views/panel_log_page.dart` | 按筛选（级别 / 关键字 / 行数）重拉，整段 `replaceAll` | `false`（静态） |
| 脚本调试 `ScriptDebugLogPage` | `scripts/views/script_debug_log_page.dart` | 每 700ms 轮询，面板每跳回整份日志：内容没变不动缓冲区、以现有内容开头就只 `append` 多出来的行、对不上（面板丢了头部）才 `replaceAll`（`_applyLogs`，`:187-206`） | 跟随 |
| 依赖安装日志 `DepLogStreamPage` | `deps/views/dep_list_page.dart` | SSE 逐行 `append`；「重新连接 / 重新安装」先 `clear` 再从头连。**没接 `SseReplayBuffer`**（见 [panel-contract.md](./panel-contract.md)「面板关停时的结束事件」） | 跟随 |
| 订阅拉取日志 `SubscriptionPullStreamPage` | `subscriptions/views/subscription_list_page.dart` | SSE 逐行 `append`，同样没接重放去重 | 跟随 |
| 订阅拉取日志详情 `_StaticFullscreenLogPage` | 同上 | 一次 `replaceAll` | `false`（静态） |

**新的日志页接这一套**，不要再把整段 `join('\n')` 铺成一棵 `RichText` —— 那是 #10 之前几万行就卡死的写法
（v2.0 时脚本「调试运行」弹窗 `_ScriptDebugRunSheet` 还是它，依赖安装、订阅拉取两页是各自不设上限的 `ListView`；v3.0 已全部迁走）。

**轮询拿整份日志的页面不要每跳都 `replaceAll`**：`generation` 一变，LogView 就当成换了一份日志——跟随中重建尾段并 `jumpTo`、
选区被清、拖动被打断、上翻时「新增 N 行」被清零（v3.0 脚本调试页踩过）。照 `ScriptDebugLogPage._applyLogs` 做：没变不动、能追加就追加、
对不上才整段替换；比对只比还留在内存里的行，从最后一行往前比。

**默认日志底色有意与面板网页分叉**：面板留空 `log_background_color` 时，APP 按主题回落浅色 `#FAF9F6` 暖纸 / 深色 `#14161A` 护眼暗底
（`AppColors.termBgLight / termBgDark`，`app_theme.dart:66-70`；`resolveLogSurfaceTheme`，`log_background.dart:204`）；面板网页
`web/src/utils/panelAppearance.ts` 的默认是 `#0F172A` / `#F8FAFC`。APP v2.x 与网页逐字一致，v3.0 换成 Nordic Calm 后两端不再同色，
`test/shared/utils/log_background_test.dart` 的「兜底色有意与面板 Web 分叉」钉住现值。仍然一致的是语义：面板留空 = 跟随当前主题、
面板配了颜色就听面板的。要改回或再改，先同步面板侧。

> #10（`ef8368e`）当时没有写进 spec，下面的「基线」是按现有代码补的。
> 运行中日志的数据从哪来、怎么去重见 [hook-guidelines.md](./hook-guidelines.md)「实时日志页」一节；
> 面板推流的形状见 [panel-contract.md](./panel-contract.md)「实时日志」一节。

### 基线（#10）

| 部件 | 约定 | 位置 |
|---|---|---|
| 行缓冲 | 按行追加；追加时顺手算好每行「行首生效的 ANSI 样式」（`ansiStateAt`），按行渲染时靠它续上跨行颜色、不回扫；内存严格只留最近 `kLogBufferMaxLines = 10000` 行，丢掉的计入 `droppedCount`，截断提示与「复制最近 N 行」的 N 就是它 | `lib/shared/utils/log_line_buffer.dart` |
| 绝对行号 | 第 n 行的绝对位置 = `droppedCount + 下标`，裁剪不改变它；`replaceAll`（含 `clear`）让 `generation + 1`，绝对行号从 0 重数 | 同上 |
| 双列表 | `CustomScrollView` 以锚点 `_anchor`（绝对行号）为界：之前的行在上方 `SliverList`（反向生长），之后的行在下方 `SliverList`（新行都接这里）；锚点之上真有行才设 `center`，否则短日志会被顶在屏幕中间 | `lib/shared/widgets/log_view.dart` 的 `_LogViewState.build` |
| 回到底部 | 不跳很远的偏移（懒加载列表要把中间每一行都排一遍），而是锚点挪到 `total - 200`（`_kTailWindow`）、`_sliverGeneration++` 换掉两个列表的 key、按估算行高先 `jumpTo` 到尾段附近，帧后再贴底校正 | `_jumpToLatest` |
| 跟随 | 距底 ≤ `kLogFollowTolerance`（32px）才算在底部；「用户在滚」只认手势（拖动的 `ScrollStartNotification.dragDetails`、滚轮 / 触控板的 `UserScrollNotification`），程序贴底不算；手指还在屏幕上时绝不 `jumpTo`（会打断手势） | `_handleScrollNotification`、`_stickToBottom` |
| 暂缓裁剪 | 不跟随时 `holdTrim = true`：上限放宽到 2 倍、超了一次裁回 `maxLines`，否则每来一行眼前的内容就被往上推一行；`dispose` / 换缓冲区时复位成 false（缓冲区归页面所有，比视图活得久） | `LogLineBuffer.holdTrim`、`_setFollowing`、`dispose` |
| 静态日志 | `follow: false`：从顶部开始，无跟随、无「回到底部」、不挂选区回调；按行号跳转过之后改按跳转锚点排布（`_jumpAnchored`），整段替换后回到顶部，见下文「按行号跳转的锚点」 | `LogView.follow`、`build` 里的 `useAnchor`（`log_view.dart:967`） |

### 契约：`LogLineBuffer` 用表头偏移裁剪（APP #15）

**1. 范围与触发**：改 `LogLineBuffer` 的裁剪或存储方式，或新增读它的地方。运行中日志是 SSE
每帧 `append` 一次，实时输出基本一次 1 行；改前缓冲区满后每来一行就把两张 1 万元素的表
`removeRange(0, 1)`，5 万行历史重放的数据通路要 1.6~2.4 秒（桌面 AOT，基本都花在搬表上）。

**2. 签名**（对外不变，只多一个测试用 getter）

```dart
int get length;  bool get isEmpty;  bool get isNotEmpty;
int get droppedCount;  int get totalCount;  int get generation;
List<String> get lines;                 // 只读；表头有待搬走的行时是拷贝
String lineAt(int index);
AnsiLineState ansiStateAt(int index);
bool holdTrim;
void append(Iterable<String> lines);  void replaceAll(Iterable<String> lines);  void clear();
String joinAll();
@visibleForTesting int get debugCompactions;   // 真正 removeRange 的累计次数
```

**3. 契约**

- **逻辑上当场裁好**：每次 `append` / `replaceAll` 后，长度一超 `holdTrim ? 2 × maxLines : maxLines`
  就裁回 `maxLines`。`length` / `droppedCount` / `totalCount` / `lines` / `joinAll` / `lineAt` /
  `ansiStateAt` 与「每次当场 `removeRange`」的原版**逐行一致**。
- **物理上攒着搬**：裁剪只做 `_head += excess`；`_head >= maxLines ~/ 10`（1 万行时是 1000）
  才把两张表一起 `removeRange(0, _head)` 并清零。跟随时物理上最多多留一成；
  `maxLines < 10` 时 `~/ 10` 为 0，每次都搬，与原版同一条路。
- 所有按下标取值都要加 `_head`，`length = _lines.length - _head`；`replaceAll` 必须把 `_head` 清零。
- `lines`：`_head == 0` 时是不复制的只读视图；否则是 `sublist(_head)` 的只读**拷贝**（O(n)）。
  **逐行 / 逐帧的路径禁止读 `lines`**，用 `length` + `lineAt`；现在只有重连去重
  （`_resetReplayBuffer`）和测试读它。
- 通知：`append` 空集合不通知、也不裁；`replaceAll` 一定通知。

**4. 边界矩阵**

| 情况 | 行为 |
|---|---|
| `maxLines` 为 1~9 | `_head` 恒为 0，每次都真搬，与原版完全一样 |
| 跟随中逐行越过上限 | 每行逻辑上裁 1 行（`droppedCount` 每行 +1，截断提示逐行准确），每 `maxLines ~/ 10` 行真搬一次 |
| `holdTrim` 期间超过 2 倍 | 一次裁回 `maxLines`；这时 `excess > maxLines ~/ 10`，当场搬表 |
| `holdTrim` 由 true 改 false | 不立即裁，下一次追加时按正常上限裁（别在滚动回调里改正在布局的列表） |
| `replaceAll` / `clear` | `_head`、`droppedCount` 清零，`generation + 1` |

**5. 用例**

- 正常：上限 1 万，逐行追加 5 万行 → 每一步 `length == min(total, 10000)`、`lineAt(0)` 是第 `total - kept` 行；搬表 ≤ 50 次（原版 4 万次）。
- 基础：上限 100，逐行追加 109 行 → `length 100`、`droppedCount 9`、`debugCompactions 0`；第 110 行 → 搬 1 次。
- 错误：上限浮动到 `maxLines + 10%`，见第 7 段。

**6. 必须有的测试**（`test/shared/utils/log_line_buffer_test.dart`，不计时）

- 改造前的实现原样搬进测试当对照（`_OriginalBuffer`），`maxLines ∈ {1, 2, 7, 10, 25, 100}` 各随机走 400 步
  （逐行追加 / 整批追加 / 切 `holdTrim` / `replaceAll` / `clear`），每步比上面七项，
  并逐行比 `lineAt` 与按 `ansiStateAt` 渲染出的 `TextSpan`；
- 上限 100：109 行不搬、110 行搬 1 次；`_head ≠ 0` 时 `lines.add` 抛 `UnsupportedError`（拷贝也必须只读）；
- 逐行 5 万行：逻辑上始终严格 1 万行，`0 < debugCompactions ≤ 50`（攒够了必须真搬，内存不能只涨不落）。

**7. 错误 vs 正确**

```dart
// ❌ 摊还裁剪（调研原案 R1）：上限浮动到 1.1 万，超了才一次裁回 1 万
final limit = holdTrim ? maxLines * 2 : maxLines + maxLines ~/ 10;
```

「最近 N 行」不再严格；更致命的是只要 LogView 有任何「跟随但锚点不滑」的状态，`droppedCount`
越过锚点后，每次成批裁剪都让下方列表从 11000 行一下缩到 10000 行，屏幕附近已建好的行
（下标都 ≥ 10000）被整体回收，`RenderSliverList` 只能从第 0 行重排到当前偏移：单帧 10,020 次
段落布局，JIT 4.4 秒、web profile 1.27 秒（核实实测）。#10 的原测试全绿，测不出来。

```dart
// ✅ 表头偏移（_trim）：逻辑上这一刻就裁好，物理上攒够一成再搬
final excess = length - maxLines;
_head += excess;
_droppedCount += excess;
if (_head >= maxLines ~/ 10) {
  _lines.removeRange(0, _head);
  _lineStarts.removeRange(0, _head);
  _head = 0;
}
```

配改前的 LogView 跑同一个越界场景，最差帧 11 ms / 56 次布局，所以它可以独立上线。

### 约定：跟随时锚点随尾部滑动（APP #15）

**是什么**：`_handleBufferChanged` 里，跟随中、手指不在屏幕上、也没有选区时，把锚点原地滑到
`max(droppedCount, totalCount - 200)`，下方列表始终只放最后 ≤ 200 行。各状态下来新行时：

| 状态 | 行为 |
|---|---|
| 跟随、无手势、无选区、`_glued`，且原点不变 | `_anchor = next` → `setState` → 帧后贴底 |
| 同上但 `!_glued`，或 `(next > dropped) != _centered`（短日志第一次超过 200 行，原点要换） | `_jumpToLatest()` 重建 |
| 手指在屏幕上（`_userScrolling`） | 锚点不动、不贴底，新行接在下方列表末尾 |
| 有选区（`_hasSelection`） | 同上，另外 `holdTrim = true`；`_following` 不变，不出「回到底部」按钮 |
| 不跟随（用户上翻） | 锚点不动，`_glued = false`，`holdTrim = true` |
| `generation` 变了（整段替换） | 跟随中 → `_jumpToLatest()`；静态日志跳转过（`_jumpAnchored`）→ 回到顶部（见下文「按行号跳转的锚点」）；否则把锚点夹进 `[dropped, total]`、原地不动 |

`_glued` 的意思是「下方列表恰好是最后 200 行」：跟随模式的 `_resetAnchor()` 置 true，
`_setFollowing(false)` 置 false，`_resumeAfterPause()` 发现下方超过 200 行时置 false。

**暂停结束**（手势的 `ScrollEndNotification`、选区清掉都走 `_resumeAfterPause`）：下方列表超过
200 行 → `_glued = false`；挪到帧后再判（滚动结束通知可能在布局中派发，选区回调也可能只是
「先清再全选」的中间一步）：不在底部 → `_jumpToLatest()`；还在底部 → 先 `_stickToBottom()`，
下一批新行来时因 `!_glued` 走重建。**禁止直接滑回 200 行**：下方列表一下缩短，已建好的行全被
回收、从第 0 行重排，滚动位置还落在新列表的底之外。

**选区保护**：`SelectionArea(onSelectionChanged: widget.follow ? _handleSelectionChanged : null)`，
`plainText` 非空才算有选区（点一下落个光标不算）；有选区时 `holdTrim = !_following || hasSelection`
——不暂缓的话缓冲区会裁过锚点，下方列表整体错位，选中的字照样会变。`_jumpToLatest()` 会把选中的行
一起回收、却不触发选区回调，所以它要**先**把 `_hasSelection` 置 false、复位 `holdTrim`，**再**
`_selectionAreaKey.currentState?.selectableRegion.clearSelection()`（清选区会同步回调，那时看到的
已是「无选区」）。

**为什么**：

- 锚点不动时新行全接在下方列表末尾，贴底一跳 `RenderSliverList` 要逐个排版跳过的每一行
  （一帧来 k 行就排 k 行），打开运行中任务时整段历史一下涌进来，单帧最长约 200 ms（JIT）。
  滑动之后来再多行也只重排屏幕附近那几十行（2 万行重放出帧合计 2037 → 186 ms，JIT）。
- 选区漂移已实测：锚点一滑，选区停在原来的屏幕行上，选中的字变成下一行的字，「复制」拿到的是错的。
- **不做滞回**（攒够一批才滑）：每次滑都是一次从零重排，约每 200 行一个 26~66 ms 的尖峰
  （web profile），比均匀的小代价更显眼。
- **代价如实记**：日志不到 1 万行时，每批新行都要重排一屏（测试视口约 56 行）而不是只排新来的
  几行，桌面 web profile 稳态帧耗时是改前的 1.45~2 倍（如 3.1 对 1.6 ms），超过 1 万行持平；
  用户自己滑回底部（没点按钮）后走重建路径，新行晚 2 帧出现（改前 1 帧）；有长行时偶尔要多等
  一帧校正。**手机没实测**，真机重点看：一直有输出的任务挂 5~10 分钟的发热掉帧（120Hz 一帧
  8.3 ms）、长按选择、拖滚动条。

**错误 vs 正确**

```dart
// ❌ 选区保护写成「仍跟随，只是有选区时不滑」，也不设 holdTrim
if (_following && !_userScrolling) {
  if (!_hasSelection) _anchor = next;
}
// 选区挂着时照样贴底，把选中的那几行带出屏幕；再来约 1 万行，缓冲区裁过锚点，
// 下方列表整体错位，选中的字跟着变。
```

```dart
// ✅ 有选区按「不跟随」处理：不滑、不贴底（_stickToBottom 同样判 _hasSelection）、暂缓裁剪
if (_following && !_userScrolling && !_hasSelection) { /* 滑锚点，或走 _jumpToLatest() */ }
widget.buffer.holdTrim = !_following || hasSelection;   // _handleSelectionChanged 里
```

### 约定：按行号跳转的锚点（v3.0 审查修复）

**入口**：`LogViewController.jumpToAbsoluteLine(absoluteLine)`（`log_view.dart:35`，签名不变），全屏日志壳的「上一处 / 下一处匹配」
「首处报错」都走它，实现在 `_jumpToAbsoluteLine`（`:268`）→ `_showFromLine`（`:284`）。

**是什么**：

1. **静态日志也按锚点排布**：`follow: false` 平时锚点恒为 `droppedCount`、从顶部开始；跳转后置 `_jumpAnchored = true`，`build`
   才改用跳转锚点（`useAnchor = widget.follow || _jumpAnchored`，`:958`）。不置它的话 `build` 无视 `_anchor`，面板日志、订阅日志详情、
   关了「定位到底部」的已结束日志上，「下一处匹配」「首处报错」只会回到第一行。
2. 目标行前 2 行放到视口顶上（`topLine = max(dropped, target − 2)`，`:273`），目标行落在视口靠上处。
3. **跳到末尾一屏以内时锚点往前夹**：`nextAnchor = max(dropped, min(topLine, total − screenLines))`，`screenLines =
   ceil(max(视口高, 窗口长边) / 最矮行高)`（`:305`）。锚点下方按最矮的行算也够一屏，滚动范围的末端就一定是「最后一行贴视口底边」，往末尾甩也滑不进空白。
   「一屏」**按窗口长边（`MediaQuery.sizeOf(context).longestSide`）算、不按跳转那一刻的视口**：页内搜索是在键盘弹着时跳的，视口被压矮一大截，
   收起键盘、关掉搜索栏后又变高，按矮视口夹的锚点下方又不够一屏（实测 400×800、键盘 300 时留白 248dp）；窗口尺寸不随键盘变、转屏长边不变。
   偏移（`toTop` / `toEnd`）仍按当前视口算。窗口本身变大（分屏拖分隔条、桌面拉大窗口）让视口高过跳转时记下的上界 `_jumpClampExtent`、
   且最大偏移成了 0 时，`_handleMetricsNotification`（`:550`）帧后重夹：还在跟随就 `_jumpToLatest()`，否则按实际排版找出眼下视口顶上那一行
   （`_lineAtViewportTop`，`:609`）再交给 `_showFromLine`，**不按当初的跳转目标**（跳转后人可能已经往前翻走了，静态页上跳转锚点一直留着）；有选区时不动；
   整段不满一屏时夹到最顶、不设 `center`，等同从头显示、不能滚。行高按「字号 × 行高」后**取整**估（引擎把 19.5 排成 20、18.2 排成 18），
   空行还可能再矮 1px，所以最矮行高按「取整值 − 1」兜下限。
4. 锚点被夹过（`topLine > nextAnchor`）时：先按估算行高 `jumpTo` 到 `topLine`（不超过估算的最大偏移），不换行时跳转那一帧就是最终位置、
   不先画一帧空白；`topLine` 那一行挂 `_jumpTopKey`，帧后 `_revealJumpTop`（`:359`）用 `getOffsetToReveal` 按实际排版补正并夹进滚动范围；
   软换行把中间的行撑高、目标还没排出来时往下翻一屏再找，每次一帧。
5. **跟随模式里跳转 = 暂停跟随**：`_following = false`、`holdTrim = true`（锚点不再随尾部滑，不暂缓裁剪的话缓冲区会裁过锚点、眼前的行整体错位），
   点「恢复跟随」胶囊走 `_jumpToLatest()`。有选区时先把 `_hasSelection` 置 false 再清选区（同 `_jumpToLatest`）。
6. **整段替换后回到顶部**：静态日志跳转过之后 `generation` 变了（面板日志改筛选重拉），绝对行号从 0 重数、旧锚点对不上任何一行 →
   `_resetAnchor()`（清 `_jumpAnchored`）、`_sliverGeneration++`、`jumpTo(0)`（`_handleBufferChanged`，`:198`）。**没跳转过**的静态日志
   仍「原地不动」：轮询把同一份快照再推一遍是最常见的情况。

**其它 v3.0 审查改动**（同一文件）：「恢复跟随」胶囊外包 `ConstrainedBox(minHeight: AppTapTarget.min)`，命中区 ≥ 44；行号直接用
`mutedColor`、不再叠半透明（叠了之后默认暗底上只剩约 2.7:1），所以行号可读性由 `log_background.dart` 的 `mutedForeground` 决定；
行号栏宽度按实际字形与字体缩放量（`_updateGutter`），大字号下不再折行；深色日志底上的**当前**搜索命中改成不透明 `#EAB308` 底 +
`#1C1917` 字（约 9:1），其余命中与浅底不变。

**测试**：`test/shared/widgets/log_view_jump_test.dart`（静态 9 条：目标行在视口靠上处、翻到中部后往前往后连跳、跳到末尾贴底不留白、
跳转那一帧就排对、往末尾甩滑不进空白、不满一屏仍从第一行显示、软换行 / 末尾空行、整段替换后回到第一行；跟随 4 条：暂停跟随与暂缓裁剪、
跳到最后一行贴底、跳到末尾再往末尾甩恢复跟随、选着字时跳转；键盘弹着跳到最后一行 / 倒数第 25 行、收起键盘后往末尾甩不留白且不靠帧后重建，
静态与跟随各 2 条；窗口拉高后帧后重夹 6 条：静态、跟随暂停中、已恢复跟随、跳到中部不重建，以及跳转后往前翻走再拉高、视口顶上还是那一行（静态与跟随各 1 条））。

测试写法见 [quality-guidelines.md](./quality-guidelines.md)「日志视图与实时日志页的测试约定」。

---

## `BuildContext` 跨异步使用

约定是 **`await` 之后，用哪个 context 就判哪个 context 还在**；弹层 / 对话框关自己之前，还要判它**仍是最上面那层路由**。

### 契约：弹层回调里 `await` 之后的 `pop`（v1.4.0，APP #16）

**1. 范围与触发**：`showModalBottomSheet` / `showDialog` 的 builder 里，`await` 一个请求之后要 `pop` 关掉弹层、
`setSheetState` 写弹层内状态、或用页面 `context` 弹提示的地方。

**2. 签名**：`ctx` 是弹层 builder（或其中 `StatefulBuilder`）给的 context，`mounted` / `context` 是页面 State 的。
`ModalRoute.isCurrentOf(ctx)` 返回 `bool?`（`ctx` 不在任何 `ModalRoute` 里时是 null），所以写 `== true`。

**3. 契约**

1. `pop` 前判 `ctx.mounted && ModalRoute.isCurrentOf(ctx) == true`，两半都要：
   - 只判页面的 `mounted`：弹层早被关掉（用户划走 / 点遮罩 / 前一次回包已经关过）时照样 pop，弹掉的是根 Navigator 上的
     下一层——通常就是本页；
   - 只判 `ctx.mounted`：弹层一关，它的路由**立刻**不再是 current，但退场动画期间（Material 底部弹层 200ms）弹层仍挂在
     树上、`ctx.mounted` 仍为 true，挡不住连点与「刚划走就回包」。Flutter 自己的下拉关弹层（`bottom_sheet.dart` 的
     `onClosing`）也是先判 `route.isCurrent` 再 pop。
2. `Navigator.of(ctx)` 仍在 `await` 之前取出。
3. 页面的 `mounted` 只守后面**用页面 context** 的提示 / `setState`：`if (!mounted) return; AppSnack.success(context, …)`。
   提示传页面自己的 `context`，不传 `ctx`（弹层 pop 之后 `ctx` 不再挂在树上，提示会被静默丢弃）。
4. 失败分支：弹层不关，`if (ctx.mounted) setSheetState(() => sheetError = message);`，再 `AppSnack.error(context, message)`
   （见上文「弹层会盖住页面的 SnackBar」）。

**4. 校验与错误矩阵**

| 场景 | `ctx.mounted` | `isCurrentOf(ctx)` | 应有行为 |
|---|---|---|---|
| 请求回来时弹层还开着 | true | true | pop + 成功提示 |
| 请求在飞时用户点遮罩 / 下拉关掉了弹层，退场动画已走完 | false | （短路） | 不 pop；页面还在 → 成功提示照弹 |
| 连点两下：第一次回包关了弹层，第二次回包时它还在退场动画里 | true | false | 不 pop（只判 `ctx.mounted` 会把本页弹掉） |
| 请求失败、弹层还开着 | true | true | 不 pop；原因写回弹层 + `AppSnack.error` |
| 请求失败、弹层已被关掉 | false | — | 不 `setSheetState`；页面还在就只发 `AppSnack.error` |

**5. 用例**

- 正常：详情弹层点「标为重要」→ 回包 → 弹层关闭、出现「已将 X 标为重要」。
- 基础：点了之后不等回包，点遮罩把弹层关掉 → 回包后变量页还在，提示照弹。
- 错误：连点两下「标为重要」→ 两个回包一起到 → 第二个回包时只判 `ctx.mounted` 会再 pop 一次，变量页被弹掉。

**6. 必须有的测试**（`test/features/envs/env_important_test.dart`；`Completer` 挂住应答的写法见
quality-guidelines.md「widget 测试的写法约束」第 3 条）

- 「请求在飞时先把弹层关掉」：应答挂在 `Completer` 上 → 点「标为重要」→ `tapAt(const Offset(400, 40))` 点遮罩、`pumpAndSettle`
  等退场走完 → `gate.complete()` → `find.byType(EnvListPage)` 仍 `findsOneWidget`、`GET /api/envs` +1、成功提示出现。
  钉的是「只判页面 `mounted`」的旧写法（这时 `ctx` 已卸载，只判 `ctx.mounted` 也能过）。
- 「连点两下」：`tap` → `pump()` → `tap` → `pumpAndSettle`（2 个 PUT 都挂着）→ 一起放行 → 变量页仍在、`GET` +2、弹层已关。
  钉的是 `isCurrentOf` 那半句。
- 「标为重要」「禁用」「保存」失败各一条：弹层不关，`find.descendant(of: find.byType(BottomSheet), matching: find.text(原话))` 找得到。

**7. 错误 vs 正确**

```dart
// ❌ v1.3.9 及以前（本节原来的「正确示例」）：await 之后判的是页面
final navigator = Navigator.of(ctx);
await ref.read(envListProvider.notifier).update(...);
if (!mounted) return;
navigator.pop();          // 弹层已被关掉 / 正在退场时，弹掉的是本页
```

```dart
// ✅ lib/features/envs/views/env_list_page.dart 的 _showDetailSheet「保存」（:2031-2067）
final navigator = Navigator.of(ctx);
try {
  await ref.read(envListProvider.notifier).update(...);
  if (ctx.mounted && ModalRoute.isCurrentOf(ctx) == true) {
    navigator.pop();
  }
  if (!mounted) return;
  AppSnack.success(context, '已保存');
} catch (error) {
  final message = extractErrorMessage(error, '保存环境变量失败');
  if (ctx.mounted) setSheetState(() => sheetError = message);
  if (!mounted) return;
  AppSnack.error(context, message);
}
```

**现状**：v1.4.0 只改了环境变量页的 5 处（详情弹层的「置顶」「标为重要」「启用 / 禁用」「保存」，新建弹层的「创建」）。
`user_list_page` / `subscription_list_page` / `open_api_page` / `script_list_page` 等页的弹层与对话框仍是上面 ❌ 的写法
（已知未改），改到那里时照本节修，并补上面两条用例。

> ⚠️ **已知未修（v1.3.9 就有）**：环境变量页两个弹层都在 `showModalBottomSheet(...).then(...)` 里 dispose 控制器 /
> `FocusNode`。这个 Future 在 `pop()` 一调用就完成，弹层却还在退场动画里：输入框聚焦着时成功关弹层，失焦重建会在 debug 下
> 撞「… was used after being disposed」（详情弹层是 `TextEditingController`，新建弹层是 `FocusNode`；release 包里该断言
> 被编译掉）。新代码不要照抄这个 dispose 时机——等退场动画结束再释放，或让弹层自己（`StatefulWidget`）持有、在 `dispose()` 里释放。

这个约定**执行得不彻底**：`flutter analyze` 仍有 **5 处** `use_build_context_synchronously`
（清单见 quality-guidelines.md「告警基线」）。新代码必须遵守，不得让这个计数上升。
注意 lint 只管「判没判」、不管「判得对不对」：只判 `ctx.mounted` 就能让它不再报，却挡不住上面矩阵的第 3 行。

> 这里原本写的是 4 处，与 quality-guidelines.md 的 5 对不上 —— 两份文档记同一个基线时必然会漂，
> **以 quality-guidelines.md 为准**，本文只引用不复制。

---

## 常见错误（本仓库真实发生过）

| 错误 | 后果 | 依据 |
|---|---|---|
| 编辑表单时用空 map 重建 config 再整串覆盖 | 面板支持但 APP 字段表里没有的键**保存即丢失** | `notification_list_page.dart:735-757`（对照正确做法 `open_api_page.dart:671` 保留未知 scope） |
| 后端默认值写死在表单里 | 面板改了默认 Python 版本，APP 不跟随 | 已修：`task_form_page.dart:223-266` 现在读 `default_version` |
| 请求 URL 直接拼字符串 | 绕过 `ApiEndpoints`，改路径时漏改 | **已修，全库零命中**。历史反例是 `system_settings_page` 里三处 `'${ApiEndpoints.baseApi}/system/...'`，现已收成 `ApiEndpoints.systemUpdateStatus` / `systemUpdate` / `systemRestart`（`api_endpoints.dart:23-27` 留了注释） |

## 脚本编辑器行号栏、自动检查更新、按任务看日志（APP v1.4.2 起）

| 约定 | 内容 | 位置 |
|---|---|---|
| 脚本 / config.sh 编辑器（APP #25，v1.4.5 起） | 两页共用 `ScriptCodeEditor`（re_editor 按行渲染，只排版视口里的行；5000 行约 160KB 在 `flutter test` 下插入一个字 + 一帧从约 64ms 降到约 3ms）。**别再换回装全文的 `TextField`**（APP #18 / #25 的卡顿来源）。re_editor 的默认值要逐个关：`autofocus`（默认 true，一进页就弹键盘）、`autocompleteSymbols`（自动补括号引号）、代码折叠（`NonCodeChunkAnalyzer`）；行号栏包 `IgnorePointer`（否则从行号栏起手滑动会选中整行）；切只读时要自己让编辑器失焦（re_editor 不关已开的输入法连接）。移动端选择菜单要自己实现（`MobileSelectionToolbarController`，中文文案，只读只给「复制 / 全选」）。内容按行存、取全文一律 `\n` 拼回（CRLF 会被归一，与面板网页 CodeMirror 一致） | `lib/features/scripts/widgets/script_code_editor.dart` |
| 编辑器查找 | 命中仍由页面用 `script_search.dart` 算（500 上限、编辑时就近保持序号都在这）；`ScriptEditorFindController` 只把下标换成行列交给 re_editor 画（当前命中叠画两层 = 强高亮），`value` 恒非空、`currentMatchSelection` 恒为 null——**别换成 re_editor 自带的 `CodeFindController`**：它在 isolate 里异步算、失焦时改写选区、关闭时抢焦点弹键盘。跳转用 `makePositionCenterIfInvisible` | 同上；测试 `test/features/scripts/script_code_editor_test.dart` |
| 测 re_editor 的 widget 测试 | 没有 `TextField` 了，`enterText` 用不了：内容走 `CodeEditor.controller`（`selectAll` + `replaceSelection` / `edit`）；输入法组合用 `TextInputClient.updateEditingStateWithDeltas` 送增量；拆编辑器前先 `pump(200ms)`（它拿焦点后排的 100ms 光标定时器不随销毁取消）；脚本正文超过 50KB 时 dio 在后台 isolate 解 JSON，要 `tester.runAsync` 让真实时间走 | 同上 |
| 自动检查更新 | 每次启动最多一次（进程级标记，开始检查就打上，失败也不重试）。`app_update_auto_remind`（没设过当作开）与 `app_update_ignored_version`（版本号完全相同才跳过）只管自动弹窗；手动「检查更新」不受影响，弹窗里也不显示「忽略此版本」「不再自动提醒」。🔴 v1.4.4 起由 `MainScaffold.initState` 触发（连同「user 为空时 `refreshUser`」），**不再挂在主页**：「默认打开页面」（APP #24）不是主页时主页根本不会建出来。主页 initState 只管主页自己的数据 | `lib/core/services/app_update_service.dart` 的 `autoCheckAndPrompt`；触发点 `lib/shared/widgets/main_scaffold.dart` |
| 默认打开页面（APP #24） | `DefaultLandingPage`（SharedPreferences `app_default_landing_page`，`dashboard` / `tasks` / `logs` / `envs`，没设过或不认识 = 主页，所有面板共用）。进入主界面的 7 处落点（开屏 2、登录页 2、切换面板 1、router 重定向 2）一律读 `DefaultLandingPage.route`，**别再写死 `'/dashboard'`**；router 的 redirect 是同步的，所以 `main.dart` 在 `runApp` 前 `load()`，`save()` 先改内存再落盘。底部导航「主页」按钮仍去 `/dashboard` | `lib/core/router/default_landing_page.dart`；测试 `test/features/default_landing_page_test.dart` |
| 按任务看日志 | `/tasks/:id/logs` 用嵌套 `ProviderScope` 单独给一份 `logListProvider`，不能直接改根作用域那份的 `taskIdFilter`，否则底部「日志」标签页也会变成只看这一个任务 | `lib/core/router/app_router.dart` |
