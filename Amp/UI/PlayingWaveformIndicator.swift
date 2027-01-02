import SwiftUI

/// Animated 5-bar vertical equalizer/waveform indicator matching Apple Music / Nero's
/// active-track marker: bounces organically while playing and settles into 5 dots when paused.
struct PlayingWaveformIndicator: View {
    let color: Color
    var isPlaying: Bool = true
    var barWidth: CGFloat = 2.2
    var barSpacing: CGFloat = 2.0
    var maxHeight: CGFloat = 13.5

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let barParams: [(freq1: Double, freq2: Double, phase1: Double, phase2: Double, restFraction: Double)] = [
        (5.6, 8.9, 0.2, 1.4, 0.44),
        (7.2, 11.3, 1.8, 0.5, 0.92),
        (6.3, 9.7, 3.1, 2.2, 0.62),
        (7.9, 10.6, 0.9, 3.7, 1.00),
        (5.9, 8.4, 2.4, 4.1, 0.50)
    ]

    var body: some View {
        let paused = !isPlaying
        let animated = isPlaying && !reduceMotion
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !animated)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            HStack(alignment: .center, spacing: barSpacing) {
                ForEach(0..<Self.barParams.count, id: \.self) { index in
                    let height = barHeight(at: index, time: t, paused: paused)
                    Capsule(style: .continuous)
                        .fill(color)
                        .frame(width: barWidth, height: height)
                }
            }
            .frame(height: maxHeight, alignment: .center)
        }
        .accessibilityHidden(true)
    }

    private func barHeight(at index: Int, time: TimeInterval, paused: Bool) -> CGFloat {
        if paused {
            return barWidth
        }
        if reduceMotion {
            let frac = Self.barParams[index].restFraction
            return barWidth + (maxHeight - barWidth) * frac
        }
        let p = Self.barParams[index]
        let waveA = 0.5 + 0.5 * sin(time * p.freq1 + p.phase1)
        let waveB = 0.5 + 0.5 * sin(time * p.freq2 + p.phase2)
        let combined = pow(0.62 * waveA + 0.38 * waveB, 1.35)
        return barWidth + (maxHeight - barWidth) * CGFloat(combined)
    }
}

/// Softly rounded 5-point star matching Apple Music's "Favorite Songs" playlist emblem.
struct RoundedStarShape: Shape {
    var innerRatio: CGFloat = 0.455
    var tipRadiusFactor: CGFloat = 0.032
    var valleyRadiusFactor: CGFloat = 0.008

    func path(in rect: CGRect) -> Path {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let outerRadius = min(rect.width, rect.height) / 2
        let innerRadius = outerRadius * innerRatio
        var vertices: [CGPoint] = []
        vertices.reserveCapacity(10)

        for i in 0..<10 {
            let angle = -CGFloat.pi / 2 + CGFloat(i) * (.pi / 5)
            let radius = i.isMultiple(of: 2) ? outerRadius : innerRadius
            vertices.append(CGPoint(
                x: center.x + cos(angle) * radius,
                y: center.y + sin(angle) * radius
            ))
        }

        let segLength = hypot(vertices[1].x - vertices[0].x, vertices[1].y - vertices[0].y)
        let tipRadius = min(outerRadius * 2 * tipRadiusFactor, segLength * 0.42)
        let valleyRadius = min(outerRadius * 2 * valleyRadiusFactor, segLength * 0.42)

        var path = Path()
        let startMid = CGPoint(
            x: (vertices[9].x + vertices[0].x) * 0.5,
            y: (vertices[9].y + vertices[0].y) * 0.5
        )
        path.move(to: startMid)

        for i in 0..<10 {
            let current = vertices[i]
            let next = vertices[(i + 1) % 10]
            let nextMid = CGPoint(x: (current.x + next.x) * 0.5, y: (current.y + next.y) * 0.5)
            let radius = i.isMultiple(of: 2) ? tipRadius : valleyRadius
            path.addArc(tangent1End: current, tangent2End: nextMid, radius: radius)
        }
        path.closeSubpath()
        return path
    }
}

/// Apple Music–style intertwined double-sine Lossless / Hi-Res Lossless icon.
struct LosslessWaveGlyph: View {
    let color: Color
    var width: CGFloat = 17
    var height: CGFloat = 10

    var body: some View {
        Canvas { context, size in
            let w = size.width
            let h = size.height
            let midY = h * 0.5
            let amp = h * 0.36
            let lineWidth = max(1.15, h * 0.13)
            let style = StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round)

            for offsetPhase in [0.0, 1.05] {
                var path = Path()
                let steps = 28
                for step in 0...steps {
                    let u = CGFloat(step) / CGFloat(steps)
                    let x = u * w
                    let angle = Double(u) * .pi * 3.0 + offsetPhase
                    let envelope = sin(Double(u) * .pi)
                    let y = midY - CGFloat(sin(angle) * envelope) * amp
                    if step == 0 { path.move(to: CGPoint(x: x, y: y)) }
                    else { path.addLine(to: CGPoint(x: x, y: y)) }
                }
                context.stroke(path, with: .color(color), style: style)
            }
        }
        .frame(width: width, height: height)
        .accessibilityHidden(true)
    }
}
