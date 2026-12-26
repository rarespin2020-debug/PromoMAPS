import Foundation
import AVFoundation
import CoreGraphics
import CoreText
import ImageIO
import UniformTypeIdentifiers

// PromoMAPS ReelFactory — Stage 2 (`build`) — Editorial Motion Design Edition
// Usage: render_reel <plan_week.json> <day_index> <A|B|C|ALL> <output_dir>

struct HookSpec: Decodable {
    let archetype: String
    let headline: String
    let subline: String
    let caption_words: [String]
}

struct DealSpec: Decodable {
    let chain: String
    let title: String
    let promo_price: String
    let regular_price: String
    let discount_pct: Int
    let savings_val: Double
    let savings: String
}

struct OfferSpec: Decodable {
    let headline: String
    let subline: String
    let url_display: String
}

struct ReelSpec: Decodable {
    let day_index: Int
    let day_name: String
    let date: String
    let hooks: [String: HookSpec]
    let story: [DealSpec]
    let offer: OfferSpec
}

struct PlanSpec: Decodable {
    let brand: String
    let reels: [ReelSpec]
}

let W = 1080
let H = 1920
let FPS: Int32 = 30
let DURATION: Double = 12.0
let TOTAL_FRAMES = Int(Double(FPS) * DURATION)

func hexColor(_ hex: UInt32, alpha: CGFloat = 1.0) -> CGColor {
    let r = CGFloat((hex >> 16) & 0xFF) / 255.0
    let g = CGFloat((hex >> 8) & 0xFF) / 255.0
    let b = CGFloat(hex & 0xFF) / 255.0
    return CGColor(colorSpace: CGColorSpaceCreateDeviceRGB(), components: [r, g, b, alpha])!
}

// Editorial Print & Tactile Receipt Palette
let cWarmPaper = hexColor(0xF4F0E8)
let cPaperGrid = hexColor(0xE2DACB, alpha: 0.55)
let cReceipt = hexColor(0xFFFEFA)
let cReceiptEdge = hexColor(0xDCD3C4)
let cInk = hexColor(0x11171D)
let cInk2 = hexColor(0x3B4956)
let cMuted = hexColor(0x6D7A86)
let cAccent = hexColor(0x0E71AD)
let cAccentSoft = hexColor(0xE3F2FB)
let cMidnight = hexColor(0x0D1821)
let cMidnightCard = hexColor(0x152533)
let cVermilion = hexColor(0xD94318)
let cVermilionSoft = hexColor(0xFDECE6)
let cMarkerYellow = hexColor(0xFFE066, alpha: 0.85)
let cOk = hexColor(0x136F42)
let cOkSoft = hexColor(0xE4F6EC)
let cWhite = hexColor(0xFFFFFF)

func chainBrandColor(_ chain: String) -> CGColor {
    switch chain.lowercased() {
    case "kaufland": return hexColor(0xD90E1A)
    case "lidl": return hexColor(0x0050AA)
    case "penny": return hexColor(0xCD1719)
    case "carrefour": return hexColor(0x004E9E)
    case "auchan": return hexColor(0xE0001A)
    default: return cAccent
    }
}

func easeOutCubic(_ x: Double) -> Double {
    let t = max(0.0, min(1.0, x))
    return 1.0 - pow(1.0 - t, 3.0)
}

func easeOutBack(_ x: Double) -> Double {
    let t = max(0.0, min(1.0, x))
    let c1 = 1.70158
    let c3 = c1 + 1.0
    return 1.0 + c3 * pow(t - 1.0, 3.0) + c1 * pow(t - 1.0, 2.0)
}

func fmtLei(_ val: Double) -> String {
    let s = String(format: "%.2f", val).replacingOccurrences(of: ".", with: ",")
    return "\(s) lei"
}

func fillRoundedRect(_ ctx: CGContext, rect: CGRect, radius: CGFloat, fill: CGColor, stroke: CGColor? = nil, lineWidth: CGFloat = 0) {
    let path = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
    ctx.saveGState()
    ctx.addPath(path)
    ctx.setFillColor(fill)
    ctx.fillPath()
    if let s = stroke, lineWidth > 0 {
        ctx.addPath(path)
        ctx.setStrokeColor(s)
        ctx.setLineWidth(lineWidth)
        ctx.strokePath()
    }
    ctx.restoreGState()
}

func drawSerratedReceipt(_ ctx: CGContext, x: CGFloat, yBottom: CGFloat, w: CGFloat, h: CGFloat) {
    let toothW: CGFloat = 24
    let toothH: CGFloat = 14
    let teethCount = Int(w / toothW)
    let actualToothW = w / CGFloat(teethCount)

    let path = CGMutablePath()
    path.move(to: CGPoint(x: x, y: yBottom + toothH))
    // Bottom zigzag edge
    for i in 0..<teethCount {
        let tx = x + CGFloat(i) * actualToothW
        path.addLine(to: CGPoint(x: tx + actualToothW * 0.5, y: yBottom))
        path.addLine(to: CGPoint(x: tx + actualToothW, y: yBottom + toothH))
    }
    // Right edge up
    path.addLine(to: CGPoint(x: x + w, y: yBottom + h - toothH))
    // Top zigzag edge right-to-left
    for i in stride(from: teethCount - 1, through: 0, by: -1) {
        let tx = x + CGFloat(i) * actualToothW
        path.addLine(to: CGPoint(x: tx + actualToothW * 0.5, y: yBottom + h))
        path.addLine(to: CGPoint(x: tx, y: yBottom + h - toothH))
    }
    path.closeSubpath()

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -22), blur: 48, color: hexColor(0x11171D, alpha: 0.14))
    ctx.addPath(path)
    ctx.setFillColor(cReceipt)
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(path)
    ctx.setStrokeColor(cReceiptEdge)
    ctx.setLineWidth(2)
    ctx.strokePath()
    ctx.restoreGState()
}

func drawDashedLine(_ ctx: CGContext, x1: CGFloat, x2: CGFloat, yTopDown: CGFloat, color: CGColor) {
    let cgY = CGFloat(H) - yTopDown
    ctx.saveGState()
    ctx.setStrokeColor(color)
    ctx.setLineWidth(2.5)
    ctx.setLineDash(phase: 0, lengths: [10, 10])
    ctx.move(to: CGPoint(x: x1, y: cgY))
    ctx.addLine(to: CGPoint(x: x2, y: cgY))
    ctx.strokePath()
    ctx.restoreGState()
}

func drawText(_ ctx: CGContext, text: String, rectTopDown: CGRect, fontSize: CGFloat, fontName: String = "AvenirNext-Heavy", color: CGColor, align: CTTextAlignment = .left, lineSpacing: CGFloat = 6) {
    let font = CTFontCreateWithName(fontName as CFString, fontSize, nil)
    var alignment = align
    var ls = lineSpacing
    let pStyle: CTParagraphStyle = withUnsafeBytes(of: &alignment) { aPtr in
        withUnsafeBytes(of: &ls) { lsPtr in
            let settings: [CTParagraphStyleSetting] = [
                CTParagraphStyleSetting(spec: .alignment, valueSize: MemoryLayout<CTTextAlignment>.size, value: aPtr.baseAddress!),
                CTParagraphStyleSetting(spec: .lineSpacingAdjustment, valueSize: MemoryLayout<CGFloat>.size, value: lsPtr.baseAddress!)
            ]
            return CTParagraphStyleCreate(settings, settings.count)
        }
    }
    let attrs: [NSAttributedString.Key: Any] = [
        NSAttributedString.Key(kCTFontAttributeName as String): font,
        NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
        NSAttributedString.Key(kCTParagraphStyleAttributeName as String): pStyle
    ]
    let attrStr = NSAttributedString(string: text, attributes: attrs)
    let framesetter = CTFramesetterCreateWithAttributedString(attrStr)

    let cgRect = CGRect(
        x: rectTopDown.origin.x,
        y: CGFloat(H) - rectTopDown.origin.y - rectTopDown.size.height,
        width: rectTopDown.size.width,
        height: rectTopDown.size.height
    )
    let path = CGPath(rect: cgRect, transform: nil)
    let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: 0, length: 0), path, nil)
    ctx.saveGState()
    CTFrameDraw(frame, ctx)
    ctx.restoreGState()
}

func drawEditorialPaperBackground(_ ctx: CGContext) {
    ctx.setFillColor(cWarmPaper)
    ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))

    // Subtle architectural dot/rule grid
    ctx.saveGState()
    ctx.setStrokeColor(cPaperGrid)
    ctx.setLineWidth(1.0)
    var x: CGFloat = 72
    while x < CGFloat(W) {
        ctx.move(to: CGPoint(x: x, y: 0))
        ctx.addLine(to: CGPoint(x: x, y: CGFloat(H)))
        x += 120
    }
    var y: CGFloat = 96
    while y < CGFloat(H) {
        ctx.move(to: CGPoint(x: 0, y: y))
        ctx.addLine(to: CGPoint(x: CGFloat(W), y: y))
        y += 120
    }
    ctx.strokePath()
    ctx.restoreGState()
}

func drawTopChrome(_ ctx: CGContext, time: Double, dark: Bool) {
    // Minimal hairline progress bar at very top
    let prog = max(0.0, min(1.0, time / DURATION))
    let trackCol = dark ? hexColor(0xFFFFFF, alpha: 0.16) : hexColor(0x11171D, alpha: 0.10)
    let barCol = dark ? hexColor(0x55B8EC) : cAccent
    ctx.setFillColor(trackCol)
    ctx.fill(CGRect(x: 72, y: CGFloat(H) - 104, width: CGFloat(W - 144), height: 6))
    ctx.setFillColor(barCol)
    ctx.fill(CGRect(x: 72, y: CGFloat(H) - 104, width: max(8, CGFloat(W - 144) * CGFloat(prog)), height: 6))

    // Editorial masthead line
    let ink = dark ? cWhite : cInk
    let sub = dark ? hexColor(0x8AA8BC) : cMuted
    drawText(ctx, text: "PROMOMAPS", rectTopDown: CGRect(x: 72, y: 128, width: 420, height: 48), fontSize: 28, fontName: "AvenirNext-Heavy", color: ink, align: .left)
    drawText(ctx, text: "EDIȚIA DE AZI · 42 ORAȘE", rectTopDown: CGRect(x: 500, y: 132, width: 508, height: 42), fontSize: 22, fontName: "Menlo-Bold", color: sub, align: .right)
}

func drawFrame(_ ctx: CGContext, reel: ReelSpec, hookKey: String, hook: HookSpec, time: Double) {
    let maxPct = reel.story.map { $0.discount_pct }.max() ?? 40
    let totalSaveAll = reel.story.reduce(0.0) { $0 + $1.savings_val }

    // =========================================================================
    // SCENE 1: EDITORIAL POSTER HOOK (0.0s -> 2.8s)
    // =========================================================================
    if time < 2.8 {
        drawEditorialPaperBackground(ctx)
        drawTopChrome(ctx, time: time, dark: false)

        // Subtle giant background watermark number for editorial depth
        drawText(
            ctx,
            text: "-\(maxPct)%",
            rectTopDown: CGRect(x: 40, y: 1120, width: 1000, height: 520),
            fontSize: 380,
            fontName: "AvenirNextCondensed-Heavy",
            color: hexColor(0x11171D, alpha: 0.045),
            align: .right
        )

        // Hairline rule under masthead
        ctx.setFillColor(cInk)
        ctx.fill(CGRect(x: 72, y: CGFloat(H) - 196, width: CGFloat(W - 144), height: 3))

        // Animated yellow highlighter swipe behind top kicker
        let swipe = easeOutCubic((time - 0.12) / 0.42)
        ctx.setFillColor(cMarkerYellow)
        ctx.fill(CGRect(x: 72, y: CGFloat(H) - 344, width: CGFloat(540.0 * swipe), height: 52))
        drawText(ctx, text: "VERIFICAT AZI ÎN 5 SUPERMARKETURI", rectTopDown: CGRect(x: 84, y: 300, width: 640, height: 46), fontSize: 24, fontName: "Menlo-Bold", color: cInk, align: .left)

        // Kinetic word-by-word bold editorial headline
        let enter = easeOutCubic(time / 0.38)
        let yShift = CGFloat((1.0 - enter) * 45.0)
        let words = hook.caption_words
        let shown = max(2, min(words.count, Int(Double(words.count) * min(1.0, (time + 0.35) / 1.55)) + 1))
        let visibleHeadline = words.prefix(shown).joined(separator: " ")

        drawText(
            ctx,
            text: visibleHeadline,
            rectTopDown: CGRect(x: 72, y: 400 + yShift, width: CGFloat(W - 144), height: 580),
            fontSize: 94,
            fontName: "AvenirNext-Heavy",
            color: cInk,
            align: .left,
            lineSpacing: 8
        )

        // Editorial subline in warm italic serif + hairline divider
        let subAlpha = easeOutCubic((time - 0.45) / 0.35)
        if subAlpha > 0.01 {
            ctx.saveGState()
            ctx.setAlpha(CGFloat(subAlpha))
            ctx.setFillColor(cInk)
            ctx.fill(CGRect(x: 72, y: CGFloat(H) - 1020, width: 120, height: 5))
            drawText(
                ctx,
                text: hook.subline,
                rectTopDown: CGRect(x: 72, y: 1052, width: CGFloat(W - 144), height: 190),
                fontSize: 44,
                fontName: "Georgia-BoldItalic",
                color: cInk2,
                align: .left,
                lineSpacing: 10
            )
            ctx.restoreGState()
        }

        // Tactile tilted vermilion price-tag stamp snapping in with spring physics
        let stampP = easeOutBack((time - 0.55) / 0.50)
        if stampP > 0.02 {
            ctx.saveGState()
            let cx: CGFloat = 290
            let cy: CGFloat = CGFloat(H) - 1440
            ctx.translateBy(x: cx, y: cy)
            ctx.rotate(by: -0.07)
            let s = CGFloat(max(0.01, stampP))
            ctx.scaleBy(x: s, y: s)

            ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 32, color: hexColor(0xD94318, alpha: 0.32))
            fillRoundedRect(ctx, rect: CGRect(x: -210, y: -96, width: 420, height: 192), radius: 24, fill: cVermilion)
            ctx.setShadow(offset: .zero, blur: 0, color: nil)

            // Tag punch hole
            fillRoundedRect(ctx, rect: CGRect(x: -182, y: -14, width: 28, height: 28), radius: 14, fill: cWarmPaper)

            // Tag text (drawn relative to transformed coords via flipped helper? Keep crisp upright in untransformed space!)
            ctx.restoreGState()

            ctx.saveGState()
            ctx.setAlpha(CGFloat(min(1.0, stampP)))
            drawText(ctx, text: "ECONOMIE", rectTopDown: CGRect(x: 136, y: 1362, width: 320, height: 42), fontSize: 22, fontName: "Menlo-Bold", color: hexColor(0xFFD9CC), align: .center)
            drawText(ctx, text: "-\(fmtLei(totalSaveAll))", rectTopDown: CGRect(x: 118, y: 1404, width: 356, height: 96), fontSize: 60, fontName: "AvenirNextCondensed-Heavy", color: cWhite, align: .center)
            ctx.restoreGState()
        }

        // Footer chain strip (editorial monospace, zero clunky pill)
        drawDashedLine(ctx, x1: 72, x2: CGFloat(W - 72), yTopDown: 1650, color: cReceiptEdge)
        drawText(ctx, text: "KAUFLAND · LIDL · AUCHAN · CARREFOUR · PENNY", rectTopDown: CGRect(x: 72, y: 1682, width: CGFloat(W - 144), height: 48), fontSize: 23, fontName: "Menlo-Bold", color: cMuted, align: .center)
    }

    // =========================================================================
    // SCENE 2: TACTILE SUPERMARKET RECEIPT SPOTLIGHT (2.8s -> 9.1s, 3 snappy cuts)
    // =========================================================================
    else if time < 9.1 {
        drawEditorialPaperBackground(ctx)
        drawTopChrome(ctx, time: time, dark: false)

        let localT = time - 2.8
        let segDur = 2.1
        let dealIdx = min(reel.story.count - 1, max(0, Int(localT / segDur)))
        let segT = localT - Double(dealIdx) * segDur
        let deal = reel.story[dealIdx]
        let brandCol = chainBrandColor(deal.chain)

        // Running cumulative savings up to current deal
        let runningSave = reel.story.prefix(dealIdx + 1).reduce(0.0) { $0 + $1.savings_val }

        // Step indicator ("01 / 03 · KAUFLAND")
        let stepNum = String(format: "0%d / 0%d", dealIdx + 1, min(3, reel.story.count))
        drawText(ctx, text: "OFERTA \(stepNum)", rectTopDown: CGRect(x: 72, y: 224, width: 400, height: 48), fontSize: 26, fontName: "Menlo-Bold", color: cMuted, align: .left)

        // Store color pill on right
        fillRoundedRect(ctx, rect: CGRect(x: CGFloat(W) - 340, y: CGFloat(H) - 274, width: 268, height: 56), radius: 12, fill: brandCol)
        drawText(ctx, text: deal.chain.uppercased(), rectTopDown: CGRect(x: CGFloat(W) - 340, y: 230, width: 268, height: 46), fontSize: 26, fontName: "AvenirNext-Heavy", color: cWhite, align: .center)

        // Tactile serrated paper receipt card sliding up with smooth easing
        let slide = easeOutCubic(segT / 0.32)
        let cardYOffset = CGFloat((1.0 - slide) * 90.0)
        let receiptBottomCG = CGFloat(H) - 1440 - cardYOffset
        let receiptH: CGFloat = 1120
        let receiptTopDown = CGFloat(H) - (receiptBottomCG + receiptH)

        drawSerratedReceipt(ctx, x: 72, yBottom: receiptBottomCG, w: CGFloat(W - 144), h: receiptH)

        // Brand color accent bar across top of receipt
        ctx.setFillColor(brandCol)
        ctx.fill(CGRect(x: 72, y: receiptBottomCG + receiptH - 30, width: CGFloat(W - 144), height: 14))

        // Receipt header row
        drawText(ctx, text: "BON VERIFICAT · \(deal.chain.uppercased())", rectTopDown: CGRect(x: 124, y: receiptTopDown + 56, width: 540, height: 42), fontSize: 23, fontName: "Menlo-Bold", color: cMuted, align: .left)
        drawText(ctx, text: reel.date, rectTopDown: CGRect(x: 680, y: receiptTopDown + 56, width: 276, height: 42), fontSize: 23, fontName: "Menlo-Bold", color: cMuted, align: .right)
        drawDashedLine(ctx, x1: 124, x2: CGFloat(W - 124), yTopDown: receiptTopDown + 114, color: cReceiptEdge)

        // Giant Vermilion Discount Tag inside receipt
        let badgePop = easeOutBack((segT - 0.10) / 0.36)
        ctx.saveGState()
        ctx.setAlpha(CGFloat(min(1.0, max(0.0, badgePop))))
        fillRoundedRect(ctx, rect: CGRect(x: 124, y: CGFloat(H) - (receiptTopDown + 236), width: 220, height: 84), radius: 16, fill: cVermilionSoft)
        drawText(ctx, text: "-\(deal.discount_pct)%", rectTopDown: CGRect(x: 124, y: receiptTopDown + 162, width: 220, height: 74), fontSize: 52, fontName: "AvenirNextCondensed-Heavy", color: cVermilion, align: .center)
        ctx.restoreGState()

        // Product Title (clean, spacious, never clipped)
        drawText(
            ctx,
            text: deal.title,
            rectTopDown: CGRect(x: 124, y: receiptTopDown + 276, width: CGFloat(W - 248), height: 220),
            fontSize: 60,
            fontName: "AvenirNext-Heavy",
            color: cInk,
            align: .left,
            lineSpacing: 8
        )

        drawDashedLine(ctx, x1: 124, x2: CGFloat(W - 124), yTopDown: receiptTopDown + 520, color: cReceiptEdge)

        // Old price with animated red slash drawing across it
        drawText(ctx, text: "PREȚ VECHI", rectTopDown: CGRect(x: 124, y: receiptTopDown + 556, width: 320, height: 38), fontSize: 22, fontName: "Menlo-Bold", color: cMuted, align: .left)
        drawText(ctx, text: deal.regular_price, rectTopDown: CGRect(x: 124, y: receiptTopDown + 596, width: 460, height: 76), fontSize: 52, fontName: "AvenirNext-DemiBold", color: cMuted, align: .left)

        let slashP = easeOutCubic((segT - 0.30) / 0.32)
        if slashP > 0.01 {
            let ySlash = CGFloat(H) - (receiptTopDown + 634)
            ctx.saveGState()
            ctx.setStrokeColor(cVermilion)
            ctx.setLineWidth(7.0)
            ctx.setLineCap(.round)
            ctx.move(to: CGPoint(x: 118, y: ySlash - 12))
            ctx.addLine(to: CGPoint(x: 118 + CGFloat(310.0 * slashP), y: ySlash + 14))
            ctx.strokePath()
            ctx.restoreGState()
        }

        // Giant Hero Promo Price
        drawText(ctx, text: "PREȚ AZI", rectTopDown: CGRect(x: 124, y: receiptTopDown + 704, width: 320, height: 42), fontSize: 22, fontName: "Menlo-Bold", color: cAccent, align: .left)
        drawText(ctx, text: deal.promo_price, rectTopDown: CGRect(x: 124, y: receiptTopDown + 738, width: 820, height: 210), fontSize: 122, fontName: "AvenirNextCondensed-Heavy", color: cInk, align: .left)

        // Green Savings Stamp row at bottom of receipt
        fillRoundedRect(ctx, rect: CGRect(x: 124, y: CGFloat(H) - (receiptTopDown + 1044), width: CGFloat(W - 248), height: 92), radius: 18, fill: cOkSoft)
        drawText(ctx, text: "PĂSTREZI ÎN BUZUNAR", rectTopDown: CGRect(x: 156, y: receiptTopDown + 984, width: 420, height: 44), fontSize: 24, fontName: "Menlo-Bold", color: cOk, align: .left)
        drawText(ctx, text: "+\(deal.savings)", rectTopDown: CGRect(x: 560, y: receiptTopDown + 968, width: 364, height: 74), fontSize: 44, fontName: "AvenirNextCondensed-Heavy", color: cOk, align: .right)

        // Live Cumulative Savings Bar beneath the receipt
        fillRoundedRect(ctx, rect: CGRect(x: 72, y: CGFloat(H) - 1660, width: CGFloat(W - 144), height: 136), radius: 24, fill: cMidnight)
        drawText(ctx, text: "ECONOMIE TOTALĂ PÂNĂ ACUM", rectTopDown: CGRect(x: 116, y: 1554, width: 520, height: 42), fontSize: 21, fontName: "Menlo-Bold", color: hexColor(0x8AA8BC), align: .left)
        drawText(ctx, text: "\(dealIdx + 1) din 3 produse", rectTopDown: CGRect(x: 116, y: 1598, width: 420, height: 50), fontSize: 30, fontName: "AvenirNext-DemiBold", color: cWhite, align: .left)
        drawText(ctx, text: fmtLei(runningSave), rectTopDown: CGRect(x: 560, y: 1556, width: 404, height: 102), fontSize: 60, fontName: "AvenirNextCondensed-Heavy", color: hexColor(0x75E0A7), align: .right)
    }

    // =========================================================================
    // SCENE 3: HIGH-CONTRAST MIDNIGHT CLOSING CARD (9.1s -> 12.0s)
    // =========================================================================
    else {
        let localT = time - 9.1
        let p = easeOutCubic(localT / 0.42)

        // Deep Midnight editorial flip
        ctx.setFillColor(cMidnight)
        ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))

        // Subtle radial cobalt glow behind pin
        let glowColors = [hexColor(0x0E71AD, alpha: 0.36), hexColor(0x0D1821, alpha: 0.0)] as CFArray
        if let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: glowColors, locations: [0, 1]) {
            ctx.drawRadialGradient(
                grad,
                startCenter: CGPoint(x: CGFloat(W) * 0.5, y: CGFloat(H) * 0.62),
                startRadius: 0,
                endCenter: CGPoint(x: CGFloat(W) * 0.5, y: CGFloat(H) * 0.62),
                endRadius: 560,
                options: []
            )
        }

        drawTopChrome(ctx, time: time, dark: true)

        // Minimalist geometric map-pin emblem
        let pinY = CGFloat(H) - 560 + CGFloat((1.0 - p) * 35.0)
        fillRoundedRect(ctx, rect: CGRect(x: CGFloat(W)/2 - 64, y: pinY, width: 128, height: 128), radius: 34, fill: cAccent)
        fillRoundedRect(ctx, rect: CGRect(x: CGFloat(W)/2 - 22, y: pinY + 42, width: 44, height: 44), radius: 22, fill: cWhite)
        fillRoundedRect(ctx, rect: CGRect(x: CGFloat(W)/2 - 9, y: pinY + 55, width: 18, height: 18), radius: 9, fill: cVermilion)

        // Clean editorial closing headline
        let yOff = CGFloat((1.0 - p) * 36.0)
        drawText(ctx, text: "Același coș.", rectTopDown: CGRect(x: 84, y: 632 + yOff, width: CGFloat(W - 168), height: 150), fontSize: 90, fontName: "AvenirNext-Heavy", color: cWhite, align: .center)
        drawText(ctx, text: "Mai mulți bani\nîn buzunar.", rectTopDown: CGRect(x: 84, y: 780 + yOff, width: CGFloat(W - 168), height: 240), fontSize: 88, fontName: "Georgia-BoldItalic", color: hexColor(0x55B8EC), align: .center, lineSpacing: 8)

        // 3 clean factual stat columns
        fillRoundedRect(ctx, rect: CGRect(x: 84, y: CGFloat(H) - 1245, width: CGFloat(W - 168), height: 160), radius: 24, fill: cMidnightCard, stroke: hexColor(0x243A49), lineWidth: 2)
        drawText(ctx, text: "5", rectTopDown: CGRect(x: 100, y: 1098, width: 280, height: 92), fontSize: 54, fontName: "AvenirNextCondensed-Heavy", color: cWhite, align: .center)
        drawText(ctx, text: "SUPERMARKETURI", rectTopDown: CGRect(x: 100, y: 1184, width: 280, height: 38), fontSize: 18, fontName: "Menlo-Bold", color: hexColor(0x8AA8BC), align: .center)

        drawText(ctx, text: "323+", rectTopDown: CGRect(x: 400, y: 1098, width: 280, height: 92), fontSize: 54, fontName: "AvenirNextCondensed-Heavy", color: cWhite, align: .center)
        drawText(ctx, text: "MAGAZINE PE HARTĂ", rectTopDown: CGRect(x: 400, y: 1184, width: 280, height: 38), fontSize: 18, fontName: "Menlo-Bold", color: hexColor(0x8AA8BC), align: .center)

        drawText(ctx, text: "0 lei", rectTopDown: CGRect(x: 700, y: 1098, width: 280, height: 92), fontSize: 54, fontName: "AvenirNextCondensed-Heavy", color: hexColor(0x75E0A7), align: .center)
        drawText(ctx, text: "FĂRĂ RECLAME", rectTopDown: CGRect(x: 700, y: 1184, width: 280, height: 38), fontSize: 18, fontName: "Menlo-Bold", color: hexColor(0x8AA8BC), align: .center)

        // Clean URL Pill
        fillRoundedRect(ctx, rect: CGRect(x: 120, y: CGFloat(H) - 1470, width: CGFloat(W - 240), height: 124), radius: 62, fill: cWhite)
        drawText(ctx, text: "promomaps.web.app", rectTopDown: CGRect(x: 140, y: 1378, width: CGFloat(W - 280), height: 74), fontSize: 48, fontName: "AvenirNext-Heavy", color: cMidnight, align: .center)

        drawText(ctx, text: "Aplicație gratuită · Android & iPhone", rectTopDown: CGRect(x: 84, y: 1528, width: CGFloat(W - 168), height: 52), fontSize: 30, fontName: "AvenirNext-DemiBold", color: hexColor(0xB7D9EC), align: .center)
    }
}

func savePNG(_ image: CGImage, to url: URL) {
    guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { return }
    CGImageDestinationAddImage(dest, image, nil)
    CGImageDestinationFinalize(dest)
}

func renderAudioPCM(sampleRate: Double, duration: Double) -> [Int16] {
    let totalSamples = Int(sampleRate * duration)
    var buf = [Double](repeating: 0.0, count: totalSamples)

    // Subtle rhythmic lo-fi pulse (soft low thump every 0.5s)
    var beatSec = 0.0
    while beatSec < duration - 0.5 {
        let start = Int(beatSec * sampleRate)
        let len = Int(0.14 * sampleRate)
        for j in 0..<len {
            let idx = start + j
            if idx >= totalSamples { break }
            let t = Double(j) / sampleRate
            let freq = 95.0 * exp(-t * 18.0) + 46.0
            let env = exp(-t * 24.0)
            buf[idx] += sin(2.0 * .pi * freq * t) * env * 0.14
        }
        beatSec += 0.525
    }

    // Tactile crisp "tick / price-slash" accents synced to scene transitions & slashes
    let ticks: [(Double, Double)] = [
        (0.55, 660.0),
        (2.80, 523.25), (3.15, 880.0),
        (4.90, 587.33), (5.25, 987.77),
        (7.00, 659.25), (7.35, 1174.66)
    ]
    for (startSec, freq) in ticks {
        let start = Int(startSec * sampleRate)
        let len = Int(0.22 * sampleRate)
        for j in 0..<len {
            let idx = start + j
            if idx >= totalSamples { break }
            let t = Double(j) / sampleRate
            let env = exp(-t * 18.0) * min(1.0, t / 0.005)
            buf[idx] += (sin(2.0 * .pi * freq * t) + 0.25 * sin(4.0 * .pi * freq * t)) * env * 0.16
        }
    }

    // Warm Rhodes-style Cmaj9 chord swell on closing card (9.1s)
    let chordFreqs = [261.63, 329.63, 392.00, 493.88, 587.33]
    let chordStart = Int(9.1 * sampleRate)
    let chordLen = Int(2.7 * sampleRate)
    for j in 0..<chordLen {
        let idx = chordStart + j
        if idx >= totalSamples { break }
        let t = Double(j) / sampleRate
        let env = min(1.0, t / 0.08) * exp(-t * 0.95)
        var s = 0.0
        for f in chordFreqs { s += sin(2.0 * .pi * f * t) }
        buf[idx] += (s / Double(chordFreqs.count)) * env * 0.22
    }

    return buf.map { v in
        let clamped = max(-0.95, min(0.95, v))
        return Int16(clamped * 32767.0)
    }
}

func renderVariant(reel: ReelSpec, hookKey: String, hook: HookSpec, outDir: URL) throws {
    let baseName = "day\(reel.day_index + 1)_hook\(hookKey)"
    let mp4URL = outDir.appendingPathComponent("\(baseName).mp4")
    try? FileManager.default.removeItem(at: mp4URL)

    let writer = try AVAssetWriter(outputURL: mp4URL, fileType: .mp4)
    let videoSettings: [String: Any] = [
        AVVideoCodecKey: AVVideoCodecType.h264,
        AVVideoWidthKey: W,
        AVVideoHeightKey: H,
        AVVideoCompressionPropertiesKey: [
            AVVideoAverageBitRateKey: 6_000_000,
            AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel
        ]
    ]
    let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
    videoInput.expectsMediaDataInRealTime = false

    let pbAttrs: [String: Any] = [
        kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
        kCVPixelBufferWidthKey as String: W,
        kCVPixelBufferHeightKey as String: H
    ]
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: videoInput, sourcePixelBufferAttributes: pbAttrs)
    writer.add(videoInput)

    let sampleRate = 44100.0
    let audioSettings: [String: Any] = [
        AVFormatIDKey: kAudioFormatMPEG4AAC,
        AVSampleRateKey: sampleRate,
        AVNumberOfChannelsKey: 1,
        AVEncoderBitRateKey: 128000
    ]
    let audioInput = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
    audioInput.expectsMediaDataInRealTime = false
    writer.add(audioInput)

    writer.startWriting()
    writer.startSession(atSourceTime: .zero)

    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue

    let pcm = renderAudioPCM(sampleRate: sampleRate, duration: DURATION)
    var asbd = AudioStreamBasicDescription(
        mSampleRate: sampleRate,
        mFormatID: kAudioFormatLinearPCM,
        mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
        mBytesPerPacket: 2,
        mFramesPerPacket: 1,
        mBytesPerFrame: 2,
        mChannelsPerFrame: 1,
        mBitsPerChannel: 16,
        mReserved: 0
    )
    var formatDesc: CMAudioFormatDescription?
    CMAudioFormatDescriptionCreate(allocator: nil, asbd: &asbd, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &formatDesc)

    let group = DispatchGroup()
    let videoQueue = DispatchQueue(label: "reelfactory.video")
    let audioQueue = DispatchQueue(label: "reelfactory.audio")

    group.enter()
    var f = 0
    videoInput.requestMediaDataWhenReady(on: videoQueue) {
        while videoInput.isReadyForMoreMediaData && f < TOTAL_FRAMES {
            autoreleasepool {
                var pbOpt: CVPixelBuffer?
                CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &pbOpt)
                if let pb = pbOpt {
                    CVPixelBufferLockBaseAddress(pb, [])
                    if let base = CVPixelBufferGetBaseAddress(pb) {
                        let ctx = CGContext(
                            data: base,
                            width: W,
                            height: H,
                            bitsPerComponent: 8,
                            bytesPerRow: CVPixelBufferGetBytesPerRow(pb),
                            space: colorSpace,
                            bitmapInfo: bitmapInfo
                        )!
                        let t = Double(f) / Double(FPS)
                        drawFrame(ctx, reel: reel, hookKey: hookKey, hook: hook, time: t)

                        if f == 60, let img = ctx.makeImage() {
                            savePNG(img, to: outDir.appendingPathComponent("\(baseName)_hook.png"))
                        }
                        if hookKey == "A" && f == 240, let img = ctx.makeImage() {
                            savePNG(img, to: outDir.appendingPathComponent("day\(reel.day_index + 1)_deals.png"))
                        }
                        if hookKey == "A" && f == 315, let img = ctx.makeImage() {
                            savePNG(img, to: outDir.appendingPathComponent("day\(reel.day_index + 1)_cta.png"))
                        }
                    }
                    CVPixelBufferUnlockBaseAddress(pb, [])
                    let pts = CMTime(value: CMTimeValue(f), timescale: FPS)
                    adaptor.append(pb, withPresentationTime: pts)
                }
            }
            f += 1
        }
        if f >= TOTAL_FRAMES {
            videoInput.markAsFinished()
            group.leave()
        }
    }

    group.enter()
    let chunkFrames = 4096
    var offset = 0
    audioInput.requestMediaDataWhenReady(on: audioQueue) {
        while audioInput.isReadyForMoreMediaData && offset < pcm.count {
            let count = min(chunkFrames, pcm.count - offset)
            let byteLen = count * 2
            var blockBuf: CMBlockBuffer?
            CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: byteLen, blockAllocator: nil, customBlockSource: nil, offsetToData: 0, dataLength: byteLen, flags: 0, blockBufferOut: &blockBuf)
            pcm.withUnsafeBytes { raw in
                let ptr = raw.baseAddress!.advanced(by: offset * 2)
                CMBlockBufferReplaceDataBytes(with: ptr, blockBuffer: blockBuf!, offsetIntoDestination: 0, dataLength: byteLen)
            }
            var sampleBuf: CMSampleBuffer?
            var timing = CMSampleTimingInfo(
                duration: CMTime(value: 1, timescale: CMTimeScale(sampleRate)),
                presentationTimeStamp: CMTime(value: CMTimeValue(offset), timescale: CMTimeScale(sampleRate)),
                decodeTimeStamp: .invalid
            )
            CMSampleBufferCreate(allocator: nil, dataBuffer: blockBuf, dataReady: true, makeDataReadyCallback: nil, refcon: nil, formatDescription: formatDesc, sampleCount: count, sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleSizeEntryCount: 0, sampleSizeArray: nil, sampleBufferOut: &sampleBuf)
            if let sb = sampleBuf { audioInput.append(sb) }
            offset += count
        }
        if offset >= pcm.count {
            audioInput.markAsFinished()
            group.leave()
        }
    }

    group.wait()

    let sem = DispatchSemaphore(value: 0)
    writer.finishWriting { sem.signal() }
    sem.wait()

    if writer.status != .completed {
        throw writer.error ?? NSError(domain: "ReelFactory", code: 1, userInfo: [NSLocalizedDescriptionKey: "AVAssetWriter failed"])
    }
    print("RENDERED_OK: \(mp4URL.path)")
}

// Entrypoint
let args = CommandLine.arguments
guard args.count >= 5 else {
    fputs("Usage: render_reel <plan_week.json> <day_index> <A|B|C|ALL> <output_dir>\n", stderr)
    exit(2)
}

let planURL = URL(fileURLWithPath: args[1])
let dayIdx = Int(args[2]) ?? 0
let hookArg = args[3].uppercased()
let outDir = URL(fileURLWithPath: args[4])

try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
let planData = try Data(contentsOf: planURL)
let plan = try JSONDecoder().decode(PlanSpec.self, from: planData)
guard dayIdx >= 0 && dayIdx < plan.reels.count else {
    fputs("Invalid day_index \(dayIdx)\n", stderr)
    exit(2)
}

let reel = plan.reels[dayIdx]
let keys = hookArg == "ALL" ? ["A", "B", "C"] : [hookArg]
for k in keys {
    guard let h = reel.hooks[k] else { continue }
    try renderVariant(reel: reel, hookKey: k, hook: h, outDir: outDir)
}
