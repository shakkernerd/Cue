import CueCore
import SwiftUI

struct EdgeDiagram: View {
    let edge: CueCore.Edge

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
                        .position(x: size.width / 2, y: size.height / 2)
                }
                .frame(width: size.width, height: size.height)
                .clipShape(RoundedRectangle(cornerRadius: 9))
                .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(.black.opacity(0.8), lineWidth: 5) }
                .overlay(alignment: highlightAlignment) {
                    let vertical = edge == .left || edge == .right
                    Capsule().fill(.white)
                        .frame(width: vertical ? 3 : size.width * 0.74, height: vertical ? size.height * 0.74 : 3)
                        .shadow(color: .blue, radius: 3)
                        .padding(6)
                }
            }
            .aspectRatio(1.72, contentMode: .fit)
            Rectangle().fill(.gray.gradient).frame(width: 35, height: 11)
            Capsule().fill(.gray).frame(width: 65, height: 3)
            Text("\(edge.rawValue.capitalized) edge").font(.caption).foregroundStyle(.secondary).padding(.top, 8)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(edge.rawValue.capitalized) edge highlighted")
    }

    private var highlightAlignment: Alignment {
        switch edge {
        case .left: .leading
        case .right: .trailing
        case .top: .top
        case .bottom: .bottom
        }
    }
}
