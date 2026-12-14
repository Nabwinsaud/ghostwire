import SwiftUI

/// Ghostwire logo: a ghost sitting on a glowing wire. Drawn in code so the
/// app icon (scripts/build-app.sh renders it) and the in-app art are always the same.
struct GhostShape: Shape {
    func path(in r: CGRect) -> Path {
        let w = r.width, h = r.height, x = r.minX, y = r.minY
        var p = Path()
        p.move(to: CGPoint(x: x, y: y + h * 0.45))
        p.addCurve(to: CGPoint(x: x + w, y: y + h * 0.45),
                   control1: CGPoint(x: x, y: y - h * 0.13),
                   control2: CGPoint(x: x + w, y: y - h * 0.13))
        p.addLine(to: CGPoint(x: x + w, y: y + h))
        // Wavy hem: three scallops back to the left side.
        let waves = 3
        for i in 0..<waves {
            let from = x + w * (1 - CGFloat(i) / CGFloat(waves))
            let to = x + w * (1 - CGFloat(i + 1) / CGFloat(waves))
            p.addQuadCurve(to: CGPoint(x: to, y: y + h), control: CGPoint(x: (from + to) / 2, y: y + h * 0.78))
        }
        p.closeSubpath()
        return p
    }
}

/// The glowing wire with a small "pulse" in the middle, like a signal on a line.
struct WireShape: Shape {
    func path(in r: CGRect) -> Path {
        let midY = r.midY, w = r.width
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: midY))
        p.addLine(to: CGPoint(x: r.minX + w * 0.36, y: midY))
        p.addLine(to: CGPoint(x: r.minX + w * 0.42, y: midY - r.height * 0.5))
        p.addLine(to: CGPoint(x: r.minX + w * 0.50, y: midY + r.height * 0.5))
        p.addLine(to: CGPoint(x: r.minX + w * 0.56, y: midY - r.height * 0.25))
        p.addLine(to: CGPoint(x: r.minX + w * 0.60, y: midY))
        p.addLine(to: CGPoint(x: r.maxX, y: midY))
        return p
    }
}

struct GhostwireLogo: View {
    var body: some View {
        GeometryReader { geo in
            let s = min(geo.size.width, geo.size.height)
            ZStack {
                RoundedRectangle(cornerRadius: s * 0.225, style: .continuous)
                    .fill(LinearGradient(colors: [Color(red: 0.16, green: 0.12, blue: 0.36),
                                                  Color(red: 0.04, green: 0.05, blue: 0.11)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                    .overlay(RoundedRectangle(cornerRadius: s * 0.225, style: .continuous)
                        .strokeBorder(.white.opacity(0.12), lineWidth: s * 0.006))

                // Wire behind the ghost
                WireShape()
                    .stroke(Color.cyan, style: StrokeStyle(lineWidth: s * 0.03, lineCap: .round, lineJoin: .round))
                    .frame(width: s * 0.84, height: s * 0.16)
                    .shadow(color: .cyan, radius: s * 0.03)
                    .shadow(color: .cyan.opacity(0.6), radius: s * 0.07)
                    .offset(y: s * 0.25)

                ZStack {
                    GhostShape()
                        .fill(LinearGradient(colors: [.white, Color(red: 0.80, green: 0.84, blue: 1.0)],
                                             startPoint: .top, endPoint: .bottom))
                        .shadow(color: .purple.opacity(0.5), radius: s * 0.05)
                    HStack(spacing: s * 0.09) {
                        Capsule().frame(width: s * 0.06, height: s * 0.09)
                        Capsule().frame(width: s * 0.06, height: s * 0.09)
                    }
                    .foregroundStyle(Color(red: 0.08, green: 0.07, blue: 0.2))
                    .offset(y: -s * 0.05)
                }
                .frame(width: s * 0.42, height: s * 0.48)
                .opacity(0.97)
                .offset(y: -s * 0.07)
            }
            .frame(width: s, height: s)
            .clipShape(RoundedRectangle(cornerRadius: s * 0.225, style: .continuous)) // keep the glow inside
        }
        .aspectRatio(1, contentMode: .fit)
    }
}

/// Renders the logo to a PNG (used by scripts/build-app.sh to make the .icns).
@MainActor
func renderIcon(to path: String) {
    // macOS icon grid: art is 824pt inside a 1024pt canvas.
    let view = GhostwireLogo().frame(width: 824, height: 824).padding(100).frame(width: 1024, height: 1024)
    let renderer = ImageRenderer(content: view)
    renderer.scale = 1
    guard let cg = renderer.cgImage else { fatalError("could not render icon") }
    let rep = NSBitmapImageRep(cgImage: cg)
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
}
