import AppKit
import SwiftUI
import Testing
@testable import NuFinder

@MainActor
struct IconSizeSliderTests {
    @Test func onByDefaultInMineAndCoversWindowsSizes() {
        #expect(DefaultSettings.mine[IconSizeSlider.key] as? Bool == true)
        for size in WindowsViewSubmenu.sizes.map(\.1) { #expect(IconSizeSlider.range.contains(size)) }
    }
}
