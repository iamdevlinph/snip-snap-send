import SwiftUI

/// Offline sample tabs for trying the editor before granting screen access.
@MainActor
enum Samples {
    static func make() -> [CaptureTab] {
        let cards = [
            IslandCard(day: 1, island: "Cebu", plan: "Sunrise sail from the pier", symbol: "sailboat.fill",
                       sky: 0xFFE4CD, sun: 0xFF854A, ridge: 0xD35A40, shore: 0x842E37, ink: 0x521F2F),
            IslandCard(day: 2, island: "Bohol", plan: "Picnic in the hills", symbol: "mountain.2.fill",
                       sky: 0xD6F2E3, sun: 0xFFD45A, ridge: 0x47AD84, shore: 0x13736E, ink: 0x103F40),
            IslandCard(day: 3, island: "Siquijor", plan: "Stargazing on the beach", symbol: "moon.stars.fill",
                       sky: 0x202554, sun: 0xFFE8B3, ridge: 0x6965B8, shore: 0x443D8B, ink: 0xFFF7E5)
        ]
        return cards.compactMap { card in
            let renderer = ImageRenderer(content: card)
            renderer.scale = 2
            guard let image = renderer.cgImage else { return nil }
            return CaptureTab(image, title: card.island, fromFile: true)
        }
    }
}

private struct IslandCard: View {
    let day: Int
    let island, plan, symbol: String
    let sky, sun, ridge, shore, ink: Int

    private func color(_ rgb: Int) -> Color {
        Color(red: Double(rgb >> 16) / 255,
              green: Double((rgb >> 8) & 255) / 255,
              blue: Double(rgb & 255) / 255)
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            color(sky)
            landscape
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    Text("DAY 0\(day)").tracking(1.4)
                    Rectangle().frame(width: 32, height: 1)
                    Text("VISAYAS").tracking(2.5)
                }
                .font(.system(size: 14, weight: .bold, design: .monospaced))
                Text(island)
                    .font(.system(size: 76, weight: .bold, design: .serif))
                HStack(spacing: 10) {
                    Image(systemName: symbol)
                    Text(plan)
                }
                .font(.system(size: 20, weight: .medium, design: .rounded))
            }
            .foregroundStyle(color(ink))
            .padding(40)
        }
        .frame(width: 720, height: 360)
        .clipped()
    }

    private var landscape: some View {
        ZStack {
            Circle().fill(color(sun)).frame(width: 148, height: 148).position(x: 559, y: 133)
            if day == 3 {
                Circle().fill(color(sky)).frame(width: 135, height: 135).position(x: 593, y: 101)
                Image(systemName: "sparkles").font(.system(size: 36))
                    .foregroundStyle(color(sun)).position(x: 608, y: 106)
            }
            Ellipse().fill(color(ridge).opacity(0.55))
                .frame(width: 450, height: 310).position(x: 702, y: 316)
            Ellipse().fill(color(ridge))
                .frame(width: day == 2 ? 270 : 450, height: day == 2 ? 385 : 285)
                .position(x: 478, y: 340)
            Ellipse().fill(color(shore))
                .frame(width: 720, height: 236).position(x: 78, y: 365)
            Ellipse().fill(color(shore))
                .frame(width: 590, height: 325).position(x: 671, y: 376)
            ForEach(0..<3, id: \.self) { index in
                Capsule().fill(color(sun))
                    .frame(width: 90 - CGFloat(index) * 24, height: 4)
                    .position(x: 559, y: 278 + CGFloat(index) * 15)
            }
        }
    }
}
