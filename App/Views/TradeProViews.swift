import SwiftUI

// MARK: - 1. 合约资金费率 + 倒计时 + 5 档盘口深度卡片（双端复用）

struct ContractMarketDepthCard: View {
    let asset: CryptoAsset
    let tradingStore: OKXTradingStore
    let settings: AppSettings
    let onTapOrderBookPrice: (Double, TradeOrderSide) -> Void

    @State private var funding: OKXFundingRateInfo?
    @State private var orderBook: OKXOrderBookSnapshot?
    @State private var isExpanded = true
    @State private var now = Date()

    private var isSwap: Bool {
        asset.instrumentKind == .swap
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // 顶部栏：资金费率 + 倒计时 + 盘口折叠开关
            HStack(spacing: 8) {
                if isSwap {
                    HStack(spacing: 5) {
                        Text("资金费率")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        if let funding {
                            let pct = funding.fundingRate * 100
                            let color: Color = abs(pct) >= 0.05 ? .orange : (pct >= 0 ? settings.upColor : settings.downColor)
                            Text(String(format: "%+.4f%%", pct))
                                .font(.caption.weight(.bold))
                                .monospacedDigit()
                                .foregroundStyle(color)

                            Text("· \(countdownText(to: funding.nextFundingTime))")
                                .font(.caption2)
                                .monospacedDigit()
                                .foregroundStyle(.tertiary)
                        } else {
                            Text("--")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                    }
                } else {
                    Label("实时 5 档盘口", systemImage: "list.bullet.rectangle.portrait")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        isExpanded.toggle()
                    }
                } label: {
                    HStack(spacing: 3) {
                        Text(isExpanded ? "收起盘口" : "5 档盘口")
                            .font(.caption2.weight(.medium))
                        Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                            .font(.system(size: 9, weight: .semibold))
                    }
                    .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }

            if isExpanded {
                if let book = orderBook, book.asks.isEmpty == false || book.bids.isEmpty == false {
                    // 买卖力道对比进度条
                    VStack(spacing: 4) {
                        GeometryReader { proxy in
                            let bidWidth = max(proxy.size.width * book.bidDominance, 4)
                            HStack(spacing: 2) {
                                Capsule()
                                    .fill(settings.upColor.opacity(0.85))
                                    .frame(width: bidWidth)
                                Capsule()
                                    .fill(settings.downColor.opacity(0.85))
                            }
                        }
                        .frame(height: 5)

                        HStack {
                            Text("买盘 \(Int((book.bidDominance * 100).rounded()))%")
                                .foregroundStyle(settings.upColor)
                            Spacer()
                            Text(AppDistributionMode.isAppStoreReadOnly ? "点击档位价复制价格" : "点击档位价直接限价下单")
                                .foregroundStyle(.tertiary)
                            Spacer()
                            Text("卖盘 \(Int(((1 - book.bidDominance) * 100).rounded()))%")
                                .foregroundStyle(settings.downColor)
                        }
                        .font(.system(size: 9.5, weight: .medium))
                        .monospacedDigit()
                    }

                    // 左右并排 5 档买卖盘（紧凑高效）
                    HStack(alignment: .top, spacing: 8) {
                        VStack(spacing: 3) {
                            HStack {
                                Text("买盘数量").foregroundStyle(.tertiary)
                                Spacer()
                                Text("买价").foregroundStyle(.tertiary)
                            }
                            .font(.system(size: 9.5))

                            ForEach(book.bids) { level in
                                depthRow(level: level, isBid: true) {
                                    onTapOrderBookPrice(level.price, .buy)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity)

                        VStack(spacing: 3) {
                            HStack {
                                Text("卖价").foregroundStyle(.tertiary)
                                Spacer()
                                Text("卖盘数量").foregroundStyle(.tertiary)
                            }
                            .font(.system(size: 9.5))

                            ForEach(book.asks.reversed()) { level in
                                depthRow(level: level, isBid: false) {
                                    onTapOrderBookPrice(level.price, .sell)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity)
                    }
                } else {
                    HStack {
                        Spacer()
                        ProgressView().controlSize(.mini)
                        Text("加载盘口深度...")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                        Spacer()
                    }
                    .padding(.vertical, 10)
                }
            }
        }
        .padding(12)
        .background(proCardBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .task(id: asset.id) {
            funding = nil
            orderBook = nil
            // 首次立即拉取费率与盘口
            async let fTask = tradingStore.fetchFundingRate(for: asset)
            async let bTask = tradingStore.fetchOrderBook(for: asset, depth: 5)
            funding = await fTask
            orderBook = await bTask

            // 详情页停留期间每 3 秒更新一次 5 档盘口、每 60 秒刷新资金费率
            var tick = 0
            while Task.isCancelled == false {
                try? await Task.sleep(for: .seconds(1))
                guard Task.isCancelled == false else { break }
                now = Date()
                tick += 1
                if tick % 3 == 0 && isExpanded {
                    if let freshBook = await tradingStore.fetchOrderBook(for: asset, depth: 5) {
                        orderBook = freshBook
                    }
                }
                if tick % 60 == 0 && isSwap {
                    if let freshFunding = await tradingStore.fetchFundingRate(for: asset) {
                        funding = freshFunding
                    }
                }
            }
        }
    }

    private func depthRow(level: OrderBookLevel, isBid: Bool, action: @escaping () -> Void) -> some View {
        let color = isBid ? settings.upColor : settings.downColor
        return Button(action: action) {
            ZStack(alignment: isBid ? .trailing : .leading) {
                GeometryReader { geo in
                    Rectangle()
                        .fill(color.opacity(0.13))
                        .frame(width: max(geo.size.width * level.totalRatio, 2))
                        .frame(maxWidth: .infinity, alignment: isBid ? .trailing : .leading)
                }

                HStack {
                    if isBid {
                        Text(MarketFormatter.compactVolume(level.size))
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 4)
                        Text(MarketFormatter.price(level.price, includeSymbol: false))
                            .fontWeight(.semibold)
                            .foregroundStyle(color)
                    } else {
                        Text(MarketFormatter.price(level.price, includeSymbol: false))
                            .fontWeight(.semibold)
                            .foregroundStyle(color)
                        Spacer(minLength: 4)
                        Text(MarketFormatter.compactVolume(level.size))
                            .foregroundStyle(.secondary)
                    }
                }
                .font(.system(size: 10.5))
                .monospacedDigit()
                .padding(.horizontal, 5)
                .padding(.vertical, 3)
            }
            .frame(height: 22)
            .clipShape(RoundedRectangle(cornerRadius: 4))
        }
        .buttonStyle(.plain)
    }

    private func countdownText(to target: Date) -> String {
        let remain = max(Int(target.timeIntervalSince(now)), 0)
        let h = remain / 3600
        let m = (remain % 3600) / 60
        let s = remain % 60
        return String(format: "%02d:%02d:%02d", h, m, s)
    }
}

// MARK: - 2. 挂单原地改价 / 改量弹窗（双端复用）

struct AmendOrderSheet: View {
    let order: OKXPendingOrder
    @Bindable var tradingStore: OKXTradingStore
    let onAmendSucceeded: (String) -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var priceText = ""
    @State private var sizeText = ""
    @State private var isConfirming = false
    @State private var errorMessage: String?

    private var parsedPrice: Double? {
        Double(priceText.replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespaces))
    }

    private var parsedSize: Double? {
        Double(sizeText.replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespaces))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    proEnvBanner(isSimulated: order.isSimulated, accountName: order.accountName)

                    VStack(alignment: .leading, spacing: 6) {
                        Text("\(order.displayPair) · \(order.directionLabel)")
                            .font(.subheadline.weight(.bold))
                        Text("原委托价 \(MarketFormatter.price(order.price)) · 原数量 \(MarketFormatter.price(order.size, includeSymbol: false))")
                            .font(.caption)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(proCardBackground, in: RoundedRectangle(cornerRadius: 12))

                    if isConfirming == false {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("新委托价格 (USDT)")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                            proNumericField("输入新价格", text: $priceText)

                            if order.price > 0 {
                                HStack(spacing: 6) {
                                    ForEach([(-0.01, "-1%"), (-0.005, "-0.5%"), (0.005, "+0.5%"), (0.01, "+1%")], id: \.1) { delta, label in
                                        Button(label) {
                                            let base = parsedPrice ?? order.price
                                            priceText = proPlainNumber(base * (1 + delta))
                                        }
                                        .font(.caption2.weight(.semibold))
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 5)
                                        .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 6))
                                        .buttonStyle(.plain)
                                    }
                                }
                            }

                            Divider()

                            Text("新委托数量（留空或保持不变）")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                            proNumericField("输入新数量", text: $sizeText)
                        }
                        .padding(12)
                        .background(proCardBackground, in: RoundedRectangle(cornerRadius: 12))

                        if let errorMessage { proErrorBanner(errorMessage) }

                        Button {
                            errorMessage = nil
                            guard (parsedPrice ?? 0) > 0 else {
                                errorMessage = "请输入有效的新委托价格。"
                                return
                            }
                            withAnimation(.easeInOut(duration: 0.16)) { isConfirming = true }
                        } label: {
                            Text("下一步：确认修改委托")
                                .font(.headline)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                        }
                        .buttonStyle(.borderedProminent)
                    } else {
                        VStack(alignment: .leading, spacing: 8) {
                            proConfirmRow("委托标的", "\(order.displayPair) · \(order.directionLabel)")
                            proConfirmRow("原价格 → 新价格", "\(MarketFormatter.price(order.price)) → \(MarketFormatter.price(parsedPrice ?? order.price))")
                            proConfirmRow("委托数量", MarketFormatter.price(parsedSize ?? order.size, includeSymbol: false))
                        }
                        .padding(14)
                        .background(proCardBackground, in: RoundedRectangle(cornerRadius: 12))

                        if let errorMessage { proErrorBanner(errorMessage) }

                        Button {
                            Task { await submitAmend() }
                        } label: {
                            HStack(spacing: 6) {
                                if tradingStore.isSubmitting {
                                    ProgressView().controlSize(.small)
                                } else if tradingStore.config.requireBiometrics {
                                    Image(systemName: "faceid")
                                }
                                Text(tradingStore.config.requireBiometrics
                                     ? "通过 \(BiometricAuthorizer.capabilityLabel) 确认改单"
                                     : "确认原地改单")
                                    .font(.headline)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(tradingStore.isSubmitting)
                    }
                }
                .padding(16)
            }
            .navigationTitle(isConfirming ? "二次确认改单" : "修改委托 · \(order.displayPair)")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(isConfirming ? "返回" : "取消") {
                        if isConfirming {
                            withAnimation(.easeInOut(duration: 0.16)) { isConfirming = false }
                        } else {
                            dismiss()
                        }
                    }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 390, idealWidth: 420, minHeight: 400, idealHeight: 450)
        #endif
        .onAppear {
            priceText = proPlainNumber(order.price)
            sizeText = proPlainNumber(order.size)
        }
    }

    private func submitAmend() async {
        errorMessage = nil
        let newSz = (parsedSize != nil && abs((parsedSize ?? 0) - order.size) > 0.0000001) ? parsedSize : nil
        do {
            try await tradingStore.amendOrder(AmendOrderRequest(order: order, newPrice: parsedPrice, newSize: newSz))
            onAmendSucceeded("已修改委托：\(order.displayPair) → \(MarketFormatter.price(parsedPrice ?? order.price))")
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

// MARK: - 3. 移动追踪止损设置弹窗（双端复用）

struct TrailingStopSheet: View {
    let position: AccountPositionItem
    @Bindable var tradingStore: OKXTradingStore
    let onSucceeded: (String) -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var callbackPercentText = "1.5"
    @State private var activePriceText = ""
    @State private var isConfirming = false
    @State private var errorMessage: String?

    private var accountProfile: ExchangeAccountProfile? {
        tradingStore.allEnabledOKXAccounts.first(where: { $0.id == position.accountID })
    }

    private var parsedCallback: Double? {
        Double(callbackPercentText.replacingOccurrences(of: "%", with: "").trimmingCharacters(in: .whitespaces))
    }

    private var parsedActivePx: Double? {
        let t = activePriceText.replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespaces)
        return t.isEmpty ? nil : Double(t)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    proEnvBanner(isSimulated: accountProfile?.isSimulated ?? false, accountName: position.accountName)

                    VStack(alignment: .leading, spacing: 6) {
                        Text("\(position.displayPair) · \(position.side.label)单 \(Int(position.leverage.rounded()))x \(position.marginMode)")
                            .font(.subheadline.weight(.bold))
                        Text("开仓均价 \(MarketFormatter.price(position.entryPrice)) · 当前标记价 \(MarketFormatter.price(position.markPrice))")
                            .font(.caption)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(proCardBackground, in: RoundedRectangle(cornerRadius: 12))

                    if isConfirming == false {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("追踪回调比例（0.1% ~ 10%）")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)

                            HStack(spacing: 6) {
                                ForEach([0.5, 1.0, 1.5, 2.0, 3.0, 5.0], id: \.self) { val in
                                    let selected = abs((parsedCallback ?? 0) - val) < 0.01
                                    Button("\(String(format: val == floor(val) ? "%.0f" : "%.1f", val))%") {
                                        callbackPercentText = String(format: val == floor(val) ? "%.0f" : "%.1f", val)
                                    }
                                    .font(.caption2.weight(.bold))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 6)
                                    .background(selected ? Color.accentColor : Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 7))
                                    .foregroundStyle(selected ? .white : .primary)
                                    .buttonStyle(.plain)
                                }
                            }

                            proNumericField("自定义回调比例 %（如 1.5）", text: $callbackPercentText)

                            Divider()

                            Text("激活价格（可选，留空则立即开始追踪）")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                            proNumericField(position.side == .long ? "高于现价时激活（可选）" : "低于现价时激活（可选）", text: $activePriceText)

                            Text(
                                position.side == .long
                                    ? "原理：价格持续上涨时止损位自动跟随抬高；一旦从最高点回撤 \(callbackPercentText.isEmpty ? "X" : callbackPercentText)%，立即市价全平锁定利润。"
                                    : "原理：价格持续下跌时止损位自动跟随下移；一旦从最低点反弹 \(callbackPercentText.isEmpty ? "X" : callbackPercentText)%，立即市价全平锁定利润。"
                            )
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        }
                        .padding(12)
                        .background(proCardBackground, in: RoundedRectangle(cornerRadius: 12))

                        if let errorMessage { proErrorBanner(errorMessage) }

                        Button {
                            errorMessage = nil
                            guard let cb = parsedCallback, cb >= 0.1, cb <= 10.0 else {
                                errorMessage = "回调比例必须在 0.1% ~ 10% 之间。"
                                return
                            }
                            withAnimation(.easeInOut(duration: 0.16)) { isConfirming = true }
                        } label: {
                            Text("下一步：确认移动追踪止损")
                                .font(.headline)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                        }
                        .buttonStyle(.borderedProminent)
                    } else {
                        VStack(alignment: .leading, spacing: 8) {
                            proConfirmRow("追踪仓位", "\(position.displayPair) · \(position.side.label)单（全仓位）")
                            proConfirmRow("回调触发比例", "\(String(format: "%.2f", parsedCallback ?? 0))%")
                            proConfirmRow("激活价格", parsedActivePx.map { MarketFormatter.price($0) } ?? "立即激活")
                            proConfirmRow("执行方式", "市价全平（reduceOnly）")
                        }
                        .padding(14)
                        .background(proCardBackground, in: RoundedRectangle(cornerRadius: 12))

                        if let errorMessage { proErrorBanner(errorMessage) }

                        Button {
                            Task { await submitTrailing() }
                        } label: {
                            HStack(spacing: 6) {
                                if tradingStore.isSubmitting {
                                    ProgressView().controlSize(.small)
                                } else if tradingStore.config.requireBiometrics {
                                    Image(systemName: "faceid")
                                }
                                Text(tradingStore.config.requireBiometrics
                                     ? "通过 \(BiometricAuthorizer.capabilityLabel) 确认挂单"
                                     : "确认提交移动追踪止损")
                                    .font(.headline)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(tradingStore.isSubmitting)
                    }
                }
                .padding(16)
            }
            .navigationTitle(isConfirming ? "二次确认追踪止损" : "移动追踪止损 · \(position.displayPair)")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(isConfirming ? "返回" : "取消") {
                        if isConfirming {
                            withAnimation(.easeInOut(duration: 0.16)) { isConfirming = false }
                        } else {
                            dismiss()
                        }
                    }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 400, idealWidth: 430, minHeight: 440, idealHeight: 500)
        #endif
    }

    private func submitTrailing() async {
        guard let cb = parsedCallback else { return }
        errorMessage = nil
        do {
            _ = try await tradingStore.placeTrailingStop(
                TrailingStopRequest(position: position, callbackPercent: cb, activePrice: parsedActivePx)
            )
            onSucceeded("已挂出 \(position.displayPair) \(String(format: "%.1f", cb))% 移动追踪止损")
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

// MARK: - 4. 一键市价反手确认弹窗（双端复用）

struct ReversePositionSheet: View {
    let position: AccountPositionItem
    let settings: AppSettings
    @Bindable var tradingStore: OKXTradingStore
    let onSucceeded: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var errorMessage: String?

    private var accountProfile: ExchangeAccountProfile? {
        tradingStore.allEnabledOKXAccounts.first(where: { $0.id == position.accountID })
    }

    private var targetDirectionLabel: String {
        position.side == .long ? "空单" : "多单"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    proEnvBanner(isSimulated: accountProfile?.isSimulated ?? false, accountName: position.accountName)

                    VStack(alignment: .leading, spacing: 9) {
                        proConfirmRow("交易标的", "\(position.displayPair) · \(Int(position.leverage.rounded()))x \(position.marginMode)")
                        proConfirmRow("原方向 → 新方向", "\(position.side.label)单 → 反向\(targetDirectionLabel)", valueColor: position.side == .long ? settings.downColor : settings.upColor)
                        proConfirmRow("反手规模", "等额 \(MarketFormatter.price(position.notionalUSD))")
                        proConfirmRow("当前标记价", MarketFormatter.price(position.markPrice))
                        proConfirmRow("原仓位浮动盈亏", MarketFormatter.changeAmount(position.unrealizedPnL), valueColor: settings.changeColor(for: position.unrealizedPnL))
                    }
                    .padding(14)
                    .background(proCardBackground, in: RoundedRectangle(cornerRadius: 12))

                    Text("执行步骤：先以市价全平当前\(position.side.label)单，随后立即以相同合约张数市价开立反向\(targetDirectionLabel)。受单笔开仓安全上限约束。")
                        .font(.caption2)
                        .foregroundStyle(.secondary)

                    if let errorMessage { proErrorBanner(errorMessage) }

                    Button {
                        Task { await submitReverse() }
                    } label: {
                        HStack(spacing: 6) {
                            if tradingStore.isSubmitting {
                                ProgressView().controlSize(.small)
                            } else if tradingStore.config.requireBiometrics {
                                Image(systemName: "faceid")
                            }
                            Text(tradingStore.config.requireBiometrics
                                 ? "通过 \(BiometricAuthorizer.capabilityLabel) 确认一键反手"
                                 : "确认立即市价反手")
                                .font(.headline)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.orange)
                    .disabled(tradingStore.isSubmitting)
                }
                .padding(16)
            }
            .navigationTitle("一键反手 · \(position.displayPair)")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 400, idealWidth: 430, minHeight: 380, idealHeight: 420)
        #endif
    }

    private func submitReverse() async {
        errorMessage = nil
        do {
            _ = try await tradingStore.reversePosition(position)
            onSucceeded("反手成功：\(position.displayPair) 已切换为\(targetDirectionLabel)")
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

// MARK: - 5. 逐仓保证金追加 / 减少弹窗（双端复用）

struct AdjustMarginSheet: View {
    let position: AccountPositionItem
    @Bindable var tradingStore: OKXTradingStore
    let onSucceeded: (String) -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var isAdd = true
    @State private var amountText = ""
    @State private var isConfirming = false
    @State private var errorMessage: String?

    private var accountProfile: ExchangeAccountProfile? {
        tradingStore.allEnabledOKXAccounts.first(where: { $0.id == position.accountID })
    }

    private var availableUSDT: Double {
        tradingStore.availableUSDT(for: position.accountID)
    }

    private var parsedAmount: Double? {
        Double(amountText.replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespaces))
    }

    /// 估算调整保证金后的新强平价（按增量 ΔMargin / 名义价值折算价格位移）
    private var estimatedNewLiqPrice: Double? {
        guard let oldLiq = position.liquidationPrice, oldLiq > 0,
              let amt = parsedAmount, amt > 0,
              position.notionalUSD > 0, position.entryPrice > 0 else { return nil }
        let ratioShift = amt / position.notionalUSD
        let signedShift = isAdd ? ratioShift : -ratioShift
        let newLiq: Double
        if position.side == .long {
            newLiq = max(oldLiq - position.entryPrice * signedShift, 0)
        } else {
            newLiq = max(oldLiq + position.entryPrice * signedShift, 0)
        }
        return newLiq > 0 ? newLiq : nil
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    proEnvBanner(isSimulated: accountProfile?.isSimulated ?? false, accountName: position.accountName)

                    VStack(alignment: .leading, spacing: 6) {
                        Text("\(position.displayPair) · \(position.side.label)单 \(Int(position.leverage.rounded()))x 逐仓")
                            .font(.subheadline.weight(.bold))
                        HStack {
                            Text("当前强平 \(position.liquidationPrice.map { MarketFormatter.price($0) } ?? "--")")
                                .foregroundStyle(.orange)
                            Spacer()
                            Text("可用 \(MarketFormatter.price(availableUSDT))")
                                .foregroundStyle(.secondary)
                        }
                        .font(.caption)
                        .monospacedDigit()
                    }
                    .padding(12)
                    .background(proCardBackground, in: RoundedRectangle(cornerRadius: 12))

                    if isConfirming == false {
                        VStack(alignment: .leading, spacing: 12) {
                            Picker("操作类型", selection: $isAdd) {
                                Text("追加保证金（降低强平风险）").tag(true)
                                Text("减少保证金").tag(false)
                            }
                            .pickerStyle(.segmented)

                            proNumericField("输入调整金额 (USDT)", text: $amountText)

                            HStack(spacing: 6) {
                                ForEach([50.0, 100.0, 200.0, 500.0], id: \.self) { val in
                                    Button("$\(Int(val))") {
                                        amountText = String(format: "%.0f", val)
                                    }
                                    .font(.caption2.weight(.bold))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 6)
                                    .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 7))
                                    .buttonStyle(.plain)
                                }
                            }

                            if let newLiq = estimatedNewLiqPrice {
                                HStack {
                                    Text("调整后估算强平价")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                    Text(MarketFormatter.price(newLiq))
                                        .font(.subheadline.weight(.bold))
                                        .monospacedDigit()
                                        .foregroundStyle(isAdd ? MarketColors.green : .orange)
                                }
                                .padding(9)
                                .background((isAdd ? MarketColors.green : Color.orange).opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
                            }
                        }
                        .padding(12)
                        .background(proCardBackground, in: RoundedRectangle(cornerRadius: 12))

                        if let errorMessage { proErrorBanner(errorMessage) }

                        Button {
                            errorMessage = nil
                            guard (parsedAmount ?? 0) > 0 else {
                                errorMessage = "请输入大于 0 的保证金金额。"
                                return
                            }
                            withAnimation(.easeInOut(duration: 0.16)) { isConfirming = true }
                        } label: {
                            Text("下一步：确认\(isAdd ? "追加" : "减少")保证金")
                                .font(.headline)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                        }
                        .buttonStyle(.borderedProminent)
                    } else {
                        VStack(alignment: .leading, spacing: 8) {
                            proConfirmRow("目标仓位", "\(position.displayPair) · \(position.side.label)单（逐仓）")
                            proConfirmRow("调整方向", isAdd ? "追加保证金" : "减少保证金", valueColor: isAdd ? MarketColors.green : .orange)
                            proConfirmRow("调整金额", MarketFormatter.price(parsedAmount ?? 0))
                            if let newLiq = estimatedNewLiqPrice {
                                proConfirmRow("估算新强平价", MarketFormatter.price(newLiq), valueColor: .orange)
                            }
                        }
                        .padding(14)
                        .background(proCardBackground, in: RoundedRectangle(cornerRadius: 12))

                        if let errorMessage { proErrorBanner(errorMessage) }

                        Button {
                            Task { await submitMargin() }
                        } label: {
                            HStack(spacing: 6) {
                                if tradingStore.isSubmitting {
                                    ProgressView().controlSize(.small)
                                } else if tradingStore.config.requireBiometrics {
                                    Image(systemName: "faceid")
                                }
                                Text(tradingStore.config.requireBiometrics
                                     ? "通过 \(BiometricAuthorizer.capabilityLabel) 确认调整"
                                     : "确认调整保证金")
                                    .font(.headline)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(tradingStore.isSubmitting)
                    }
                }
                .padding(16)
            }
            .navigationTitle(isConfirming ? "二次确认保证金" : "逐仓保证金 · \(position.displayPair)")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(isConfirming ? "返回" : "取消") {
                        if isConfirming {
                            withAnimation(.easeInOut(duration: 0.16)) { isConfirming = false }
                        } else {
                            dismiss()
                        }
                    }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 390, idealWidth: 420, minHeight: 410, idealHeight: 460)
        #endif
    }

    private func submitMargin() async {
        guard let amt = parsedAmount, amt > 0 else { return }
        errorMessage = nil
        do {
            try await tradingStore.adjustIsolatedMargin(
                AdjustMarginRequest(position: position, amountUSDT: amt, isAdd: isAdd)
            )
            onSucceeded("已\(isAdd ? "追加" : "减少") \(position.displayPair) 逐仓保证金 \(MarketFormatter.price(amt))")
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

// MARK: - 6. 历史平仓战绩与 AI 复盘视图（供资产页「历史」子标签双端复用）

struct PositionHistorySectionView: View {
    @Bindable var tradingStore: OKXTradingStore
    let selectedAccountID: UUID?
    let settings: AppSettings
    let onOpenAISettings: () -> Void
    let onShowToast: (String) -> Void

    @State private var aiReport: AIAnalysisReport?
    @State private var isGeneratingReview = false
    @State private var aiError: String?

    private var records: [OKXPositionHistoryItem] {
        tradingStore.positionHistory(accountID: selectedAccountID)
    }

    private var stats: PositionHistoryStats {
        tradingStore.historyStats(accountID: selectedAccountID)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // 操作栏
            HStack {
                Text("近 \(records.count) 笔已平仓战绩")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()

                Button {
                    Task { await tradingStore.refreshPositionHistory() }
                } label: {
                    if tradingStore.isLoadingHistory {
                        ProgressView().controlSize(.mini)
                    } else {
                        Label("刷新", systemImage: "arrow.clockwise")
                            .font(.caption)
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)

                if records.isEmpty == false {
                    Button {
                        Task { await runAIReview() }
                    } label: {
                        HStack(spacing: 4) {
                            if isGeneratingReview {
                                ProgressView().controlSize(.mini)
                            } else {
                                Image(systemName: "sparkles")
                            }
                            Text(aiReport == nil ? "AI 交易复盘" : "重新复盘")
                        }
                        .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.mini)
                    .disabled(isGeneratingReview)
                }
            }

            if let err = tradingStore.lastHistoryError {
                proErrorBanner(err)
            }

            // 统计总览卡片
            if records.isEmpty == false {
                let pnlColor = settings.changeColor(for: stats.totalRealizedPnL)
                VStack(spacing: 10) {
                    HStack(spacing: 10) {
                        statTile(
                            "累计净实现盈亏",
                            MarketFormatter.changeAmount(stats.totalRealizedPnL),
                            accent: pnlColor
                        )
                        statTile(
                            "胜率（\(stats.winCount)胜/\(stats.lossCount)负）",
                            String(format: "%.1f%%", stats.winRatePercent),
                            accent: stats.winRatePercent >= 50 ? settings.upColor : .orange
                        )
                    }
                    HStack(spacing: 10) {
                        statTile(
                            "盈亏比 / 最大盈亏",
                            "\(stats.profitFactor.map { String(format: "%.2f", $0) } ?? "--") · \(MarketFormatter.changeAmount(stats.bestTradePnL))",
                            accent: nil
                        )
                        statTile(
                            "手续费 + 资金费",
                            String(format: "%.2f / %.2f U", stats.totalFee, stats.totalFundingFee),
                            accent: .secondary
                        )
                    }
                }
            }

            // AI 复盘诊断结果卡
            if let aiError {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Text(aiError).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    if settings.aiConfiguration.isReady == false {
                        Button("配置 AI") { onOpenAISettings() }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                    }
                }
                .padding(10)
                .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
            }

            if let report = aiReport {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Label("AI 交易复盘诊断（\(report.modelName)）", systemImage: "sparkles")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(Color.accentColor)
                        Spacer()
                        Button("收起") { aiReport = nil }
                            .font(.caption2)
                            .buttonStyle(.plain)
                            .foregroundStyle(.secondary)
                    }
                    MarkdownReportView(markdown: report.content, baseFontSize: 13.5)
                }
                .padding(12)
                .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
            }

            // 历史明细列表
            if records.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.title2)
                        .foregroundStyle(.tertiary)
                    Text(tradingStore.isLoadingHistory ? "正在拉取历史平仓记录..." : "暂无最近平仓记录")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 28)
            } else {
                LazyVStack(spacing: 8) {
                    ForEach(records) { item in
                        historyRow(item)
                    }
                }
            }
        }
    }

    private func statTile(_ title: String, _ value: String, accent: Color?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
                .lineLimit(1)
            Text(value)
                .font(.caption.weight(.bold))
                .monospacedDigit()
                .foregroundStyle(accent ?? .primary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(proCardBackground, in: RoundedRectangle(cornerRadius: 10))
    }

    private func historyRow(_ item: OKXPositionHistoryItem) -> some View {
        let sideColor = item.side == .long ? settings.upColor : settings.downColor
        let pnlColor = settings.changeColor(for: item.realizedPnL)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(item.displayPair)
                    .font(.subheadline.weight(.bold))
                Text(item.side.label)
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(sideColor, in: RoundedRectangle(cornerRadius: 4))
                Text("\(Int(item.leverage.rounded()))x \(item.marginMode)")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
                Text(item.closeTypeLabel)
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(item.closeTypeLabel.contains("强") ? MarketColors.red : .secondary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 4))
                Spacer()
                VStack(alignment: .trailing, spacing: 1) {
                    Text(MarketFormatter.changeAmount(item.realizedPnL))
                        .font(.subheadline.weight(.bold))
                        .monospacedDigit()
                        .foregroundStyle(pnlColor)
                    Text(MarketFormatter.changePercent(item.pnlRatioPercent))
                        .font(.caption2.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(pnlColor)
                }
            }

            HStack {
                Text("开 \(MarketFormatter.price(item.openAvgPx, includeSymbol: false)) → 平 \(MarketFormatter.price(item.closeAvgPx, includeSymbol: false))")
                Spacer()
                Text(MarketFormatter.clockTime(item.closedAt))
            }
            .font(.caption2)
            .monospacedDigit()
            .foregroundStyle(.secondary)
        }
        .padding(11)
        .background(proCardBackground, in: RoundedRectangle(cornerRadius: 11))
    }

    private func runAIReview() async {
        aiError = nil
        guard settings.aiConfiguration.isReady else {
            aiError = "请先在「设置 → AI 助手」配置 API Key 与模型，即可一键复盘历史交易。"
            return
        }
        isGeneratingReview = true
        defer { isGeneratingReview = false }
        do {
            aiReport = try await AIAnalysisService().analyzeTradingHistory(
                records: records,
                stats: stats,
                configuration: settings.aiConfiguration
            )
            onShowToast("AI 交易复盘已生成")
        } catch {
            aiError = error.localizedDescription
        }
    }
}

// MARK: - 内部跨平台样式辅助

private var proCardBackground: Color {
    #if os(iOS)
    return Color(.secondarySystemGroupedBackground)
    #else
    return Color.primary.opacity(0.045)
    #endif
}

@ViewBuilder
private func proNumericField(_ placeholder: String, text: Binding<String>) -> some View {
    #if os(iOS)
    TextField(placeholder, text: text)
        .keyboardType(.decimalPad)
        .textFieldStyle(.roundedBorder)
        .monospacedDigit()
    #else
    TextField(placeholder, text: text)
        .textFieldStyle(.roundedBorder)
        .monospacedDigit()
    #endif
}

private func proEnvBanner(isSimulated: Bool, accountName: String) -> some View {
    HStack(spacing: 8) {
        Image(systemName: isSimulated ? "testtube.2" : "exclamationmark.triangle.fill")
            .foregroundStyle(isSimulated ? .orange : MarketColors.red)
        VStack(alignment: .leading, spacing: 1) {
            Text(isSimulated ? "OKX 模拟盘环境 · \(accountName)" : "OKX 实盘真实资金 · \(accountName)")
                .font(.caption.weight(.bold))
                .foregroundStyle(isSimulated ? .orange : MarketColors.red)
            Text(isSimulated ? "当前指令仅发往 OKX 模拟盘，不会影响真实资产。" : "请仔细核对操作内容，提交后将立即真实执行。")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        Spacer()
    }
    .padding(10)
    .background((isSimulated ? Color.orange : MarketColors.red).opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
}

private func proConfirmRow(_ title: String, _ value: String, valueColor: Color? = nil) -> some View {
    HStack {
        Text(title).font(.caption).foregroundStyle(.secondary)
        Spacer()
        Text(value)
            .font(.subheadline.weight(.semibold))
            .monospacedDigit()
            .foregroundStyle(valueColor ?? .primary)
    }
}

private func proErrorBanner(_ message: String) -> some View {
    HStack(alignment: .top, spacing: 6) {
        Image(systemName: "xmark.octagon.fill").foregroundStyle(MarketColors.red)
        Text(message).font(.caption).foregroundStyle(MarketColors.red)
    }
    .padding(10)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(MarketColors.red.opacity(0.10), in: RoundedRectangle(cornerRadius: 9))
}

private func proPlainNumber(_ value: Double) -> String {
    guard value > 0, value.isFinite else { return "" }
    if value >= 1000 { return String(format: "%.2f", value) }
    if value >= 1 { return String(format: "%.4f", value) }
    return String(format: "%.6f", value)
}

// MARK: - AI 分析报告富文本 Markdown 渲染组件

/// 原生 SwiftUI 富文本 Markdown 渲染器（支持 H1~H4、行内加粗/斜体/代码/链接、有序无序列表、引用块、代码块、分隔线与 Markdown 表格）
struct MarkdownReportView: View {
    let markdown: String
    var baseFontSize: CGFloat = 13.5

    private enum Block: Identifiable {
        case heading(id: Int, level: Int, text: String)
        case paragraph(id: Int, text: String)
        case bullet(id: Int, marker: String, text: String, indent: Int)
        case quote(id: Int, text: String)
        case codeBlock(id: Int, code: String)
        case table(id: Int, headers: [String], rows: [[String]])
        case divider(id: Int)

        var id: Int {
            switch self {
            case .heading(let id, _, _),
                 .paragraph(let id, _),
                 .bullet(let id, _, _, _),
                 .quote(let id, _),
                 .codeBlock(let id, _),
                 .table(let id, _, _),
                 .divider(let id):
                return id
            }
        }
    }

    private var blocks: [Block] { Self.parseBlocks(markdown) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(blocks) { block in
                switch block {
                case .heading(_, let level, let text):
                    HStack(alignment: .center, spacing: 6) {
                        if level <= 2 {
                            RoundedRectangle(cornerRadius: 1.5)
                                .fill(Color.orange)
                                .frame(width: 3, height: baseFontSize + 2)
                        }
                        inlineText(text)
                            .font(.system(size: headingSize(for: level), weight: .bold))
                            .foregroundStyle(level <= 2 ? Color.orange : Color.primary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.top, level <= 2 ? 4 : 2)

                case .paragraph(_, let text):
                    inlineText(text)
                        .font(.system(size: baseFontSize))
                        .lineSpacing(3.5)
                        .foregroundStyle(.primary.opacity(0.92))
                        .fixedSize(horizontal: false, vertical: true)

                case .bullet(_, let marker, let text, let indent):
                    HStack(alignment: .top, spacing: 6) {
                        Text(marker)
                            .font(.system(size: baseFontSize, weight: .bold))
                            .foregroundStyle(.orange)
                        inlineText(text)
                            .font(.system(size: baseFontSize))
                            .lineSpacing(3)
                            .foregroundStyle(.primary.opacity(0.92))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.leading, CGFloat(indent) * 12)

                case .quote(_, let text):
                    HStack(alignment: .top, spacing: 8) {
                        RoundedRectangle(cornerRadius: 1.5)
                            .fill(Color.orange.opacity(0.85))
                            .frame(width: 3)
                        inlineText(text)
                            .font(.system(size: max(baseFontSize - 1, 11)))
                            .lineSpacing(3)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, 6)
                    .padding(.horizontal, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))

                case .codeBlock(_, let code):
                    ScrollView(.horizontal, showsIndicators: false) {
                        Text(code)
                            .font(.system(size: max(baseFontSize - 1, 11), design: .monospaced))
                            .foregroundStyle(.primary.opacity(0.9))
                            .padding(10)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))

                case .table(_, let headers, let rows):
                    markdownTable(headers: headers, rows: rows)

                case .divider:
                    Divider()
                        .padding(.vertical, 2)
                }
            }
        }
        .textSelection(.enabled)
    }

    private func headingSize(for level: Int) -> CGFloat {
        switch level {
        case 1: return baseFontSize + 3.5
        case 2: return baseFontSize + 2
        case 3: return baseFontSize + 1
        default: return baseFontSize
        }
    }

    private func inlineText(_ raw: String) -> Text {
        let options = AttributedString.MarkdownParsingOptions(
            interpretedSyntax: .inlineOnlyPreservingWhitespace
        )
        if let attributed = try? AttributedString(markdown: raw, options: options) {
            return Text(attributed)
        }
        return Text(raw)
    }

    @ViewBuilder
    private func markdownTable(headers: [String], rows: [[String]]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 0) {
                    ForEach(Array(headers.enumerated()), id: \.offset) { _, header in
                        inlineText(header)
                            .font(.system(size: max(baseFontSize - 1, 11), weight: .bold))
                            .foregroundStyle(.orange)
                            .frame(minWidth: 80, maxWidth: 160, alignment: .leading)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                    }
                }
                .background(Color.primary.opacity(0.07))

                ForEach(Array(rows.enumerated()), id: \.offset) { rowIdx, row in
                    Divider()
                    HStack(alignment: .top, spacing: 0) {
                        ForEach(0..<headers.count, id: \.self) { colIdx in
                            let cell = colIdx < row.count ? row[colIdx] : ""
                            inlineText(cell)
                                .font(.system(size: max(baseFontSize - 1, 11)))
                                .foregroundStyle(.primary.opacity(0.9))
                                .frame(minWidth: 80, maxWidth: 160, alignment: .leading)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 6)
                        }
                    }
                    .background(rowIdx % 2 == 1 ? Color.primary.opacity(0.03) : Color.clear)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.75)
            )
        }
    }

    private static func parseBlocks(_ raw: String) -> [Block] {
        let normalized = raw.replacingOccurrences(of: "\r\n", with: "\n")
        let lines = normalized.components(separatedBy: "\n")
        var blocks: [Block] = []
        var nextId = 0
        var i = 0

        func makeId() -> Int {
            defer { nextId += 1 }
            return nextId
        }

        while i < lines.count {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                i += 1
                continue
            }

            // 1. 围栏代码块
            if trimmed.hasPrefix("```") {
                var codeLines: [String] = []
                i += 1
                while i < lines.count && !lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                    codeLines.append(lines[i])
                    i += 1
                }
                if i < lines.count { i += 1 }
                blocks.append(.codeBlock(id: makeId(), code: codeLines.joined(separator: "\n")))
                continue
            }

            // 2. 分隔线 --- / *** / ___
            if isDividerLine(trimmed) {
                blocks.append(.divider(id: makeId()))
                i += 1
                continue
            }

            // 3. 标题 # ~ ######
            if let (level, text) = parseHeading(trimmed) {
                blocks.append(.heading(id: makeId(), level: level, text: text))
                i += 1
                continue
            }

            // 4. Markdown 表格
            if trimmed.contains("|"), i + 1 < lines.count, isTableSeparator(lines[i + 1]) {
                let headers = splitTableRow(trimmed)
                i += 2
                var rows: [[String]] = []
                while i < lines.count {
                    let rowTrimmed = lines[i].trimmingCharacters(in: .whitespaces)
                    if rowTrimmed.isEmpty || !rowTrimmed.contains("|") { break }
                    rows.append(splitTableRow(rowTrimmed))
                    i += 1
                }
                if !headers.isEmpty {
                    blocks.append(.table(id: makeId(), headers: headers, rows: rows))
                }
                continue
            }

            // 5. 引用块 >
            if trimmed.hasPrefix(">") {
                var quoteLines: [String] = []
                while i < lines.count && lines[i].trimmingCharacters(in: .whitespaces).hasPrefix(">") {
                    var q = lines[i].trimmingCharacters(in: .whitespaces)
                    q.removeFirst()
                    quoteLines.append(q.trimmingCharacters(in: .whitespaces))
                    i += 1
                }
                blocks.append(.quote(id: makeId(), text: quoteLines.joined(separator: "\n")))
                continue
            }

            // 6. 无序/有序列表
            if let (marker, text, indent) = parseListItem(line) {
                blocks.append(.bullet(id: makeId(), marker: marker, text: text, indent: indent))
                i += 1
                continue
            }

            // 7. 普通段落（合并相邻正文行）
            var paraLines: [String] = [trimmed]
            i += 1
            while i < lines.count {
                let next = lines[i]
                let nt = next.trimmingCharacters(in: .whitespaces)
                if nt.isEmpty ||
                    nt.hasPrefix("#") ||
                    nt.hasPrefix(">") ||
                    nt.hasPrefix("```") ||
                    isDividerLine(nt) ||
                    parseListItem(next) != nil ||
                    (nt.contains("|") && i + 1 < lines.count && isTableSeparator(lines[i + 1])) {
                    break
                }
                paraLines.append(nt)
                i += 1
            }
            blocks.append(.paragraph(id: makeId(), text: paraLines.joined(separator: "\n")))
        }
        return blocks
    }

    private static func isDividerLine(_ s: String) -> Bool {
        let stripped = s.replacingOccurrences(of: " ", with: "")
        guard stripped.count >= 3 else { return false }
        let chars = Set(stripped)
        return chars.count == 1 && (chars.contains("-") || chars.contains("*") || chars.contains("_"))
    }

    private static func parseHeading(_ s: String) -> (Int, String)? {
        var count = 0
        for ch in s {
            if ch == "#" { count += 1 } else { break }
        }
        guard count >= 1, count <= 6 else { return nil }
        let rest = s.dropFirst(count)
        guard rest.first == " " else { return nil }
        let title = rest.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "#")).trimmingCharacters(in: .whitespaces)
        return title.isEmpty ? nil : (count, title)
    }

    private static func parseListItem(_ line: String) -> (String, String, Int)? {
        let leadingSpaces = line.prefix(while: { $0 == " " }).count
        let indent = min(leadingSpaces / 2, 2)
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") || trimmed.hasPrefix("• ") {
            let content = String(trimmed.dropFirst(2)).trimmingCharacters(in: .whitespaces)
            return content.isEmpty ? nil : ("•", content, indent)
        }
        if let dotIdx = trimmed.firstIndex(where: { $0 == "." || $0 == ")" }) {
            let prefix = trimmed[..<dotIdx]
            let afterDot = trimmed.index(after: dotIdx)
            if !prefix.isEmpty, prefix.allSatisfy(\.isNumber), afterDot < trimmed.endIndex, trimmed[afterDot] == " " {
                let marker = String(trimmed[...dotIdx])
                let content = String(trimmed[trimmed.index(after: afterDot)...]).trimmingCharacters(in: .whitespaces)
                return content.isEmpty ? nil : (marker, content, indent)
            }
        }
        return nil
    }

    private static func isTableSeparator(_ line: String) -> Bool {
        let t = line.trimmingCharacters(in: .whitespaces)
        guard t.contains("-") && t.contains("|") else { return false }
        let allowed = CharacterSet(charactersIn: "|-: ")
        return t.unicodeScalars.allSatisfy { allowed.contains($0) }
    }

    private static func splitTableRow(_ line: String) -> [String] {
        var t = line.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("|") { t.removeFirst() }
        if t.hasSuffix("|") { t.removeLast() }
        return t.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
    }
}
