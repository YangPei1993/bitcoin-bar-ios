# Bitcoin Bar for iOS — App Store 提审与上架指南

本项目已通过编译宏 `APPSTORE_READONLY` 完成 **App Store 合规只读版** 改造，并在工程内保留两套独立 Scheme：
- **`BitcoinBarIOS`（默认 / 上架版）**：启用 `APPSTORE_READONLY`，仅包含实时行情、专业 K 线与指标、5 档盘口深度（点价复制）、资金费率、灵动岛实时盯盘、价格/异动预警、多所只读资产组合统计、历史复盘与 AI 富文本解读，**彻底隐藏一切下单/平仓/改单/撤单交易入口**。
- **`BitcoinBarIOS-Pro`（本地/Ad-Hoc 自用版）**：未启用 `APPSTORE_READONLY`，保留完整 OKX V5 交易引擎。

---

## 一、提交前一次性准备（约 5 分钟）

### 1. 开启 GitHub Pages（托管免费 HTTPS 隐私政策页）
1. 打开仓库设置：`https://github.com/YangPei1993/bitcoin-bar-ios/settings/pages`
2. `Source` 选择 **Deploy from a branch** → Branch 选 **`main`**，Folder 选 **`/docs`**，点击 **Save**。
3. 约 1 分钟后即可访问隐私政策 URL（已写入 App 设置页）：
   `https://yangpei1993.github.io/bitcoin-bar-ios/privacy-policy.html`

### 2. 在 Apple Developer Portal 注册付费开发者与 Bundle ID
开通 Apple Developer Program（\$99/年）后，在 Xcode 中登录该付费 Apple ID，将 `BitcoinBarIOS` 和 `BitcoinBarLiveActivity` 两个 Target 的 **Team** 选为你的付费账号（勾选 `Automatically manage signing` 即可自动创建 App ID 与 Provisioning Profile）。
- 主 App Bundle ID：`com.paul.bitcoin-bar-ios`（如冲突可改为你专属域名前缀，并同步修改 `project.yml`）
- 灵动岛扩展 Bundle ID：`com.paul.bitcoin-bar-ios.live-activity`

---

## 二、App Store Connect 表单可直接复制的文案

### 基础信息
- **App Name**：`Bitcoin Bar - 行情与灵动岛`（英文区：`Bitcoin Bar - Live Ticker`）
- **Subtitle**：`实时K线、灵动岛盯盘与价格预警`（英文区：`Crypto Charts & Dynamic Island`）
- **Primary Category**：`Finance`（金融）或 `Utilities`（工具）
- **Age Rating（年龄分级）**：`4+`（无赌博/暴力/用户生成内容）
- **Privacy Policy URL**：`https://yangpei1993.github.io/bitcoin-bar-ios/privacy-policy.html`
- **Support URL**：`https://github.com/YangPei1993/bitcoin-bar-ios/issues`
- **App Privacy（隐私营养标签）**：选择 **No, we do not collect data from this app（不收集任何数据）**（与 `PrivacyInfo.xcprivacy` 完全一致）
- **可售地区建议（Pricing and Availability）**：
  - 公开上架建议先排除中国大陆（仅勾选香港/美区/全球其他地区），可显著提升加密行情工具类首次过审率；
  - 若仅自用或分享给小圈子，过审后可在 Apple Developer 表单申请 **Unlisted App Distribution（不公开链接分发）**。

### 英文描述（推荐用于美区/全球）
```text
Bitcoin Bar is a fast, privacy-first cryptocurrency market ticker, professional K-line charting tool, Dynamic Island Live Activity monitor, and read-only portfolio tracker for iPhone.

Key Features:
• Real-Time Quotes & UTC+0 24h Change: Live WebSocket streaming with search across major spot and perpetual markets.
• Dynamic Island & Lock Screen Live Activity: Keep your pinned coin price and optional portfolio summary visible at a glance without unlocking your phone.
• Professional K-Line Charts: Candlestick & line modes, MA7/25, EMA7/25, BOLL(20,2), pixel-aligned VOL/MACD/RSI sub-charts, pinch-to-zoom, history panning, crosshair inspection, 5-level order book depth, and funding rate countdown.
• Price & Volatility Alerts: Set custom price targets and short-window volatility notifications with local iOS alerts or custom webhooks.
• Read-Only Portfolio Tracking (Optional): Connect read-only API keys stored exclusively in your on-device iOS Keychain to view balances, positions, and liquidation distance warnings.
• AI Market Commentary (BYOK): Optional bring-your-own-key AI technical summary rendered in rich Markdown.

Notice: Bitcoin Bar is strictly a market information and read-only portfolio tracking utility. It does NOT execute, facilitate, or custody cryptocurrency trades and does not provide investment advice.
```

### 给苹果审核员的备注（App Review Notes — 强烈建议完整粘贴）
```text
Hello Apple Review Team,

Thank you for reviewing Bitcoin Bar. Please note the following details to help expedite testing:

1. No Login Required: All core features — live real-time cryptocurrency market prices, full market search, interactive K-line charts (MA/EMA/BOLL/VOL/MACD/RSI), 5-level order book depth, funding rate monitor, Dynamic Island Live Activity, and local price/volatility alerts — work immediately out of the box without any account or API key.

2. Strictly Read-Only (Compliant with Guideline 3.1.5):
   - This App Store edition is strictly a market chart, Live Activity ticker, alert, and read-only portfolio viewer.
   - It does NOT execute, transmit, broker, or facilitate any cryptocurrency purchases, sales, swaps, or transfers, and does NOT custody user funds.
   - The optional "Exchange Accounts" feature in Settings only accepts user-supplied read-only API keys (explicitly instructing users not to enable trading or withdrawal permissions) solely to display portfolio balances and risk metrics locally.

3. Privacy & Serverless Architecture:
   - Zero backend servers, zero user tracking, and zero data collection. All optional credentials (read-only API keys, optional BYOK AI key, optional notification webhooks) are stored solely in the on-device iOS Keychain.

4. How to Test Dynamic Island Live Activity:
   - Open any asset in the Market tab and tap the Live Activity pin icon in the top-right toolbar (or go to Settings -> Live Activity -> toggle ON), then swipe to the Home Screen or Lock Screen to observe real-time price updates.
```

---

## 三、Xcode Archive 打包与上传步骤

1. 在 Xcode 打开 `BitcoinBarIOS.xcodeproj`；
2. 顶部 Scheme 确认选中 **`BitcoinBarIOS`**（不要选 `BitcoinBarIOS-Pro`），目标设备选 **`Any iOS Device (arm64)`**；
3. 在 Signing & Capabilities 中选择你的付费 Apple Developer Team；
4. 点击菜单 **`Product → Archive`**；
5. Archive 完成后，在 Organizer 中点击 **`Distribute App → App Store Connect → Upload`**；
6. 等待约 10 分钟构建处理完成后，在 App Store Connect 选中该构建，上传 6.9 寸 iPhone 截图（直接用 iPhone 17 Pro Max 实机截 3~5 张：行情页、K 线页、灵动岛锁屏、预警页）即可点击 **Submit for Review**！
