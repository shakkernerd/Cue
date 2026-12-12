import CueCore
import SwiftUI

struct TriggerControls: View {
    let browser: RuleBrowser
    let trigger: Trigger
    let phase: GestureSimulation.Phase

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Text("Trigger").fontWeight(.semibold).accessibilityAddTraits(.isHeader)
                Spacer()
                if let caption {
                    Text(verbatim: caption).font(.caption)
                    Spacer()
                }
                Text("\(trigger.edge.rawValue.capitalized) edge").foregroundStyle(.secondary)
            }
            EdgeDiagram(edge: trigger.edge, phase: phase, select: selectEdge)
                .frame(maxWidth: 238)
                .environment(\.layoutDirection, .leftToRight)
            ModifierControls(browser: browser, modifiers: trigger.modifiers)
        }
    }

    func selectEdge(_ edge: CueCore.Edge) {
        guard edge != trigger.edge else { return }
        browser.edit { $0.trigger.edge = edge }
    }

    private var caption: String? {
        switch phase {
        case .idle: nil
        case .starting, .pushing: "Pushing…"
        case .dwelling: "Dwelling…"
        case .matched: "Gesture matched · action skipped"
        case .missed: "Gesture did not match"
        case .cancelled: "Gesture cancelled"
        }
    }
}

struct EdgeDiagram: View {
    let edge: CueCore.Edge
    let phase: GestureSimulation.Phase
    var select: ((CueCore.Edge) -> Void)?
    @FocusState private var focusedEdge: CueCore.Edge?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var cursorAtEdge: Bool { phase.isRunning && phase.atEdge }

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { proxy in
                let size = proxy.size
                ZStack {
                    LinearGradient(colors: [Color(red: 0.77, green: 0.86, blue: 0.98),
                                            Color(red: 0.40, green: 0.43, blue: 0.69)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                    Ellipse()
                        .fill(LinearGradient(colors: [Color(red: 0.89, green: 0.80, blue: 0.95), .indigo],
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(width: size.width * 1.4, height: size.height)
                        .rotationEffect(.degrees(-21))
                        .position(x: size.width * 0.52, y: size.height)
                    Image(systemName: "cursorarrow")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(.white)
                        .shadow(radius: 2)
                        .position(cursorPosition(in: size))
                        .animation(phase == .pushing && !reduceMotion ? .easeInOut(duration: GestureSimulation.travelTime) : nil,
                                   value: cursorAtEdge)
                }
                .frame(width: size.width, height: size.height)
                .clipShape(RoundedRectangle(cornerRadius: 9))
                .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(.black.opacity(0.8), lineWidth: 5) }
                .overlay(alignment: edge.alignment) {
                    let vertical = edge == .left || edge == .right
                    Capsule().fill(.white)
                        .frame(width: vertical ? 3 : size.width * 0.74, height: vertical ? size.height * 0.74 : 3)
                        .shadow(color: .blue, radius: 3)
                        .padding(6)
                }
                .accessibilityHidden(true)
                .overlay {
                    if let select {
                        edgeButton(.left, arrow: "arrow.left", in: size, select: select)
                        edgeButton(.right, arrow: "arrow.right", in: size, select: select)
                        edgeButton(.top, arrow: "arrow.up", in: size, select: select)
                        edgeButton(.bottom, arrow: "arrow.down", in: size, select: select)
                    }
                }
            }
            .aspectRatio(1.72, contentMode: .fit)
            Rectangle().fill(.gray.gradient).frame(width: 35, height: 11)
            Capsule().fill(.gray).frame(width: 65, height: 3)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Screen edge")
    }

    private func edgeButton(_ side: CueCore.Edge, arrow: String, in size: CGSize,
                            select: @escaping (CueCore.Edge) -> Void) -> some View {
        let selected = side == edge
        let vertical = side == .left || side == .right
        let name = "\(side.rawValue.capitalized) edge"
        return Button {
            select(side)
        } label: {
            Image(systemName: arrow)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 24, height: 24)
                .background(selected ? Color.blue : Color.black.opacity(0.4), in: Circle())
                .overlay { Circle().stroke(.white.opacity(selected ? 1 : 0.4), lineWidth: selected ? 2 : 1) }
                .opacity(phase.isRunning ? 0 : 1)
                .frame(width: size.width * (vertical ? 0.20 : 0.60),
                       height: size.height * (vertical ? 0.60 : 0.32))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(true, interactions: .edit)
        .focused($focusedEdge, equals: side)
        .onKeyPress(.space) {
            select(side)
            return .handled
        }
        .onMoveCommand { direction in
            guard let target = CueCore.Edge(direction) else { return }
            focusedEdge = target
            select(target)
        }
        .accessibilityLabel(name)
        .accessibilityValue(selected ? "Selected" : "Not selected")
        .help(name)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: side.alignment)
    }

    private func cursorPosition(in size: CGSize) -> CGPoint {
        var point = CGPoint(x: size.width / 2, y: size.height / 2)
        guard cursorAtEdge else { return point }
        switch edge {
        case .left: point.x = 14
        case .right: point.x = size.width - 14
        case .top: point.y = 14
        case .bottom: point.y = size.height - 14
        }
        return point
    }
}

extension CueCore.Edge {
    init?(_ direction: MoveCommandDirection) {
        switch direction {
        case .left: self = .left
        case .right: self = .right
        case .up: self = .top
        case .down: self = .bottom
        @unknown default: return nil
        }
    }

    fileprivate var alignment: Alignment {
        switch self {
        case .left: .leading
        case .right: .trailing
        case .top: .top
        case .bottom: .bottom
        }
    }
}

private struct ModifierControls: View {
    let browser: RuleBrowser
    let modifiers: Modifiers

    var body: some View {
        HStack {
            Text("Hold exactly").foregroundStyle(.secondary)
            Spacer(minLength: 4)
            ViewThatFits(in: .horizontal) {
                buttons(compact: false)
                buttons(compact: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func buttons(compact: Bool) -> some View {
        HStack(spacing: 4) {
            button(.control, symbol: "⌃", compact: compact)
            button(.option, symbol: "⌥", compact: compact)
            button(.shift, symbol: "⇧", compact: compact)
            button(.command, symbol: "⌘", compact: compact)
        }
        .toggleStyle(.button)
        .controlSize(.small)
        .fixedSize()
    }

    private func button(_ modifier: Modifiers, symbol: String, compact: Bool) -> some View {
        let name = modifier.description.capitalized
        return Toggle(compact ? symbol : "\(symbol) \(name)", isOn: Binding(
            get: { modifiers.contains(modifier) },
            set: { browser.setModifier(modifier, enabled: $0) }
        ))
        .accessibilityLabel(name)
        .help(name)
    }
}
