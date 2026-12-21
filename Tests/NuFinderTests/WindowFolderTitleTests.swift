import Foundation
import Testing
@testable import NuFinder

@MainActor
struct WindowFolderTitleTests {
    @Test func windowIsNamedAfterItsFolder() {
        let dir = URL(filePath: "/tmp/Mis fotos")
        #expect(WindowFolderTitle.title(for: dir, on: true) == "Mis fotos")
        #expect(WindowFolderTitle.title(for: AirDropPage.url, on: true) == "AirDrop")
        #expect(WindowFolderTitle.title(for: dir, on: false) == "Explorer", "apagado = original")
        #expect(DefaultSettings.mine[WindowFolderTitle.key] as? Bool == true)
    }
}
