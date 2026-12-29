import Foundation
import Testing
@testable import NuFinder

@MainActor
struct PermissionRunnerTests {
    private final class Fake: @unchecked Sendable {
        private let lock = NSLock()
        private var _calls: [String] = []
        private var granted: [PermissionRunner.Step] = [.permission(.folders)]
        var calls: [String] { lock.withLock { _calls } }
        func grant(_ step: PermissionRunner.Step) { lock.withLock { granted.append(step) } }
        var system: PermissionRunner.System {
            .init(isGranted: { step in self.lock.withLock { self.granted.contains(step) } },
                  applies: { _ in true },
                  ask: { step in self.lock.withLock { self._calls.append("ask \(step)") } },
                  open: { kind in self.lock.withLock { self._calls.append("open \(kind.rawValue)") } },
                  interval: .milliseconds(20))
        }
    }

    private func wait(_ done: () -> Bool) async throws -> Bool {
        for _ in 0..<250 { if done() { return true }; try await Task.sleep(for: .milliseconds(20)) }
        return false
    }

    // De flujo: un botón → cada ventana en orden; las de Configuración esperan a que se concedan o se salten.
    @Test func asksOneAfterAnother() async throws {
        let fake = Fake(), runner = PermissionRunner(system: fake.system)
        runner.start()
        #expect(try await wait { runner.current == .permission(.accessibility) })
        #expect(runner.position == 7 && runner.total == 9) // «carpetas» ya estaba concedido
        #expect(fake.calls.count == 7 && fake.calls.last == "open accessibility")
        fake.grant(.permission(.accessibility))
        #expect(try await wait { runner.current == .permission(.appManagement) })
        runner.skip()
        #expect(try await wait { runner.current == .permission(.fullDisk) }, "el que cierra la app, el último")
        fake.grant(.permission(.fullDisk))
        #expect(try await wait { runner.current == nil })
    }

    @Test func stopEndsIt() async throws {
        let fake = Fake(), runner = PermissionRunner(system: fake.system)
        runner.start()
        #expect(try await wait { runner.current == .permission(.accessibility) })
        runner.stop()
        try await Task.sleep(for: .milliseconds(200))
        #expect(runner.current == nil && fake.calls.last == "open accessibility")
    }

    // Lo concedido no se pide, cada paso dice cómo quedó y con todo concedido no hay nada que pedir.
    @Test func showsWhatWasGrantedAndSkipsIt() async throws {
        let fake = Fake(), runner = PermissionRunner(system: fake.system)
        fake.grant(.permission(.volumes))
        runner.check()
        #expect(try await wait { runner.missing?.count == 8 })
        #expect(runner.missing?.contains(.permission(.volumes)) == false && fake.calls.isEmpty)
        runner.start()
        #expect(try await wait { runner.current == .permission(.accessibility) })
        #expect(runner.results[.permission(.finder)] == false) // se pidió y no se concedió
        #expect(!fake.calls.contains("ask \(PermissionRunner.Step.permission(.volumes))"))
        fake.grant(.permission(.accessibility))
        #expect(try await wait { runner.results[.permission(.accessibility)] == true })
        for step in PermissionRunner.order { fake.grant(step) }
        #expect(try await wait { runner.current == nil && runner.missing?.isEmpty == true })
    }

    @Test func automationStaysGrantedWithTheOtherAppClosed() throws {
        let defaults = try #require(UserDefaults(suiteName: TestDefaults.name("Automation")))
        #expect(PermissionsService.remembering(.iTerm, .unknown, defaults: defaults) == .unknown)
        #expect(PermissionsService.remembering(.iTerm, .granted, defaults: defaults) == .granted)
        #expect(PermissionsService.remembering(.iTerm, .unknown, defaults: defaults) == .granted)
        #expect(PermissionsService.remembering(.iTerm, .denied, defaults: defaults) == .denied)
        #expect(PermissionsService.remembering(.iTerm, .unknown, defaults: defaults) == .unknown)
    }

    @Test func foldersThatOpenWithoutARecordCount() throws {
        let defaults = try #require(UserDefaults(suiteName: TestDefaults.name("Folders")))
        let real = FileManager.default.temporaryDirectory, gone = real.appendingPathComponent("no-\(UUID().uuidString)")
        PermissionsService.rememberIfReadable(.folders, [real, gone], defaults: defaults)
        #expect(PermissionsService.remembering(.folders, .unknown, defaults: defaults) == .unknown)
        PermissionsService.rememberIfReadable(.folders, [real], defaults: defaults)
        #expect(PermissionsService.remembering(.folders, .unknown, defaults: defaults) == .granted)
    }

    @Test func neverForgetsWhatIsGranted() {
        let services = PermissionsService.services(of: .folders)
        #expect(PermissionsService.servicesToReset(services, answers: [.granted, .granted, .denied]) == [services[2]])
        #expect(PermissionsService.servicesToReset(services, answers: [.granted, .unknown, .granted]).isEmpty)
    }
}
