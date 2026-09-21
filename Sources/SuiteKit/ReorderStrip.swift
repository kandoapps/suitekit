import AppKit
import SwiftUI

/// Ряд или столбик элементов, которые можно перетаскивать (длины измеряются сами, `length` - запас до первого замера): соседи расступаются пружиной,
/// а если утащить элемент поперёк оси, он удаляется. Порядок сохраняется один раз, когда элемент отпустили.
public struct ReorderStrip<ID: Hashable, Item: View>: View {
    let axis: Axis
    let items: [ID]
    /// Длина элемента вдоль оси и зазор между соседями.
    let length: CGFloat
    let spacing: CGFloat
    /// На сколько нужно утащить поперёк оси, чтобы удалить. `nil` - удалять нельзя.
    var removeDistance: CGFloat? = 44
    /// Меньше этого числа элементов не остаётся.
    var minCount = 0
    /// Масштаб, в котором нарисован ряд (превью уменьшены): чтобы элемент шёл точно за курсором.
    var scale: CGFloat = 1
    let onChange: ([ID]) -> Void
    let item: (ID, ReorderItemState) -> Item

    public init(axis: Axis, items: [ID], length: CGFloat, spacing: CGFloat, removeDistance: CGFloat? = 44,
                minCount: Int = 0, scale: CGFloat = 1, onChange: @escaping ([ID]) -> Void,
                @ViewBuilder item: @escaping (ID, ReorderItemState) -> Item) {
        self.axis = axis
        self.items = items
        self.length = length
        self.spacing = spacing
        self.removeDistance = removeDistance
        self.minCount = minCount
        self.scale = scale
        self.onChange = onChange
        self.item = item
    }

    /// Мягкая пружина без заметного отскока.
    private static var spring: Animation { .spring(response: 0.38, dampingFraction: 0.82) }

    @State private var dragged: ID?
    /// Измеренные длины элементов вдоль оси.
    @State private var sizes: [ID: CGFloat] = [:]
    @State private var translation = CGSize.zero
    @State private var lastTarget: Int?

    public var body: some View {
        let layout = axis == .horizontal
            ? AnyLayout(HStackLayout(spacing: spacing)) : AnyLayout(VStackLayout(spacing: spacing))
        layout {
            ForEach(items, id: \.self) { id in
                let state = ReorderItemState(dragging: dragged == id, removing: dragged == id && isRemoving)
                item(id, state)
                    .onGeometryChange(for: CGFloat.self, of: { axis == .horizontal ? $0.size.width : $0.size.height }) {
                        sizes[id] = $0
                    }
                    .offset(offset(for: id))
                    // Сам элемент идёт строго за курсором, соседи расступаются пружиной.
                    .animation(dragged == id ? nil : Self.spring, value: offset(for: id))
                    .zIndex(dragged == id ? 1 : 0)
                    // Кнопки внутри элемента остаются кликабельными: без сдвига на 4pt перетаскивание не начинается.
                    .highPriorityGesture(drag(id))
                    .transition(.scale(scale: 0.4).combined(with: .opacity))
            }
        }
    }

    private func size(_ id: ID) -> CGFloat { sizes[id] ?? length }

    /// Середина элемента вдоль оси в исходной раскладке.
    private func middle(_ index: Int) -> CGFloat {
        items[..<index].reduce(0) { $0 + size($1) + spacing } + size(items[index]) / 2
    }

    private var canRemove: Bool { removeDistance != nil && items.count > minCount }

    private var isRemoving: Bool {
        guard canRemove, let removeDistance else { return false }
        return abs(axis == .horizontal ? translation.height : translation.width) > removeDistance
    }

    private var along: CGFloat { axis == .horizontal ? translation.width : translation.height }

    /// Место, на которое сейчас встанет перетаскиваемый элемент: сколько чужих середин он уже прошёл.
    private func target(from index: Int) -> Int {
        let position = middle(index) + along
        return items.indices.filter { $0 != index && middle($0) < position }.count
    }

    private func offset(for id: ID) -> CGSize {
        guard let dragged, let from = items.firstIndex(of: dragged), let index = items.firstIndex(of: id) else { return .zero }
        if id == dragged {
            // Поперёк оси элемент идёт за курсором, только если его можно удалить; иначе лишь слегка поддаётся.
            let across = axis == .horizontal ? translation.height : translation.width
            let cross = canRemove ? across : across / 6
            return axis == .horizontal ? CGSize(width: along, height: cross) : CGSize(width: cross, height: along)
        }
        guard !isRemoving else {
            // Элемент вот-вот удалят: соседи уже смыкаются.
            let step = size(dragged) + spacing
            let shift = index > from ? -step / 2 : step / 2
            return axis == .horizontal ? CGSize(width: shift, height: 0) : CGSize(width: 0, height: shift)
        }
        let to = target(from: from)
        let step = size(dragged) + spacing
        var shift: CGFloat = 0
        if from < to, index > from, index <= to { shift = -step }
        if to < from, index >= to, index < from { shift = step }
        return axis == .horizontal ? CGSize(width: shift, height: 0) : CGSize(width: 0, height: shift)
    }

    private func drag(_ id: ID) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .global)
            .onChanged { value in
                if dragged == nil {
                    lastTarget = items.firstIndex(of: id)
                    withAnimation(Self.spring) { dragged = id }
                }
                let wasRemoving = isRemoving
                translation = CGSize(width: value.translation.width / scale, height: value.translation.height / scale)
                if let from = items.firstIndex(of: id) {
                    let now = target(from: from)
                    if now != lastTarget || wasRemoving != isRemoving {
                        lastTarget = now
                        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                    }
                }
            }
            .onEnded { _ in
                guard let from = items.firstIndex(of: id) else { return reset() }
                var list = items
                if isRemoving {
                    list.remove(at: from)
                } else {
                    let to = target(from: from)
                    list.move(fromOffsets: [from], toOffset: to > from ? to + 1 : to)
                }
                withAnimation(Self.spring) {
                    if list != items { onChange(list) }
                    reset()
                }
            }
    }

    private func reset() {
        dragged = nil
        translation = .zero
        lastTarget = nil
    }
}

/// Что сейчас происходит с элементом ряда: его тащат; его утащили так далеко, что отпустишь - удалится.
public struct ReorderItemState: Equatable, Sendable {
    public var dragging = false
    public var removing = false
    public init(dragging: Bool = false, removing: Bool = false) {
        self.dragging = dragging
        self.removing = removing
    }
}
