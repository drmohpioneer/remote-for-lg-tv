import UIKit

enum Haptics {
    private static let lightGenerator = UIImpactFeedbackGenerator(style: .light)
    private static let mediumGenerator = UIImpactFeedbackGenerator(style: .medium)
    private static let selectionGenerator = UISelectionFeedbackGenerator()

    static func tap() {
        lightGenerator.impactOccurred(intensity: 0.7)
    }

    static func medium() {
        mediumGenerator.impactOccurred()
    }

    static func selection() {
        selectionGenerator.selectionChanged()
    }
}
