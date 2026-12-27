# 目标工作台 · gongzuotai

面向职场人的**纯本地**目标管理工作台：项目、任务、习惯、打卡、提醒、设置全部保存在本机 SQLite 私有目录，不依赖任何服务器、不上传云端。跨设备数据交换只走同一 Wi-Fi 内的点对点加密同步。

> 一句话定位：**离线优先的个人执行力系统** —— 任务看板 + 习惯养成 + 每周复盘 + 桌面小组件，全程无账号、无网络请求、无统计 SDK。

| 项目 | 值 |
| --- | --- |
| 版本 | 4.4.0（versionCode 5027） |
| 包名 | `com.local.gongzuotai` |
| 技术栈 | Flutter（仅 Android）+ Provider + SQLite（sqflite）+ Kotlin 原生桥接 |
| 最低系统 | Android 7.0（API 24），targetSdk 36 |
| 安装包 | 通用包约 25.9 MB（4.2.0 起只发布通用包，versionCode 5025 起步，覆盖安装不报降级） |
| 依赖 | `sqflite`、`pointycastle`、`provider`（无 UI / 图表 / 状态管理第三方库） |

---

## 目录

1. [核心优势](#一核心优势)
2. [技术栈与架构](#二技术栈与架构)
3. [开发流程](#三开发流程)
4. [功能实现详解](#四功能实现详解)
5. [数据库设计](#五数据库设计)
6. [原生桥接口（MethodChannel）](#六原生桥接口methodchannel)
7. [构建、测试与发布](#七构建测试与发布)
8. [权限说明](#八权限说明)
9. [已知限制与取舍](#九已知限制与取舍)
10. [变更记录](#十变更记录)

---

## 一、核心优势

| 优势 | 具体表现 |
| --- | --- |
| **真正的离线可用** | 除局域网同步外没有任何网络调用；断网、飞行模式下功能完整。`INTERNET` 权限仅用于同网段 TCP 同步，代码中不存在互联网请求。 |
| **数据主权在自己手里** | 单文件 SQLite + `.gzb` 加密备份（PBKDF2 + AES-256-GCM），可自行导出到任意目录；`allowBackup=false`，系统云备份也不会带走数据。 |
| **轻** | 9.5 MB（arm64），无图表库、无图片资源包、无小组件插件；趋势柱图、环形图全部 `CustomPaint` 自绘。 |
| **快** | 主动请求设备最高刷新率（90/120Hz 跟手）；动效统一 160/220/260/380ms 预算；单列卡片流避免横向滑动与系统返回手势冲突。 |
| **桌面级融合** | 原生 RemoteViews 小组件（可直接勾选完成）、长按图标快捷方式、通知栏「完成 / 10 分钟后」，不打开 App 也能处理事情。 |
| **敢删** | 任务与习惯删除后 4 秒内可撤销；底层是软删除墓碑，撤销只需把墓碑置回 `NULL`。 |
| **可演进** | schema 从 v1 增量迁移到 v5，任意历史版本升级都不丢数据；每次迁移在事务内完成并回填历史数据。 |
| **零云依赖的可信同步** | PIN + 随机盐派生会话密钥，每条帧独立 nonce 加密；UDP 自动发现 + TCP 传输，失败可手动填 IP。 |

---

## 二、技术栈与架构

### 2.1 技术选型

| 层 | 选型 | 选择理由 |
| --- | --- | --- |
| UI | Flutter / Material 3 | 单代码库、120Hz 渲染、自绘能力足够，省掉图表依赖 |
| 状态 | `provider` + `ChangeNotifier` | 单一只读状态源，业务逻辑集中在 `AppState`，UI 只做订阅 |
| 存储 | `sqflite`（原生 SQL） | 需要精确控制迁移、软删除、索引与事务，ORM 反而碍事 |
| 原生 | Kotlin（MethodChannel） | 提醒、生物识别、SAF 文件、桌面小组件必须走平台 API |
| 加密 | `pointycastle` | PBKDF2-HMAC-SHA256 + AES-256-GCM，纯 Dart 实现，可在测试中跑真实算法 |
| 图表 | 无（`CustomPaint`） | 只有环形/柱状两种图形，自绘约 200 行，省 1MB+ 依赖 |

### 2.2 分层与数据流

```
┌──────────────────────────────────────────────────────────┐
│  UI 层  lib/ui/                                          │
│  home_shell / kanban_board / habit_screen / weekly_review │
│  只读 AppState，交互回调写回 AppState                      │
└───────────────▲──────────────────────────┬───────────────┘
                │ notifyListeners()        │ 调用
┌───────────────┴──────────────────────────▼───────────────┐
│  状态层  lib/state/app_state.dart（唯一数据源）            │
│  内存列表 + 业务规则（完成流水、跨零点复位、统计口径）      │
└───────────────▲──────────────────────────┬───────────────┘
                │ 读取                      │ 写入
┌───────────────┴──────────────────────────▼───────────────┐
│  数据层  lib/data/app_database.dart                      │
│  迁移 / 软删除 / 事务 / 同步合并                           │
└───────────────▲──────────────────────────┬───────────────┘
                │                          │
        goaldesk.db（SQLite）      services/：reminder / crypto /
                                   backup / sync / native_bridge
                                            │
                              ┌─────────────▼──────────────┐
                              │ Kotlin 原生：WorkManager、   │
                              │ RemoteViews、SAF、Biometric  │
                              └────────────────────────────┘
```

**关键约定：UI 不直接碰数据库。** 所有写操作都要经过 `AppState`，这样才能保证「内存 → SQLite → 提醒调度 → 小组件刷新」四件事一次做完。

### 2.3 关键设计决策

| 决策 | 原因 |
| --- | --- |
| 单一 `AppState` 而非多 Provider | 任务/习惯/复盘共享同一份统计数据，拆开会产生跨模块一致性 bug |
| 软删除（`deleted_at` 墓碑） | 同步需要把「删除」这个动作传给另一台设备；同时也天然支持撤销 |
| 每条记录带 `uid` + `updated_at` | 跨设备唯一标识 + 最后写入胜（LWW）合并 |
| 计时只存 `timer_start_at` 时间戳 | App 前台时由原生前台服务每秒刷新通知「标题 · MM:SS」；App 被杀重进按真实时间差显示，不虚假续跑；反向倒计时到点自动打卡。 |
| 完成流水独立成表 | 每日重复任务次日会复位，`tasks.completed_at` 被清空，历史统计必须另存 |
| 小组件直读同一个 DB | 避免 Flutter 引擎常驻；勾选回写后由广播触发刷新 |
| 无 `home_widget` 插件 | 该插件需要额外引擎与后台 isolate，包体积与内存都不划算 |

---

## 三、开发流程

### 3.1 环境准备

```bash
flutter --version        # 需 Flutter 3.x（Dart SDK ^3.13.5）
flutter doctor           # 确认 Android toolchain 可用
```

- 只支持 Android：`android/app/build.gradle.kts` 中 `minSdk = 24`，`useLegacyPackaging = true`（原生库压缩进 APK）。
- 无需 iOS 工程、无需 CocoaPods。
- 测试在桌面端运行：`sqflite_common_ffi` + 系统 SQLite（见 `pubspec.yaml` 的 `hooks.user_defines.sqlite3`），不依赖模拟器。

### 3.2 本地运行

```bash
flutter pub get
flutter run                       # 连接真机 / 模拟器
flutter run --profile             # 验证 90/120Hz 与动效手感
```

> 高刷新率与触觉反馈只能在真机上验证，模拟器一律 60Hz 且无马达。

### 3.3 代码结构与职责

```
lib/
├── main.dart                     入口：初始化数据库、绑定 Provider
├── app.dart                      应用外壳：生命周期、应用锁闸门、手机/平板路由
├── core/                         无业务依赖的基础设施
│   ├── app_theme.dart            颜色 token + Material 3 主题
│   ├── app_formats.dart          日期/时长/百分比格式化
│   ├── device_tier.dart          按宽高把设备分四档（含横屏手机）
│   ├── haptics.dart              四级触觉封装
│   └── motion.dart               动效时长与曲线常量
├── data/
│   ├── app_database.dart         schema / 迁移 / CRUD / 同步合并 / 备份 dump
│   └── models/                   project、task_item、task_completion、
│                                 habit、habit_log、app_settings
├── services/
│   ├── native_bridge.dart        MethodChannel 封装（唯一原生入口）
│   ├── reminder_service.dart     提醒与 WorkManager 的一致性维护
│   ├── crypto_service.dart       PBKDF2 / AES-GCM
│   ├── backup_service.dart       .gzb 导出与恢复
│   └── sync/                     sync_protocol（帧） + sync_service（UDP/TCP）
├── state/app_state.dart          唯一状态源与全部业务规则
└── ui/
    ├── dashboard_screen.dart     全局工作台首页（模块长按拖拽排序 + 显隐）
    ├── home_shell.dart           响应式外壳（侧栏 + 看板 + 仪表盘）
    ├── kanban_board.dart         平板三栏 / 手机状态 Tab 单列
    ├── task_editor_sheet.dart    任务编辑（提醒、限时任务、每日重复）
    ├── habit_screen.dart         习惯列表 / 打卡 / 编辑
    ├── weekly_review_screen.dart 复盘（环形、柱图、一键总结）
    ├── projects_screen.dart      项目管理
    ├── overview_panel.dart       平板右栏仪表盘
    ├── settings_screen.dart      设置（锁、备份、同步入口）
    ├── sync_screen.dart          局域网同步
    ├── lock_screen.dart          PIN / 生物识别
    ├── dialogs.dart              统一样式的确认框 / Toast
    └── widgets/                  common（SectionCard / MiniBar / TagPill）、
                                  done_toggle、press_scale、pin_pad
```

### 3.4 编码约定

- **注释与文案统一中文**，注释只解释「为什么」，不复述代码。
- **颜色只用 token**：`context.appBg / cardBg / subtleBg / lineColor / textPrimary / textSecondary / accentColor / accentSurface`，禁止在页面里写死 `Color(0xFF...)`（语义色走 `AppColors.high / medium / low / success / warning / danger`）。
- **动效只用常量**：`Motion.tap / transition / enter / spring`；曲线统一 `Curves.easeOutCubic`。
- **触觉按语义调用**：`Haptics.done()` 完成、`Haptics.tick()` 切换、`Haptics.soft()` 筛选、`Haptics.grab()` 拖拽起手。
- **可点区域 ≥ 48dp**：视觉尺寸可以更小（如完成圆点 22dp），热区必须放大，见 `widgets/done_toggle.dart`。
- **文字必须能收**：列表/卡片里的标题、项目名一律 `maxLines` + `TextOverflow.ellipsis`，避免窄屏溢出。
- **所有跨设备的字段都要进同步白名单**，且新增列时必须同时更新：`_createSchema`、`_migrateSchema`、备份 dump/restore、同步 export/apply。

### 3.5 一次需求的标准落地路径

1. **数据层**：需要新字段就先升 schema（见 3.6），补 `toMap/fromMap`、`copyWith`。
2. **状态层**：在 `AppState` 加方法，保持「写库 → 改内存 → `notifyListeners()` → 同步提醒 → 刷新小组件」的顺序。
3. **UI 层**：只调用 `AppState` 方法，用 `context.watch<AppState>()` 订阅；空态、超长文本、窄屏都要过一遍。
4. **原生**（可选）：Kotlin 实现 → `NativeBridge` 加方法 → `AppState` 调用；原生失败必须静默降级，不能阻塞主流程。
5. **验证**：`flutter analyze` 必须 0 issue；涉及纯逻辑（迁移、统计、加密、同步）必须补测试。
6. **文档**：改 `README.md` 与 `output/说明文档.md` 的版本号、功能表、变更记录。

### 3.6 数据库变更流程（重要）

```dart
// lib/data/app_database.dart
static const _schemaVersion = 5;          // ① 升版本号

Future<void> _createSchema(Database db) async {
  await _migrateV1(db);
  ...
  await _migrateV5(db);                   // ② 新库按序建表（含新迁移）
}

Future<void> _migrateSchema(Database db, int oldV) async {
  if (oldV < 2) await _migrateV2(db);
  ...
  if (oldV < 5) await _migrateV5(db);      // ③ 老库逐级增量
}
```

新增字段的迁移写法（必须能重复执行且不报错）：

```dart
Future<void> _migrateV4(Database db) async {
  try {
    await db.execute(
      'ALTER TABLE tasks ADD COLUMN repeat_daily INTEGER NOT NULL DEFAULT 0',
    );
  } catch (_) {
    // 列已存在，忽略。
  }
}
```

并同步更新：

| 位置 | 原因 |
| --- | --- |
| `TaskItem.fromMap / toMap / copyWith` | 内存模型读写 |
| `dumpAll()` / `replaceAll()` | 备份导出与恢复（`replaceAll` 在一个事务里重建整库） |
| `exportSyncRecords()` / `applySyncRecords()` | 跨设备同步导出与合并 |
| `output/说明文档.md` 的表结构 | 文档一致性 |

### 3.7 新增原生能力流程

```kotlin
// MainActivity.handleCall
"widgets.refresh" -> {
    WidgetRefresher.refresh(this)
    result.success(true)
}
```

```dart
// NativeBridge
Future<void> refreshWidgets() => _invokeVoid('widgets.refresh');
```

- 方法名统一 `域.动作`（`reminders.schedule`、`timer.cancel`、`files.export`）。
- `_invoke` 内部吞掉 `MissingPluginException` 与 `PlatformException`，桌面测试环境不会崩。
- 原生回调 Dart 用 `channel.invokeMethod`（`onTaskOpen`、`onShortcut`），由 `bindTaskOpenHandler` 统一接管。

### 3.8 测试与检查

```bash
flutter analyze     # 期望：No issues found!
flutter test        # 期望：95 项全部通过
```

- 纯逻辑测试优先：数据库迁移/CRUD、加密、备份、同步（两套真实 SQLite + 真实 127.0.0.1 套接字）。
- Widget 测试覆盖 PIN 键盘与完成按钮交互，以及工作台/排版弹层/各页在 6 种设备尺寸下的无溢出回归。
- 不要为「颜色/间距」写脆弱快照测试；这类问题用真机截图回归。

### 3.9 构建与发布

```bash
flutter build apk --release --split-per-abi
```

发布检查清单：

1. `pubspec.yaml` 升 `version`（形如 `2.1.0+6`，`+` 后是 versionCode，必须递增）。
2. `flutter analyze` + `flutter test` 全绿。
3. 构建三个 ABI 包，复制到 `output/apk/gongzuotai-v<版本>-<abi>.apk`，**不覆盖旧版本**（保留回退对比）。
4. 更新 `README.md` 与 `output/说明文档.md`：版本号、能力表、数据库章节、变更记录。
5. 真机回归：安装 → 建任务 → 开计时 → 加小组件 → 勾选 → 长按图标快捷方式 → 通知按钮。

---

## 四、功能实现详解

### 4.1 任务与看板

**状态机**：`TaskStatus { todo, doing, done }`，数据库存 `0 / 1 / 2`。手机端用顶部 Tab 切列，平板端三栏并排。

| 交互 | 手机 | 平板 |
| --- | --- | --- |
| 切列 | 顶部三 Tab（均分、`indicatorSize: tab`） | 三栏并排 |
| 推进状态 | 卡片右下角胶囊「→ 开始 / → 完成 / ← 撤销」 | 同左 + 长按拖拽跨栏 |
| 排序 | 列内 `sortOrder` 升序 | 拖拽后重排 `sortOrder` |

实现位置：`ui/kanban_board.dart`、`state/app_state.dart#moveTask`、`state/app_state.dart#updateTask`。

**逾期强化与置顶**：

- 逾期判定按天：`status != done && due_at < 今天 00:00`（每日重复任务复位后 `due_at` 已是今天，不会被误判）。
- 卡片加逾期红标 + 截止时间变红；列内排序「逾期置顶，再按 `sortOrder`」。
- 今日视图头部有「逾期 N 条」计数条，点开只看逾期；搜索页的「逾期」筛选项与之一致。

**全局搜索与筛选**（`ui/search_screen.dart`，首页顶栏放大镜进入）：

- 标题 / 备注 `LIKE` 命中（内存过滤，转小写比较，`notes` 为 `null` 安全）。
- 筛选维度：项目 / 状态 / 优先级 / 逾期 / 今日，与关键词 AND 叠加；搜索结果可点进任务编辑器。
- 搜索状态独立于首页 FilterBar，退出搜索不会串味；空态区分「没有任务」与「没有匹配」。

**项目推进率**（复盘的「项目推进」与仪表盘 `MiniBar` 同一口径）：

```
推进率 = (已完成 + 进行中) / 总数
```

进行中也算「推进了」，避免长任务看起来一动不动。任务完成后 `completed_at` 落时间戳，撤销完成则清空并从流水表删掉最近一条。

**删除项目**时任务不跟着删，而是把 `project_id` 置空归入「未归类」，避免误删连带丢数据。

### 4.2 完成流水与每日重复任务

`task_completions`（schema v5）记录每一次「完成」：

```
id | task_id | task_title | project_id | completed_at
```

- 完成：`updateTask` 检测到 `!isDone → isDone` 时插入一条流水。
- 撤销：`isDone → !isDone` 时删掉该任务**最近一条**流水。
- 迁移 v4 → v5 时从 `tasks.completed_at IS NOT NULL` 的历史数据回填一次，保证老用户统计不断档。

**每日重复**（`tasks.repeat_daily = 1`）在次日零点回到「待开始」，复位时清空 `completed_at / timer_start_at`。触发有三条路径，互为兜底：

1. App 启动 `init()` 时补算；
2. 前台运行的零点 `Timer`（`scheduleMidnightRollover`）；
3. 从后台回前台 `resumed` 时重新对齐（`reloadFromDb` → `rolloverRecurringTasks`）。

判定按**日期**而不是运行时长：`completedAt == null || completedAt < 今天 00:00` 才复位，因此多次刷新不会重复复位。

**统计口径**（`thisWeekTaskStats` / `weekDailyTaskStats` / `thisWeekHabitCounts`）：

| 指标 | 口径 |
| --- | --- |
| 本周完成数 | 流水中本周内**不重复**的 `task_id`，并并入 `completed_at` 落在本周的任务 |
| 趋势柱图 | 每根柱高 = `当天完成数 / 当天任务总数`；当天任务 = 当天新建 + 当天到期 + 当天完成（按任务 id 去重） |
| 任务完成率 | `完成数 / 总任务数`，结果 `clamp(0, 1)`，总数为 0 时为 0 |
| 习惯完成率 | `已打卡次数 / 目标次数`：正向习惯按 `targetCount` 累计、单日封顶；反向习惯按天计；只统计习惯已开始且已过去（含今天）的日子 |

### 4.3 限时任务与正反向计时

**任务与习惯共享同一套计时模型**，schema 同构：`timer_direction`（`reverse` / `forward`）、`timer_duration_sec`（正向为 `null`、反向存目标秒数）、`timer_start_at`。

```
已用秒数 = now - timerStartAt
反向剩余 = durationSec - 已用秒数      （进度 = 已用 / 总时长，到 0 自动暂停 + 自动打卡）
正向累计 = 已用秒数                    （进度环空，只显示累计时长 + play/pause）
```

**前台保活**：`ForegroundTimerService`（Kotlin）作为 `specialUse` 前台服务，持有唯一通知 id `800001`，每秒刷新成「标题 · MM:SS」。习惯/任务任一启动计时都会拉起该服务，全部计时停止后自动退出。iOS 由 `NativeBridge` try-catch 静默降级。

**计时会话流水**：每次暂停/结束计时时向 `habit_session_logs` 或 `task_session_logs` 写一条 `(start_at, end_at, duration_sec)`，用于周复盘的「累计投入时长」统计。

```dart
// 习惯编辑器条件化 UI
正向累计 → 隐藏时长选择器（durationSec = null）
反向倒计时 → TextField 自定义输入分钟数（1–1440），到点自动打卡
```

- UI 每秒钟按 `now - startAt` 重算，**不在 Dart 侧跑后台定时器**；App 被杀重进会显示真实经过时间。
- 反向倒计时归零：`Haptics.success()` + 自动暂停（清 `timer_start_at`），避免重复触发。
- 反向倒计时开始时额外登记一条 WorkManager 通知（任务 id `900000 + taskId`；习惯复用反向自动打卡链路），后台/杀进程也能收到「倒计时已结束」；暂停、重置、完成、删除时取消。
- 编辑时只有「方向或时长真的变了」才重置计时，改标题不会清零正在跑的番茄钟。
- 习惯页顶部 TagPill 显示「本周计时 Xh Ym」「累计 Xh Ym」；周切换后显示对应历史周时长。

实现位置：`data/models/task_item.dart` / `data/models/habit.dart`（`elapsedSec / remainingSec / timerProgress`）、`ui/task_editor_sheet.dart` / `ui/habit_screen.dart`（编辑器 + 计时复盘卡片）、`ui/kanban_board.dart`（任务计时条 + 习惯 _HabitChipTimer）、`ui/widgets/common.dart#SectionCard`（习惯计时复盘卡片）、`state/app_state.dart#startTaskTimer` / `startHabitTimer`、`services/native_bridge.dart#startForegroundTimer`、`android/.../ForegroundTimerService.kt`。

### 4.4 习惯培养

习惯是与任务平级的独立实体（`habits` / `habit_logs`），因为频次、目标值、单位、方向这些字段任务并不具备。

| 维度 | 取值 |
| --- | --- |
| 方向 | `positive` 鼓励多做（喝水 8 杯）/ `negative` 约束少做（熬夜 ≤ 0 次） |
| 频次 | 每日 / 每周 / 自定义 |
| 目标值 | 数值 + 单位（次 / 分钟 / 页） |
| 打卡 | 同一 `habit_id + log_date` 唯一，重复打卡累加 `value` |
| 提醒 | `reminder_times`（`HH:mm` 列表），可为同一习惯配置多个时间点 |

- 周视图：一张卡片 7 格，点即打卡、再点撤销；格子按习惯主题色填充，今日格带主题色描边。
- **日期切换与补打卡**：页头左右箭头切换周（「回到本周」一键回跳），可回看并补打最近 14 天；未来日期直接拒绝并 Toast「不能给未来打卡」。补打卡与当日打卡共用 `checkHabitForDate`，只把 `log_date` 换成目标日期，连击与周统计自动重算。
- **补打标记**：补打的格子底部带 2px 主题色小圆点，与「当天打的」区分。
- 卡片布局对齐任务卡片：左侧主题色条 + 标题/描述 + 元信息胶囊（连续天数、目标次数、频次、反向标记）+ 右侧打卡环（显示当日「已完成/目标」，负向习惯显示勾），底部 7 格周条。
- 交互：点卡片或点打卡环即打卡；长按出跟随手指位置的菜单（编辑习惯 / 撤销当前查看日期的打卡）。
- 首页今日视图顶部有「今日习惯」分组：未打卡（含 `2/8` 进度）在前、已打卡在后，点卡片直接打卡，全部完成显示「今日习惯已完成 ✓」。
- 页头显示「今日 x/y」「本周 a/b 次」，进页即可看到当天还剩几个没打卡。
- 目标值区间 `1~99999`（5 位输入，`Habit.minTargetCount / maxTargetCount`），读取与导入的越界值统一收敛。
- 连击 `habitStreak`：从今天往回逐日判断是否达标，最长回推 365 天；补打卡后立刻反映到连击。
- 反向习惯达标条件与正向相反（不超标即算完成）。
- 删除习惯会同时给该习惯全部打卡打墓碑；撤销时一起复位。

实现位置：`ui/habit_screen.dart`、`ui/kanban_board.dart`（今日习惯分组）、`state/app_state.dart#checkHabitForDate`、表 `habits / habit_logs`。

### 4.5 每周复盘与历史周

`ui/weekly_review_screen.dart`（本周实时计算）+ `ui/weekly_history_screen.dart`（历史读快照）。

- **双环形指标**：本周任务完成率 + 本周习惯完成率（`CustomPaint` 画弧）。
- **项目推进条**：按项目分组，`(已完成 + 进行中) / 总数`。
- **趋势柱图**：周一 → 周日（`ui/widgets/week_bar_chart.dart`，本周与历史周共用）。柱子与标签共用同一套槽位计算，避免右端累计偏移：

```dart
final slot = size.width / 7;          // 7 天等宽
final barWidth = slot * 0.52;
final x = i * slot + (slot - barWidth) / 2;
```

- **一键总结**：`AppState#weekDigest` 即时计算（`WeekDigest`），零模型调用、无"生成中"等待——一句话结论、周环比（较上周完成数）、状态最好的一天、2×2 指标格（任务完成率 / 习惯打卡 / 最长连续 / 待处理逾期）、条件洞察行（亮点 / 待清理 / 留意最弱习惯）与随数据变化的「下周建议」；复制、保存快照、导出共用同一口径。
- **历史周复盘**：打开复盘页时若上一周没有快照就补写一份（幂等，上周全 0 不写空快照），点「历史」进入周列表（倒序：区间 + 一行摘要），点开看该周双环 / 柱图 / 总结，页面标注「历史快照」口径；本周仍实时计算。
- 快照回算口径与本周一致但**冻结**：任务总数 = 区间结束前创建的任务；完成数 = 该区间完成流水去重 + `completed_at` 兜底；逾期 = 区间内到期且到周末仍未完成（不用"现在是否逾期"，否则后来补做会篡改历史）。
- 所有卡片统一 `EdgeInsets.all(16)`、`radius 16`，与首页 `SectionCard` 对齐。

### 4.6 本地提醒（WorkManager）

| 环节 | 实现 |
| --- | --- |
| 偏移 | 提前 5 分钟 / 30 分钟 / 1 小时 / 1 天，每个偏移一条 `reminders` 记录 |
| 调度 | `ReminderScheduler.schedule(id, delayMs, taskId, title, body)` → `enqueueUniqueWork("gzt_reminder_$id", REPLACE)` |
| 取消 | 任务完成/删除/改时间时按 id 取消；`cancelAll` 用于恢复备份后重建 |
| 通知 | 渠道 `ReminderNotifications.CHANNEL_ID`，高优先级、`CATEGORY_REMINDER`、点击深链任务 |
| 通知按钮 | 「完成」直接写库（含流水），「10 分钟后」重新排一条 10 分钟后的同类通知 |
| 习惯提醒 | 渠道 `CHANNEL_HABIT_ID`，每个习惯每个 `HH:mm` 一条 Work（`id = 800000 + habitId*10 + index`），正文带「今日 2/8 次」，已完成则跳过；动作「已完成」写 `habit_logs` 并刷新小组件 |
| 早间摘要 | 渠道 `CHANNEL_DIGEST_ID`，每日 08:00 一条（`id = 700000`）：「今日 N 个任务 · M 个习惯待打卡，逾期 K 条」，点击深链今日视图；全 0 时不打扰 |
| 重排 | 每条 Work 执行后先续排明天，再判断权限与完成度；习惯增删改 / 撤销 / 恢复备份后 `syncHabitReminders()` 全量重排 |
| 重启 | `RECEIVE_BOOT_COMPLETED` + WorkManager 持久化，重启后仍会到点触发 |

`ReminderService` 负责让 `reminders` 表与 WorkManager 保持一致：任务变更时先取消该任务的旧提醒（含原生 Work），再按新的偏移集合重建；启动或恢复备份后由 `resyncAll()` 全量重登记（含习惯提醒）。

### 4.7 桌面小组件（原生 RemoteViews）

| 小组件 | 尺寸 | 布局 | 点击 |
| --- | --- | --- | --- |
| 今日概览 | 2×2 | 完成数/总数 + 进度条 + 今日完成 / 剩余 | 整卡进 App |
| 待办清单 | 4×2 | 未完成任务列表（截止时间 → 优先级排序），行内圆圈勾选 | 行 → 深链任务；圆圈 → 直接完成 |
| 今日习惯 | 4×2 | 今日习惯列表（未完成在前），行尾打卡环 / 勾 + 进度 | 行 → 习惯页；圆环 → 直接打卡 |
| 今日进度 | 2×1 | 百分比 + 细进度条（任务优先，任务为空时用习惯） | 整卡进今日视图 |
| 全局面板 | 4×4 | 任务 / 习惯双进度 + 最近 7 天柱图 + 逾期红标 | 逾期条单独深链今日视图；整卡同上 |

**可配置与 Material You**

- 长按 2×1 / 4×4 部件进入配置页（`WidgetConfigActivity`），可选：显示项目集合、显示习惯集合、强制浅 / 深色、Material You 动态取色（API 31+）。
- 配色优先级：用户强制深色（回落 `values-night`）> 跟随系统（系统深色回落 `values-night`）；Material You 取不到时回落 `widget_accent` 固定值，不会出现空色。
- 配置存在 `SharedPreferences`（`gzt_widget_prefs`），所有部件实例共享同一份配置；**如果同时放 2×1 与 4×4 两个部件，改一个的筛选条件会影响另一个**。

**15 分钟兜底刷新**

- App 启动时由 `WidgetRefreshScheduler.ensure()` 登记一个 15 分钟的不精确循环闹钟，进程被杀后 `WidgetRefreshReceiver` 仍能拉起刷新，弥补 `updatePeriodMillis = 30min` 的间隔。
- 倒计时结束的精确提醒：`ReminderScheduler.schedule` 对 `id >= 900000` 的通知优先走 `ExactAlarmScheduler`（`setExactAndAllowWhileIdle`），有精确闹钟权限时到点误差 ≤ 2 秒；未授权自动降级回 WorkManager，不强行引导。

实现要点：

- `WidgetDb` 直读 `context.getDatabasePath("goaldesk.db")`，**只做本地 SQL**；用 `PRAGMA table_info` 判断列是否存在，兼容尚未迁移的老库。
- 概览统计：`total / done / doing`；今日完成优先读 `task_completions`，表不存在时回退到 `tasks.completed_at`。
- 待办列表：`RemoteViewsService` + `RemoteViewsFactory`，行内勾选通过广播回写 `status=2 / completed_at / updated_at`，并补一条完成流水。
- 习惯列表：`HabitWidgetService` 读「未归档 + 未删除 + `start_date <= 今天`」的习惯，未完成排在前；点环广播回写 `habit_logs`（同日累加、正向封顶、反向不封顶，`UNIQUE` 冲突时更新原行）。
- 刷新链路：Flutter 变更 → `MethodChannel widgets.refresh` → `WidgetRefresher` 刷新三个 Provider；另有 30 分钟 `updatePeriodMillis` 兜底。
- 配色：`values` / `values-night` 两套 `widget_bg / widget_text / widget_text_secondary / widget_accent / widget_track`。
- 源码：`android/app/src/main/kotlin/com/local/gongzuotai/`
  `WidgetDb.kt`、`WidgetRefresher.kt`、`OverviewWidgetProvider.kt`、
  `TaskListWidgetProvider.kt`、`TaskListWidgetService.kt`、
  `HabitWidgetProvider.kt`、`HabitWidgetService.kt`、`NotificationActionReceiver.kt`。

### 4.8 快捷方式与深链

- `res/xml/shortcuts.xml` 声明三个静态快捷方式：新建任务 / 习惯打卡 / 每周复盘，携带 `gzt_shortcut` extra。
- 冷启动：Dart `AppState.init()` 调 `launch.shortcut` 取走 extra → `shortcutRequest`。
- 热启动：`MainActivity.onNewIntent` → `onShortcut` → 同一个 `ValueNotifier`。
- 路由在 `_PhoneRootState` 里消费：`new_task` 打开编辑器、`habits` / `review` 切到对应 Tab、`today`（早间摘要点击）切到首页今日视图。
- 习惯小组件点整行 / 早间摘要都复用 `EXTRA_SHORTCUT`，冷启动与热启动两条路径都已接通。
- 通知与小组件深链复用 `EXTRA_TASK_ID`：`launch.taskId` / `onTaskOpen` → `taskToOpen`。

### 4.9 应用锁

- 6 位 PIN：`PBKDF2-HMAC-SHA256`，120000 次迭代，16 字节随机盐，**只存哈希与盐**。
- 生物识别：`BiometricPrompt`（`security.biometricAvailable` / `security.authenticate`），失败可回退 PIN。
- 退到后台超过 30 秒回来重新锁定（`app.dart` 生命周期记录 `_pausedAt`）。
- 忘记密码走「清空数据」二次确认流程，直接重建数据库。

### 4.10 本地加密备份

- `.gzb` 文件结构：`GZTB` 魔数 + 版本号 + 盐长 + 16 字节随机盐 + 12 字节 nonce + AES-256-GCM 密文；明文是项目 / 任务 / 提醒 / 习惯 / 打卡 / 完成流水的 JSON dump（不含 `settings`，应用锁与偏好不会被备份带走）。
- 导出走系统 SAF（`files.export`），用户自选目录；导入（`files.import`）需二次确认 + 口令校验。
- 恢复由 `replaceAll()` 在**单个事务**内清空并按白名单重建上述表，随后 `resyncAll()` 重新登记提醒、`refreshWidgets()` 刷新小组件、`restoreBackup()` 重新加载内存中的项目/任务/流水/习惯。
- 向后兼容：v2.0.x 的旧备份没有 `task_completions`，恢复时若该字段为空，会用已完成的 `tasks.completed_at` 自动回填一次，避免复盘趋势图变空。

### 4.11 局域网点对点同步

| 环节 | 实现 |
| --- | --- |
| 发现 | UDP 广播（端口 `45678`），主机回应自身 IP / 端口 / 设备名 |
| 传输 | TCP（默认 `45679`），自定义帧：长度 + nonce + 密文 |
| 握手 | 仅交换协议版本、随机盐、设备名，之后全部密文 |
| 密钥 | `PBKDF2-HMAC-SHA256(120000, PIN, salt)`，PIN 一次性、仅本次会话有效 |
| 合并 | 按 `uid` 匹配；只传对方缺失或 `updated_at` 更新的记录；同时间保留本地 |
| 删除 | 软删除墓碑随记录同步，保证对方也会移除 |
| 提醒 | 合并后由任务重建 `reminders` 并重新登记 WorkManager |

实现位置：`services/sync/sync_protocol.dart`、`services/sync/sync_service.dart`、`ui/sync_screen.dart`。

### 4.12 视觉体系：高刷、触觉、动效

- **高刷**：`MainActivity.requestHighestRefreshRate()`，API 33+ 主动 `setFrameRate(highest)`；API 30–32 交给系统调度。Flutter 的 VsyncWaiter 会自动跟随 Choreographer。
- **动效**：`Motion.tap = 160ms`、`transition = 220ms`、`enter = 260ms`、`spring = 380ms`；弹簧 `mass 0.9 / stiffness 260 / damping 24`。
- **按压反馈**：`PressScale`（按下 0.955 → 松手弹回），完成勾选 / 推进胶囊 / 卡片 / 筛选项复用。
- **触觉**：完成 `mediumImpact`、切换 `selectionClick`、筛选 `lightImpact`、拖拽起手 `heavyImpact`。
- **适配**：全程 `SafeArea`；`DeviceTier` 按宽高组合分四档（避免横屏手机被当平板）；字体缩放锁 0.9–1.25。

### 4.13 删除撤销与前台对齐

- 删除任务/习惯 → `deleted_at` 打墓碑 + 弹 4 秒 SnackBar；撤销调 `restoreTask / restoreHabit` 把墓碑置回 `NULL`。
- 习惯撤销会连同该习惯的全部打卡一起恢复。
- 小组件与通知可能在原生侧直接写库，App `resumed` 时 `reloadFromDb()` 重新拉取项目/任务/流水/习惯，再补算跨零点，避免 UI 陈旧。

---

## 五、数据库设计

当前 schema 版本 **6**，单文件 `goaldesk.db`（sqflite 私有目录）。

| 表 | 主要列 | 说明 |
| --- | --- | --- |
| `projects` | `id, name, color, sort_order, created_at` + 同步列 `uid, updated_at, deleted_at` | 项目 |
| `tasks` | `id, project_id, title, notes, status, priority, due_at, completed_at, sort_order, created_at, updated_at` + `timer_direction / timer_duration_sec / timer_start_at`（v2）+ `repeat_daily` / `repeat_rule`（v4 / v6）+ `uid, deleted_at`（v3） | 任务 |
| `task_completions` | `id, task_id, task_title, project_id, completed_at` | 完成流水（v5），带时间与任务索引 |
| `reminders` | `id, task_id, offset_minutes, scheduled_at, enabled` | 提醒偏移与计划时间 |
| `habits` | `id, title, description, project_id, color, frequency, target_count, unit, direction, negative_target, reminder_times, start_date, archived, created_at, updated_at` + `uid, deleted_at` + `timer_direction / timer_duration_sec / timer_start_at / total_duration_sec`（v6） | 习惯（含计时字段，与 TaskItem 同构） |
| `habit_logs` | `id, habit_id, log_date, value, note, created_at` + 同步列，`UNIQUE(habit_id, log_date)` | 打卡 |
| `habit_session_logs` | `id, habit_id, start_at, end_at, duration_sec, created_at`，索引 `(habit_id)` / `(start_at)` | 习惯计时会话流水（v6），用于周复盘累计时长统计 |
| `review_snapshots` | `week_start, week_end, tasks_done, tasks_total, tasks_overdue, habits_streak_avg, habits_completion_rate, auto_summary, created_at`，`UNIQUE(week_start)` | 历史周复盘快照 |
| `settings` | `key, value` | 偏好、锁哈希与盐（含 `morning_digest` 开关） |

**迁移历史**

| 版本 | 内容 |
| --- | --- |
| v1 | 项目 / 任务 / 提醒 / 设置 |
| v2 | 习惯、打卡、任务计时三列 |
| v3 | 同步元数据 `uid` / `updated_at` / `deleted_at`，回填 `uid` |
| v4 | `tasks.repeat_daily`（每日重复） |
| v5 | `task_completions` + 两个索引，并从历史完成任务回填 |
| v6 | `tasks.repeat_rule`（自定义重复：每天 / 每周几 / 每 N 天 / 每 N 周）；自动回填 `repeat_daily=1` 的老任务为 `"daily"`；**习惯计时**：`habits` 加 `timer_direction / timer_duration_sec / timer_start_at / total_duration_sec` 四列（与 TaskItem 同构），新建 `habit_session_logs` 表存每次计时会话流水 |

**规范**

- 删除 = 写 `deleted_at` 墓碑；`loadXxx()` 一律 `WHERE deleted_at IS NULL`。
- 所有可同步实体都有 `uid`（32 位十六进制）与 `updated_at`（毫秒时间戳）。
- 时间统一存 `INTEGER` 毫秒，读出来转 `DateTime`。
- 批量重排（拖拽）在一个事务内完成，失败回滚。

---

## 六、原生桥接口（MethodChannel）

通道名：`com.local.gongzuotai/native`（封装在 `services/native_bridge.dart`）。

| 方法 | 入参 | 返回 | 用途 |
| --- | --- | --- | --- |
| `notificationPermission` | — | `bool` | 查询通知权限 |
| `requestNotificationPermission` | — | `bool` | 申请通知权限（API 33+） |
| `reminders.schedule` | `id, delayMs, taskId, title, body` | `bool` | 登记一次性提醒 |
| `reminders.cancel` | `id` | — | 取消单条提醒 |
| `reminders.cancelAll` | — | — | 取消全部提醒（恢复备份后重建用） |
| `timer.schedule` | `taskId, delayMs, title` | `bool` | 倒计时结束通知（id `900000+taskId`） |
| `timer.cancel` | `taskId` | — | 取消倒计时通知 |
| `timer.foreground.start` | `title` | `bool` | 拉起 `ForegroundTimerService` 前台服务（特殊用途类型），通知显示「标题 · MM:SS」并每秒刷新 |
| `timer.foreground.stop` | — | — | 停掉前台计时服务 |
| `widgets.refresh` | — | — | 刷新五个桌面小组件 |
| `habitReminders.sync` | `habits: [{id, times[]}]` | — | 全量重排习惯到点提醒 |
| `digest.setEnabled` | `enabled` | — | 开/关每日 08:00 摘要 |
| `rom.snapshot` | — | `{manufacturer, brand, version, romKey, romName, notificationGranted, batteryRestricted, exactAlarmAllowed}` | ROM 体检快照 |
| `rom.openBatterySettings` | — | `bool` | 跳转电池优化白名单 |
| `rom.openNotificationSettings` | — | `bool` | 跳转通知设置 |
| `rom.openAutoStartSettings` | — | `bool` | 跳转自启动（按厂商组件名） |
| `launch.taskId` | — | `int` | 冷启动取出待打开任务（无则 -1） |
| `launch.shortcut` | — | `String` | 冷启动取出快捷方式动作 |
| `security.biometricAvailable` | — | `bool` | 设备是否支持生物识别 |
| `security.authenticate` | `title, subtitle` | `bool` | 弹系统生物识别 |
| `files.export` | `fileName, bytes` | `bool` | SAF 导出备份 |
| `files.import` | — | `Uint8List` | SAF 选择备份文件 |

原生 → Dart 回调：`onTaskOpen(taskId)`、`onShortcut(key)`。

失败策略：`NativeBridge` 统一吞掉 `MissingPluginException` / `PlatformException`，桌面测试与不支持的机型直接降级为「无该能力」，不阻塞业务流程。

---

## 七、构建、测试与发布

```bash
flutter pub get
flutter analyze                 # 期望 No issues found!
flutter test                    # 期望 70 项全部通过
flutter build apk --release --split-per-abi
```

**Gradle 构建环境**

项目使用 Gradle 9.3.1 + AGP 9.0.1 + Kotlin 2.4.0。Flutter SDK 自带的 `flutter_tools/gradle/settings.gradle.kts` 声明 `FAIL_ON_PROJECT_REPOS`，与主工程的仓库声明冲突，需要**每次 flutter upgrade 后**重新打补丁：

```kotlin
// Flutter SDK 路径下的 flutter_tools/gradle/settings.gradle.kts
// 将 FAIL_ON_PROJECT_REPOS 改为 PREFER_PROJECT
dependencyResolutionManagement {
    repositoriesMode.set(RepositoriesMode.PREFER_PROJECT)  // 原为 FAIL_ON_PROJECT_REPOS
    ...
}
```

**产物在 `build/app/outputs/flutter-apk/`**：

| 文件 | 适用 | 体积 |
| --- | --- | --- |
| `app-arm64-v8a-release.apk` | 主流 64 位真机 | 9.6 MB |
| `app-armeabi-v7a-release.apk` | 32 位旧机型 | 9.2 MB |
| `app-x86_64-release.apk` | x86_64 模拟器 | 9.8 MB |

- 签名：项目内本地测试 keystore（`android/app/keystore/gongzuotai.jks`），上架前替换为正式签名。
- 通用包：`flutter build apk --release`（约 19 MB，含全部 ABI）。

**测试覆盖**

- 数据库 CRUD、清空数据、schema 迁移；
- PBKDF2 加盐哈希可复现、不同盐结果不同；
- AES-256-GCM 加解密、错误密码拒绝；
- 加密备份导出 / 恢复 / 错误密码 / 损坏文件；
- 局域网同步：首次全量复制、二次同步幂等、双向增量、冲突取舍、墓碑删除传播、PIN 错误拒绝且不写入；
- Widget：PIN 键盘与完成按钮交互。

---

## 八、权限说明

| 权限 | 用途 | 申请方式 |
| --- | --- | --- |
| `POST_NOTIFICATIONS` | 任务提醒、倒计时结束通知 | 首次设置提醒或开启计时时申请 |
| `SCHEDULE_EXACT_ALARM` | 倒计时结束的精确提醒（`setExactAndAllowWhileIdle`） | 应用首次排精确闹钟时申请；未授权时自动降级 WorkManager |
| `REQUEST_IGNORE_BATTERY_OPTIMIZATIONS` | ROM 体检卡片里的电池优化白名单跳转 | 仅在「去设置」时触发系统授权页 |
| `USE_BIOMETRIC` | 指纹 / 面容解锁 | 开启生物识别时系统弹窗 |
| `VIBRATE` | 触觉反馈与提醒震动 | 安装授予 |
| `WAKE_LOCK` / `RECEIVE_BOOT_COMPLETED` | WorkManager 到点唤醒、重启恢复 | 安装授予 |
| `FOREGROUND_SERVICE` / `FOREGROUND_SERVICE_SPECIAL_USE` | 习惯/任务计时的前台保活服务（`ForegroundTimerService`），持续显示通知「标题 · MM:SS」 | 安装授予；服务声明为 `specialUse` 类型（Android 14+），仅用于计时保活 |
| `INTERNET` | **仅**同一 Wi-Fi 内局域网同步 | 普通权限，无弹窗 |

- `ACCESS_NETWORK_STATE` 已在清单中显式移除。
- `allowBackup=false`，并通过 `dataExtractionRules` 排除全部内容。
- 无云端服务、无统计 SDK、无广告、无遥测。

---

## 九、已知限制与取舍

| 限制 | 说明 / 取舍 |
| --- | --- |
| 同步是最后写入胜 | A 删除后 B 又在旧副本编辑（`updated_at` 更大）会让删除「复活」。个人单机影响小，高频多设备编辑需注意。 |
| 没有云同步 | 两台设备必须同时在同一个局域网，不能跨网段 / NAT。 |
| 6 位 PIN 定位是「防误连」 | PBKDF2 120000 次迭代抬高离线爆破成本，但同网段抓包者理论上仍可离线尝试，仅建议可信 Wi-Fi 使用。 |
| UDP 发现可能被路由器屏蔽 | 访客网络 / AP 隔离 / 企业 Wi-Fi 常见，此时用「手动连接」填 IP。 |
| 前台计时服务仅覆盖前台运行 | App 被杀（强制停止、系统低内存回收）时前台服务随之终止，计时停止；重进按 `timer_start_at` 真实时间差显示。反向倒计时在 App 未运行时由 WorkManager 通知兜底。 |
| iOS 前台服务无实现 | `NativeBridge.startForegroundTimer` 在 iOS 上 try-catch 静默降级，计时功能本身可用（UI 每秒自算），但不会有原生前台通知保活。 |
| 小组件实时性 | App 未运行时靠 15 分钟 `WidgetRefreshScheduler` 兜底（不精确闹钟）+ 30 分钟 `updatePeriodMillis`；小组件内勾选会立即触发同组件刷新。 |
| 配置共享 | 2×1 与 4×4 小组件共用一份 SharedPreferences 配置；同时放两个部件时，改一个的筛选条件会影响另一个。 |
| `task_completions` 不同步 | 属于本机统计流水；任务主体（状态、完成时间）仍正常同步。 |
| 一次同步一台设备 | 三台以上需两两依次同步。 |
| 包体积依赖压缩打包 | `useLegacyPackaging = true`，安装时解压；换 App Bundle 下载体积接近当前 APK。 |
| 复盘快照只补「上一周」 | 打开复盘页时补写上一周快照；更早的周没有实时数据回填，历史列表只会累积快照产生之后的周。 |
| 习惯提醒依赖系统通知 | 国产 ROM 若杀后台，WorkManager 可能延迟；设置页提供通知权限引导，但不做自启动的私有 API 适配。 |

---

## 十、变更记录

### 4.4.0（当前）

**复盘页新增两张可编辑新卡 + "新增卡默认隐藏"机制**（沿用用户拍板：已有 7 卡默认展示，新增卡默认隐藏、用户在「编辑」弹层自行打开）：

- **习惯热力图卡**（`heatmap`）：本周 7 天 × 各在用习惯的打卡点阵——行 = 习惯，列 = 周一~周日，打卡格显示习惯色、未打卡浅底、今天描边高亮；右上角显示「打卡 x / y」覆盖率。数据源 `habitHeatmapWeek()`（读内存 `_habitLogs` 同步推导，与连击口径一致：当天有任意打卡流水即算覆盖）。
- **周对比卡**（`trend_cmp`）：本周 vs 上周三个维度的环比——任务完成率、习惯完成率、习惯计时时长（无计时习惯自动省略该行）；每行「本周值 + 上周值 + 箭头」（↑ 提升 / ↓ 回落 / — 持平）。数据源 `weeklyTrendCompare()`（`taskStatsInRange / habitCountsForRange / sumHabitDurationInRange` 全复用现成口径）。
- **新增卡默认隐藏机制**：`reviewDefaultHidden = ['heatmap', 'trend_cmp']`——AppState `init()` 时一次性把缺漏的新卡补进 `settings.reviewHidden`（老用户升级后新卡**不会突然出现**，不打扰）；编辑弹层提示文案更新为「长按卡片可拖动排序 · 新增卡默认隐藏，打开开关即显示」；「恢复默认」= 顺序回默认 + 已有卡全部显示 + 新卡回到出厂隐藏（语义闭环）。
- **顺序**：`reviewDefaultOrder` 扩为 9 卡（heatmap 排在连击后、trend_cmp 排在趋势图后）；老用户存的旧顺序自动补尾，打开新卡后原位出现。
- 版本 **4.3.0 → 4.4.0**（versionCode 5027）；设置页版本文案同步更新。
- `flutter analyze` 0 issue；`flutter test` 90 项全绿（review_layout 重写为 7 项：9 卡默认序列 / 新卡默认隐藏与开关持久 / dual_ring 迁移补尾 / 无项目拖拽 / 全可见拖拽 / 隐藏不影响顺序 / 恢复默认语义）。

### 4.3.0

**复盘页拆卡与可编辑编排：完成率卡独立 + 右上角「编辑」弹层 + 连击卡修复**：

- **任务/习惯完成率拆卡**：4.2.0 的 `dual_ring` 双环合一卡拆为两张独立卡——「任务完成率」（`task_rate`，主题蓝）+「习惯完成率」（`habit_rate`，成功绿），各自可单独长按拖动、单独显隐；老用户已存的 `dual_ring` 顺序在读取时**原位自动展开**为 task_rate + habit_rate（顺序不丢、无需重置）。
- **复盘页可编辑（显隐 + 恢复默认）**：右上角「历史」旁新增「编辑」按钮，弹出「复盘排版」弹层——7 张卡逐卡开关（显隐实时生效并落库 `settings.review_hidden`）、「恢复默认」一键复位顺序并取消全部隐藏；拖拽提示文案更新为「长按卡片可拖动排序 · 右上角「编辑」可显隐卡片」。`AppState` 新增 `isReviewSectionVisible / setReviewSectionVisible`，`resetReviewLayout` 同时清空显隐。
- **连击卡修复（4.2.0 遗留 bug）**：`streak` 此前未进 `reviewDefaultOrder`，导致「连击打卡」卡被构建但**永不渲染**；4.3.0 补入默认序（排在习惯时长之后），修复后默认 7 卡全量展示。
- **测试加固**：`review_layout_test` 重写为 6 项（默认拆卡序列 / dual_ring 迁移展开 / 无项目拖拽 / 全可见拖拽 / 隐藏持久化 / 恢复默认清隐藏）；`responsive_overflow_test` 每个用例改用**唯一临时库**，修掉共享 `inMemoryDatabasePath` 状态污染导致的 sqflite 锁等待 Timer（"Timer is still pending"）误报。
- 版本 **4.2.0 → 4.3.0**（versionCode 5026）；设置页版本文案同步更新。
- `flutter analyze` 0 issue；`flutter test` 89 项全绿。

### 4.2.0

**信息架构重构：板块职能分离 + 复盘信息中心 + 拖拽排序修复**：

- **板块职能重定义**：任务页 = 执行（任务增删改/状态推进/项目筛选）；习惯页 = 执行（打卡/计时/周历）；工作台 = 导航 + 总览（6 张只读卡，点卡跳转对应页）；复盘页 = **全 App 唯一的信息密度中心**。工作台与复盘页不再职能重叠。
- **工作台精简为开关 + 总览**：删除「任务看板」「状态分布」两张密集卡（默认 8 卡 → 6 卡：今日概览 / 智能计划 / 今日任务 / 习惯打卡 / 项目进度 / 周复盘）；今日任务卡改为一行只读总览「今日到期 n 项 · 已完成 m 项」，习惯卡改为「n 个习惯 · 今日完成 x 个 · 本周 y%」，点击整卡跳对应页，卡片内不再提供勾选/打卡等操作。
- **习惯页计时统计迁入复盘页**：习惯页删除「计时复盘卡」与顶部「本周计时/累计」TagPill（保持执行页简洁）；复盘页新增「习惯时长」卡（`habit_duration`），展示本周计时总时长 + 累计总时长 + 各习惯本周时长排行与迷你占比条，数据源 `habitDurationMapInRange / totalHabitDurationAll`。
- **复盘页新增「连击打卡」卡**（对标 Streaks/Habitify）：每行展示当前连续打卡天数（🔥 标识，今天未打卡不算断）+ 历史最长连续天数；从 `habit_logs` 打卡记录实时推导（无需新增存储字段，历史精确）；只统计每日频次习惯；无每日习惯时自动隐藏。
- **拖拽排序修复**：
  - 复盘页「项目推进」卡在无项目时被条件隐藏，导致屏幕上可见卡索引与存储顺序错位（拖了但位置不对）。`reorderReview` 改为接收「当前可见区块 id 序列」重排，隐藏区块保持原相对顺序追加末尾，拖拽结果与用户所见一致。
  - 工作台卡片改为**整卡（含内容区）可长按拖拽**，不再只有标题栏可拖（避免"长按内容区没反应"）。
- **默认导航改为任务**：手机底部导航重排为「任务 / 习惯 / 工作台 / 复盘」，打开 App 默认落在任务页（执行优先，查看与分析后置）；`board / habits / review / today` 快捷方式索引同步更新。
- **任务页三处体验修正**（用户装机反馈后追加）：
  - 左上角字号调整：问候行 11.5 → 12.5 + w500，标题 `headlineMedium` → `titleLarge`，头部更紧凑（手机/平板一致）。
  - 项目管理条排版优化：行高 40 → 36，「今日/全部」固定项与可拖拽项目 chips 之间加细分隔线，主次更清晰。
  - 删除任务页「今日视图」顶部的习惯打卡快捷条（`_TodayHabitsStrip`）——打卡统一收敛到习惯页，任务页保持纯执行、不加密集信息。
- **版本体系防"无法降级"（根治）**：Flutter 对 `--split-per-abi` 分包自动加 ABI 偏移（armv7 +1000 / arm64 +2000 / x86_64 +4000），导致通用包 versionCode 永远小于分包——用户先装过分包后，通用包会报 `-25 无法降级`。自本版起：**只发布通用包一种产物**（不再发布分包），versionCode 基数直接抬到 5025（大于历史任何分包 4024），后续每次 +1。版本 4.1.0 → **4.2.0**（versionCode 5025，严格大于全部历史包，覆盖安装不报"无法降级"）；设置页版本文案同步更新。
- `flutter analyze` 0 issue；`flutter test` 全绿（新增 review_layout 复盘页可见区块排序/恢复 3 项）。

### 4.1.0

**全局拖拽排版补齐 + 局域网同步增强 + 覆盖安装修复**：

- **复盘页元素可长按拖拽排序**：每周复盘页四个区块（任务/习惯双环、项目推进、本周任务趋势、一键总结）改为 `ReorderableListView`，长按卡片即可上下拖动重排，顺序写入 `settings.review_order`（JSON 数组，未知 id 自动过滤，未自定义时按默认顺序）；手机单列与平板左栏都支持，无项目时「项目推进」区块自动隐藏不占位；顶部新增「长按卡片可拖动排序 · 顺序会自动记住」提示行。`AppState` 新增 `reviewOrder / reorderReview / resetReviewLayout`。
- **任务页项目筛选 chips 可长按左右拖动**：`HomeShell` 项目 FilterBar 中「今日」「全部」固定前置，项目 chips 改为横向 `ReorderableListView`，长按左右拖动即可调整项目优先级，顺序复用 `reorderProjects` 即时落库；「管理项目」按钮仍固定右侧。
- **局域网同步扫描修复**：根因是国产 ROM（小米/华为/OPPO/vivo 等）默认丢弃未持 `MulticastLock` 应用的 UDP 组播包。本次补全 `CHANGE_WIFI_MULTICAST_STATE` 权限 + `MainActivity` 原生 `MulticastLock` acquire/release + `native_bridge` 暴露 `acquireWifiMulticastLock / releaseWifiMulticastLock`；`SyncDiscovery.scan()` 与 `startResponder()` 在收发 UDP 前后持锁；扫描时除 `255.255.255.255` 外，按各活跃 IPv4 接口掩码计算**子网定向广播**（网络号.255）补发探测，覆盖对受限广播处理不稳定的路由器。
- 版本 4.0.0 → **4.1.0**（versionCode 24，严格大于全部历史包）；同时输出 `--split-per-abi` 三包（arm64-v8a / armeabi-v7a / x86_64，versionCode 各加 1000/2000/3000），无论手机装过通用包还是分包都能覆盖安装。
- `flutter analyze` 0 issue；`flutter test` 83 项全绿。

### 4.0.0

版本号抬升（versionCode 22 → 23），用于覆盖已安装 3.4.0 的设备（Android 按 versionCode 比较，低于已装版本的包会报"无法降级安装"）。代码与 3.4.0 完全一致，无功能变化；设置页版本文案同步更新。

### 3.4.0

**全局工作台**：习惯、任务、项目、看板、复盘等全部模块收进一个可长按拖拽排序的首页，用户自定义优先级与显隐，布局持久化到本地设置：

- **工作台首页 `DashboardScreen`**：手机端成为底部导航第一个 Tab「工作台」，平板端成为根首页（卡片居中限宽 720）。8 个模块卡片：今日概览（完成率环 + 到期/逾期）、今日建议（DayPlanner 前 3 条，点「开始」直接推进进行中）、今日任务（今日到期任务可直接勾选，点行进编辑器）、习惯打卡（今日待打卡习惯点圆环即打卡）、任务看板（待开始/进行中/已完成三列速览）、项目进度（MiniBar 推进条）、状态分布、周复盘（weekDigest 摘要）。
- **长按拖拽排序**：每张卡片标题栏包 `ReorderableDelayedDragStartListener`，长按标题即可拖动，松手落库；顺序写入 `settings.dashboard_order`（JSON 数组），隐藏模块保持在末尾，老用户无此字段时按默认顺序展示，未知 id 自动过滤。
- **模块显隐**：卡片右上角排版按钮弹出「工作台排版」弹层，逐模块开关 + 恢复默认；设置页同步新增「工作台排版」区（8 个开关 + 恢复默认排版）。
- **导航打通**：任务看板/习惯/复盘卡片在手机端切 Tab（新增 `board` 快捷方式），平板端推带返回键的包装页；项目卡片直接进项目管理页。
- **数据模型**：`AppSettings` 新增 `dashboardOrder / dashboardHidden` 两个 JSON 字段（损坏字段静默回退空列表）；`AppState` 新增 `dashboardVisibleSections / reorderDashboard / setDashboardSectionVisible / resetDashboardLayout / isDashboardSectionVisible`，全部走「写库 → notifyListeners」单一数据源。
- 版本 3.3.0 → **3.4.0**（versionCode 22）。
- `flutter analyze` 0 issue；`flutter test` 87 项全绿（新增：dashboard_layout 持久化/排序/显隐/恢复/JSON 往返 5 项 + dashboard_overflow 手机竖横/平板横/窄平板 4 尺寸 + 排版弹层 1 项）；release APK 构建成功（通用包 25.8MB）。

### 3.2.0

习惯计时 + 前台保活 + 时间聚合三阶段全交付，schema v6 追加习惯计时列与会话流水表：

- **习惯计时模型同构 TaskItem**：`habits` 表加 `timer_direction / timer_duration_sec / timer_start_at / total_duration_sec` 四列；`Habit` 模型镜像 `elapsedSec / remainingSec / timerProgress / hasTimer / timerRunning` 计算属性；`habit_session_logs` 表存每次计时会话流水（用于周复盘累计时长）。
- **条件化编辑器 UI**：正向累计（`forward`）隐藏时长选择器，`timerDurationSec = null`；反向倒计时（`reverse`）改为 TextField 用户自定义输入 1–1440 分钟，替换旧 FilterChip 预设；两个保存点（CreateDialog / EditDialog）都已修复为条件化写入。
- **前台服务保活**：`ForegroundTimerService.kt` 作为 `specialUse` 前台服务（Android 14+ 合规），唯一通知 id `800001`，每秒刷新为「标题 · MM:SS」；`native_bridge.dart` 新增 `startForegroundTimer / stopForegroundTimer`；AppState 的 6 个计时方法（task+habit × start/pause/reset）全部接入原生调用并 try-catch 静默降级 iOS。
- **反向倒计时到点自动打卡**：`pauseHabitTimer` 在 `copyWith` 清空 `timerStartAt` 之前计算 `remainingSec`，若 `<= 0` 则自动调 `checkHabitForDate` 完成打卡。
- **习惯计时复盘卡片**：HabitScreen 在周选择器下方插入 `_HabitDurationReviewCard`，逐行展示每个启用计时器的习惯「本周时长 / 累计时长」+ 迷你占比进度条；行按本周时长降序；支持历史周回看（随 `_weekOffset` 动态查询）；无计时数据时自动隐藏避免空占位。
- **看板 & 习惯卡片计时器**：Kanban 习惯 Chip 升级为 StatefulWidget + ticker；HabitScreen 卡片新增 `_HabitCardTimer`（ProgressRing + play/pause）；正向累计时 ProgressRing 显示空环，只显示累计秒数。
- **AppState 新增接口**：`startHabitTimer / pauseHabitTimer / resetHabitTimer` + `restoreHabitLogValue` 恢复流水 + `thisWeekHabitDuration` 聚合本周总时长 + `habitDurationMapInRange` per-habit 周时长 breakdown + `totalHabitDurationAll` 累计总时长；同时 `_activeTimerId/Type` 追踪当前活跃计时以驱动前台服务。
- **设置页版本号**：`settings_screen.dart` L494 从 `2.5.0 · 局域网同步 + 轻量优化` 更新为 `3.2.0 · 习惯计时 + 前台保活 + 排期建议`。
- **数据库迁移**：`migrateToV6` 公开入口（供测试验证 v5→v6 升级路径），带 3 个迁移测试：老习惯加载正常 + 默认值正确 + session_logs 可写。
- **Gradle 9.3.1 + AGP 9.0.1 + Kotlin 2.4.0**：构建环境全面升级，SDK `settings.gradle.kts` 补丁（`FAIL_ON_PROJECT_REPOS → PREFER_PROJECT`）已在 README 七、章节注明（flutter upgrade 后需重新打）；Release APK 三个 ABI 全构建成功（arm64 9.6MB / armv7 9.2MB / x86_64 9.8MB）。
- `flutter analyze` 0 issue；`flutter test` 70/70 全绿。

### 2.5.0

本轮交付 P1 全部能力（F9–F14）与 P2 两份设计文档（F15 / F16）：

- **F9 一句话建任务**：`services/quick_add_parser.dart` 纯 Dart 轻量规则解析器（不联网、无依赖），识别「每天 / 明天 / N 点 / 项目 / 优先级 !! / 时长 N分钟」，结果预填编辑器；解析失败降级为普通标题输入；单测覆盖各语法组合与边界。
- **F10 任务自定义重复**：schema v6 新增 `tasks.repeat_rule`；格式支持 `daily` / `mon,wed,fri` / `every:2d` / `every:1w`；`RepeatRule.nextDate` 按规则算下一次日期；零点 rollover、启动补算、恢复备份三条链路全部按新规则执行；迁移 v5→v6 自动回填 `repeat_daily=1` 的老任务为 `"daily"`，可重复执行；任务编辑器 ChoiceChip 五模式 + 每周几 FilterChip + 每 N 天 / 每 N 周预设。
- **F11 快捷推迟**：任务卡片长按菜单新增「推到明天」（`due_at = 明天 23:59`）+ 4 秒撤销快照；原「安排到今天」保留；触觉 `Haptics.soft()`。
- **F12 子任务清单**：零 schema 变更，`notes` 文本内识别 `- [ ]` / `- [x]` 语法，卡片与编辑器内渲染为可勾选清单，勾选写回 notes 文本；卡片元信息行显示「3/5 项完成率」。
- **F13 小组件体系升级**：新增 2×1「今日进度」`ProgressWidgetProvider` + 4×4「全局面板」`PanelWidgetProvider`；RemoteViews 柱图与进度条由 `WidgetRender` 在原生侧画 Bitmap（圆角 + 动态色）；长按配置页 `WidgetConfigActivity` 可选项目 / 习惯筛选、强制深浅色、Material You 动态取色（API 31+，回落 `widget_accent`）；`WidgetRefreshScheduler` 每 15 分钟不精确闹钟兜底刷新。
- **F14 国产 ROM 适配**：`RomCompat.kt` 厂商识别纯函数 + 体检卡片（通知权限 / 电池优化 / 自启动 / 精确闹钟能力），覆盖小米 HyperOS / 华为 HarmonyOS / 荣耀 MagicOS / vivo OriginOS / OPPO ColorOS 五家；倒计时结束提醒优先走 `ExactAlarmScheduler.setExactAndAllowWhileIdle`，未授权自动降级 WorkManager；设置页新增「ROM 体检」区域，生命周期 `resumed` 自动重刷状态；真机回归清单见 `docs/rom-compat-matrix.md`。
- **F15 / F16 P2 设计文档**：目标 / OKR 三层结构（`docs/design-goals-okr.md`）与月 / 年复盘方案对比（`docs/design-monthly-yearly-review.md`），本轮不动码。
- schema v5 → v6；备份 dump/restore、同步 export/apply 三处白名单补 `repeat_rule`；`flutter analyze` 0 issue；`flutter test` 95 项全绿（新增：QuickAddParser 9、RepeatRule 10、Checklist 5、RomCompat 5）；Kotlin 编译通过。

### 2.4.0

本轮交付 8 项 P0 能力（详见 [4.4](#44-习惯培养) / [4.5](#45-每周复盘与历史周) / [4.6](#46-本地提醒workmanager) / [4.7](#47-桌面小组件原生-remoteviews)）：

- **F1 补打卡**：习惯页周切换（左右箭头 + 回到本周），最近 14 天可补打；未来日期拒绝；补打格子带 2px 圆点标记；长按菜单撤销「当前查看日期」的打卡；连击与周统计自动重算。
- **F2 今日习惯分组**：首页今日视图顶部列出今日习惯（未打卡在前，含 `2/8` 进度），点一下即打卡，全部完成显示空态。
- **F3 逾期强化**：`isOverdue` 改为按天判定（重复任务复位不误判），卡片红标 + 截止时间变红，看板列内逾期置顶，今日视图加「逾期 N 条」过滤条。
- **F4 全局搜索**：首页放大镜入口，标题/备注搜索 + 项目、状态、优先级、逾期、今日五维筛选，与首页 FilterBar 状态独立。
- **F5 习惯提醒**：编辑习惯可配多个提醒时间，独立渠道 `gzt_habit_reminders`，通知内「已完成」直接写 `habit_logs` 并刷新小组件。
- **F6 早间摘要**：每日 08:00 推送「今日 N 个任务 · M 个习惯待打卡，逾期 K 条」，点击深链今日视图，设置页可关。
- **F7 历史周复盘**：`review_snapshots` 正式启用，打开复盘页补写上一周快照（幂等），历史页读快照渲染双环 / 柱图 / 总结。
- **F8 习惯小组件**：4×2 `HabitWidgetProvider` + `HabitWidgetService`，行尾圆环直接打卡，未完成在前，30 分钟兜底刷新。
- schema 保持 v5（无新增列）；测试 51 → 58 项；`flutter analyze` 0 issue。

### 2.3.6

- **习惯目标次数上限 99 → 99999**（5 位输入），覆盖「10000 步 / 300 页」这类大目标；`Habit.minTargetCount / maxTargetCount` 为唯一口径，输入、± 微调、`fromMap` 读取、备份导入四处统一收敛。
- 打卡环内长文本（如 `12/99999`）改用 `FittedBox` 等比缩小，不再被 44px 环裁切；习惯页页头改 `Wrap`，窄屏自动换行。
- 同步端口输入限 5 位并 clamp 到 `1~65535`，非法值回落默认端口；新建/编辑弹窗的「目标 + 单位」一行改 Flexible，320dp 小屏不溢出，编辑弹窗单位输入用常驻 controller。
- 新增三条回归（大目标环显示、越界目标值收敛、窄屏新建弹窗不溢出），响应式用例 24 项。

### 2.3.5

- **习惯页重做**：卡片改为「左侧主题色条 + 标题描述 + 元信息胶囊 + 44px 打卡环 + 7 格周条」，打卡环内显示当日「已完成/目标」；点卡片或点环都能打卡，长按出跟随位置的菜单（编辑 / 撤销今日打卡）；页头增加「今日 x/y」「本周 a/b 次」；平板双列固定 `mainAxisExtent: 148`。
- **一键总结数据驱动**：改用 `WeekDigest` 即时计算，无「生成中」等待；含一句话结论、周环比、状态最好的一天、2×2 指标格、亮点/待清理/留意洞察与随数据变化的「下周建议」，复制/快照/导出同口径。
- 习惯目标次数由纯 ± 改为「± + 可键入 1~99」。
- 往日未完成任务以灰卡「补做」形式回流今日视图（完成即恢复普通样式）。
- 复盘趋势柱图改为按**当日完成率**（完成数 / 当日在办数）绘制；习惯完成率改为次数口径。
- 修复横屏圆环溢出、按钮对齐、任务卡片文字纵向居中与溢出截断。
- 撤销删除提示改为统一定时自动消失；长按菜单跟随手指位置并新增删除项。
- 新增 `test/responsive_overflow_test.dart`，覆盖 6 种手机/平板尺寸与习惯页 4 种尺寸，共 21 项无溢出回归。

### 2.2.1

- 更换应用图标：新版「三柱条形图」深蓝 logo（`logo.jpg`），从 1280×1280 源图重新生成 48–192px 五档密度 PNG。
- 方形图标采用满铺底色 + 圆角裁切，避免源图浅灰背景在桌面上露出灰边；圆形图标按圆形裁切、圆外透明。
- 仍不启用 adaptive icon：`mipmap-anydpi-v26` 不再声明 XML，桌面直接使用各密度位图。
- 小组件预览图与静态快捷方式图标引用 `@mipmap/ic_launcher`，自动跟随新图标。

### 2.2.0

**交互与今日视图重设计**：
- 默认首页改为「今日任务」视图，今日新建 + 今日截止 + 今日完成 + 每日重复任务；往日未完成的任务以灰卡「补做」形式留在今日视图，随时可以补回来
- 「今日」与「项目」两个过滤条件**独立叠加**（AND 逻辑），可同时选中；顶部标题动态显示「项目 A · 今日」
- FilterBar 与 SideRail 里「今日」chip / 项目 chip 改为 toggle 行为，已选中的再点取消
- 长按任务卡片弹出菜单：「安排到今天」（设截止日为今日 23:59）/「取消今日安排」/「编辑任务」
- 每日重复任务零点 rollover 后自动把截止日设为今天，自然落入今日视图的今日截止组

**性能与丝滑度**：
- moveTask 改为**乐观更新**：先内存改完立即 notifyListeners 响应拖拽，再异步落库；DB 失败回滚快照
- 看板 AnimatedSwitcher 改为只包「空列 ↔ 有任务」；ListView key 固定只与列绑定，任务进出列不重建整个 ListView、不丢滚动位置
- _AnimatedCard 新增按列去重的静态 `_seen` 集合，列表滚动回收后回来不再重播入场动画
- 全局 ScrollBehavior：BouncingScrollPhysics + 去掉安卓边缘辉光，底部导航切换加触觉反馈
- Kotlin 高刷声明升级：用 `preferredDisplayModeId` 强切同分辨率最高刷新模式，`onResume` 重新声明防止 ROM 重置
- 动画时长统一收紧到 ≤200ms（transition 180ms / enter 200ms / spring 200ms）

**空状态与引导**：
- 三列空状态按状态给不同引导文案，done 列空时改为「今天还没有完成任何事」而非之前的「完成的任务会出现在这里」
- 手机端「管理项目」按钮固定在 FilterBar 右侧，不随项目数量滚出屏幕

### 2.1.0

- 新增两个原生桌面小组件：2×2 今日概览、4×2 待办清单（行内可直接勾选完成）
- 新增长按图标的静态快捷方式：新建任务 / 习惯打卡 / 每周复盘
- 提醒通知新增「完成」「10 分钟后」操作按钮
- 新增删除撤销：任务与习惯删除后 4 秒内可一键恢复（软删除墓碑复位）
- 新增反向倒计时结束的本地通知，暂停 / 重置 / 完成 / 删除时自动取消
- 新增 `task_completions` 完成流水表（schema v5），补齐每日重复任务的历史统计，并纳入加密备份导出/恢复（旧备份自动回填）
- 「每天重复」改为与「限时任务」一致的可选开关样式
- App 回到前台时重新对齐数据库，避免小组件或通知改库后界面显示陈旧数据

### 2.0.2

- 修复应用图标始终显示旧「对勾」而非新 logo：根因是 `mipmap-anydpi-v26/ic_launcher.xml`（adaptive icon）的 vector 前景覆盖了位图。移除 adaptive icon 声明，改用各密度 PNG（方形 + 圆形），并从 2048×2048 源图重新生成。
- 修正手机端三状态 Tab 排版（第二次）：上一版 `isScrollable: true` 导致三 Tab 左对齐聚堆、右侧留白、末位徽章溢出。改回 `isScrollable: false` 均分填满整行，保留下划线对齐修正。

### 2.0.1

- 修复手机端三状态 Tab（待开始 / 进行中 / 已完成）排版：
  - 下划线由对齐 label 改为对齐整个 Tab（icon + 文字 + 徽章）
  - 补齐左右内边距，Tab 内容不再贴边
  - `indicatorPadding` / `labelPadding` 按纵屏、横屏分别调整
- 保持既有能力与 schema 不变，属于 UI 热修复

### 2.0.0

- 手机端改为底部三 Tab：任务 / 习惯 / 复盘；平板保持三栏布局
- 新增习惯培养模块（正向 / 反向、频次、目标值、打卡、连击）
- 新增每周复盘看板（自绘趋势柱图、双环形指标、一键总结）
- 新增限时任务与正反向计时
- 卡片右下角状态推进胶囊，替代手机端横向滑动换列
- 建立统一触觉与动效体系，接入高刷新率适配
- 更新应用图标
- 修复：习惯打卡累加时 `value` 为 null 导致的空指针
- 修复：同步断线被误报为 PIN 不正确
- 优化：同步合并由逐条查询改为事务内批量预载

### 1.1.0

- 新增同一 Wi-Fi 内手机 / 平板点对点加密同步

### 1.0.0

- 首发：项目与任务管理、三栏看板拖拽、WorkManager 提醒、应用锁、加密备份
