import AppKit
import Testing
@testable import NuFinder

private nonisolated func footprintMB() -> Int {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
    _ = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
        task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
    } }
    return Int(info.phys_footprint >> 20)
}

private final class Peak: @unchecked Sendable { var value = 0 }

struct CopyMemoryTests {
    /// Copiar un archivo grande no puede ocupar en RAM lo que pesa (llegó a 62 GB y macOS la cerraba).
    @Test func copyingABigFileDoesNotGrowMemory() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("CopyMemory-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("grande.bin"), target = root.appendingPathComponent("copia.bin")
        #expect(FileManager.default.createFile(atPath: source.path, contents: nil))
        let handle = try FileHandle(forWritingTo: source)
        try handle.truncate(atOffset: 600 << 20)
        try handle.close()
        let peak = Peak()
        try await Task.detached {
            let start = footprintMB()
            try ChunkedFileCopier.transfer(source: source, target: target, move: false, control: TransferControl()) { _ in
                peak.value = max(peak.value, footprintMB() - start)
            }
        }.value
        #expect(peak.value < 200, "creció \(peak.value) MB")
    }

    /// El progreso avisa a la interfaz pocas veces por segundo y no pierde bytes.
    @Test func progressIsGrouped() {
        let throttle = ProgressThrottle(interval: 60)
        var sent: Int64 = 0, calls = 0
        for _ in 0..<1000 { if let bytes = throttle.add(1 << 20) { sent += bytes; calls += 1 } }
        sent += throttle.flush()
        #expect(calls <= 1 && sent == 1000 << 20)
    }

    @Test func freeSpaceChangesAreNoticed() {
        #expect(DiskSpaceWatch.changed(["/": 10], ["/": 9]))
        #expect(!DiskSpaceWatch.changed(["/": 10], ["/": 10]))
        #expect(DiskSpaceWatch.changed(["/": 10], ["/": 10, "/Volumes/X": 5]))
    }
}

@MainActor
struct SearchFocusTests {
    /// Tras usar el buscador, pulsar en los archivos le quita el cursor: las letras, Suprimir y las flechas
    /// vuelven a ser de los archivos.
    @Test func clickingTheFilesLeavesTheSearchField() async {
        await #expect(processExitsWith: .success) {
            try await Task { @MainActor in
                SearchFocusRelease.start()
                let (window, browser, _) = try await WinChild.window(["view.default": "Icons"], files: ["Juegos/", "x.txt"])
                browser.viewMode = .icons
                try await WinChild.loaded(browser)
                browser.requestSearchFocus()
                try await Task.sleep(for: .milliseconds(500))
                guard window.firstResponder is NSText else { exit(2) }
                let content = window.contentView!
                let point = content.convert(NSPoint(x: content.bounds.maxX - 60, y: content.bounds.midY), to: nil)
                for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    NSApp.sendEvent(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                        context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
                }
                try await Task.sleep(for: .milliseconds(300))
                exit(window.firstResponder is NSText ? 1 : 0)
            }.value
        }
    }
}
