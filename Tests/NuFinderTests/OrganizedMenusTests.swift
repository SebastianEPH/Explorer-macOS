import Testing
@testable import NuFinder

struct OrganizedMenusTests {
    @Test func removedItemsDoNotComeBackAndOptionsMenuIsOff() {
        for item in OrganizedMenus.removedFromFile { #expect(!OrganizedMenus.fileItems.contains(item), "\(item)") }
        #expect(DefaultSettings.mine[OrganizedMenus.key] as? Bool == true)
        #expect(DefaultSettings.mine[MenuExtras.options.key] as? Bool == false)
    }
}
