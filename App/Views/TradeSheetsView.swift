import SwiftUI

// MARK: - 1. K 线详情页快捷下单弹窗（双端复用：支持保证金/名义/张数、现货按持仓卖、真实杠杆回显、限价微调）

private enum ContractAmountMode: String, CaseIterable, Identifiable {
    case marginUSD
    case riskBudget
    case notionalUSD
    case contracts

    var id: String { rawValue }

    var label: String {
        switch self {
        case .marginUSD: return "保证金"
        case .riskBudget: return "以损定仓"
        case .notionalUSD: return "名义(U)"
        case .contracts: return "张数"
        }
    }

    var placeholder: String {
        switch self {
        case .marginUSD: return "输入保证金 (USDT)"
        case .riskBudget: return "输入本单最大愿亏金额 (USDT)"
        case .notionalUSD: return "输入名义下单价值 (USDT)"
        case .contracts: return "输入合约张数"
        }
    }
}

struct QuickOrderSheet: View {
    let asset: CryptoAsset
    let referencePrice: Double
    let settings: AppSettings
    @Bindable var tradingStore: OKXTradingStore
    let initialSide: TradeOrderSide
    let onOpenTradingSettings: () -> Void
    let onOrderSucceeded: (String) -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var selectedAccountID: UUID?
    @State private var side: TradeOrderSide
    @State private var orderType: TradeOrderType = .market
    @State private var marginMode: TradeMarginMode = .cross
    @State private var leverage: Int = 10
    @State private var contractAmountMode: ContractAmountMode = .marginUSD
    @State private var limitPriceText: String = ""
    @State private var triggerPriceText: String = ""
    @State private var triggerPriceType: TriggerPriceType = .mark
    @State private var amountInputText: String = ""
    @State private var showTPSL = false
    @State private var tpPriceText: String = ""
    @State private var slPriceText: String = ""

    @State private var spec: OKXInstrumentSpec?
    @State private var isLoadingSpec = false
    @State private var syncedLeverageNote: String?
    @State private var isConfirmingStep = false
    @State private var errorMessage: String?

    init(
        asset: CryptoAsset,
        referencePrice: Double,
        settings: AppSettings,
        tradingStore: OKXTradingStore,
        initialSide: TradeOrderSide = .buy,
        initialOrderType: TradeOrderType = .market,
        initialLimitPrice: Double? = nil,
        onOpenTradingSettings: @escaping () -> Void,
        onOrderSucceeded: @escaping (String) -> Void
    ) {
        self.asset = asset
        self.referencePrice = referencePrice
        self.settings = settings
        self.tradingStore = tradingStore
        self.initialSide = initialSide
        self.onOpenTradingSettings = onOpenTradingSettings
        self.onOrderSucceeded = onOrderSucceeded
        _side = State(initialValue: initialSide)
        _orderType = State(initialValue: initialOrderType)
        if let initialLimitPrice, initialLimitPrice > 0 {
            _limitPriceText = State(initialValue: plainNumber(initialLimitPrice))
        }
    }

    private var isDerivative: Bool {
        asset.instrumentKind != .spot
    }

    /// 现货卖出场景：按基础币可用余额与币数直接下单
    private var isSpotSellByBase: Bool {
        isDerivative == false && side == .sell
    }

    private var accounts: [ExchangeAccountProfile] {
        tradingStore.availableOKXAccounts
    }

    private var selectedAccount: ExchangeAccountProfile? {
        if let id = selectedAccountID, let matched = accounts.first(where: { $0.id == id }) {
            return matched
        }
        return accounts.first
    }

    private var availableUSDT: Double {
        guard let acc = selectedAccount else { return 0 }
        return tradingStore.availableUSDT(for: acc.id)
    }

    private var availableBaseCoin: Double {
        guard let acc = selectedAccount else { return 0 }
        return tradingStore.availableBaseBalance(symbol: asset.symbol, for: acc.id)
    }

    private var parsedLimitPrice: Double? {
        let trimmed = limitPriceText.replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? nil : Double(trimmed)
    }

    private var parsedTriggerPrice: Double? {
        let trimmed = triggerPriceText.replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? nil : Double(trimmed)
    }

    private var parsedInputValue: Double? {
        Double(amountInputText.replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespaces))
    }

    private var parsedTP: Double? {
        let trimmed = tpPriceText.replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? nil : Double(trimmed)
    }

    private var parsedSL: Double? {
        let trimmed = slPriceText.replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? nil : Double(trimmed)
    }

    private var effectivePrice: Double {
        switch orderType {
        case .limit:
            if let p = parsedLimitPrice, p > 0 { return p }
            return referencePrice
        case .trigger:
            if let p = parsedLimitPrice, p > 0 { return p }
            if let t = parsedTriggerPrice, t > 0 { return t }
            return referencePrice
        case .market:
            return referencePrice
        }
    }

    /// 止损距离比例（仅当止损价方向合理时返回正数，例如 0.025 表示 2.5%）
    private var validStopLossDistanceRatio: Double? {
        guard let sl = parsedSL, sl > 0, effectivePrice > 0 else { return nil }
        if side == .buy {
            guard sl < effectivePrice else { return nil }
            return (effectivePrice - sl) / effectivePrice
        } else {
            guard sl > effectivePrice else { return nil }
            return (sl - effectivePrice) / effectivePrice
        }
    }

    /// 止盈距离比例（仅当止盈价方向合理时返回正数）
    private var validTakeProfitDistanceRatio: Double? {
        guard let tp = parsedTP, tp > 0, effectivePrice > 0 else { return nil }
        if side == .buy {
            guard tp > effectivePrice else { return nil }
            return (tp - effectivePrice) / effectivePrice
        } else {
            guard tp < effectivePrice else { return nil }
            return (effectivePrice - tp) / effectivePrice
        }
    }

    /// 估算逐仓参考强平价（按 0.5% 近似维持保证金率，供下单前风险直觉参考）
    private var estimatedLiquidationPrice: Double? {
        guard isDerivative, effectivePrice > 0, leverage >= 1 else { return nil }
        let mmr = 0.005
        let factor = max((1.0 / Double(leverage)) - mmr, 0.002)
        if side == .buy {
            let liq = effectivePrice * (1.0 - factor)
            return liq > 0 ? liq : nil
        } else {
            return effectivePrice * (1.0 + factor)
        }
    }

    /// 统一解析当前用户输入为（名义价值、直接覆盖数量、展示摘要）
    private var resolvedOrderEstimate: (notionalUSD: Double, overrideQty: Double?, sizeText: String, marginRequired: Double)? {
        guard let input = parsedInputValue, input > 0, effectivePrice > 0 else { return nil }

        if isSpotSellByBase {
            let alignedQty = spec?.alignedSize(rawQuantity: input, allowMinFallback: false)
            let finalQty = alignedQty?.numericSize ?? input
            let qtyText = alignedQty?.sizeString ?? plainNumber(input)
            let notional = finalQty * effectivePrice
            return (notional, input, "\(qtyText) \(asset.symbol)", notional)
        }

        if isDerivative == false {
            if orderType == .market || (orderType == .trigger && parsedLimitPrice == nil) {
                let estCoin = input / effectivePrice
                return (input, nil, "约 \(MarketFormatter.price(estCoin, includeSymbol: false)) \(asset.symbol)", input)
            }
            if let spec, let aligned = spec.alignedOrderSize(fromNotionalUSD: input, referencePrice: effectivePrice) {
                return (aligned.actualNotionalUSD, nil, "\(aligned.sizeString) \(asset.symbol)", aligned.actualNotionalUSD)
            }
            return (input, nil, "约 \(MarketFormatter.price(input / effectivePrice, includeSymbol: false)) \(asset.symbol)", input)
        }

        let lev = Double(max(leverage, 1))
        switch contractAmountMode {
        case .marginUSD:
            let targetNotional = input * lev
            if let spec, let aligned = spec.alignedOrderSize(fromNotionalUSD: targetNotional, referencePrice: effectivePrice) {
                return (aligned.actualNotionalUSD, nil, "\(aligned.sizeString) 张", aligned.actualNotionalUSD / lev)
            }
            return (targetNotional, nil, "约 \(MarketFormatter.price(targetNotional / effectivePrice, includeSymbol: false)) \(asset.symbol)", input)
        case .riskBudget:
            guard let slRatio = validStopLossDistanceRatio, slRatio > 0.0005 else { return nil }
            let targetNotional = input / slRatio
            if let spec, let aligned = spec.alignedOrderSize(fromNotionalUSD: targetNotional, referencePrice: effectivePrice) {
                return (aligned.actualNotionalUSD, nil, "\(aligned.sizeString) 张", aligned.actualNotionalUSD / lev)
            }
            return (targetNotional, nil, "约 \(MarketFormatter.price(targetNotional / effectivePrice, includeSymbol: false)) \(asset.symbol)", targetNotional / lev)
        case .notionalUSD:
            if let spec, let aligned = spec.alignedOrderSize(fromNotionalUSD: input, referencePrice: effectivePrice) {
                return (aligned.actualNotionalUSD, nil, "\(aligned.sizeString) 张", aligned.actualNotionalUSD / lev)
            }
            return (input, nil, "约 \(MarketFormatter.price(input / effectivePrice, includeSymbol: false)) \(asset.symbol)", input / lev)
        case .contracts:
            let unitNotional = spec?.unitNotionalUSD(referencePrice: effectivePrice) ?? effectivePrice
            let aligned = spec?.alignedSize(rawQuantity: input, allowMinFallback: false)
            let finalQty = aligned?.numericSize ?? input
            let qtyText = aligned?.sizeString ?? plainNumber(input)
            let notional = finalQty * unitNotional
            return (notional, input, "\(qtyText) 张", notional / lev)
        }
    }

    private var maxAllowedLeverage: Int {
        max(Int((spec?.maxLeverage ?? 50).rounded(.down)), 1)
    }

    private var leveragePresets: [Int] {
        [3, 5, 10, 20, 50].filter { $0 <= maxAllowedLeverage }
    }

    var body: some View {
        NavigationStack {
            Group {
                if tradingStore.config.tradingEnabled == false {
                    tradingDisabledPlaceholder
                } else if accounts.isEmpty {
                    noOKXAccountPlaceholder
                } else if isConfirmingStep {
                    confirmationStepView
                } else {
                    orderFormView
                }
            }
            .navigationTitle(isConfirmingStep ? "二次确认下单" : "快捷下单 · \(asset.pairLabel)")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(isConfirmingStep ? "返回修改" : "取消") {
                        if isConfirmingStep {
                            withAnimation(.easeInOut(duration: 0.16)) { isConfirmingStep = false }
                        } else {
                            dismiss()
                        }
                    }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 430, idealWidth: 460, minHeight: 560, idealHeight: 640)
        #endif
        .onAppear {
            selectedAccountID = accounts.first?.id
            if limitPriceText.isEmpty && referencePrice > 0 {
                limitPriceText = plainNumber(referencePrice)
            }
            Task {
                await loadSpec()
                await syncCurrentLeverage()
            }
        }
        .onChange(of: selectedAccountID) { _, _ in
            Task { await syncCurrentLeverage() }
        }
        .onChange(of: marginMode) { _, _ in
            Task { await syncCurrentLeverage() }
        }
        .onChange(of: side) { _, _ in
            // 现货在买入(USDT)与卖出(基础币)间切换时清空数量输入，避免误把 USDT 当币数卖出
            if isDerivative == false {
                amountInputText = ""
            }
        }
        .onChange(of: contractAmountMode) { _, newMode in
            amountInputText = ""
            if newMode == .riskBudget {
                showTPSL = true
            }
        }
        .onChange(of: orderType) { _, newType in
            if newType == .trigger {
                if triggerPriceText.isEmpty && referencePrice > 0 {
                    let defaultOffset = side == .buy ? 1.01 : 0.99
                    triggerPriceText = spec?.alignedPrice(referencePrice * defaultOffset) ?? plainNumber(referencePrice * defaultOffset)
                }
                limitPriceText = ""
            } else if newType == .limit && limitPriceText.isEmpty && referencePrice > 0 {
                limitPriceText = spec?.alignedPrice(referencePrice) ?? plainNumber(referencePrice)
            }
        }
    }

    // MARK: 未开启交易 / 无可用账户提示

    private var tradingDisabledPlaceholder: some View {
        VStack(spacing: 14) {
            Image(systemName: "lock.shield.fill")
                .font(.system(size: 40))
                .foregroundStyle(.orange)
            Text("交易模式尚未开启")
                .font(.headline)
            Text("出于资金安全考虑，应用默认保持只读状态。请在「设置 → 交易与安全」中手动开启 OKX 交易功能，并可先勾选「仅模拟盘交易」进行测试。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
            Button("前往设置开启") {
                dismiss()
                onOpenTradingSettings()
            }
            .buttonStyle(.borderedProminent)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var noOKXAccountPlaceholder: some View {
        VStack(spacing: 14) {
            Image(systemName: "wallet.bifold")
                .font(.system(size: 40))
                .foregroundStyle(.secondary)
            Text(tradingStore.config.preferSimulatedOnly ? "未找到 OKX 模拟盘账户" : "未找到可用的 OKX 账户")
                .font(.headline)
            Text(
                tradingStore.config.preferSimulatedOnly
                    ? "当前已开启「仅模拟盘交易」保护锁，请先在设置中绑定一个勾选了「模拟盘」的 OKX API Key，或关闭模拟盘锁。"
                    : "请先在「设置 → 账户」中绑定具备「交易」权限的 OKX API Key（严禁勾选提币权限）。"
            )
            .font(.caption)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 24)
            Button("前往账户设置") {
                dismiss()
                onOpenTradingSettings()
            }
            .buttonStyle(.borderedProminent)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: 下单填写表单

    private var orderFormView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 13) {
                if let acc = selectedAccount {
                    accountHeaderBar(acc)
                }

                HStack(spacing: 8) {
                    sideButton(.buy, color: settings.upColor)
                    sideButton(.sell, color: settings.downColor)
                }

                // 委托类型 + 合约仓位模式/杠杆
                VStack(alignment: .leading, spacing: 10) {
                    Picker("委托类型", selection: $orderType) {
                        ForEach(TradeOrderType.allCases) { type in
                            Text(type.label).tag(type)
                        }
                    }
                    .pickerStyle(.segmented)

                    if isDerivative {
                        HStack(spacing: 10) {
                            Picker("仓位模式", selection: $marginMode) {
                                ForEach(TradeMarginMode.allCases) { mode in
                                    Text(mode.label).tag(mode)
                                }
                            }
                            .pickerStyle(.segmented)
                            .frame(maxWidth: 140)

                            Spacer()

                            HStack(spacing: 6) {
                                Button {
                                    leverage = max(1, leverage - 1)
                                } label: {
                                    Image(systemName: "minus.circle.fill")
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)

                                Text("\(leverage)x")
                                    .font(.caption.weight(.bold))
                                    .monospacedDigit()
                                    .foregroundStyle(Color.accentColor)
                                    .frame(minWidth: 32)

                                Button {
                                    leverage = min(maxAllowedLeverage, leverage + 1)
                                } label: {
                                    Image(systemName: "plus.circle.fill")
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        HStack(spacing: 6) {
                            ForEach(leveragePresets, id: \.self) { lev in
                                Button {
                                    leverage = lev
                                } label: {
                                    Text("\(lev)x")
                                        .font(.caption.weight(.semibold))
                                        .monospacedDigit()
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 5)
                                        .background(
                                            leverage == lev ? Color.accentColor : Color.primary.opacity(0.08),
                                            in: RoundedRectangle(cornerRadius: 7)
                                        )
                                        .foregroundStyle(leverage == lev ? .white : .primary)
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        if let syncedLeverageNote {
                            Text(syncedLeverageNote)
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                    }
                }
                .padding(12)
                .background(cardBackground, in: RoundedRectangle(cornerRadius: 12))

                // 委托价格 + 数量输入（支持合约三模式 / 现货按币数卖）
                VStack(alignment: .leading, spacing: 10) {
                    if orderType == .trigger {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text("突破触发价 (USDT)")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.orange)
                                Spacer()
                                if referencePrice > 0 {
                                    Text("现价 \(MarketFormatter.price(referencePrice))")
                                        .font(.caption2)
                                        .monospacedDigit()
                                        .foregroundStyle(.tertiary)
                                }
                            }
                            numericTextField(side == .buy ? "价格突破此价追多/买入" : "价格跌破此价追空/卖出", text: $triggerPriceText)

                            if referencePrice > 0 {
                                HStack(spacing: 5) {
                                    ForEach([(-0.02, "-2%"), (-0.01, "-1%"), (0.01, "+1%"), (0.02, "+2%")], id: \.1) { offset, label in
                                        Button {
                                            let target = referencePrice * (1 + offset)
                                            triggerPriceText = spec?.alignedPrice(target) ?? plainNumber(target)
                                        } label: {
                                            Text(label)
                                                .font(.caption2.weight(.semibold))
                                                .monospacedDigit()
                                                .frame(maxWidth: .infinity)
                                                .padding(.vertical, 4)
                                                .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
                                                .foregroundStyle(.orange)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }

                            Picker("触发基准", selection: $triggerPriceType) {
                                ForEach(TriggerPriceType.allCases) { item in
                                    Text(item.label).tag(item)
                                }
                            }
                            .pickerStyle(.segmented)

                            numericTextField("触发后委托价（留空则市价立即追单）", text: $limitPriceText)
                        }
                    } else if orderType == .limit {
                        HStack {
                            Text("委托价格 (USDT)")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                            Spacer()
                            if referencePrice > 0 {
                                Text("现价 \(MarketFormatter.price(referencePrice))")
                                    .font(.caption2)
                                    .monospacedDigit()
                                    .foregroundStyle(.tertiary)
                            }
                        }
                        numericTextField("输入限价", text: $limitPriceText)

                        // 限价快捷微调胶囊
                        if referencePrice > 0 {
                            HStack(spacing: 5) {
                                ForEach([(-0.01, "-1%"), (-0.005, "-0.5%"), (0.0, "现价"), (0.005, "+0.5%"), (0.01, "+1%")], id: \.1) { offset, label in
                                    Button {
                                        let target = referencePrice * (1 + offset)
                                        limitPriceText = spec?.alignedPrice(target) ?? plainNumber(target)
                                    } label: {
                                        Text(label)
                                            .font(.caption2.weight(.semibold))
                                            .monospacedDigit()
                                            .frame(maxWidth: .infinity)
                                            .padding(.vertical, 4)
                                            .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 6))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    } else {
                        HStack {
                            Text("委托价格")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text("市价最优成交（参考 \(MarketFormatter.price(referencePrice))）")
                                .font(.caption.weight(.semibold))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                    }

                    Divider()

                    if isDerivative {
                        Picker("下单方式", selection: $contractAmountMode) {
                            ForEach(ContractAmountMode.allCases) { mode in
                                Text(mode.label).tag(mode)
                            }
                        }
                        .pickerStyle(.segmented)
                    }

                    HStack {
                        Text(inputFieldHeaderTitle)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        Spacer()
                        if isSpotSellByBase {
                            Text("可用 \(MarketFormatter.price(availableBaseCoin, includeSymbol: false)) \(asset.symbol)")
                                .font(.caption2)
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        } else {
                            Text("可用 \(MarketFormatter.price(availableUSDT))")
                                .font(.caption2)
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                    }

                    numericTextField(inputFieldPlaceholder, text: $amountInputText)

                    // 快捷比例胶囊（以损定仓模式为固定最大愿亏 USDT 预算）
                    if isDerivative && contractAmountMode == .riskBudget {
                        HStack(spacing: 6) {
                            ForEach([20.0, 50.0, 100.0, 200.0], id: \.self) { lossUSD in
                                Button {
                                    amountInputText = String(format: "%.0f", lossUSD)
                                } label: {
                                    Text("亏 $\(Int(lossUSD))")
                                        .font(.caption2.weight(.semibold))
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 5)
                                        .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
                                        .foregroundStyle(.orange)
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        if validStopLossDistanceRatio == nil {
                            Text("请在下方填入合理的止损价（\(side == .buy ? "做多需低于开仓价" : "做空需高于开仓价")），系统将自动反推仓位。")
                                .font(.caption2)
                                .foregroundStyle(.orange)
                        } else if let slRatio = validStopLossDistanceRatio {
                            Text("止损距离 \(String(format: "%.2f%%", slRatio * 100)) · 命中止损预计亏损 ≈ \(MarketFormatter.price(parsedInputValue ?? 0))")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        HStack(spacing: 6) {
                            ForEach(quickPercentPresets, id: \.self) { pct in
                                Button {
                                    applyQuickPercent(pct)
                                } label: {
                                    Text("\(Int(pct * 100))%")
                                        .font(.caption2.weight(.semibold))
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 5)
                                        .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 6))
                                }
                                .buttonStyle(.plain)
                                .disabled(isSpotSellByBase ? (availableBaseCoin <= 0) : (availableUSDT <= 0))
                            }
                        }
                    }

                    // 实时换算摘要 + 预估强平 & 盈亏比试算
                    if let est = resolvedOrderEstimate {
                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("委托数量：\(est.sizeText)（名义 ≈ \(MarketFormatter.price(est.notionalUSD))）")
                                        .font(.caption2.weight(.medium))
                                        .monospacedDigit()
                                    if isDerivative {
                                        Text("预计占用保证金：≈ \(MarketFormatter.price(est.marginRequired))")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                                if tradingStore.config.maxSingleOrderUSD > 0 {
                                    Text("限额 \(MarketFormatter.price(tradingStore.config.maxSingleOrderUSD))")
                                        .font(.caption2)
                                        .foregroundStyle(est.notionalUSD > tradingStore.config.maxSingleOrderUSD ? MarketColors.red : .secondary)
                                }
                            }

                            if isDerivative {
                                riskMetricsStrip(notionalUSD: est.notionalUSD)
                            }
                        }
                        .padding(.top, 2)
                    }
                }
                .padding(12)
                .background(cardBackground, in: RoundedRectangle(cornerRadius: 12))

                if isDerivative && orderType != .trigger {
                    DisclosureGroup(
                        contractAmountMode == .riskBudget ? "止盈 / 止损（以损定仓必填止损价）" : "开仓附带止盈 / 止损（可选）",
                        isExpanded: $showTPSL
                    ) {
                        VStack(spacing: 8) {
                            numericTextField(side == .buy ? "止盈触发价（高于开仓价，可选）" : "止盈触发价（低于开仓价，可选）", text: $tpPriceText)
                            numericTextField(side == .buy ? "止损触发价（低于开仓价）" : "止损触发价（高于开仓价）", text: $slPriceText)
                        }
                        .padding(.top, 6)
                    }
                    .font(.caption.weight(.semibold))
                    .padding(12)
                    .background(cardBackground, in: RoundedRectangle(cornerRadius: 12))
                }

                if let errorMessage {
                    errorBanner(errorMessage)
                }

                Button {
                    validateAndEnterConfirm()
                } label: {
                    HStack {
                        if isLoadingSpec { ProgressView().controlSize(.small) }
                        Text("预览\(side.label(for: asset.instrumentKind))订单")
                            .font(.headline)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                }
                .buttonStyle(.borderedProminent)
                .tint(side == .buy ? settings.upColor : settings.downColor)
                .disabled(resolvedOrderEstimate == nil || isLoadingSpec)
            }
            .padding(16)
        }
    }

    private var inputFieldHeaderTitle: String {
        if isSpotSellByBase {
            return "卖出数量 (\(asset.symbol))"
        }
        if isDerivative == false {
            return "买入金额 (USDT)"
        }
        return contractAmountMode.label
    }

    private var inputFieldPlaceholder: String {
        if isSpotSellByBase {
            return "输入卖出 \(asset.symbol) 数量"
        }
        if isDerivative == false {
            return "输入 USDT 金额"
        }
        return contractAmountMode.placeholder
    }

    private var quickPercentPresets: [Double] {
        isSpotSellByBase ? [0.25, 0.5, 0.75, 1.0] : [0.1, 0.25, 0.5, 0.8]
    }

    @ViewBuilder
    private func riskMetricsStrip(notionalUSD: Double) -> some View {
        let estLoss = validStopLossDistanceRatio.map { notionalUSD * $0 }
        let estGain = validTakeProfitDistanceRatio.map { notionalUSD * $0 }
        let rr: Double? = {
            guard let gain = estGain, let loss = estLoss, loss > 0 else { return nil }
            return gain / loss
        }()

        HStack(spacing: 8) {
            if let liq = estimatedLiquidationPrice {
                VStack(alignment: .leading, spacing: 1) {
                    Text("逐仓参考强平").font(.system(size: 9)).foregroundStyle(.tertiary)
                    Text(MarketFormatter.price(liq))
                        .font(.caption2.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(.orange)
                }
            }

            if let estLoss {
                VStack(alignment: .leading, spacing: 1) {
                    Text("止损预计").font(.system(size: 9)).foregroundStyle(.tertiary)
                    Text("-\(MarketFormatter.price(estLoss))")
                        .font(.caption2.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(MarketColors.red)
                }
            }

            if let estGain {
                VStack(alignment: .leading, spacing: 1) {
                    Text("止盈预计").font(.system(size: 9)).foregroundStyle(.tertiary)
                    Text("+\(MarketFormatter.price(estGain))")
                        .font(.caption2.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(MarketColors.green)
                }
            }

            Spacer(minLength: 0)

            if let rr {
                let rrColor: Color = rr >= 2.0 ? MarketColors.green : (rr >= 1.0 ? .orange : MarketColors.red)
                VStack(alignment: .trailing, spacing: 1) {
                    Text("盈亏比 R:R").font(.system(size: 9)).foregroundStyle(.tertiary)
                    Text(String(format: "1 : %.2f", rr))
                        .font(.caption2.weight(.bold))
                        .monospacedDigit()
                        .foregroundStyle(rrColor)
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
    }

    private func applyQuickPercent(_ pct: Double) {
        if isSpotSellByBase {
            let rawQty = availableBaseCoin * pct
            let alignedStr = spec?.alignedSize(rawQuantity: rawQty, allowMinFallback: false)?.sizeString ?? plainNumber(rawQty)
            amountInputText = alignedStr
            return
        }

        let lev = Double(isDerivative ? max(leverage, 1) : 1)
        let maxNotional = tradingStore.config.maxSingleOrderUSD

        if isDerivative == false {
            let target = maxNotional > 0 ? min(availableUSDT * pct, maxNotional) : (availableUSDT * pct)
            if target > 0 { amountInputText = String(format: "%.2f", target) }
            return
        }

        switch contractAmountMode {
        case .marginUSD:
            let rawMargin = availableUSDT * pct
            let cappedMargin = maxNotional > 0 ? min(rawMargin, maxNotional / lev) : rawMargin
            if cappedMargin > 0 { amountInputText = String(format: "%.2f", cappedMargin) }
        case .riskBudget:
            break
        case .notionalUSD:
            let rawNotional = availableUSDT * pct * lev
            let capped = maxNotional > 0 ? min(rawNotional, maxNotional) : rawNotional
            if capped > 0 { amountInputText = String(format: "%.2f", capped) }
        case .contracts:
            let rawNotional = availableUSDT * pct * lev
            let capped = maxNotional > 0 ? min(rawNotional, maxNotional) : rawNotional
            if let spec, let aligned = spec.alignedOrderSize(fromNotionalUSD: capped, referencePrice: effectivePrice) {
                amountInputText = aligned.sizeString
            }
        }
    }

    // MARK: 二次确认步

    private var confirmationStepView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let acc = selectedAccount {
                    environmentBanner(isSimulated: acc.isSimulated, accountName: acc.name)
                }

                VStack(alignment: .leading, spacing: 10) {
                    confirmRow("交易标的", "\(asset.pairLabel) (\(asset.instrumentKind.label))")
                    confirmRow(
                        "交易方向",
                        side.label(for: asset.instrumentKind),
                        valueColor: side == .buy ? settings.upColor : settings.downColor
                    )
                    confirmRow(
                        "委托方式",
                        orderType == .market
                            ? "市价最优成交"
                            : (orderType == .limit
                               ? "限价 \(MarketFormatter.price(parsedLimitPrice ?? 0))"
                               : "条件突破触发 \(MarketFormatter.price(parsedTriggerPrice ?? 0))（\(parsedLimitPrice.map { "限价 \(MarketFormatter.price($0))" } ?? "市价追单")）")
                    )
                    if isDerivative {
                        confirmRow("保证金与杠杆", "\(marginMode.label) · \(leverage)x")
                    }
                    if let est = resolvedOrderEstimate {
                        confirmRow("委托数量", est.sizeText)
                        confirmRow("预估名义价值", MarketFormatter.price(est.notionalUSD))
                        if isDerivative {
                            confirmRow("预计占用保证金", MarketFormatter.price(est.marginRequired))
                        }
                    }
                    if let tp = parsedTP, tp > 0 {
                        confirmRow("附带止盈价", MarketFormatter.price(tp), valueColor: MarketColors.green)
                    }
                    if let sl = parsedSL, sl > 0 {
                        confirmRow("附带止损价", MarketFormatter.price(sl), valueColor: MarketColors.red)
                    }
                }
                .padding(14)
                .background(cardBackground, in: RoundedRectangle(cornerRadius: 12))

                if let errorMessage {
                    errorBanner(errorMessage)
                }

                Button {
                    Task { await executeOrder() }
                } label: {
                    HStack(spacing: 6) {
                        if tradingStore.isSubmitting {
                            ProgressView().controlSize(.small)
                        } else if tradingStore.config.requireBiometrics {
                            Image(systemName: "faceid")
                        }
                        Text(tradingStore.config.requireBiometrics
                             ? "通过 \(BiometricAuthorizer.capabilityLabel) 确认下单"
                             : "确认立即提交订单")
                            .font(.headline)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                }
                .buttonStyle(.borderedProminent)
                .tint(side == .buy ? settings.upColor : settings.downColor)
                .disabled(tradingStore.isSubmitting)
            }
            .padding(16)
        }
    }

    // MARK: 子组件与业务逻辑

    private func accountHeaderBar(_ acc: ExchangeAccountProfile) -> some View {
        HStack(spacing: 8) {
            Text(acc.isSimulated ? "模拟盘" : "实盘")
                .font(.caption2.weight(.bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(acc.isSimulated ? Color.orange : MarketColors.red, in: Capsule())

            if accounts.count > 1 {
                Picker("账户", selection: Binding(
                    get: { selectedAccount?.id ?? acc.id },
                    set: { selectedAccountID = $0 }
                )) {
                    ForEach(accounts) { item in
                        Text("\(item.name)\(item.isSimulated ? " (模拟盘)" : "")").tag(item.id)
                    }
                }
                .labelsHidden()
            } else {
                Text("OKX · \(acc.name)")
                    .font(.subheadline.weight(.semibold))
            }
            Spacer()
            if let spec {
                Text("步长 \(spec.lotSzString)")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(cardBackground, in: RoundedRectangle(cornerRadius: 10))
    }

    private func sideButton(_ target: TradeOrderSide, color: Color) -> some View {
        let isSelected = side == target
        return Button {
            side = target
        } label: {
            Text(target.label(for: asset.instrumentKind))
                .font(.subheadline.weight(.bold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 9)
                .background(isSelected ? color : Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
                .foregroundStyle(isSelected ? .white : .primary)
        }
        .buttonStyle(.plain)
    }

    private func loadSpec() async {
        isLoadingSpec = true
        defer { isLoadingSpec = false }
        if let fetched = try? await tradingStore.instrumentSpec(for: asset, accountID: selectedAccount?.id) {
            spec = fetched
            if leverage > Int(fetched.maxLeverage) {
                leverage = max(Int(fetched.maxLeverage), 1)
            }
        }
    }

    private func syncCurrentLeverage() async {
        guard isDerivative, let acc = selectedAccount else { return }
        if let currentLev = await tradingStore.fetchCurrentLeverage(for: asset, marginMode: marginMode, accountID: acc.id) {
            leverage = min(currentLev, maxAllowedLeverage)
            syncedLeverageNote = "已同步 OKX 账户当前\(marginMode.label)杠杆：\(currentLev)x"
        } else {
            syncedLeverageNote = nil
        }
    }

    private func validateAndEnterConfirm() {
        errorMessage = nil
        guard let est = resolvedOrderEstimate, est.notionalUSD > 0 else {
            errorMessage = "请输入有效的下单数量或金额。"
            return
        }
        if orderType == .limit && (parsedLimitPrice ?? 0) <= 0 {
            errorMessage = "限价单必须输入有效的委托价格。"
            return
        }
        if orderType == .trigger && (parsedTriggerPrice ?? 0) <= 0 {
            errorMessage = "条件突破单必须输入有效的触发价格。"
            return
        }
        if tradingStore.config.maxSingleOrderUSD > 0 && est.notionalUSD > tradingStore.config.maxSingleOrderUSD * 1.01 {
            errorMessage = "预估名义价值 \(MarketFormatter.price(est.notionalUSD)) 超出单笔安全上限 \(MarketFormatter.price(tradingStore.config.maxSingleOrderUSD))。"
            return
        }
        withAnimation(.easeInOut(duration: 0.16)) {
            isConfirmingStep = true
        }
    }

    private func executeOrder() async {
        guard let acc = selectedAccount, let est = resolvedOrderEstimate else { return }
        errorMessage = nil
        let req = PlaceOrderRequest(
            accountID: acc.id,
            asset: asset,
            side: side,
            orderType: orderType,
            marginMode: marginMode,
            leverage: leverage,
            notionalUSD: est.notionalUSD,
            overrideQuantity: est.overrideQty,
            limitPrice: (orderType == .limit || orderType == .trigger) ? parsedLimitPrice : nil,
            triggerPrice: orderType == .trigger ? parsedTriggerPrice : nil,
            triggerPriceType: triggerPriceType,
            referencePrice: referencePrice,
            takeProfitPrice: (orderType != .trigger && showTPSL) ? parsedTP : nil,
            stopLossPrice: (orderType != .trigger && showTPSL) ? parsedSL : nil
        )
        do {
            let ordId = try await tradingStore.placeOrder(req)
            onOrderSucceeded("下单成功（\(asset.symbol) \(side.shortLabel(for: asset.instrumentKind))，单号 \(ordId.suffix(6))）")
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

// MARK: - 2. 持仓快捷平仓弹窗（双端复用）

struct ClosePositionSheet: View {
    let position: AccountPositionItem
    let settings: AppSettings
    @Bindable var tradingStore: OKXTradingStore
    let onCloseSucceeded: (String) -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var ratio: Double = 1.0
    @State private var orderType: TradeOrderType = .market
    @State private var limitPriceText: String = ""
    @State private var isConfirming = false
    @State private var errorMessage: String?

    private var accountProfile: ExchangeAccountProfile? {
        tradingStore.allEnabledOKXAccounts.first(where: { $0.id == position.accountID })
    }

    private var parsedLimitPrice: Double? {
        Double(limitPriceText.replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespaces))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    environmentBanner(
                        isSimulated: accountProfile?.isSimulated ?? false,
                        accountName: position.accountName
                    )

                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("\(position.displayPair) · \(position.side.label)单 \(Int(position.leverage.rounded()))x \(position.marginMode)")
                                .font(.subheadline.weight(.bold))
                            Spacer()
                            Text(MarketFormatter.changeAmount(position.unrealizedPnL))
                                .font(.subheadline.weight(.bold))
                                .monospacedDigit()
                                .foregroundStyle(settings.changeColor(for: position.unrealizedPnL))
                        }
                        HStack {
                            Text("开仓 \(MarketFormatter.price(position.entryPrice))")
                            Spacer()
                            Text("标记 \(MarketFormatter.price(position.markPrice))")
                            Spacer()
                            Text("总价值 \(MarketFormatter.price(position.notionalUSD))")
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                    }
                    .padding(12)
                    .background(cardBackground, in: RoundedRectangle(cornerRadius: 12))

                    if isConfirming == false {
                        VStack(alignment: .leading, spacing: 12) {
                            Picker("平仓方式", selection: $orderType) {
                                Text("市价极速平仓").tag(TradeOrderType.market)
                                Text("限价挂单平仓").tag(TradeOrderType.limit)
                            }
                            .pickerStyle(.segmented)

                            if orderType == .limit {
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack {
                                        Text("平仓委托价 (USDT)")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                        Spacer()
                                        Button("填入标记价") {
                                            limitPriceText = plainNumber(position.markPrice)
                                        }
                                        .font(.caption2)
                                        .buttonStyle(.plain)
                                        .foregroundStyle(Color.accentColor)
                                    }
                                    numericTextField("输入限价", text: $limitPriceText)
                                }
                            }

                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text("平仓比例")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                    Text("约平 \(MarketFormatter.price(position.notionalUSD * ratio))")
                                        .font(.caption.weight(.semibold))
                                        .monospacedDigit()
                                }
                                HStack(spacing: 8) {
                                    ForEach([0.25, 0.5, 0.75, 1.0], id: \.self) { item in
                                        let selected = abs(ratio - item) < 0.01
                                        Button {
                                            ratio = item
                                        } label: {
                                            Text("\(Int(item * 100))%")
                                                .font(.caption.weight(.bold))
                                                .frame(maxWidth: .infinity)
                                                .padding(.vertical, 7)
                                                .background(selected ? Color.accentColor : Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                                                .foregroundStyle(selected ? .white : .primary)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                        }
                        .padding(12)
                        .background(cardBackground, in: RoundedRectangle(cornerRadius: 12))

                        if let errorMessage { errorBanner(errorMessage) }

                        Button {
                            errorMessage = nil
                            if orderType == .limit && (parsedLimitPrice ?? 0) <= 0 {
                                errorMessage = "请输入有效的平仓限价。"
                                return
                            }
                            withAnimation(.easeInOut(duration: 0.16)) { isConfirming = true }
                        } label: {
                            Text("下一步：确认平仓 \(Int((ratio * 100).rounded()))%")
                                .font(.headline)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(MarketColors.red)
                    } else {
                        VStack(alignment: .leading, spacing: 8) {
                            confirmRow("平仓标的", "\(position.displayPair) (\(position.side.label)单)")
                            confirmRow("平仓方式", orderType == .market ? "市价成交" : "限价 \(MarketFormatter.price(parsedLimitPrice ?? 0))")
                            confirmRow("平仓比例", "\(Int((ratio * 100).rounded()))%（约 \(MarketFormatter.price(position.notionalUSD * ratio))）")
                            confirmRow("预估实现盈亏", MarketFormatter.changeAmount(position.unrealizedPnL * ratio), valueColor: settings.changeColor(for: position.unrealizedPnL))
                        }
                        .padding(14)
                        .background(cardBackground, in: RoundedRectangle(cornerRadius: 12))

                        if let errorMessage { errorBanner(errorMessage) }

                        Button {
                            Task { await submitClose() }
                        } label: {
                            HStack(spacing: 6) {
                                if tradingStore.isSubmitting {
                                    ProgressView().controlSize(.small)
                                } else if tradingStore.config.requireBiometrics {
                                    Image(systemName: "faceid")
                                }
                                Text(tradingStore.config.requireBiometrics
                                     ? "通过 \(BiometricAuthorizer.capabilityLabel) 确认平仓"
                                     : "确认执行平仓")
                                    .font(.headline)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(MarketColors.red)
                        .disabled(tradingStore.isSubmitting)
                    }
                }
                .padding(16)
            }
            .navigationTitle(isConfirming ? "二次确认平仓" : "快捷平仓 · \(position.displayPair)")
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
        .frame(minWidth: 400, idealWidth: 430, minHeight: 420, idealHeight: 470)
        #endif
        .onAppear {
            limitPriceText = plainNumber(position.markPrice)
        }
    }

    private func submitClose() async {
        errorMessage = nil
        let req = ClosePositionRequest(
            position: position,
            ratio: ratio,
            orderType: orderType,
            limitPrice: orderType == .limit ? parsedLimitPrice : nil
        )
        do {
            try await tradingStore.closePosition(req)
            onCloseSucceeded("已提交平仓：\(position.displayPair) \(Int((ratio * 100).rounded()))%")
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

// MARK: - 3. 持仓止盈止损设置/修改弹窗（双端复用：支持回显已有 TP/SL 并一键替换或撤销）

struct TPSLSheet: View {
    let position: AccountPositionItem
    let existingAlgos: [OKXAlgoOrder]
    let settings: AppSettings
    @Bindable var tradingStore: OKXTradingStore
    let onTPSLSucceeded: (String) -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var tpText = ""
    @State private var slText = ""
    @State private var triggerType: TriggerPriceType = .mark
    @State private var isConfirming = false
    @State private var errorMessage: String?

    init(
        position: AccountPositionItem,
        existingAlgos: [OKXAlgoOrder] = [],
        settings: AppSettings,
        tradingStore: OKXTradingStore,
        onTPSLSucceeded: @escaping (String) -> Void
    ) {
        self.position = position
        self.existingAlgos = existingAlgos
        self.settings = settings
        self.tradingStore = tradingStore
        self.onTPSLSucceeded = onTPSLSucceeded
    }

    private var accountProfile: ExchangeAccountProfile? {
        tradingStore.allEnabledOKXAccounts.first(where: { $0.id == position.accountID })
    }

    private var parsedTP: Double? {
        let t = tpText.replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespaces)
        return t.isEmpty ? nil : Double(t)
    }

    private var parsedSL: Double? {
        let t = slText.replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespaces)
        return t.isEmpty ? nil : Double(t)
    }

    private func estimatedPnL(at targetPrice: Double) -> Double? {
        guard position.entryPrice > 0, position.notionalUSD > 0 else { return nil }
        let ratio = (targetPrice - position.entryPrice) / position.entryPrice
        let signed = position.side == .long ? ratio : -ratio
        return position.notionalUSD * signed
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    environmentBanner(
                        isSimulated: accountProfile?.isSimulated ?? false,
                        accountName: position.accountName
                    )

                    HStack(spacing: 8) {
                        refBox("开仓均价", MarketFormatter.price(position.entryPrice))
                        refBox("当前标记价", MarketFormatter.price(position.markPrice))
                        refBox("预估强平", position.liquidationPrice.map { MarketFormatter.price($0) } ?? "--", accent: .orange)
                    }

                    if existingAlgos.isEmpty == false {
                        HStack(spacing: 8) {
                            Image(systemName: "checkmark.shield.fill")
                                .foregroundStyle(MarketColors.green)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("该仓位当前已有 \(existingAlgos.count) 笔生效中的止盈/止损单")
                                    .font(.caption.weight(.semibold))
                                Text("提交新价将自动撤销旧单并挂出新保护；也可直接撤销现有保护。")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("撤销旧单", role: .destructive) {
                                Task { await cancelExisting() }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                            .disabled(tradingStore.isSubmitting)
                        }
                        .padding(10)
                        .background(MarketColors.green.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
                    }

                    if isConfirming == false {
                        VStack(alignment: .leading, spacing: 12) {
                            VStack(alignment: .leading, spacing: 5) {
                                HStack {
                                    Text("止盈触发价 (USDT)")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(MarketColors.green)
                                    Spacer()
                                    if let tp = parsedTP, let pnl = estimatedPnL(at: tp) {
                                        Text("预计 \(MarketFormatter.changeAmount(pnl))")
                                            .font(.caption2.weight(.semibold))
                                            .monospacedDigit()
                                            .foregroundStyle(settings.changeColor(for: pnl))
                                    }
                                }
                                numericTextField(position.side == .long ? "高于开仓价（留空不设）" : "低于开仓价（留空不设）", text: $tpText)
                            }

                            VStack(alignment: .leading, spacing: 5) {
                                HStack {
                                    Text("止损触发价 (USDT)")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(MarketColors.red)
                                    Spacer()
                                    if let sl = parsedSL, let pnl = estimatedPnL(at: sl) {
                                        Text("预计 \(MarketFormatter.changeAmount(pnl))")
                                            .font(.caption2.weight(.semibold))
                                            .monospacedDigit()
                                            .foregroundStyle(settings.changeColor(for: pnl))
                                    }
                                }
                                numericTextField(position.side == .long ? "低于开仓价（留空不设）" : "高于开仓价（留空不设）", text: $slText)
                            }

                            Picker("触发基准价", selection: $triggerType) {
                                ForEach(TriggerPriceType.allCases) { item in
                                    Text(item.label).tag(item)
                                }
                            }
                            .pickerStyle(.segmented)

                            Text("触发后将以市价全平该方向当前全部持仓（使用 OKX 整仓止盈止损，双向同时设置时自动构成 OCO 互斥单）。")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        .padding(12)
                        .background(cardBackground, in: RoundedRectangle(cornerRadius: 12))

                        if let errorMessage { errorBanner(errorMessage) }

                        Button {
                            errorMessage = nil
                            guard (parsedTP ?? 0) > 0 || (parsedSL ?? 0) > 0 else {
                                errorMessage = "请至少填写止盈价或止损价其中一项。"
                                return
                            }
                            withAnimation(.easeInOut(duration: 0.16)) { isConfirming = true }
                        } label: {
                            Text(existingAlgos.isEmpty ? "下一步：确认止盈止损" : "下一步：替换止盈止损")
                                .font(.headline)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                        }
                        .buttonStyle(.borderedProminent)
                    } else {
                        VStack(alignment: .leading, spacing: 8) {
                            confirmRow("生效仓位", "\(position.displayPair) · \(position.side.label)单（全仓位）")
                            confirmRow("操作方式", existingAlgos.isEmpty ? "新挂整仓止盈止损" : "自动撤旧并挂新保护")
                            confirmRow("触发基准", triggerType.label)
                            confirmRow("止盈触发价", parsedTP.map { MarketFormatter.price($0) } ?? "未设置", valueColor: parsedTP != nil ? MarketColors.green : .secondary)
                            confirmRow("止损触发价", parsedSL.map { MarketFormatter.price($0) } ?? "未设置", valueColor: parsedSL != nil ? MarketColors.red : .secondary)
                            confirmRow("触发执行", "市价全平（reduceOnly）")
                        }
                        .padding(14)
                        .background(cardBackground, in: RoundedRectangle(cornerRadius: 12))

                        if let errorMessage { errorBanner(errorMessage) }

                        Button {
                            Task { await submitTPSL() }
                        } label: {
                            HStack(spacing: 6) {
                                if tradingStore.isSubmitting {
                                    ProgressView().controlSize(.small)
                                } else if tradingStore.config.requireBiometrics {
                                    Image(systemName: "faceid")
                                }
                                Text(tradingStore.config.requireBiometrics
                                     ? "通过 \(BiometricAuthorizer.capabilityLabel) 确认挂单"
                                     : "确认提交止盈止损")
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
            .navigationTitle(isConfirming ? "二次确认止盈止损" : (existingAlgos.isEmpty ? "止盈止损 · \(position.displayPair)" : "修改止盈止损 · \(position.displayPair)"))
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
        .frame(minWidth: 410, idealWidth: 440, minHeight: 460, idealHeight: 520)
        #endif
        .onAppear {
            if tpText.isEmpty, let existingTP = existingAlgos.compactMap(\.tpTriggerPx).first {
                tpText = plainNumber(existingTP)
            }
            if slText.isEmpty, let existingSL = existingAlgos.compactMap(\.slTriggerPx).first {
                slText = plainNumber(existingSL)
            }
        }
    }

    private func refBox(_ title: String, _ value: String, accent: Color? = nil) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption2).foregroundStyle(.tertiary)
            Text(value)
                .font(.caption.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(accent ?? .primary)
                .lineLimit(1)
        }
        .padding(9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBackground, in: RoundedRectangle(cornerRadius: 9))
    }

    private func submitTPSL() async {
        errorMessage = nil
        let req = PlaceTPSLRequest(
            position: position,
            takeProfitPrice: parsedTP,
            stopLossPrice: parsedSL,
            triggerPriceType: triggerType
        )
        do {
            _ = try await tradingStore.replaceTPSL(existingAlgos: existingAlgos, request: req)
            onTPSLSucceeded(existingAlgos.isEmpty ? "已为 \(position.displayPair) 挂出止盈止损单" : "已更新 \(position.displayPair) 止盈止损单")
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func cancelExisting() async {
        errorMessage = nil
        do {
            try await tradingStore.cancelAlgoOrdersForPosition(existingAlgos, pair: position.displayPair)
            onTPSLSucceeded("已撤销 \(position.displayPair) 原止盈止损单")
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

// MARK: - 4. 持仓卡片 TP/SL 保护状态胶囊条（双端复用）

struct PositionTPSLBadgeRow: View {
    let algos: [OKXAlgoOrder]
    let canEdit: Bool
    let onTapEdit: () -> Void

    private var tpPrice: Double? { algos.compactMap(\.tpTriggerPx).first }
    private var slPrice: Double? { algos.compactMap(\.slTriggerPx).first }

    var body: some View {
        Button {
            if canEdit { onTapEdit() }
        } label: {
            HStack(spacing: 6) {
                if tpPrice != nil || slPrice != nil {
                    Image(systemName: "shield.checkered")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(MarketColors.green)
                    if let tp = tpPrice {
                        Text("止盈 \(MarketFormatter.price(tp))")
                            .foregroundStyle(MarketColors.green)
                    }
                    if let sl = slPrice {
                        Text("止损 \(MarketFormatter.price(sl))")
                            .foregroundStyle(MarketColors.red)
                    }
                    Spacer()
                    if canEdit {
                        Text("修改")
                            .foregroundStyle(Color.accentColor)
                    }
                } else {
                    Image(systemName: "exclamationmark.shield")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.orange)
                    Text("未设止盈止损")
                        .foregroundStyle(.orange)
                    Spacer()
                    if canEdit {
                        Text("去设置")
                            .foregroundStyle(Color.accentColor)
                    }
                }
            }
            .font(.system(size: 10.5, weight: .medium))
            .monospacedDigit()
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(
                (tpPrice != nil || slPrice != nil ? MarketColors.green : Color.orange).opacity(0.08),
                in: RoundedRectangle(cornerRadius: 7)
            )
        }
        .buttonStyle(.plain)
        .disabled(canEdit == false)
    }
}

// MARK: - 5. K 线详情页内嵌「当前标的持仓与挂单」一体化卡片（双端复用）

struct AssetPositionAndOrdersCard: View {
    let asset: CryptoAsset
    @Bindable var tradingStore: OKXTradingStore
    let settings: AppSettings
    let onClosePosition: (AccountPositionItem) -> Void
    let onEditTPSL: (AccountPositionItem) -> Void
    var onTrailingStop: ((AccountPositionItem) -> Void)? = nil
    var onReversePosition: ((AccountPositionItem) -> Void)? = nil
    var onAdjustMargin: ((AccountPositionItem) -> Void)? = nil
    let onShowToast: (String) -> Void

    @State private var amendingOrder: OKXPendingOrder?

    private var positions: [AccountPositionItem] {
        tradingStore.positions(for: asset.id)
    }

    private var pending: [OKXPendingOrder] {
        tradingStore.pendingOrders(for: asset.id)
    }

    private var algos: [OKXAlgoOrder] {
        tradingStore.algoOrders(for: asset.id)
    }

    var body: some View {
        if positions.isEmpty == false || pending.isEmpty == false || algos.isEmpty == false {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("本标的持仓与挂单", systemImage: "briefcase.fill")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        Task { await tradingStore.refreshOrders() }
                    } label: {
                        if tradingStore.isLoadingOrders {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                }

                // 持仓列表
                ForEach(positions) { pos in
                    let sideColor = pos.side == .long ? settings.upColor : settings.downColor
                    let pnlColor = settings.changeColor(for: pos.unrealizedPnL)
                    let posAlgos = tradingStore.algoOrders(for: pos)
                    let canTrade = tradingStore.config.tradingEnabled && pos.exchange == .okx

                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 6) {
                            Text(pos.side.label)
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1.5)
                                .background(sideColor, in: RoundedRectangle(cornerRadius: 4))

                            Text("\(Int(pos.leverage.rounded()))x \(pos.marginMode)")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.secondary)

                            Text("均价 \(MarketFormatter.price(pos.entryPrice))")
                                .font(.caption2)
                                .monospacedDigit()
                                .foregroundStyle(.secondary)

                            Spacer()

                            VStack(alignment: .trailing, spacing: 1) {
                                Text(MarketFormatter.changeAmount(pos.unrealizedPnL))
                                    .font(.caption.weight(.bold))
                                    .monospacedDigit()
                                    .foregroundStyle(pnlColor)
                                Text(MarketFormatter.changePercent(pos.roePercent))
                                    .font(.caption2.weight(.semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(pnlColor)
                            }
                        }

                        if pos.exchange == .okx {
                            PositionTPSLBadgeRow(algos: posAlgos, canEdit: canTrade) {
                                onEditTPSL(pos)
                            }
                        }

                        if canTrade {
                            HStack(spacing: 6) {
                                Button {
                                    onEditTPSL(pos)
                                } label: {
                                    Text(posAlgos.isEmpty ? "止盈止损" : "改TP/SL")
                                        .font(.caption2.weight(.semibold))
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 4)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)

                                if let onTrailingStop {
                                    Button {
                                        onTrailingStop(pos)
                                    } label: {
                                        Text("追踪止损")
                                            .font(.caption2.weight(.semibold))
                                            .frame(maxWidth: .infinity)
                                            .padding(.vertical, 4)
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                }

                                if let onAdjustMargin, pos.rawMarginMode == "isolated" {
                                    Button {
                                        onAdjustMargin(pos)
                                    } label: {
                                        Text("补保证金")
                                            .font(.caption2.weight(.semibold))
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 4)
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                }

                                if let onReversePosition {
                                    Button {
                                        onReversePosition(pos)
                                    } label: {
                                        Text("反手")
                                            .font(.caption2.weight(.semibold))
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 4)
                                    }
                                    .buttonStyle(.bordered)
                                    .tint(.orange)
                                    .controlSize(.small)
                                }

                                Button {
                                    onClosePosition(pos)
                                } label: {
                                    Text("平仓")
                                        .font(.caption2.weight(.bold))
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 4)
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(MarketColors.red)
                                .controlSize(.small)
                            }
                        }
                    }
                    .padding(10)
                    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
                }

                // 当前普通限价委托
                ForEach(pending) { order in
                    HStack(spacing: 8) {
                        Text(order.directionLabel)
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(order.isBuySide ? settings.upColor : settings.downColor, in: RoundedRectangle(cornerRadius: 4))

                        Text("限价 \(MarketFormatter.price(order.price)) · 量 \(MarketFormatter.price(order.size, includeSymbol: false))")
                            .font(.caption2.weight(.medium))
                            .monospacedDigit()
                            .lineLimit(1)

                        Spacer()

                        if AppDistributionMode.isAppStoreReadOnly == false {
                            Button("改价") {
                                amendingOrder = order
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                            .disabled(tradingStore.config.tradingEnabled == false || tradingStore.isSubmitting)

                            Button("撤单") {
                                Task {
                                    do {
                                        try await tradingStore.cancelOrder(order)
                                        onShowToast("已撤销挂单")
                                    } catch {
                                        onShowToast(error.localizedDescription)
                                    }
                                }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                            .tint(MarketColors.red)
                            .disabled(tradingStore.config.tradingEnabled == false || tradingStore.isSubmitting)
                        }
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 7)
                    .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 8))
                }
            }
            .padding(12)
            .background(cardBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .sheet(item: $amendingOrder) { order in
                AmendOrderSheet(order: order, tradingStore: tradingStore) { msg in
                    onShowToast(msg)
                }
            }
        }
    }
}

// MARK: - 6. 当前委托列表与撤单组件（供资产页双端复用）

struct OpenOrdersSectionView: View {
    @Bindable var tradingStore: OKXTradingStore
    let selectedAccountID: UUID?
    let settings: AppSettings
    let onShowToast: (String) -> Void

    @State private var confirmCancelAll = false
    @State private var amendingOrder: OKXPendingOrder?

    private var pending: [OKXPendingOrder] {
        tradingStore.pendingOrders(accountID: selectedAccountID)
    }

    private var algos: [OKXAlgoOrder] {
        tradingStore.algoOrders(accountID: selectedAccountID)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("共 \(pending.count + algos.count) 笔挂单")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()

                Button {
                    Task { await tradingStore.refreshOrders() }
                } label: {
                    if tradingStore.isLoadingOrders {
                        ProgressView().controlSize(.mini)
                    } else {
                        Label("刷新", systemImage: "arrow.clockwise")
                            .font(.caption)
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)

                if pending.isEmpty == false || algos.isEmpty == false {
                    Button("一键全撤", role: .destructive) {
                        confirmCancelAll = true
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .disabled(tradingStore.config.tradingEnabled == false || tradingStore.isSubmitting)
                }
            }

            if let err = tradingStore.lastOrdersError {
                errorBanner(err)
            }

            if pending.isEmpty && algos.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "doc.text.magnifyingglass")
                        .font(.title2)
                        .foregroundStyle(.tertiary)
                    Text("当前暂无未成交委托或止盈止损单")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 28)
            } else {
                if pending.isEmpty == false {
                    Text("普通委托 (\(pending.count))")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    ForEach(pending) { order in
                        pendingOrderRow(order)
                    }
                }

                if algos.isEmpty == false {
                    Text("止盈止损策略单 (\(algos.count))")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.top, pending.isEmpty ? 0 : 4)
                    ForEach(algos) { order in
                        algoOrderRow(order)
                    }
                }
            }
        }
        .alert("确认一键全撤？", isPresented: $confirmCancelAll) {
            Button("取消", role: .cancel) {}
            Button("确认撤单", role: .destructive) {
                Task {
                    do {
                        try await tradingStore.cancelAllOrders(accountID: selectedAccountID)
                        onShowToast("已撤销全部未成交委托")
                    } catch {
                        onShowToast(error.localizedDescription)
                    }
                }
            }
        } message: {
            Text("将撤销当前筛选范围内全部 \(pending.count + algos.count) 笔普通委托及止盈止损单。")
        }
        .sheet(item: $amendingOrder) { order in
            AmendOrderSheet(order: order, tradingStore: tradingStore) { msg in
                onShowToast(msg)
            }
        }
    }

    private func pendingOrderRow(_ order: OKXPendingOrder) -> some View {
        let dirColor = order.isBuySide ? settings.upColor : settings.downColor
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    Text(order.displayPair)
                        .font(.subheadline.weight(.bold))
                    Text(order.directionLabel)
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(dirColor, in: RoundedRectangle(cornerRadius: 4))
                    if order.isSimulated {
                        Text("模拟盘")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(.orange)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.orange.opacity(0.15), in: RoundedRectangle(cornerRadius: 4))
                    }
                }

                HStack(spacing: 10) {
                    Text("委托价 \(MarketFormatter.price(order.price))")
                    Text("数量 \(MarketFormatter.price(order.size, includeSymbol: false))")
                    if order.filledSize > 0 {
                        Text("已成 \(MarketFormatter.price(order.filledSize, includeSymbol: false))")
                    }
                }
                .font(.caption2)
                .monospacedDigit()
                .foregroundStyle(.secondary)

                Text("\(order.accountName) · \(MarketFormatter.clockTime(order.createdAt))")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }

            Spacer()

            HStack(spacing: 6) {
                Button("改价") {
                    amendingOrder = order
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(tradingStore.config.tradingEnabled == false || tradingStore.isSubmitting)

                Button("撤单") {
                    Task {
                        do {
                            try await tradingStore.cancelOrder(order)
                            onShowToast("已撤单：\(order.displayPair)")
                        } catch {
                            onShowToast(error.localizedDescription)
                        }
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .tint(MarketColors.red)
                .disabled(tradingStore.config.tradingEnabled == false || tradingStore.isSubmitting)
            }
        }
        .padding(11)
        .background(cardBackground, in: RoundedRectangle(cornerRadius: 11))
    }

    private func algoOrderRow(_ order: OKXAlgoOrder) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    Text(order.displayPair)
                        .font(.subheadline.weight(.bold))
                    Text(order.directionLabel)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Color.orange.opacity(0.16), in: RoundedRectangle(cornerRadius: 4))
                    if order.isSimulated {
                        Text("模拟盘")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(.orange)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.orange.opacity(0.15), in: RoundedRectangle(cornerRadius: 4))
                    }
                }

                HStack(spacing: 10) {
                    if let trig = order.triggerPx {
                        Text("触发价 \(MarketFormatter.price(trig))")
                            .foregroundStyle(.orange)
                        Text(order.orderPx.map { "限价 \(MarketFormatter.price($0))" } ?? "市价追单")
                            .foregroundStyle(.secondary)
                    }
                    if let cb = order.callbackRatio {
                        Text("追踪回调 \(String(format: "%.2f%%", cb * 100))")
                            .foregroundStyle(.purple)
                    }
                    if let act = order.activePx {
                        Text("激活 \(MarketFormatter.price(act))")
                            .foregroundStyle(.secondary)
                    }
                    if let tp = order.tpTriggerPx {
                        Text("止盈 \(MarketFormatter.price(tp))")
                            .foregroundStyle(MarketColors.green)
                    }
                    if let sl = order.slTriggerPx {
                        Text("止损 \(MarketFormatter.price(sl))")
                            .foregroundStyle(MarketColors.red)
                    }
                    if order.closeFraction == "1" {
                        Text("整仓市价")
                            .foregroundStyle(.secondary)
                    }
                }
                .font(.caption2.weight(.medium))
                .monospacedDigit()

                Text("\(order.accountName) · \(MarketFormatter.clockTime(order.createdAt))")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }

            Spacer()

            Button("撤销") {
                Task {
                    do {
                        try await tradingStore.cancelAlgoOrder(order)
                        onShowToast("已撤销止盈止损：\(order.displayPair)")
                    } catch {
                        onShowToast(error.localizedDescription)
                    }
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .tint(MarketColors.red)
            .disabled(tradingStore.config.tradingEnabled == false || tradingStore.isSubmitting)
        }
        .padding(11)
        .background(cardBackground, in: RoundedRectangle(cornerRadius: 11))
    }
}

// MARK: - 7. 交易与安全设置区（双端复用）

struct TradingSecuritySettingsContent: View {
    @Bindable var tradingStore: OKXTradingStore

    @State private var maxOrderInput = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle(isOn: $tradingStore.config.tradingEnabled) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("启用 OKX 交易下单与平仓")
                        .font(.subheadline.weight(.semibold))
                    Text("默认关闭保持只读安全；开启后可在持仓卡平仓/设止盈止损，并在 K 线页快捷下单。")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            if tradingStore.config.tradingEnabled {
                Divider()

                Toggle(isOn: $tradingStore.config.preferSimulatedOnly) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("仅允许 OKX 模拟盘交易（推荐先开启测试）")
                            .font(.subheadline.weight(.medium))
                        Text("开启后强制拦截所有实盘账户的下单与平仓请求，防止误切实盘。")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }

                Toggle(isOn: $tradingStore.config.requireBiometrics) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("提交前要求 \(BiometricAuthorizer.capabilityLabel) 验证")
                            .font(.subheadline.weight(.medium))
                        Text("下单、平仓、挂止盈止损及撤单前弹出系统生物识别确认。")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("单笔开仓最大金额上限 (USDT)")
                            .font(.caption.weight(.semibold))
                        Spacer()
                        Text(tradingStore.config.maxSingleOrderUSD > 0
                             ? MarketFormatter.price(tradingStore.config.maxSingleOrderUSD)
                             : "不限")
                            .font(.caption.weight(.bold))
                            .monospacedDigit()
                            .foregroundStyle(Color.accentColor)
                    }

                    HStack(spacing: 6) {
                        ForEach([200.0, 500.0, 1000.0, 5000.0, 0.0], id: \.self) { val in
                            let selected = abs(tradingStore.config.maxSingleOrderUSD - val) < 0.01
                            Button {
                                tradingStore.config.maxSingleOrderUSD = val
                                maxOrderInput = val > 0 ? String(format: "%.0f", val) : "0"
                            } label: {
                                Text(val > 0 ? "$\(Int(val))" : "不限")
                                    .font(.caption2.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 5)
                                    .background(selected ? Color.accentColor : Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                                    .foregroundStyle(selected ? .white : .primary)
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    HStack(spacing: 8) {
                        numericTextField("自定义金额上限（0 表示不限）", text: $maxOrderInput)
                        Button("应用") {
                            let cleaned = maxOrderInput.replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespaces)
                            if let val = Double(cleaned), val >= 0 {
                                tradingStore.config.maxSingleOrderUSD = val
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }

                    Text("说明：单笔上限仅限制「开仓下单」；平仓、止盈止损与撤单不受限额阻拦，确保紧急风控畅通。")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "exclamationmark.shield.fill")
                        .foregroundStyle(.orange)
                    Text("安全提示：在 OKX 创建交易 API Key 时，请仅勾选「读取 + 交易」，严禁勾选「提币」，并强烈建议绑定 IP 白名单。")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .padding(9)
                .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
            }
        }
        .onAppear {
            maxOrderInput = tradingStore.config.maxSingleOrderUSD > 0
                ? String(format: "%.0f", tradingStore.config.maxSingleOrderUSD)
                : "0"
        }
    }
}

// MARK: - 跨平台 UI 辅助

private var cardBackground: Color {
    #if os(iOS)
    return Color(.secondarySystemGroupedBackground)
    #else
    return Color.primary.opacity(0.045)
    #endif
}

@ViewBuilder
private func numericTextField(_ placeholder: String, text: Binding<String>) -> some View {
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

private func environmentBanner(isSimulated: Bool, accountName: String) -> some View {
    HStack(spacing: 8) {
        Image(systemName: isSimulated ? "testtube.2" : "exclamationmark.triangle.fill")
            .foregroundStyle(isSimulated ? .orange : MarketColors.red)
        VStack(alignment: .leading, spacing: 1) {
            Text(isSimulated ? "OKX 模拟盘环境 · \(accountName)" : "OKX 实盘真实资金 · \(accountName)")
                .font(.caption.weight(.bold))
                .foregroundStyle(isSimulated ? .orange : MarketColors.red)
            Text(isSimulated ? "当前指令仅发往 OKX 模拟盘，不会影响真实资产。" : "请仔细核对方向、价格与金额，提交后将真实成交。")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        Spacer()
    }
    .padding(10)
    .background((isSimulated ? Color.orange : MarketColors.red).opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
}

private func confirmRow(_ title: String, _ value: String, valueColor: Color? = nil) -> some View {
    HStack {
        Text(title)
            .font(.caption)
            .foregroundStyle(.secondary)
        Spacer()
        Text(value)
            .font(.subheadline.weight(.semibold))
            .monospacedDigit()
            .foregroundStyle(valueColor ?? .primary)
    }
}

private func errorBanner(_ message: String) -> some View {
    HStack(alignment: .top, spacing: 6) {
        Image(systemName: "xmark.octagon.fill")
            .foregroundStyle(MarketColors.red)
        Text(message)
            .font(.caption)
            .foregroundStyle(MarketColors.red)
    }
    .padding(10)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(MarketColors.red.opacity(0.10), in: RoundedRectangle(cornerRadius: 9))
}

private func plainNumber(_ value: Double) -> String {
    guard value > 0, value.isFinite else { return "" }
    if value >= 1000 { return String(format: "%.2f", value) }
    if value >= 1 { return String(format: "%.4f", value) }
    return String(format: "%.6f", value)
}
