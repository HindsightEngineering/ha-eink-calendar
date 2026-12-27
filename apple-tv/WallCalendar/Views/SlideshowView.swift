import SwiftUI

/// The photos, whole, over a blurred copy of themselves. The clock changes
/// corner with every photo, so nothing stays lit in one place.
struct SlideshowView: View {
    @Environment(AppModel.self) private var model
    @State private var count = 0

    private static let corners: [Alignment] = [.bottomLeading, .bottomTrailing, .topTrailing, .topLeading]

    var body: some View {
        ZStack {
            Color.black
            if let photo = model.slides.current {
                ZStack {
                    Color.black.overlay {
                        Image(uiImage: photo).resizable().scaledToFill().blur(radius: 60, opaque: true).opacity(0.45)
                    }
                    .clipped()
                    Image(uiImage: photo).resizable().scaledToFit()
                }
                .id(count)
                .transition(.opacity)
            }
        }
        .ignoresSafeArea()
        .overlay(alignment: Self.corners[count % 4]) { clock }
        .task {
            let pause = model.home?.photoSeconds ?? 20
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(pause))
                guard !Task.isCancelled else { return }
                withAnimation(.easeInOut(duration: 1.2)) {
                    model.slides.next()
                    count += 1
                }
            }
        }
        .accessibilityElement()
        .accessibilityIdentifier("slideshow")
    }

    private var clock: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(model.now.clock).font(.round(76, .semibold)).monospacedDigit()
            if let b = model.briefing, let next = b.timed(b.today).first(where: { $0.start > b.now }) {
                Text("\(next.start.clock) \(next.summary)").font(.round(30, .medium)).lineLimit(1)
            }
        }
        .shadow(color: .black.opacity(0.8), radius: 14)
    }
}
