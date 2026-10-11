import AppKit
import QuartzCore
import SwiftUI

// Бесконечные декоративные анимации на Core Animation.
//
// Анимация SwiftUI (TimelineView, repeatForever, symbolEffect) пересчитывается в самом приложении на каждом кадре:
// граф вьюх, отрисовка, отправка кадра - 3-6% процессора на одну крутящуюся звёздочку. Анимация CALayer
// отдаётся системе один раз и дальше идёт в окнном сервере, приложение при этом спит (0% процессора).
// Поэтому всё, что двигается само по себе и долго (вращение, дыхание, бегущие точки, блик), - здесь.
//
// Все вьюхи сами встают, когда никто не смотрит или включено энергосбережение / «Уменьшить движение» (`Energy.calm`).

/// Движение слоя.
public enum LayerMotion: Equatable, Sendable {
    case still
    /// Оборот за `period` секунд.
    case spin(period: Double)
    /// Мягкое «дыхание»: масштаб до `scale` и обратно.
    case breathe(period: Double, scale: Double)
    /// Пульс прозрачности: до `opacity` и обратно.
    case pulse(period: Double, opacity: Double)
    /// Вращение и дыхание вместе (звёздочка Claude).
    case spinBreathe(period: Double, breathe: Double, scale: Double)
}

// MARK: - Картинка или SF Symbol на слое

/// Картинка на слое, которая крутится, дышит или пульсирует силами Core Animation.
/// На паузе (`active = false`) замирает там, где была, и продолжает с того же места.
public struct LayerImage: NSViewRepresentable {
    public enum Source: Equatable {
        case image(NSImage)
        /// SF Symbol нужного кегля и насыщенности, залитый цветом.
        case symbol(String, pointSize: CGFloat, weight: NSFont.Weight, color: NSColor)
    }

    let source: Source
    let size: CGSize
    let circle: Bool
    let motion: LayerMotion
    let active: Bool

    public init(_ source: Source, size: CGSize, circle: Bool = false, motion: LayerMotion, active: Bool = true) {
        self.source = source
        self.size = size
        self.circle = circle
        self.motion = motion
        self.active = active
    }

    public func makeNSView(context: Context) -> LayerImageView { LayerImageView() }

    public func updateNSView(_ view: LayerImageView, context: Context) {
        view.configure(source: source, size: size, circle: circle, motion: motion, active: active)
    }

    public func sizeThatFits(_ proposal: ProposedViewSize, nsView: LayerImageView, context: Context) -> CGSize? { size }
}

/// Вьюха-хозяин слоя (layer-hosting): AppKit не трогает её подслои, поэтому центр вращения стоит где надо.
public final class LayerImageView: NSView {
    private let content = CALayer()
    private var source: LayerImage.Source?
    private var motion: LayerMotion = .still
    private var active = false
    private var energyToken: EnergyToken?

    override init(frame: NSRect) {
        super.init(frame: frame)
        layer = CALayer()
        wantsLayer = true
        layer?.masksToBounds = false
        content.contentsGravity = .resizeAspect
        content.actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull(), "cornerRadius": NSNull()]
        layer?.addSublayer(content)
        energyToken = EnergyToken { [weak self] in self?.applyMotion() }
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    public override var isFlipped: Bool { true }
    public override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func configure(source: LayerImage.Source, size: CGSize, circle: Bool, motion: LayerMotion, active: Bool) {
        if source != self.source || content.bounds.size != size {
            self.source = source
            content.bounds = CGRect(origin: .zero, size: size)
            render()
        }
        content.cornerRadius = circle ? min(size.width, size.height) / 2 : 0
        content.masksToBounds = circle
        if motion != self.motion || active != self.active {
            self.motion = motion
            self.active = active
            applyMotion()
        }
        needsLayout = true
    }

    public override func layout() {
        super.layout()
        content.position = CGPoint(x: bounds.midX, y: bounds.midY)
    }

    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        render()
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        render()
        applyMotion()
    }

    private func render() {
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        content.contentsScale = scale
        switch source {
        case let .image(image):
            content.contentsGravity = .resizeAspectFill
            // Картинку сразу уменьшаем до размера на экране: большая обложка в слое - лишние мегабайты.
            content.contents = image.downsampled(to: content.bounds.size, scale: scale)
        case let .symbol(name, pointSize, weight, color):
            content.contentsGravity = .center
            let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
                .applying(.init(paletteColors: [color]))
            let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config)
            content.contents = image?.cgImage(forProposedRect: nil, context: nil, hints: [.ctm: AffineTransform(scale: scale)])
        case nil:
            content.contents = nil
        }
    }

    private func applyMotion() {
        let running = active && window != nil && !Energy.shared.calm
        LayerAnimator.apply(motion, to: content, running: running)
    }
}

extension NSImage {
    /// Копия картинки ровно под размер на экране (в пикселях).
    func downsampled(to size: CGSize, scale: CGFloat) -> CGImage? {
        let pixels = CGSize(width: max(size.width * scale, 1), height: max(size.height * scale, 1))
        guard let source = cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        if CGFloat(source.width) <= pixels.width * 1.2, CGFloat(source.height) <= pixels.height * 1.2 { return source }
        // Заполняем квадрат, как scaledToFill: берём большую из сторон.
        let factor = max(pixels.width / CGFloat(source.width), pixels.height / CGFloat(source.height))
        let target = CGSize(width: CGFloat(source.width) * factor, height: CGFloat(source.height) * factor)
        guard let context = CGContext(data: nil, width: Int(target.width.rounded()), height: Int(target.height.rounded()),
                                      bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue) else { return source }
        context.interpolationQuality = .high
        context.draw(source, in: CGRect(origin: .zero, size: target))
        return context.makeImage() ?? source
    }
}

// MARK: - Бегущие точки «думаю»

/// Три точки, по которым бежит волна. Каждая точка - слой со своей анимацией со сдвигом по фазе.
public struct LayerDots: NSViewRepresentable {
    let dot: CGFloat
    let color: NSColor
    let active: Bool

    public init(dot: CGFloat = 4, color: NSColor, active: Bool = true) {
        self.dot = dot
        self.color = color
        self.active = active
    }

    public func makeNSView(context: Context) -> LayerDotsView { LayerDotsView() }
    public func updateNSView(_ view: LayerDotsView, context: Context) { view.configure(dot: dot, color: color, active: active) }
    public func sizeThatFits(_ proposal: ProposedViewSize, nsView: LayerDotsView, context: Context) -> CGSize? {
        CGSize(width: dot * 3 + dot * 0.75 * 2, height: dot + 2)
    }
}

public final class LayerDotsView: NSView {
    private var dots: [CALayer] = []
    private var dot: CGFloat = 0
    private var color: NSColor = .white
    private var active = false
    private var energyToken: EnergyToken?

    override init(frame: NSRect) {
        super.init(frame: frame)
        layer = CALayer()
        wantsLayer = true
        for _ in 0 ..< 3 {
            let layer = CALayer()
            layer.actions = ["position": NSNull(), "bounds": NSNull(), "backgroundColor": NSNull()]
            self.layer?.addSublayer(layer)
            dots.append(layer)
        }
        energyToken = EnergyToken { [weak self] in self?.animate() }
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    public override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func configure(dot: CGFloat, color: NSColor, active: Bool) {
        let changed = dot != self.dot || color != self.color || active != self.active
        self.dot = dot
        self.color = color
        self.active = active
        guard changed else { return }
        for layer in dots {
            layer.bounds = CGRect(x: 0, y: 0, width: dot, height: dot)
            layer.cornerRadius = dot / 2
            layer.backgroundColor = color.cgColor
        }
        needsLayout = true
        animate()
    }

    public override func layout() {
        super.layout()
        for (index, layer) in dots.enumerated() {
            layer.position = CGPoint(x: dot / 2 + CGFloat(index) * dot * 1.75, y: bounds.midY)
        }
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        animate()
    }

    /// Как было на TimelineView: волна с периодом ~1 с, точка вспыхивает и чуть подпрыгивает.
    private func animate() {
        let running = active && window != nil && !Energy.shared.calm
        let period = 2 * Double.pi / 6
        for (index, layer) in dots.enumerated() {
            layer.removeAllAnimations()
            guard running else {
                layer.opacity = 0.6
                continue
            }
            layer.opacity = 0.35
            let group = CAAnimationGroup()
            let fade = CAKeyframeAnimation(keyPath: "opacity")
            fade.values = [0.35, 1, 0.35, 0.35]
            let hop = CAKeyframeAnimation(keyPath: "transform.translation.y")
            hop.values = [0, 1.5, 0, 0]
            for animation in [fade, hop] {
                animation.keyTimes = [0, 0.25, 0.5, 1]
                animation.timingFunctions = Array(repeating: CAMediaTimingFunction(name: .easeInEaseOut), count: 3)
            }
            group.animations = [fade, hop]
            group.duration = period
            group.repeatCount = .infinity
            group.beginTime = CACurrentMediaTime() + Double(index) * 0.9 / 6
            group.fillMode = .backwards
            layer.add(group, forKey: "wave")
        }
    }
}

// MARK: - Текст с бегущим бликом

/// Надпись, по которой раз в `cycle` секунд пробегает светлый блик: два слоя текста, верхний - под маской-градиентом.
public struct LayerShimmerText: NSViewRepresentable {
    let text: String
    let font: NSFont
    let color: NSColor
    let highlight: NSColor
    let active: Bool

    public init(_ text: String, font: NSFont, color: NSColor, highlight: NSColor = .white, active: Bool = true) {
        self.text = text
        self.font = font
        self.color = color
        self.highlight = highlight
        self.active = active
    }

    public func makeNSView(context: Context) -> LayerShimmerView { LayerShimmerView() }
    public func updateNSView(_ view: LayerShimmerView, context: Context) {
        view.configure(text: text, font: font, color: color, highlight: highlight, active: active)
    }

    public func sizeThatFits(_ proposal: ProposedViewSize, nsView: LayerShimmerView, context: Context) -> CGSize? {
        LayerShimmerView.size(of: text, font: font)
    }
}

public final class LayerShimmerView: NSView {
    private let base = CATextLayer()
    private let shine = CATextLayer()
    private let band = CAGradientLayer()
    private var key = ""
    private var active = false
    private var energyToken: EnergyToken?

    override init(frame: NSRect) {
        super.init(frame: frame)
        layer = CALayer()
        wantsLayer = true
        for text in [base, shine] {
            text.actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull(), "string": NSNull()]
            text.anchorPoint = .zero
            layer?.addSublayer(text)
        }
        band.startPoint = CGPoint(x: 0, y: 0.5)
        band.endPoint = CGPoint(x: 1, y: 0.5)
        band.colors = [NSColor.clear.cgColor, NSColor.white.cgColor, NSColor.clear.cgColor]
        band.anchorPoint = .zero
        band.actions = ["position": NSNull(), "bounds": NSNull()]
        shine.mask = band
        energyToken = EnergyToken { [weak self] in self?.animate() }
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    public override func hitTest(_ point: NSPoint) -> NSView? { nil }

    static func size(of text: String, font: NSFont) -> CGSize {
        let size = (text as NSString).size(withAttributes: [.font: font])
        return CGSize(width: ceil(size.width), height: ceil(size.height))
    }

    func configure(text: String, font: NSFont, color: NSColor, highlight: NSColor, active: Bool) {
        let key = "\(text)|\(font.fontName)|\(font.pointSize)|\(color)|\(highlight)"
        let changed = key != self.key || active != self.active
        self.key = key
        self.active = active
        guard changed else { return }
        base.string = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color.withAlphaComponent(color.alphaComponent * 0.75)])
        shine.string = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: highlight])
        let size = Self.size(of: text, font: font)
        for text in [base, shine] { text.bounds = CGRect(origin: .zero, size: size) }
        band.bounds = CGRect(x: 0, y: 0, width: size.width * 0.36, height: size.height)
        updateScale()
        animate()
    }

    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateScale()
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateScale()
        animate()
    }

    public override func layout() {
        super.layout()
        // Текст по вертикали по центру вьюхи (SwiftUI может дать чуть больше высоты).
        let y = (bounds.height - base.bounds.height) / 2
        base.position = CGPoint(x: 0, y: y)
        shine.position = CGPoint(x: 0, y: y)
    }

    private func updateScale() {
        let scale = window?.backingScaleFactor ?? 2
        [base, shine, band].forEach { $0.contentsScale = scale }
    }

    /// Блик проходит слева направо за 1,6 с, потом пауза 0,6 с (как было).
    private func animate() {
        band.removeAllAnimations()
        let width = base.bounds.width
        let running = active && window != nil && !Energy.shared.calm
        shine.isHidden = !running
        guard running, width > 0 else { return }
        let sweep = CABasicAnimation(keyPath: "position.x")
        sweep.fromValue = -band.bounds.width
        sweep.toValue = width
        sweep.duration = 1.6
        sweep.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        let cycle = CAAnimationGroup()
        cycle.animations = [sweep]
        cycle.duration = 2.2
        cycle.repeatCount = .infinity
        band.position = CGPoint(x: -band.bounds.width, y: 0)
        band.add(cycle, forKey: "sweep")
    }
}

// MARK: - Общее

/// Применяет `LayerMotion` к слою. Пауза замораживает слой на текущем кадре (speed = 0), продолжение идёт с него же.
@MainActor
enum LayerAnimator {
    static func apply(_ motion: LayerMotion, to layer: CALayer, running: Bool) {
        let animations = make(motion)
        let hasAnimations = layer.animation(forKey: "motion") != nil
        if animations == nil {
            layer.removeAnimation(forKey: "motion")
            resume(layer)
            return
        }
        if !hasAnimations || layer.value(forKey: "motionKind") as? String != "\(motion)" {
            layer.removeAnimation(forKey: "motion")
            layer.setValue("\(motion)", forKey: "motionKind")
            resume(layer)
            layer.add(animations!, forKey: "motion")
        }
        running ? resume(layer) : pause(layer)
    }

    private static func make(_ motion: LayerMotion) -> CAAnimation? {
        func spin(_ period: Double) -> CABasicAnimation {
            let spin = CABasicAnimation(keyPath: "transform.rotation.z")
            // Слой живёт в перевёрнутой вьюхе (`isFlipped`, ось y вниз), поэтому плюс - по часовой стрелке.
            // Проверено снимком экрана: с минусом стрелка за четверть оборота смотрела влево.
            spin.fromValue = 0
            spin.toValue = 2 * Double.pi
            spin.duration = period
            spin.repeatCount = .infinity
            return spin
        }
        func ease(_ keyPath: String, to value: Double, period: Double) -> CABasicAnimation {
            let animation = CABasicAnimation(keyPath: keyPath)
            animation.fromValue = 1
            animation.toValue = value
            animation.duration = period / 2
            animation.autoreverses = true
            animation.repeatCount = .infinity
            animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            return animation
        }
        switch motion {
        case .still: return nil
        case let .spin(period): return spin(period)
        case let .breathe(period, scale): return ease("transform.scale", to: scale, period: period)
        case let .pulse(period, opacity): return ease("opacity", to: opacity, period: period)
        case let .spinBreathe(period, breathe, scale):
            let group = CAAnimationGroup()
            let turn = spin(period)
            let swell = ease("transform.scale", to: scale, period: breathe)
            group.animations = [turn, swell]
            group.duration = .infinity
            return group
        }
    }

    private static func pause(_ layer: CALayer) {
        guard layer.speed != 0 else { return }
        let time = layer.convertTime(CACurrentMediaTime(), from: nil)
        layer.speed = 0
        layer.timeOffset = time
    }

    private static func resume(_ layer: CALayer) {
        guard layer.speed == 0 else { return }
        let paused = layer.timeOffset
        layer.speed = 1
        layer.timeOffset = 0
        layer.beginTime = 0
        layer.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil) - paused
    }
}

/// Следит за `Energy.calm` и зовёт `change`, когда тот меняется. Живёт, пока жив хозяин.
@MainActor
final class EnergyToken {
    private let change: () -> Void
    private var last: Bool

    init(_ change: @escaping () -> Void) {
        self.change = change
        last = Energy.shared.calm
        observe()
    }

    private func observe() {
        withObservationTracking {
            _ = Energy.shared.calm
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                let calm = Energy.shared.calm
                if calm != self.last {
                    self.last = calm
                    self.change()
                }
                self.observe()
            }
        }
    }
}
