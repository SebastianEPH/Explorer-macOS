import Foundation
import Testing
@testable import NuFinder

struct DiskInfoTests {
    @Test func formatNames() {
        #expect(DiskInfo.formatName("ntfs", description: "Windows NT File System (NTFS)") == "NTFS")
        #expect(DiskInfo.formatName("exfat", description: nil) == "exFAT")
        #expect(DiskInfo.formatName("msdos", description: "MS-DOS (FAT32)") == "FAT32")
        #expect(DiskInfo.formatName("raro", description: nil) == "RARO")
        #expect(DefaultSettings.mine[DiskInfo.key] as? Bool == true)
        #expect(!UserDefaults(suiteName: TestDefaults.name("DI"))!.bool(forKey: DiskInfo.key), "sin tocar = original")
    }

    // El disco de arranque: APFS, con capacidad, y no sale como «solo lectura» aunque el sistema vaya sellado.
    @Test func startupDisk() throws {
        let info = try #require(DiskInfo.load(URL(fileURLWithPath: "/")))
        #expect(info.format == "APFS" && !info.isReadOnly && !info.isExternal && (info.total ?? 0) > 0)
        let home = try #require(HomeVolume.mounted(urls: [URL(fileURLWithPath: "/")]).first)
        #expect(home.format == "APFS" && !home.isReadOnly)
    }

    @Test func plainFolderHasNoDiskInfo() { #expect(DiskInfo.load(FileManager.default.temporaryDirectory) == nil) }
}

extension SidebarClickSuites {
    @Suite(.serialized) @MainActor
    struct DiskInfoVolumeTests {
        // Completa: un disco exFAT conectado en solo lectura → formato y acceso correctos.
        @Test func readOnlyExFATDisk() async throws {
            let turn = try await TestDisk.turn(); defer { turn.release() }
            let name = "EXPLINFO", disk = URL(fileURLWithPath: "/Volumes/\(name)")
            let image = FileManager.default.temporaryDirectory.appendingPathComponent("\(name)-\(UUID().uuidString).dmg")
            func run(_ path: String, _ arguments: [String]) {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: path); p.arguments = arguments
                p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
                try? p.run(); p.waitUntilExit()
            }
            defer {
                if MountedDisks.isMounted(disk) { run("/usr/sbin/diskutil", ["eject", disk.path]) }
                try? FileManager.default.removeItem(at: image)
            }
            TestDisk.tool("/usr/bin/hdiutil", ["create", "-quiet", "-size", "5m", "-fs", "ExFAT", "-volname", name, image.path])
            TestDisk.tool("/usr/bin/hdiutil", ["attach", "-quiet", "-readonly", image.path])
            let info = try #require(DiskInfo.load(disk))
            #expect(info.format == "exFAT" && info.isReadOnly && info.name == name)
        }
    }
}
