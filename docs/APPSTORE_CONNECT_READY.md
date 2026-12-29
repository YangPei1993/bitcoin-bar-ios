# Bitcoin Bar for iOS — App Store Connect 逐字段提审材料包（开箱即填）

> **所有材料已核验就绪**：
> - **隐私政策 HTTPS 网址（已上线 HTTP 200）**：`https://yangpei1993.github.io/bitcoin-bar-ios/privacy-policy.html`
> - **技术支持网址**：`https://github.com/YangPei1993/bitcoin-bar-ios/issues`
> - **营销网址（可选）**：`https://github.com/YangPei1993/bitcoin-bar-ios`
> - **6.9 寸合规商店截图（`1320 × 2868`，已去 Alpha 透明通道，直接拖入 App Store Connect）**：位于 `docs/appstore-screenshots/`
>   1. `01-market-live.png` — 实时行情自选列表（UTC+0 涨跌幅 + 灵动岛一键上岛）
>   2. `02-kline-orderbook.png` — 专业 K 线与指标副图（MA/EMA/BOLL + VOL/MACD/RSI + 资金费率与 5 档盘口）
>   3. `03-portfolio-readonly.png` — 多所只读资产组合接入（强调只读权限、钥匙串加密、零中转）
>   4. `04-risk-alerts.png` — 主动风控与价格/强平/异动预警中心
>   5. `05-settings-privacy.png` — 灵动岛配置、数据源状态与隐私合规

---

## 一、新建 App 基础信息（App Information）

| 字段 | 填写值 |
| :--- | :--- |
| **Platform（平台）** | iOS |
| **Bundle ID** | `com.paul.bitcoin-bar-ios`（灵动岛扩展自动关联 `com.paul.bitcoin-bar-ios.live-activity`） |
| **SKU** | `bitcoin-bar-ios-001` |
| **Primary Language（主要语言）** | `English (U.S.)` 或 `简体中文`（建议同时添加中英双语本地化，下文均已备好） |
| **Primary Category（主分类）** | `Finance`（财务） |
| **Secondary Category（次分类）** | `Utilities`（工具） |
| **Content Rights（第三方内容版权）** | 选择 **No, it does not contain, show, or access third-party content**（或按实声明仅展示公开市场行情数据） |
| **Age Rating（年龄分级问卷）** | 全部选项选 **None（无）** → 自动评级 **`4+`** |
| **Pricing（价格）** | **`$0.00 / 免费（Free）`** |
| **Availability（销售范围）** | **强烈建议先取消勾选「中国大陆（China mainland）」**，保留香港、美国、新加坡、日本等其他地区（免中国 ICP App 备案，避开大陆区加密限制）。若仅限自用，过审后可在苹果官网申请 **Unlisted App（不公开链接分发）**。 |

---

## 二、中文商店页文案（简体中文）

- **App 名称（≤30 字符）**：`Bitcoin Bar - 行情与灵动岛`
- **副标题（≤30 字符）**：`实时K线、灵动岛盯盘与价格预警`
- **宣传文本（≤170 字符）**：
  ```text
  原生 iPhone 加密行情与灵动岛实时盯盘工具：秒级 UTC+0 实时报价、专业 K 线指标、锁屏灵动岛常驻看板、价格异动预警与本机加密只读资产监控。
  ```
- **关键词（≤100 字符，英文逗号分隔）**：
  ```text
  比特币,行情,K线,灵动岛,加密货币,价格预警,盘口,资金费率,资产统计,BTC,ETH,SOL,Ticker,Chart
  ```
- **描述（Description）**：
  ```text
  Bitcoin Bar 是一款专为 iPhone 打造的轻量、隐私优先的加密货币实时行情图表、灵动岛盯盘、价格异动预警与只读资产追踪工具。

  核心功能：
  • 实时行情流与 UTC+0 涨跌幅：支持主流现货与永续合约实时报价、全市场搜索与自定义自选分组。
  • 灵动岛与锁屏实时盯盘：基于 iOS ActivityKit，无需解锁手机即可在灵动岛和锁屏界面实时查看自选币价与可选资产总览。
  • 专业 K 线与技术指标：支持蜡烛图/分时切换，内置 MA7/25、EMA7/25、BOLL(20,2) 与像素对齐的 VOL/MACD/RSI 副图，支持双指捏合缩放、拖拽回看历史、十字光标查价、资金费率倒计时与 5 档盘口深度。
  • 价格预警与主动风控提醒：支持涨破/跌破目标价提醒、短时剧烈异动监控、合约强平距离预警与账户净值回撤提醒，支持 iOS 本地通知及自定义 Webhook 通道。
  • 只读资产组合追踪（可选）：支持绑定仅含「只读（Read-Only）」权限的交易所 API Key，所有凭据仅加密存储在您本机 iOS 钥匙串中，零中转服务器。
  • AI 技术面深度解读（可选 BYOK）：支持配置您自己的模型 API Key，将实时 K 线指标生成清晰的富文本 Markdown 解读报告。

  免责声明：本应用仅提供公开市场行情展示、图表分析、预警通知与个人只读资产统计，不提供任何加密货币买卖、撮合、转账或资金托管服务，亦不构成任何投资建议。
  ```
- **此版本的新增内容（What's New in 1.0.0）**：
  ```text
  Bitcoin Bar for iOS 1.0.0 正式上线：支持实时行情与 UTC+0 涨跌幅、灵动岛锁屏盯盘、专业多指标 K 线与 5 档盘口、价格异动预警、只读资产组合追踪及富文本 AI 技术面解读。
  ```
- **版权（Copyright）**：`© 2026 YangPei1993`

---

## 三、英文商店页文案（English - U.S.）

- **App Name（≤30 chars）**：`Bitcoin Bar - Live Ticker`
- **Subtitle（≤30 chars）**：`Crypto Charts & Dynamic Island`
- **Promotional Text（≤170 chars）**：
  ```text
  Native iPhone crypto market ticker with Dynamic Island Live Activity, pro K-line indicators, price & volatility alerts, and on-device read-only portfolio tracking.
  ```
- **Keywords（≤100 chars）**：
  ```text
  bitcoin,crypto,ticker,kline,chart,dynamic island,live activity,price alert,portfolio,btc,eth,sol
  ```
- **Description**：
  ```text
  Bitcoin Bar is a fast, privacy-first cryptocurrency market ticker, professional K-line charting tool, Dynamic Island Live Activity monitor, and read-only portfolio tracker built natively for iPhone.

  Key Features:
  • Real-Time Quotes & UTC+0 24h Change: Live WebSocket market streaming with full market search and customizable watchlists across spot and perpetual pairs.
  • Dynamic Island & Lock Screen Live Activity: Keep your pinned cryptocurrency prices and optional portfolio summary visible right in the Dynamic Island and Lock Screen without unlocking your phone.
  • Professional K-Line Charts & Indicators: Candlestick and line charts with MA7/25, EMA7/25, BOLL(20,2), and pixel-aligned VOL, MACD, and RSI sub-charts. Supports pinch-to-zoom, historical panning, crosshair inspection, funding rate countdown, and 5-level order book depth.
  • Price & Risk Alerts: Create custom target price alerts, short-window volatility alerts, and optional liquidation distance warnings delivered via native iOS notifications or your own webhooks.
  • Read-Only Portfolio Viewer (Optional): Optionally link Read-Only API keys stored exclusively inside your on-device iOS Keychain to track balances and positions with zero intermediary servers.
  • AI Technical Commentary (Optional BYOK): Connect your own AI API key to generate structured rich-Markdown technical summaries from live candle data.

  Disclaimer: Bitcoin Bar is strictly a market information, charting, alerting, and read-only portfolio tracking utility. It does NOT execute, broker, transmit, or custody cryptocurrency trades and does not provide financial or investment advice.
  ```
- **What's New（1.0.0）**：
  ```text
  Initial release of Bitcoin Bar for iOS featuring real-time crypto quotes, Dynamic Island Live Activity, pro K-line charts with MA/EMA/BOLL/VOL/MACD/RSI, price alerts, read-only portfolio tracking, and optional BYOK AI market summaries.
  ```

---

## 四、App Privacy（隐私营养标签填写指南）

1. **Privacy Policy URL**：`https://yangpei1993.github.io/bitcoin-bar-ios/privacy-policy.html`
2. **Do you or your third-party partners collect data from this app?**：
   - 选择 **`No, we do not collect data from this app`（否，我们不从此 App 收集数据）**。
   - 与包内 `PrivacyInfo.xcprivacy` 声明 100% 一致（无追踪、无第三方统计 SDK、无开发者后端服务器）。

---

## 五、App Review Information（审核心得与备注，直接粘贴）

- **Sign-In Required（是否需要登录）**：**取消勾选（不需要提供测试账号）**
- **Contact Information**：填写你的姓名、手机号码与邮箱（便于审核员紧急沟通）
- **Notes（英文审核备注，直接全文粘贴）**：
  ```text
  Hello Apple Review Team,

  Thank you for reviewing Bitcoin Bar. Please note the following details to help expedite testing:

  1. No Account or Login Required:
     All core features — real-time cryptocurrency market prices, market search, interactive K-line charts (MA/EMA/BOLL/VOL/MACD/RSI), 5-level order book depth, funding rate monitor, Dynamic Island Live Activity, and local price/volatility alerts — work immediately out of the box with zero sign-in or API keys.

  2. Strictly Read-Only Market & Portfolio Utility (Guideline 3.1.5 Compliant):
     - Bitcoin Bar is strictly a market data chart, Live Activity ticker, alert, and read-only portfolio viewer.
     - It does NOT execute, transmit, broker, or facilitate any cryptocurrency purchases, sales, swaps, or transfers, and does NOT custody user funds.
     - The optional "Exchange Accounts" feature in Settings only accepts user-supplied Read-Only API keys (explicitly instructing users not to enable trading or withdrawal permissions) solely to display balances and risk metrics locally on-device.

  3. Serverless & Privacy-First:
     - Zero backend servers, zero tracking, and zero personal data collection. Any optional user-provided keys (read-only API keys, optional BYOK AI key, optional webhooks) are stored solely in the on-device iOS Keychain.

  4. How to Test Dynamic Island Live Activity:
     - Open the Market tab and tap the "上岛" (Start Live Activity) button on the top banner, or open any coin detail page and tap the Live Activity pin icon in the top-right toolbar, then return to the Home Screen or Lock Screen to observe real-time price updates.
  ```

---

## 六、合规加密声明（Export Compliance）
- `App/Info.plist` 已配置 `ITSAppUsesNonExemptEncryption = false`（仅使用标准 HTTPS/TLS），上传构建后无需每次手动回答出口合规问卷。

---

## 七、过审后如需改为“不公开链接分发（Unlisted App）”
如果只想自己和指定朋友通过专属链接下载（不在 App Store 搜索结果中公开露出）：
1. 首次审核通过后，访问苹果官方申请表：`https://developer.apple.com/contact/request/unlisted-app/`
2. 选择你的 `Bitcoin Bar` App ID，理由填写：`Private personal utility for self-use and a small closed group of invited users.`
3. 通常 1~3 个工作日获批，获批后你即可拿到专属安装链接，永久有效、永不掉签！
