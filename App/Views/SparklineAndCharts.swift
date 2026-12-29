import Charts
import SwiftUI
import UIKit

// MARK: - 图表样式

nonisolated enum DetailChartStyle: String, CaseIterable, Identifiable, Sendable {
    case candle
    case area

    var id: String { rawValue }

    var label: String {
        switch self {
        case .candle: return "K线"
        case .area: return "分时"
        }
    }
}

nonisolated enum ChartSubIndicator: String, CaseIterable, Identifiable, Sendable {
    case volume
    case macd
    case rsi

    var id: String { rawValue }

    var label: String {
        switch self {
        case .volume: return "VOL"
        case .macd: return "MACD"
        case .rsi: return "RSI"
        }
    }
}

// MARK: - 24h 价格区间进度条

struct DayRangeBar: View {
    let low: Double
    let high: Double
    let current: Double
    let accent: Color

    var body: some View {
        let span = max(high - low, 0.00000001)
        let ratio = min(max((current - low) / span, 0), 1)

        VStack(spacing: 5) {
            GeometryReader { proxy in
                let width = proxy.size.width
                let knobX = max(5, min(width - 5, width * ratio))
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(.quaternary)
                        .frame(height: 5)

                    Capsule()
                        .fill(accent.opacity(0.78))
                        .frame(width: max(5, knobX), height: 5)

                    Circle()
                        .fill(accent)
                        .frame(width: 10, height: 10)
                        .overlay(Circle().stroke(Color(.systemBackground), lineWidth: 1.8))
                        .offset(x: knobX - 5)
                }
                .frame(maxHeight: .infinity)
            }
            .frame(height: 12)

            HStack {
                Text("24h 低 \(MarketFormatter.price(low))")
                Spacer()
                Text("24h 高 \(MarketFormatter.price(high))")
            }
            .font(.caption2.weight(.medium))
            .monospacedDigit()
            .foregroundStyle(.secondary)
        }
    }
}

// MARK: - K 线交易参考线（持仓均价 / 强平 / 止盈止损 / 限价挂单）

struct ChartTradeOverlayLine: Identifiable, Equatable {
    let id: String
    let label: String
    let price: Double
    let color: Color
    let isDashed: Bool
}

// MARK: - iOS 触控交互式行情图表（K 线 / 分时 / MA7 & MA25 / 手指查价十字光标）

struct InteractiveMarketChart: View {
    /// 主图与成交量副图共用固定 Y 轴标签宽度，保证上下绘图区左右边界 100% 对齐
    private static let yAxisLabelWidth: CGFloat = 56

    let klines: [KlinePoint]
    let interval: KlineInterval
    let isLoading: Bool
    let errorMessage: String?
    let settings: AppSettings
    var overlayLines: [ChartTradeOverlayLine] = []
    let onRetry: () -> Void

    @State private var chartStyle: DetailChartStyle = .candle
    @State private var subIndicator: ChartSubIndicator = .volume
    @State private var showMA = true
    @State private var showEMA = false
    @State private var showBOLL = false
    @State private var showOverlayLines = true
    @State private var visibleCount = 52
    @State private var trailingOffset = 0
    @State private var magnifyStartCount = 52
    @State private var pinchAnchorOffset = 0
    @State private var dragAnchorOffset = 0
    @State private var isLongPressDragging = false
    @State private var selectedPoint: KlinePoint?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            chartToolbar
            crosshairHUD

            if isLoading && klines.isEmpty {
                loadingPlaceholder
            } else if let errorMessage, klines.isEmpty {
                errorPlaceholder(errorMessage)
            } else if visibleKlines.isEmpty {
                loadingPlaceholder
            } else {
                VStack(spacing: 4) {
                    mainPriceChart
                    subIndicatorHeaderBar
                    activeSubChart
                    gestureHintFooter
                }
            }
        }
        .onChange(of: interval) { _, _ in
            selectedPoint = nil
            visibleCount = 52
            magnifyStartCount = 52
            trailingOffset = 0
            isLongPressDragging = false
        }
    }

    private var chartToolbar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 2) {
                ForEach(DetailChartStyle.allCases) { style in
                    Button {
                        withAnimation(.easeInOut(duration: 0.15)) {
                            chartStyle = style
                        }
                    } label: {
                        Text(style.label)
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(
                                RoundedRectangle(cornerRadius: 6)
                                    .fill(chartStyle == style ? Color.accentColor.opacity(0.18) : Color.clear)
                            )
                            .foregroundStyle(chartStyle == style ? Color.accentColor : Color.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(2)
            .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 8))

            if chartStyle == .candle {
                Button {
                    showMA.toggle()
                } label: {
                    HStack(spacing: 4) {
                        Circle().fill(Color.orange).frame(width: 6, height: 6)
                        Text("MA")
                            .font(.caption.weight(.semibold))
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: 6)
                            .fill(showMA ? Color.orange.opacity(0.18) : Color(.tertiarySystemFill))
                    )
                    .foregroundStyle(showMA ? Color.orange : Color.secondary)
                }
                .buttonStyle(.plain)

                iosIndicatorChip(title: "EMA", color: .cyan, isOn: showEMA) { showEMA.toggle() }
                iosIndicatorChip(title: "BOLL", color: .indigo, isOn: showBOLL) { showBOLL.toggle() }
            }

            if overlayLines.isEmpty == false {
                Button {
                    showOverlayLines.toggle()
                } label: {
                    HStack(spacing: 4) {
                        Circle().fill(Color.accentColor).frame(width: 6, height: 6)
                        Text("仓位线")
                            .font(.caption.weight(.semibold))
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: 6)
                            .fill(showOverlayLines ? Color.accentColor.opacity(0.18) : Color(.tertiarySystemFill))
                    )
                    .foregroundStyle(showOverlayLines ? Color.accentColor : Color.secondary)
                }
                .buttonStyle(.plain)
            }

            Spacer()

            HStack(spacing: 8) {
                if trailingOffset > 0 {
                    Button("最新") {
                        withAnimation(.easeOut(duration: 0.16)) { trailingOffset = 0 }
                    }
                    .font(.caption2.weight(.bold))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Color.accentColor.opacity(0.16), in: Capsule())
                    .foregroundStyle(Color.accentColor)
                    .buttonStyle(.plain)
                }

                Button {
                    visibleCount = max(20, Int(Double(visibleCount) * 0.75))
                    magnifyStartCount = visibleCount
                } label: {
                    Image(systemName: "plus.magnifyingglass")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)

                Button {
                    visibleCount = min(max(klines.count, 20), min(160, Int(Double(visibleCount) * 1.3)))
                    magnifyStartCount = visibleCount
                } label: {
                    Image(systemName: "minus.magnifyingglass")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func iosIndicatorChip(title: String, color: Color, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 3) {
                Circle().fill(color).frame(width: 5, height: 5)
                Text(title)
                    .font(.caption2.weight(.semibold))
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(isOn ? color.opacity(0.18) : Color(.tertiarySystemFill))
            )
            .foregroundStyle(isOn ? color : Color.secondary)
        }
        .buttonStyle(.plain)
    }

    /// 手势交互提示与长按拖动状态反馈条
    private var gestureHintFooter: some View {
        HStack(spacing: 6) {
            if isLongPressDragging {
                Image(systemName: "hand.draw.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(.orange)
                Text("正在拖动浏览历史 K 线（左右滑动，松手退出）")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.orange)
            } else {
                Text("双指缩放 · 单指长按或左右拖动看历史 · 轻点查价")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
            }
            Spacer()
            if trailingOffset > 0 {
                Text("回看 -\(trailingOffset) 根")
                    .font(.system(size: 10, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(Color.accentColor)
            }
        }
        .padding(.top, 2)
    }

    private var crosshairHUD: some View {
        Group {
            if let point = selectedPoint ?? visibleKlines.last {
                let change = point.open == 0 ? 0 : ((point.close - point.open) / point.open) * 100
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text(MarketFormatter.chartTimestamp(point.openTime, interval: interval))
                            .foregroundStyle(selectedPoint != nil ? .primary : .secondary)
                        Spacer()
                        Text("涨跌 \(MarketFormatter.changePercent(change))")
                            .foregroundStyle(settings.changeColor(for: change))
                    }
                    HStack(spacing: 10) {
                        hudItem("开", MarketFormatter.price(point.open, includeSymbol: false))
                        hudItem("高", MarketFormatter.price(point.high, includeSymbol: false))
                        hudItem("低", MarketFormatter.price(point.low, includeSymbol: false))
                        hudItem("收", MarketFormatter.price(point.close, includeSymbol: false))
                    }
                }
                .font(.system(size: 11, weight: .medium))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            } else {
                Text("在图表上滑动手指可查看单根 K 线详情")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
    }

    private func hudItem(_ label: String, _ value: String) -> some View {
        HStack(spacing: 2) {
            Text(label).foregroundStyle(.tertiary)
            Text(value).foregroundStyle(.secondary)
        }
    }

    private var mainPriceChart: some View {
        let series = visibleKlines
        let ma7Series = showMA && chartStyle == .candle ? movingAveragePoints(period: 7) : []
        let ma25Series = showMA && chartStyle == .candle ? movingAveragePoints(period: 25) : []
        let ema7Series = showEMA && chartStyle == .candle ? emaPoints(period: 7) : []
        let ema25Series = showEMA && chartStyle == .candle ? emaPoints(period: 25) : []
        let bollSeries = showBOLL && chartStyle == .candle ? bollingerPoints(period: 20, multiplier: 2.0) : []
        let areaTrendColor: Color = {
            guard let first = series.first, let last = series.last else { return settings.upColor }
            return last.close >= first.close ? settings.upColor : settings.downColor
        }()

        return Chart {
            if chartStyle == .candle {
                ForEach(series) { point in
                    RuleMark(
                        x: .value("时间", point.openTime),
                        yStart: .value("低", point.low),
                        yEnd: .value("高", point.high)
                    )
                    .lineStyle(StrokeStyle(lineWidth: 1))
                    .foregroundStyle(settings.candleColor(for: point))

                    RectangleMark(
                        x: .value("时间", point.openTime),
                        yStart: .value("下", bodyLower(for: point)),
                        yEnd: .value("上", bodyUpper(for: point)),
                        width: .fixed(candleWidth)
                    )
                    .foregroundStyle(settings.candleColor(for: point))
                    .cornerRadius(0.8)
                }

                ForEach(ma7Series) { item in
                    LineMark(x: .value("时间", item.time), y: .value("MA7", item.value), series: .value("均线", "MA7"))
                        .foregroundStyle(Color.orange.opacity(0.85))
                        .lineStyle(StrokeStyle(lineWidth: 1.2))
                }

                ForEach(ma25Series) { item in
                    LineMark(x: .value("时间", item.time), y: .value("MA25", item.value), series: .value("均线", "MA25"))
                        .foregroundStyle(Color.purple.opacity(0.85))
                        .lineStyle(StrokeStyle(lineWidth: 1.2))
                }

                ForEach(ema7Series) { item in
                    LineMark(x: .value("时间", item.time), y: .value("EMA7", item.value), series: .value("均线", "EMA7"))
                        .foregroundStyle(Color.cyan.opacity(0.9))
                        .lineStyle(StrokeStyle(lineWidth: 1.2))
                }

                ForEach(ema25Series) { item in
                    LineMark(x: .value("时间", item.time), y: .value("EMA25", item.value), series: .value("均线", "EMA25"))
                        .foregroundStyle(Color.pink.opacity(0.85))
                        .lineStyle(StrokeStyle(lineWidth: 1.2))
                }

                ForEach(bollSeries) { item in
                    AreaMark(
                        x: .value("时间", item.time),
                        yStart: .value("BOLL下", item.lower),
                        yEnd: .value("BOLL上", item.upper)
                    )
                    .foregroundStyle(Color.indigo.opacity(0.08))

                    LineMark(x: .value("时间", item.time), y: .value("BOLL上", item.upper), series: .value("布林", "BOLL_UP"))
                        .foregroundStyle(Color.indigo.opacity(0.75))
                        .lineStyle(StrokeStyle(lineWidth: 0.9, dash: [3, 2]))

                    LineMark(x: .value("时间", item.time), y: .value("BOLL中", item.middle), series: .value("布林", "BOLL_MID"))
                        .foregroundStyle(Color.indigo.opacity(0.88))
                        .lineStyle(StrokeStyle(lineWidth: 0.9))

                    LineMark(x: .value("时间", item.time), y: .value("BOLL下", item.lower), series: .value("布林", "BOLL_LOW"))
                        .foregroundStyle(Color.indigo.opacity(0.75))
                        .lineStyle(StrokeStyle(lineWidth: 0.9, dash: [3, 2]))
                }
            } else {
                ForEach(series) { point in
                    AreaMark(
                        x: .value("时间", point.openTime),
                        yStart: .value("底", yDomain.lowerBound),
                        yEnd: .value("收", point.close)
                    )
                    .interpolationMethod(.monotone)
                    .foregroundStyle(
                        LinearGradient(
                            colors: [areaTrendColor.opacity(0.28), areaTrendColor.opacity(0.01)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )

                    LineMark(x: .value("时间", point.openTime), y: .value("收", point.close))
                        .interpolationMethod(.monotone)
                        .lineStyle(StrokeStyle(lineWidth: 2))
                        .foregroundStyle(areaTrendColor)
                }
            }

            if let last = series.last {
                RuleMark(y: .value("最新价", last.close))
                    .foregroundStyle(Color.secondary.opacity(0.45))
                    .lineStyle(StrokeStyle(lineWidth: 0.8, dash: [3, 3]))
            }

            if showOverlayLines {
                ForEach(overlayLines.filter { yDomain.contains($0.price) }) { line in
                    RuleMark(y: .value(line.label, line.price))
                        .foregroundStyle(line.color.opacity(0.85))
                        .lineStyle(
                            line.isDashed
                                ? StrokeStyle(lineWidth: 1.0, dash: [4, 3])
                                : StrokeStyle(lineWidth: 1.1)
                        )
                        .annotation(position: .top, alignment: .leading, spacing: 2) {
                            Text("\(line.label) \(MarketFormatter.price(line.price, includeSymbol: false))")
                                .font(.system(size: 9, weight: .semibold))
                                .monospacedDigit()
                                .foregroundStyle(.white)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1.5)
                                .background(line.color.opacity(0.88), in: Capsule())
                        }
                }
            }

            if let selectedPoint {
                RuleMark(x: .value("选中时间", selectedPoint.openTime))
                    .foregroundStyle(Color.primary.opacity(0.35))
                    .lineStyle(StrokeStyle(lineWidth: 0.9, dash: [2, 2]))

                RuleMark(y: .value("选中价", selectedPoint.close))
                    .foregroundStyle(Color.primary.opacity(0.28))
                    .lineStyle(StrokeStyle(lineWidth: 0.9, dash: [2, 2]))

                PointMark(x: .value("选中时间", selectedPoint.openTime), y: .value("选中价", selectedPoint.close))
                    .symbolSize(34)
                    .foregroundStyle(settings.candleColor(for: selectedPoint))
            }
        }
        .chartXScale(domain: xDomain)
        .chartYScale(domain: yDomain)
        .chartXAxis(.hidden)
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 4)) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [2, 3]))
                    .foregroundStyle(.quaternary)
                AxisValueLabel {
                    if let price = value.as(Double.self) {
                        Text(MarketFormatter.price(price, includeSymbol: false))
                            .font(.system(size: 9.5, weight: .medium))
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                            .foregroundStyle(.secondary)
                            .frame(width: Self.yAxisLabelWidth, alignment: .trailing)
                    }
                }
            }
        }
        .overlay {
            ChartTouchGestureOverlay(
                trailingAxisReservedWidth: Self.yAxisLabelWidth + 10,
                onPinchBegan: {
                    selectedPoint = nil
                    magnifyStartCount = visibleCount
                    pinchAnchorOffset = trailingOffset
                },
                onPinchChanged: { scale, anchorFraction in
                    guard scale > 0, klines.isEmpty == false else { return }
                    let maxAllowed = min(max(klines.count, 16), 160)
                    let nextCount = min(max(Int((Double(magnifyStartCount) / Double(scale)).rounded()), 16), maxAllowed)
                    let deltaCount = nextCount - magnifyStartCount
                    // 以双指中心为锚点平滑缩放，避免视野突然跳动
                    let rightWeight = max(0.0, min(1.0, 1.0 - Double(anchorFraction)))
                    let nextMaxOffset = max(klines.count - nextCount, 0)
                    let adjustedOffset = pinchAnchorOffset - Int((Double(deltaCount) * rightWeight).rounded())
                    visibleCount = nextCount
                    trailingOffset = min(max(adjustedOffset, 0), nextMaxOffset)
                },
                onPinchEnded: {
                    magnifyStartCount = visibleCount
                },
                onDragBegan: { isLongPress in
                    selectedPoint = nil
                    dragAnchorOffset = trailingOffset
                    if isLongPress {
                        isLongPressDragging = true
                    }
                },
                onDragChanged: { deltaX, plotWidth in
                    guard plotWidth > 1, visibleCount > 0 else { return }
                    let slotWidth = max(plotWidth / CGFloat(visibleCount), 2.5)
                    let deltaBars = Int((deltaX / slotWidth).rounded())
                    // 手指向右拖（deltaX > 0）拉出更早历史 K 线；向左拖回到较新 K 线
                    trailingOffset = min(max(dragAnchorOffset + deltaBars, 0), maxTrailingOffset)
                },
                onDragEnded: {
                    isLongPressDragging = false
                },
                onTapAtFraction: { fraction in
                    guard series.isEmpty == false else { return }
                    let idx = min(max(Int((Double(fraction) * Double(series.count - 1)).rounded()), 0), series.count - 1)
                    let tapped = series[idx]
                    if selectedPoint?.id == tapped.id {
                        selectedPoint = nil
                    } else {
                        selectedPoint = tapped
                    }
                }
            )
        }
        .frame(height: 235)
    }

    private var subIndicatorHeaderBar: some View {
        HStack(spacing: 6) {
            HStack(spacing: 2) {
                ForEach(ChartSubIndicator.allCases) { item in
                    let selected = subIndicator == item
                    Button {
                        withAnimation(.easeInOut(duration: 0.14)) {
                            subIndicator = item
                        }
                    } label: {
                        Text(item.label)
                            .font(.system(size: 10, weight: selected ? .bold : .medium))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(
                                RoundedRectangle(cornerRadius: 5)
                                    .fill(selected ? Color.accentColor.opacity(0.18) : Color.clear)
                            )
                            .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(2)
            .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 6))

            Spacer()

            subIndicatorLegendText
        }
        .padding(.top, 2)
    }

    @ViewBuilder
    private var subIndicatorLegendText: some View {
        let targetTime = selectedPoint?.openTime ?? visibleKlines.last?.openTime
        switch subIndicator {
        case .volume:
            if let pt = selectedPoint ?? visibleKlines.last {
                Text("VOL \(MarketFormatter.compactVolume(pt.volume))")
                    .font(.system(size: 10, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        case .macd:
            let macdSeries = macdPoints()
            let cur = targetTime.flatMap { t in macdSeries.first(where: { $0.time == t }) } ?? macdSeries.last
            if let cur {
                HStack(spacing: 5) {
                    Text("DIF \(compactIndicatorNumber(cur.dif))").foregroundStyle(.orange)
                    Text("DEA \(compactIndicatorNumber(cur.dea))").foregroundStyle(.purple)
                    Text("M \(compactIndicatorNumber(cur.hist))").foregroundStyle(cur.hist >= 0 ? settings.upColor : settings.downColor)
                }
                .font(.system(size: 9.5, weight: .medium))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            }
        case .rsi:
            let r6 = rsiPoints(period: 6)
            let r12 = rsiPoints(period: 12)
            let r24 = rsiPoints(period: 24)
            let v6 = (targetTime.flatMap { t in r6.first(where: { $0.time == t }) } ?? r6.last)?.value
            let v12 = (targetTime.flatMap { t in r12.first(where: { $0.time == t }) } ?? r12.last)?.value
            let v24 = (targetTime.flatMap { t in r24.first(where: { $0.time == t }) } ?? r24.last)?.value
            HStack(spacing: 5) {
                if let v6 { Text(String(format: "R6 %.1f", v6)).foregroundStyle(.orange) }
                if let v12 { Text(String(format: "R12 %.1f", v12)).foregroundStyle(.cyan) }
                if let v24 { Text(String(format: "R24 %.1f", v24)).foregroundStyle(.purple) }
            }
            .font(.system(size: 9.5, weight: .medium))
            .monospacedDigit()
        }
    }

    @ViewBuilder
    private var activeSubChart: some View {
        switch subIndicator {
        case .volume:
            volumeSubChart
        case .macd:
            macdSubChart
        case .rsi:
            rsiSubChart
        }
    }

    private var macdSubChart: some View {
        let series = macdPoints()
        let maxAbs = max(
            series.map { max(abs($0.dif), abs($0.dea), abs($0.hist)) }.max() ?? 1,
            0.0000001
        ) * 1.15
        let domain = (-maxAbs)...maxAbs

        return Chart {
            RuleMark(y: .value("零轴", 0))
                .foregroundStyle(.quaternary)
                .lineStyle(StrokeStyle(lineWidth: 0.6))

            ForEach(series) { pt in
                RectangleMark(
                    x: .value("时间", pt.time),
                    yStart: .value("零", 0),
                    yEnd: .value("柱", pt.hist),
                    width: .fixed(max(candleWidth * 0.78, 1.5))
                )
                .foregroundStyle((pt.hist >= 0 ? settings.upColor : settings.downColor).opacity(0.55))

                LineMark(x: .value("时间", pt.time), y: .value("DIF", pt.dif), series: .value("MACD", "DIF"))
                    .foregroundStyle(Color.orange.opacity(0.9))
                    .lineStyle(StrokeStyle(lineWidth: 1.1))

                LineMark(x: .value("时间", pt.time), y: .value("DEA", pt.dea), series: .value("MACD", "DEA"))
                    .foregroundStyle(Color.purple.opacity(0.85))
                    .lineStyle(StrokeStyle(lineWidth: 1.1))
            }

            if let selectedPoint {
                RuleMark(x: .value("选中时间", selectedPoint.openTime))
                    .foregroundStyle(Color.primary.opacity(0.35))
                    .lineStyle(StrokeStyle(lineWidth: 0.9, dash: [2, 2]))
            }
        }
        .chartXScale(domain: xDomain)
        .chartYScale(domain: domain)
        .chartYAxis {
            AxisMarks(position: .trailing, values: [-maxAbs * 0.75, 0, maxAbs * 0.75]) { value in
                AxisValueLabel {
                    if let v = value.as(Double.self) {
                        Text(abs(v) < 0.0000001 ? "0" : compactIndicatorNumber(v))
                            .font(.system(size: 9, weight: .medium))
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                            .foregroundStyle(.tertiary)
                            .frame(width: Self.yAxisLabelWidth, alignment: .trailing)
                    }
                }
            }
        }
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { value in
                AxisValueLabel {
                    if let date = value.as(Date.self) {
                        Text(MarketFormatter.chartTimestamp(date, interval: interval))
                            .font(.system(size: 9.5))
                            .foregroundStyle(.tertiary)
                    }
                }
            }
        }
        .frame(height: 58)
    }

    private var rsiSubChart: some View {
        let r6 = rsiPoints(period: 6)
        let r12 = rsiPoints(period: 12)
        let r24 = rsiPoints(period: 24)

        return Chart {
            RuleMark(y: .value("超买", 70))
                .foregroundStyle(MarketColors.red.opacity(0.35))
                .lineStyle(StrokeStyle(lineWidth: 0.7, dash: [2, 2]))
            RuleMark(y: .value("超卖", 30))
                .foregroundStyle(MarketColors.green.opacity(0.35))
                .lineStyle(StrokeStyle(lineWidth: 0.7, dash: [2, 2]))

            ForEach(r6) { pt in
                LineMark(x: .value("时间", pt.time), y: .value("RSI6", pt.value), series: .value("RSI", "RSI6"))
                    .foregroundStyle(Color.orange.opacity(0.9))
                    .lineStyle(StrokeStyle(lineWidth: 1.1))
            }
            ForEach(r12) { pt in
                LineMark(x: .value("时间", pt.time), y: .value("RSI12", pt.value), series: .value("RSI", "RSI12"))
                    .foregroundStyle(Color.cyan.opacity(0.9))
                    .lineStyle(StrokeStyle(lineWidth: 1.1))
            }
            ForEach(r24) { pt in
                LineMark(x: .value("时间", pt.time), y: .value("RSI24", pt.value), series: .value("RSI", "RSI24"))
                    .foregroundStyle(Color.purple.opacity(0.85))
                    .lineStyle(StrokeStyle(lineWidth: 1.1))
            }

            if let selectedPoint {
                RuleMark(x: .value("选中时间", selectedPoint.openTime))
                    .foregroundStyle(Color.primary.opacity(0.35))
                    .lineStyle(StrokeStyle(lineWidth: 0.9, dash: [2, 2]))
            }
        }
        .chartXScale(domain: xDomain)
        .chartYScale(domain: 0...100)
        .chartYAxis {
            AxisMarks(position: .trailing, values: [30, 70]) { value in
                AxisValueLabel {
                    if let v = value.as(Double.self) {
                        Text("\(Int(v))")
                            .font(.system(size: 9, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(.tertiary)
                            .frame(width: Self.yAxisLabelWidth, alignment: .trailing)
                    }
                }
            }
        }
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { value in
                AxisValueLabel {
                    if let date = value.as(Date.self) {
                        Text(MarketFormatter.chartTimestamp(date, interval: interval))
                            .font(.system(size: 9.5))
                            .foregroundStyle(.tertiary)
                    }
                }
            }
        }
        .frame(height: 58)
    }

    private var volumeDomain: ClosedRange<Double> {
        let maxVol = visibleKlines.map(\.volume).max() ?? 0
        return 0...max(maxVol * 1.15, 1)
    }

    private var volumeSubChart: some View {
        let series = visibleKlines
        let maxVol = volumeDomain.upperBound
        return Chart {
            // 与主图同样使用 RectangleMark + 相同 xDomain + 相同固定宽度，避免 BarMark 自动 X 轴边距导致错位
            ForEach(series) { point in
                RectangleMark(
                    x: .value("时间", point.openTime),
                    yStart: .value("底", 0),
                    yEnd: .value("量", point.volume),
                    width: .fixed(candleWidth)
                )
                .foregroundStyle(settings.candleColor(for: point).opacity(0.48))
                .cornerRadius(0.6)
            }

            if let selectedPoint {
                RuleMark(x: .value("选中时间", selectedPoint.openTime))
                    .foregroundStyle(Color.primary.opacity(0.35))
                    .lineStyle(StrokeStyle(lineWidth: 0.9, dash: [2, 2]))
            }
        }
        .chartXScale(domain: xDomain)
        .chartYScale(domain: volumeDomain)
        .chartYAxis {
            AxisMarks(position: .trailing, values: [0, maxVol * 0.85]) { value in
                AxisValueLabel {
                    if let vol = value.as(Double.self) {
                        Text(vol <= 0.000001 ? "VOL" : MarketFormatter.compactVolume(vol))
                            .font(.system(size: 9, weight: .medium))
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                            .foregroundStyle(.tertiary)
                            .frame(width: Self.yAxisLabelWidth, alignment: .trailing)
                    }
                }
            }
        }
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { value in
                AxisValueLabel {
                    if let date = value.as(Date.self) {
                        Text(MarketFormatter.chartTimestamp(date, interval: interval))
                            .font(.system(size: 9.5))
                            .foregroundStyle(.tertiary)
                    }
                }
            }
        }
        .frame(height: 52)
    }

    private var loadingPlaceholder: some View {
        RoundedRectangle(cornerRadius: 12)
            .fill(Color(.secondarySystemGroupedBackground))
            .frame(height: 250)
            .overlay {
                VStack(spacing: 8) {
                    ProgressView()
                    Text("加载 K 线行情...")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
    }

    private func errorPlaceholder(_ message: String) -> some View {
        RoundedRectangle(cornerRadius: 12)
            .fill(Color(.secondarySystemGroupedBackground))
            .frame(height: 250)
            .overlay {
                VStack(spacing: 10) {
                    Image(systemName: "chart.xyaxis.line")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button("重新加载", action: onRetry)
                        .buttonStyle(.bordered)
                }
            }
    }

    private var maxTrailingOffset: Int {
        let count = min(max(visibleCount, 16), klines.count)
        return max(klines.count - count, 0)
    }

    private var visibleRange: Range<Int> {
        guard klines.isEmpty == false else { return 0..<0 }
        let count = min(max(visibleCount, 16), klines.count)
        let clampedOffset = min(max(trailingOffset, 0), maxTrailingOffset)
        let end = klines.count - clampedOffset
        let start = max(end - count, 0)
        return start..<end
    }

    private var visibleKlines: [KlinePoint] {
        let range = visibleRange
        guard range.lowerBound < range.upperBound else { return [] }
        return Array(klines[range])
    }

    private var candleWidth: CGFloat {
        let count = max(visibleKlines.count, 1)
        return min(max(240.0 / CGFloat(count), 2.2), 8.5)
    }

    private var xDomain: ClosedRange<Date> {
        guard let first = visibleKlines.first, let last = visibleKlines.last else {
            let now = Date()
            return now...now.addingTimeInterval(Double(interval.rawValue))
        }
        let step = Double(interval.rawValue)
        return first.openTime.addingTimeInterval(-step * 0.6)...last.openTime.addingTimeInterval(step * 0.8)
    }

    private var yDomain: ClosedRange<Double> {
        guard var minVal = visibleKlines.map(\.low).min(),
              var maxVal = visibleKlines.map(\.high).max() else {
            return 0...1
        }
        if showBOLL && chartStyle == .candle {
            let boll = bollingerPoints(period: 20, multiplier: 2.0)
            if let bMin = boll.map(\.lower).min() { minVal = min(minVal, bMin) }
            if let bMax = boll.map(\.upper).max() { maxVal = max(maxVal, bMax) }
        }
        let span = max(maxVal - minVal, maxVal * 0.0005, 0.00000001)
        let padding = span * 0.10
        return (minVal - padding)...(maxVal + padding)
    }

    private var minBodyHeight: Double {
        (yDomain.upperBound - yDomain.lowerBound) * 0.005
    }

    private func bodyLower(for point: KlinePoint) -> Double {
        let low = min(point.open, point.close)
        let high = max(point.open, point.close)
        guard high - low < minBodyHeight else { return low }
        return (low + high) / 2 - minBodyHeight / 2
    }

    private func bodyUpper(for point: KlinePoint) -> Double {
        let low = min(point.open, point.close)
        let high = max(point.open, point.close)
        guard high - low < minBodyHeight else { return high }
        return (low + high) / 2 + minBodyHeight / 2
    }

    private struct MAPoint: Identifiable {
        let time: Date
        let value: Double
        var id: Date { time }
    }

    private func movingAveragePoints(period: Int) -> [MAPoint] {
        guard klines.count >= period else { return [] }
        let range = visibleRange
        var points: [MAPoint] = []
        var sum = 0.0
        for idx in 0..<klines.count {
            sum += klines[idx].close
            if idx >= period { sum -= klines[idx - period].close }
            if idx >= period - 1 && range.contains(idx) {
                points.append(MAPoint(time: klines[idx].openTime, value: sum / Double(period)))
            }
        }
        return points
    }

    private struct BollPoint: Identifiable {
        let time: Date
        let upper: Double
        let middle: Double
        let lower: Double
        var id: Date { time }
    }

    private func emaPoints(period: Int) -> [MAPoint] {
        guard klines.count >= period else { return [] }
        let range = visibleRange
        let alpha = 2.0 / Double(period + 1)
        var ema = klines.prefix(period).map(\.close).reduce(0, +) / Double(period)
        var points: [MAPoint] = []
        for idx in (period - 1)..<klines.count {
            if idx >= period {
                ema = alpha * klines[idx].close + (1.0 - alpha) * ema
            }
            if range.contains(idx) {
                points.append(MAPoint(time: klines[idx].openTime, value: ema))
            }
        }
        return points
    }

    private func bollingerPoints(period: Int, multiplier: Double) -> [BollPoint] {
        guard klines.count >= period else { return [] }
        let range = visibleRange
        var points: [BollPoint] = []
        for idx in (period - 1)..<klines.count where range.contains(idx) {
            let slice = klines[(idx - period + 1)...idx]
            let mean = slice.reduce(0.0) { $0 + $1.close } / Double(period)
            let variance = slice.reduce(0.0) { acc, pt in
                let diff = pt.close - mean
                return acc + diff * diff
            } / Double(period)
            let std = sqrt(max(variance, 0))
            points.append(BollPoint(
                time: klines[idx].openTime,
                upper: mean + multiplier * std,
                middle: mean,
                lower: mean - multiplier * std
            ))
        }
        return points
    }

    private struct MACDPoint: Identifiable {
        let time: Date
        let dif: Double
        let dea: Double
        let hist: Double
        var id: Date { time }
    }

    private func macdPoints(fast: Int = 12, slow: Int = 26, signal: Int = 9) -> [MACDPoint] {
        guard klines.count >= slow else { return [] }
        let range = visibleRange
        let fastAlpha = 2.0 / Double(fast + 1)
        let slowAlpha = 2.0 / Double(slow + 1)
        let sigAlpha = 2.0 / Double(signal + 1)

        var emaFast = klines[0].close
        var emaSlow = klines[0].close
        var dea = 0.0
        var points: [MACDPoint] = []

        for idx in 0..<klines.count {
            let close = klines[idx].close
            if idx > 0 {
                emaFast = fastAlpha * close + (1 - fastAlpha) * emaFast
                emaSlow = slowAlpha * close + (1 - slowAlpha) * emaSlow
            }
            let dif = emaFast - emaSlow
            dea = idx == 0 ? dif : (sigAlpha * dif + (1 - sigAlpha) * dea)
            let hist = (dif - dea) * 2.0
            if idx >= slow - 1 && range.contains(idx) {
                points.append(MACDPoint(time: klines[idx].openTime, dif: dif, dea: dea, hist: hist))
            }
        }
        return points
    }

    private func rsiPoints(period: Int) -> [MAPoint] {
        guard klines.count > period else { return [] }
        let range = visibleRange
        var avgGain = 0.0
        var avgLoss = 0.0
        var points: [MAPoint] = []

        for idx in 1..<klines.count {
            let delta = klines[idx].close - klines[idx - 1].close
            let gain = max(delta, 0)
            let loss = max(-delta, 0)

            if idx <= period {
                avgGain += gain
                avgLoss += loss
                if idx == period {
                    avgGain /= Double(period)
                    avgLoss /= Double(period)
                    let rsi = avgLoss == 0 ? 100.0 : (100.0 - 100.0 / (1.0 + avgGain / avgLoss))
                    if range.contains(idx) {
                        points.append(MAPoint(time: klines[idx].openTime, value: rsi))
                    }
                }
            } else {
                avgGain = (avgGain * Double(period - 1) + gain) / Double(period)
                avgLoss = (avgLoss * Double(period - 1) + loss) / Double(period)
                let rsi = avgLoss == 0 ? 100.0 : (100.0 - 100.0 / (1.0 + avgGain / avgLoss))
                if range.contains(idx) {
                    points.append(MAPoint(time: klines[idx].openTime, value: rsi))
                }
            }
        }
        return points
    }

    private func compactIndicatorNumber(_ value: Double) -> String {
        let absVal = abs(value)
        if absVal >= 100 { return String(format: "%.1f", value) }
        if absVal >= 1 { return String(format: "%.2f", value) }
        if absVal >= 0.01 { return String(format: "%.4f", value) }
        return String(format: "%.5f", value)
    }

    private func nearestPoint(to date: Date, in points: [KlinePoint]) -> KlinePoint? {
        points.min { abs($0.openTime.timeIntervalSince(date)) < abs($1.openTime.timeIntervalSince(date)) }
    }
}

// MARK: - 原生 UIKit K 线手势覆盖层（双指捏合缩放 + 单指长按锁滚动拖动 + 单指水平拖动 + 轻点查价）

private struct ChartTouchGestureOverlay: UIViewRepresentable {
    let trailingAxisReservedWidth: CGFloat
    let onPinchBegan: () -> Void
    let onPinchChanged: (CGFloat, CGFloat) -> Void
    let onPinchEnded: () -> Void
    let onDragBegan: (Bool) -> Void
    let onDragChanged: (CGFloat, CGFloat) -> Void
    let onDragEnded: () -> Void
    let onTapAtFraction: (CGFloat) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        view.isMultipleTouchEnabled = true

        // 1. 双指捏合缩放
        let pinch = UIPinchGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handlePinch(_:)))
        pinch.delegate = context.coordinator
        pinch.cancelsTouchesInView = false

        // 2. 单指长按拖动（0.22s 轻震动反馈并锁死外层 ScrollView，平滑拖动看历史）
        let longPress = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleLongPress(_:)))
        longPress.minimumPressDuration = 0.22
        longPress.allowableMovement = 14
        longPress.numberOfTouchesRequired = 1
        longPress.delegate = context.coordinator

        // 3. 单指直接水平滑动（仅在水平速度显著大于竖向速度时接管，竖滑放行给外层 ScrollView）
        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handlePan(_:)))
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator

        // 4. 单指轻点定位十字光标查价
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
        tap.numberOfTouchesRequired = 1
        tap.delegate = context.coordinator

        view.addGestureRecognizer(pinch)
        view.addGestureRecognizer(longPress)
        view.addGestureRecognizer(pan)
        view.addGestureRecognizer(tap)

        context.coordinator.pinchRecognizer = pinch
        context.coordinator.longPressRecognizer = longPress
        context.coordinator.panRecognizer = pan
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.parent = self
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: ChartTouchGestureOverlay
        weak var pinchRecognizer: UIPinchGestureRecognizer?
        weak var longPressRecognizer: UILongPressGestureRecognizer?
        weak var panRecognizer: UIPanGestureRecognizer?

        private var longPressStartX: CGFloat = 0
        private let haptic = UIImpactFeedbackGenerator(style: .light)

        init(parent: ChartTouchGestureOverlay) {
            self.parent = parent
        }

        private func plotWidth(in view: UIView?) -> CGFloat {
            max((view?.bounds.width ?? 280) - parent.trailingAxisReservedWidth, 80)
        }

        @objc func handlePinch(_ recognizer: UIPinchGestureRecognizer) {
            guard let view = recognizer.view else { return }
            let pWidth = plotWidth(in: view)
            let centerX = recognizer.location(in: view).x
            let anchorFraction = min(max(centerX / pWidth, 0), 1)

            switch recognizer.state {
            case .began:
                parent.onPinchBegan()
            case .changed:
                parent.onPinchChanged(recognizer.scale, anchorFraction)
            case .ended, .cancelled, .failed:
                parent.onPinchEnded()
            default:
                break
            }
        }

        @objc func handleLongPress(_ recognizer: UILongPressGestureRecognizer) {
            guard let view = recognizer.view else { return }
            let locX = recognizer.location(in: view).x
            let pWidth = plotWidth(in: view)

            switch recognizer.state {
            case .began:
                haptic.prepare()
                haptic.impactOccurred()
                longPressStartX = locX
                parent.onDragBegan(true)
            case .changed:
                parent.onDragChanged(locX - longPressStartX, pWidth)
            case .ended, .cancelled, .failed:
                parent.onDragEnded()
            default:
                break
            }
        }

        @objc func handlePan(_ recognizer: UIPanGestureRecognizer) {
            guard let view = recognizer.view else { return }
            let pWidth = plotWidth(in: view)

            switch recognizer.state {
            case .began:
                parent.onDragBegan(false)
            case .changed:
                let tx = recognizer.translation(in: view).x
                parent.onDragChanged(tx, pWidth)
            case .ended, .cancelled, .failed:
                parent.onDragEnded()
            default:
                break
            }
        }

        @objc func handleTap(_ recognizer: UITapGestureRecognizer) {
            guard let view = recognizer.view else { return }
            let pWidth = plotWidth(in: view)
            let x = recognizer.location(in: view).x
            guard x >= 0, x <= pWidth else { return }
            parent.onTapAtFraction(min(max(x / pWidth, 0), 1))
        }

        // MARK: UIGestureRecognizerDelegate

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            if gestureRecognizer === panRecognizer, let pan = gestureRecognizer as? UIPanGestureRecognizer {
                // 如果正在长按拖动或双指缩放，不让普通 pan 抢占
                if let lp = longPressRecognizer, lp.state == .began || lp.state == .changed {
                    return false
                }
                if let pinch = pinchRecognizer, pinch.state == .began || pinch.state == .changed {
                    return false
                }
                let vel = pan.velocity(in: pan.view)
                // 仅在水平滑动分量显著大于竖直滑动时接管，确保外层 ScrollView 竖滑 100% 顺畅
                return abs(vel.x) > abs(vel.y) * 1.15
            }
            return true
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            // 双指缩放、单指长按拖动和水平滑动激活时，锁定外层 ScrollView 避免画面抖动
            if gestureRecognizer === longPressRecognizer || gestureRecognizer === pinchRecognizer || gestureRecognizer === panRecognizer {
                return false
            }
            return false
        }
    }
}
