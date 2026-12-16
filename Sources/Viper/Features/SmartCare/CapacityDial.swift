import SwiftUI
import ViperCore

/// The lit portion represents the free space shown in the center. Keep the
/// scale unlit when the volume cannot be read, instead of reporting zero.
struct CapacityDial: View {
    let capacity: VolumeCapacity?

    var body: some View {
        ZStack {
            Graduations(fraction: fraction)
                .accessibilityHidden(true)
            if let capacity, capacity.totalBytes > 0 {
                VStack(spacing: 11) {
                    Label(capacity.name, systemImage: "internaldrive")
                        .font(.control).lineLimit(1).truncationMode(.middle)
                    BigFigure(value: bytes(capacity.availableBytes), caption: "free of \(bytes(capacity.totalBytes))", size: 49)
                }
                .frame(width: 210)
                .offset(y: -3)
            } else {
                VStack(spacing: 12) {
                    Image(systemName: "internaldrive").font(.system(size: 26))
                    Text("Capacity unavailable").font(.rowTitle).foregroundStyle(Palette.muted)
                }
            }
        }
        .frame(width: 302, height: 272)
        .accessibilityElement(children: .combine)
    }

    private var fraction: Double {
        guard let capacity, capacity.totalBytes > 0 else { return 0 }
        return min(1, max(0, Double(capacity.availableBytes) / Double(capacity.totalBytes)))
    }
}

private struct Graduations: View {
    let fraction: Double
    private let count = 120

    var body: some View {
        Canvas { context, size in
            let r = size.width / 2
            let center = CGPoint(x: r, y: r)
            context.translateBy(x: center.x, y: center.y)
            let start = 134.0
            let sweep = 272.0
            let end = start + sweep * fraction
            let lit = Int((Double(count) * fraction).rounded())
            var light = Path()
            var rest = Path()
            for i in 0...count {
                let angle = (start + sweep * Double(i) / Double(count)) * .pi / 180
                let length: CGFloat = i.isMultiple(of: 10) ? 22 : 14
                var tick = Path()
                tick.move(to: CGPoint(x: (r - length) * cos(angle), y: (r - length) * sin(angle)))
                tick.addLine(to: CGPoint(x: (r - 1) * cos(angle), y: (r - 1) * sin(angle)))
                if i <= lit && fraction > 0 { light.addPath(tick) }
                else { rest.addPath(tick) }
            }
            let pen = StrokeStyle(lineWidth: 2, lineCap: .round)
            context.stroke(rest, with: .color(.white.opacity(0.16)), style: pen)
            guard fraction > 0 else { return }
            let gradient = Gradient(stops: [.init(color: Palette.beam, location: 0),
                                             .init(color: Palette.blue, location: fraction * 0.59),
                                             .init(color: .white, location: fraction * sweep / 360)])
            context.addFilter(.shadow(color: Palette.beam.opacity(0.65), radius: 6))
            context.stroke(light, with: .conicGradient(gradient, center: .zero, angle: .degrees(start)), style: pen)
            var arc = Path()
            arc.addArc(center: .zero, radius: r - 31, startAngle: .degrees(start),
                       endAngle: .degrees(end), clockwise: false)
            context.stroke(arc, with: .color(Palette.blue.opacity(0.38)), lineWidth: 1)
            let tip = end * .pi / 180
            let x = (r - 31) * cos(tip)
            let y = (r - 31) * sin(tip)
            context.addFilter(.shadow(color: Palette.blue, radius: 4))
            context.fill(Path(ellipseIn: CGRect(x: x - 3, y: y - 3, width: 6, height: 6)), with: .color(.white))
        }
    }
}

