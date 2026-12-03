# Coupon!Go V3.7 视觉规范速查说明（Design System Cheatsheet）

更新日期：2026-12-03  
基线源码：[theme.dart](../apps/mobile/lib/theme.dart) · [widgets.dart](../apps/mobile/lib/widgets/widgets.dart) · [UI_SPEC_20261116.md](UI_SPEC_20261116.md)

本速查手册汇总 Coupon!Go 全站 17 个核心界面文件在 **V3.7 暖调精致商业视觉（Warm Editorial Retail）** 升级中的统一设计约定，覆盖色彩令牌、渐变顶栏、卡片圆角与阴影、按钮与筛选胶囊、等宽数字排版及组件测试红线，供后续新页面开发与视觉走查直接复用。

---

## 1. 适用范围与布局栅格

| 维度 | V3.7 统一约定 | 对应源码参考 |
| :--- | :--- | :--- |
| **列表与内容主容器最大宽度** | `880px`（`CgTheme.listMaxWidth`），宽屏居中对齐 | [theme.dart](../apps/mobile/lib/theme.dart) |
| **表单与对话窄容器最大宽度** | `720px`（`CgTheme.formMaxWidth`）；支付结果轮询容器 `560px`；比价弹窗 `920px` | [packages.dart](../apps/mobile/lib/screens/packages.dart) |
| **标准页面内边距与间距阶梯** | 页面边距 `16px`（紧凑列表 `12px–14px`）；间距阶梯 `4 / 8 / 12 / 16 / 20 / 24 px` | [theme.dart](../apps/mobile/lib/theme.dart) |
| **响应式多列断点** | 套餐列表宽屏 `>= 760px` 切 2 列；砍价网格可用宽度 `>= 640px` 切 3 列（窄屏 2 列） | [packages.dart](../apps/mobile/lib/screens/packages.dart)、[bargain.dart](../apps/mobile/lib/screens/bargain.dart) |

---

## 2. 色彩令牌体系（Color Tokens）

### 2.1 `CgColors` 核心品牌与文本色

| 令牌名 | Hex 色值 | 语义用途 | 对比度与使用要求 |
| :--- | :--- | :--- | :--- |
| `CgColors.primary` | `#CE2E39` | 顾客端品牌主色、核心价格数字、主推高亮描边 | 白底对比度达标，禁止大面积平铺纯红刺眼背景 |
| `CgColors.primaryDark` | `#9C3B41` | 深红辅助色、次级品牌态 | 用于渐变过渡或深色强调 |
| `CgColors.orange` | `#FF6C22` | 限时砍价、秒杀进度条、`去砍價` / `分享給好友` 主按钮 | 专用于高紧迫感营销动作 |
| `CgColors.amber` / `vendorGold` | `#FFB025` | 商户端品牌暖金、星级评分图标、精选角标 | 商户端顶栏配深墨字 `#30200A`（`CgColors.vendorInk`） |
| `CgColors.pageBg` | `#F5F5F6` | 顾客端与管理端默认 `Scaffold` 页面浅灰暖底 | 配合纯白 `#FFFFFF` 卡片形成清晰层次 |
| `CgColors.vendorPage` | `#FAF7F1` | 商户端专属米白纸感页面背景 | 搭配商户端卡片描边 `#E9E1D5`（`CgColors.vendorBorder`） |
| `CgColors.textPrimary` | `#1A1A1A` | 一级标题、店名、套餐名、表格主字段 | 避免使用纯黑 `#000000` |
| `CgColors.textSecondary` | `#737373` | 商圈副标题、原价划线、时间戳、辅助说明 | 正文最小字号不小于 `11px` |

### 2.2 V3.7 卡片表面、精细描边与状态胶囊扩展色

| 场景类别 | 背景色 / 渐变 | 描边 / 文本色 | 典型应用组件 |
| :--- | :--- | :--- | :--- |
| **V3.7 标准暖白卡片描边** | `#FFFFFF`（选中对比态 `#FFFAF9`） | 描边 `#EDE2DF`（`1px`） | 门店发现卡、套餐卡、订单卡、砍价卡、规则卡 |
| **价格与底价高亮内嵌框** | 套餐：`#FFF4F2 -> #FFFCF8`<br>砍价：`#FFF4F0 -> #FFFCF8` | 套餐描边 `#F2D6D1`<br>砍价描边 `#F3D5C8` | 套餐详情主价区、砍价发起页底价框、砍价实时进度框 |
| **斑马纹对比行 / 浅灰标签底** | `#FAF6F5` | 分隔线 `#F1E8E6`（`0.8px`） | 套餐并排比价 PK 表、详情只读特征签 |
| **暗底鎏金徽章（图上叠字）** | `Colors.black`（`alpha: 0.62`） | 文字 `#FFE082`，描边 `#66FFD54F` | 套餐缩略图 `2人餐` 角标、砍价大图 `剩餘庫存` 胶囊、顶栏金标 |
| **正向履约签（免预约 / 随时退 / 成团）** | `#E6F5EC` 或 `#E5F4E9` | 文字 `#176836`，描边 `#C2E5CF` | `免預約即用`、`隨時可退`、成团勾选徽章 |
| **省幅与减免金额胶囊** | `#FFECEA` 或 `#FFF0EE` | 文字 `#CE2E39`（`CgColors.primary`） | `省 28%`、助力记录 `−HK$15.00`、折合人均胶囊 |
| **待确认 / 审核中提醒签** | `#FFF4E0` 或 `#FFF8E6` | 文字 `#8A5300` / `#704900` | 待支付订单、提现审核待处理、可退规则提示框 |
| **不可退 / 风险警示框** | `#FDECEA` | 描边 `#F5C6C2`，文字 `#1A1A1A` | 不可退套餐下单前醒目提示框 |

### 2.3 金额语义色（`UI_SPEC §0`，对比度不低于 4.5:1）

- **浅色底文字**：可提现/入账 `CgColors.moneyPositive`（`#157347`） · 待结算/冻结 `CgColors.moneyPending`（`#7A5200`） · 已失效/冲正 `CgColors.moneyVoid`（`#5F6B7A`）。
- **深色看板文字**：可提现 `CgColors.moneyPositiveDark`（`#4ADE80`） · 待结算 `CgColors.moneyPendingDark`（`#FBBF24`） · 已失效 `CgColors.moneyVoidDark`（`#9CA3AF`）。

---

## 3. 渐变顶栏规范（Gradient AppBar & Hero Header）

全站顶栏统一去除默认阴影（`elevation: 0`），通过 `AppBar.flexibleSpace` 注入斜向线性渐变（`Alignment.topLeft -> Alignment.bottomRight`），标题统一使用 `FontWeight.w800`：

1. **顾客核心交易与卡包线**（发现、附近、卡包、印花卡、积分商城、套餐、订单、个人中心）：
   - 渐变色：`[Color(0xFFD93440), Color(0xFFB3222D)]`（胭脂红至深酒红）。
   - 图标点缀：标题左侧可选配 `18px–19px` 鎏金色图标（`Color(0xFFFFE082)`），间距 `6px`。
   - 内嵌 `TabBar` 约定：`indicatorColor: Color(0xFFFFE082)`、`indicatorWeight: 3`、`labelColor: Colors.white`（`w800`）、`unselectedLabelColor: Colors.white70`（`w500`）。
2. **限时砍价与裂变活动线**（[bargain.dart](../apps/mobile/lib/screens/bargain.dart)）：
   - 渐变色：`[Color(0xFFD93440), Color(0xFFE85A24)]`（胭脂红至暖阳橙），强化限时折价氛围。
3. **商户经营工作台与清分提现线**（[vendor.dart](../apps/mobile/lib/screens/vendor.dart)、[merchant_dashboard.dart](../apps/mobile/lib/screens/merchant_dashboard.dart)、[merchant_payout.dart](../apps/mobile/lib/screens/merchant_payout.dart)）：
   - 顶栏与看板头部采用暖金（`#FFB025`）或黑金深棕经营头部（`#26221C -> #3B3123`），与顾客端消费场景形成清晰角色区分，避免店员误操作。
4. **平台管理后台线**（[admin_v2.dart](../apps/mobile/lib/screens/admin_v2.dart)、[withdrawal_review.dart](../apps/mobile/lib/screens/withdrawal_review.dart)）：
   - 采用深石板墨蓝渐变 `[Color(0xFF1E293B), Color(0xFF0F172A)]`，突出高密度审核表格与财务汇总数字可读性。

---

## 4. 卡片圆角、边框与微阴影约定

V3.7 摒弃厚重灰黑投影，统一采用 **“零 Material Elevation + 1px 暖色细描边 + 极轻定向环境阴影”** 组合：

| 层级 | 圆角半径 | 边框与阴影参数 | 代表组件 |
| :--- | :--- | :--- | :--- |
| **L1 英雄轮播与底部抽屉** | `20px`（顶抽屉 `top: 24px`） | 无外框或 `1px #EDE2DF`；轮播当前页指示器采用 `18x7px` 动态胶囊 | 套餐详情轮播图、砍价主图、并排比价 PK 抽屉、成团横幅 |
| **L2 标准业务卡片** | `18px`（紧凑列表项 `16px`） | `elevation: 0`，`color: Colors.white`，`BorderSide(color: Color(0xFFEDE2DF), width: 1)`（选中对比态 `1.6px CgColors.primary`） | [shop_discovery_card.dart](../apps/mobile/lib/widgets/shop_discovery_card.dart)、套餐卡、砍价卡、订单卡、账单明细卡 |
| **L3 卡片内嵌子容器 / 缩略图** | `12px–14px` | 缩略图 `12px–13px` `ClipRRect`；内嵌高亮框配 `1px` 同色系浅描边 | 套餐 `88x84` 头图、价格高亮条、好友助力邀请条 |
| **L4 搜索框与悬浮底栏** | 搜索框 `24px`；悬浮底栏贴底 `SafeArea` | 搜索框：`BoxShadow(color: Color(0x0A1A1A1A), blurRadius: 8, offset: Offset(0, 2))`<br>吸底栏：顶边 `1px #EDE2DF` + `BoxShadow(color: Color(0x14000000), blurRadius: 12, offset: Offset(0, -4))` | 套餐搜索栏、并排比价悬浮 PK 栏、详情页立即抢购底栏 |
| **L5 打孔票根卡片** | 外框 `18px` + 左右半圆凹槽 | 票根上下分栏以虚线分割，直观传达可核销卡券属性 | [customer.dart](../apps/mobile/lib/screens/customer.dart)（`CouponDetailScreen`、Q Wallet 票夹） |

---

## 5. 按钮、筛选胶囊与数字排版约定

### 5.1 按钮组件（Buttons）

- **主行动按钮（Primary CTA）**：统一使用 `StadiumBorder()` 全胶囊圆角、`elevation: 0`、字重 `FontWeight.w800`。
  - 页面底部通栏主按钮：高度 `48px–52px`，字号 `15px–15.5px`（常规购买用 `CgColors.primary` 白字；砍价发起/分享用 `CgColors.orange` 白字）。
  - 网格卡片内紧凑按钮：高度 `40px`，`padding: EdgeInsets.zero`，字号 `13.5px`。
- **次级线框按钮（Secondary Outlined CTA）**：`OutlinedButton` + `StadiumBorder()`，高度 `40px–48px`，用于 `申請退款`、`取消訂單`、`現在購買（以現價結算）`、`繼續逛`。
- **卡片右上角轻交互切换签**：如套餐卡 `+ 比價` / `✓ 已選`，使用 `AnimatedContainer`（`160ms`）在浅粉描边态（`#FFF4F2`）与胭脂红渐变实心态之间平滑过渡。

### 5.2 筛选胶囊条（Filter & Scene Pills）

- **单选规格组（`ChoiceChip`）**：`showCheckmark: false`，`StadiumBorder`，未选中白底 `#EDE2DF` 描边配 `#1A1A1A` `w500` 文字；选中态 `CgColors.primary` 实心红底配纯白 `w700` 文字。
- **多选场景开关（Scene Pill）**：未选中白底 `#EDE2DF` 描边；激活态浅红底 `#FFECEA` + `CgColors.primary` 描边与 `w700` 红字（例如 `免預約`、`人均 $150 內`、`隨時退`）。

### 5.3 数字与金额排版铁律

- 凡涉及港币金额（`formatHkd` -> `HK$1,234.50`）、倒计时（`formatCountdown`）、核销码、印花进度、KPI 统计与清分账单列，**必须**声明 `fontFeatures: [FontFeature.tabularFigures()]`（或复用 `tabularFigures` 常量），保证纵向对齐且倒计时刷新不抖动。
- 客户端严禁自行拼算应付/可退金额，所有金额与状态标签一律取自服务端响应字段。

---

## 6. 全站升级回归校验红线

在调整任何 V3.7 组件样式时，必须确保以下业务与测试契约零回退（可通过 [local_dev.sh](../scripts/local_dev.sh) 执行 `./scripts/local_dev.sh test` 验证）：

1. **公开分享只读隔离**：`PackageDetailScreen.publicTrial` 与公开优惠券路由在只读分享态下仅展示适用分店、使用规则与 `此連結只供查看套餐`（`This link is for viewing package details`），绝不渲染购买按钮。
2. **模拟体验版免扣款披露**：在 `PUBLIC_TRIAL=true` 交互沙盒构建下，砍价发起、套餐下单与退款卡片必须保留 `不會扣款`、`過期不會自動退款`、`退款只更新訂單記錄，不會退回款項。` 等明确披露文案。
3. **关键交互选择器稳定**：`OrdersScreen` 保持四栏 `DefaultTabController`，比价抽屉保持 `開始比價 PK` / `套餐並排比價 PK` / `最低人均` 标签，砍价页保持 `立即發起砍價` / `分享給好友` / `幫 TA 砍一刀` 按钮文本不变。
