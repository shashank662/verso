import AppKit
import Testing
@testable import VersoUI

@Suite("The first start") @MainActor
struct WelcomeTests {
    /// The setup takes the place of the dialog, and is a good deal larger. There has to be one wherever he is, however large he is.
    @Test(arguments: [CGRect(x: 0, y: 0, width: 1728, height: 1084), CGRect(x: -1280, y: 200, width: 1280, height: 720), CGRect(x: 0, y: 25, width: 1024, height: 640)])
    func thereIsAlwaysAPlaceForIt(_ screen: CGRect) {
        for size in [Preferences.sizes.lowerBound, 76, Preferences.sizes.upperBound] {
            for x in stride(from: 0.0, through: 1, by: 0.05) {
                for y in stride(from: 0.0, through: 1, by: 0.05) {
                    let icon = CGRect(x: screen.minX + x * (screen.width - size), y: screen.minY + y * (screen.height - size), width: size, height: size)
                    let box = Placement.speech(size: WelcomeView.size, speaker: icon, in: screen).box
                    #expect(box.size == WelcomeView.size && screen.contains(box) && !box.intersects(icon), "\(icon) → \(box)")
                }
            }
        }
    }
}
