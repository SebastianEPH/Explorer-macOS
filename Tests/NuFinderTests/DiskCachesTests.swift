import AppKit
import Foundation
import Testing
@testable import NuFinder

extension SidebarClickSuites { // en serie: monta un disco, y otras pruebas cuentan los de la barra lateral
    @Suite(.serialized) @MainActor
    struct DiskCachesTests {
        @Test func onlyThatDiskIsForgotten() {
            let index = DiskKeyIndex(), disk = URL(fileURLWithPath: "/Volumes/USB")
            index.note("a", path: "/Volumes/USB/a"); index.note("b", path: "/Volumes/USB 2/b"); index.note("c", path: "/Users/c")
            #expect(index.take(under: disk) == ["a"])
            #expect(index.take(under: disk).isEmpty)
            #expect(index.take(under: URL(fileURLWithPath: "/Volumes/USB 2")) == ["b"])
            #expect(DefaultSettings.mine[DiskCaches.key] as? Bool == true)
            #expect(!UserDefaults(suiteName: TestDefaults.name("DC"))!.bool(forKey: DiskCaches.key), "sin tocar = original")
        }

        // Flujo: disco con una foto → icono, miniatura y carpeta en memoria → se retira → el aviso de macOS
        // trae el disco → no queda nada suyo, y lo del disco interno sigue.
        @Test func removingADiskFreesItsIcons() async throws {
            let turn = try await TestDisk.turn(); defer { turn.release() }
            let name = "ExplorerCache", disk = URL(fileURLWithPath: "/Volumes/\(name)")
            let image = FileManager.default.temporaryDirectory.appendingPathComponent("\(name)-\(UUID().uuidString).dmg")
            defer {
                if MountedDisks.isMounted(disk) { run("/usr/sbin/diskutil", ["eject", disk.path]) }
                try? FileManager.default.removeItem(at: image)
            }
            TestDisk.tool("/usr/bin/hdiutil", ["create", "-quiet", "-size", "5m", "-fs", "HFS+", "-volname", name, image.path, "-attach"])
            try #require(MountedDisks.isMounted(disk))
            let folder = disk.appendingPathComponent("carpeta", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let photo = disk.appendingPathComponent("foto.png")
            let rep = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 40, pixelsHigh: 40, bitsPerSample: 8, samplesPerPixel: 4,
                                                    hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
            try #require(rep.representation(using: .png, properties: [:])).write(to: photo)

            let item = try #require(FileItem.load(folder)), local = try #require(FileItem.load(URL(fileURLWithPath: "/Users")))
            let icon = IconCache.icon(for: item, size: 37, enabled: true), localIcon = IconCache.icon(for: local, size: 37, enabled: true)
            #expect(IconCache.icon(for: item, size: 37, enabled: true) === icon)
            let size = CGSize(width: 40, height: 40)
            #expect(await ThumbnailService.shared.thumbnail(for: photo, size: size, scale: 1) != nil)
            let tab = UUID()
            FolderMemoryStore.shared.save(tab: tab, url: disk, hidden: false, items: [item])

            final class Box: @unchecked Sendable { var url: URL? }
            let box = Box()
            let observer = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didUnmountNotification, object: nil, queue: .main) { note in
                if let url = note.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL, url.lastPathComponent == "ExplorerCache" { box.url = url }
            }
            defer { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
            _ = NSApplication.shared
            try await VolumeEject.eject(disk, attempts: 3)
            for _ in 0..<40 where box.url == nil { try await Task.sleep(for: .milliseconds(100)) }
            DiskCaches.clear(under: try #require(box.url, "macOS avisa de qué disco se retiró"))

            #expect(IconCache.icon(for: item, size: 37, enabled: true) !== icon)
            #expect(IconCache.icon(for: local, size: 37, enabled: true) === localIcon)
            #expect(await ThumbnailService.shared.thumbnail(for: photo, size: size, scale: 1) == nil)
            #expect(!FolderMemoryStore.shared.has(tab: tab))
        }

        private func run(_ path: String, _ arguments: [String]) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: path)
            process.arguments = arguments
            process.standardOutput = FileHandle.nullDevice; process.standardError = FileHandle.nullDevice
            try? process.run()
            process.waitUntilExit()
        }
    }
}
