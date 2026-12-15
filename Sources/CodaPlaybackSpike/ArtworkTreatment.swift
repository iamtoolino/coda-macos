import SwiftUI

extension View {
  /// Liquid Glass over a dark wash, for what floats over the page.
  func floatingPanel(in shape: some InsettableShape) -> some View {
    background {
      shape
        .fill(Color.black.opacity(0.37))
        .glassEffect(.regular, in: shape)
        .allowsHitTesting(false)
    }
    .clipShape(shape)
    .overlay {
      shape
        .strokeBorder(
          LinearGradient(
            colors: [Color.white.opacity(0.10), Color.white.opacity(0.024)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
          ),
          lineWidth: 0.8
        )
        .allowsHitTesting(false)
    }
    .shadow(color: .black.opacity(0.37), radius: 18, y: 8)
  }
}
