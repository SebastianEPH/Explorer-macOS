import Foundation
import Testing
@testable import NuFinder

extension WindowsReplaceTests { // en serie con las que cambian «Reemplazar como Windows»
    /// Deshacer (⌘Z): devuelve lo que había y nunca borra para siempre algo con contenido.
    @MainActor
    @Suite(.serialized)
    struct UndoTests {
        private let fm = FileManager.default

        /// Carpeta con su BrowserModel y una papelera falsa (nunca la real).
        private func scene(_ body: (URL, URL, BrowserModel) async throws -> Void) async throws {
            let root = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("Deshacer-\(UUID().uuidString)", isDirectory: true)
            let folder = root.appendingPathComponent("carpeta", isDirectory: true), bin = root.appendingPathComponent("papelera", isDirectory: true)
            for url in [folder, bin] { try fm.createDirectory(at: url, withIntermediateDirectories: true) }
            let original = SafeUndo.trash
            SafeUndo.trash = { try FileManager.default.moveItem(at: $0, to: bin.appendingPathComponent($0.lastPathComponent)) }
            defer { SafeUndo.trash = original; try? fm.removeItem(at: root) }
            let suite = TestDefaults.name("deshacer")
            defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
            try await body(folder, bin, BrowserModel(initialURL: folder, restoresSession: false, defaults: UserDefaults(suiteName: suite)!))
        }
        private func write(_ text: String, _ url: URL) throws {
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
        }
        private func read(_ url: URL) -> String? { (try? Data(contentsOf: url)).map { String(decoding: $0, as: UTF8.self) } }
        private func exists(_ url: URL) -> Bool { fm.fileExists(atPath: url.path) }
        private func wait(_ condition: () -> Bool) async throws { for _ in 0..<60 where !condition() { try await Task.sleep(for: .milliseconds(50)) } }

        // Nueva carpeta → meter archivos → ⌘Z: van a la Papelera, no se borran para siempre.
        @Test func undoNewFolderWithFilesGoesToTheTrash() async throws {
            try await scene { folder, bin, browser in
                browser.createFolder(named: "Trabajo")
                try write("importante", folder.appendingPathComponent("Trabajo/tesis.txt"))
                browser.undoLastAction()
                #expect(!exists(folder.appendingPathComponent("Trabajo")))
                #expect(read(bin.appendingPathComponent("Trabajo/tesis.txt")) == "importante")
            }
        }

        // Lo que sigue vacío se quita sin ensuciar la Papelera.
        @Test func undoEmptyItemsLeavesNoTrash() async throws {
            try await scene { folder, bin, browser in
                browser.createFolder(named: "Vacía")
                browser.createFile(named: "vacio.txt")
                browser.undoLastAction(); browser.undoLastAction()
                let left = try fm.contentsOfDirectory(atPath: folder.path), trashed = try fm.contentsOfDirectory(atPath: bin.path)
                #expect(left.isEmpty)
                #expect(trashed.isEmpty)
            }
        }

        // Nuevo archivo → escribir en él → ⌘Z.
        @Test func undoNewFileAlreadyWrittenGoesToTheTrash() async throws {
            try await scene { folder, bin, browser in
                browser.createFile(named: "nota.txt")
                try write("texto", folder.appendingPathComponent("nota.txt"))
                browser.undoLastAction()
                #expect(read(bin.appendingPathComponent("nota.txt")) == "texto")
            }
        }

        // Copiar una carpeta con «Reemplazar» sobre otra y ⌘Z: lo que ya había en el destino se queda.
        @Test func undoCopyWithReplaceKeepsWhatWasThere() async throws {
            UserDefaults.standard.set(true, forKey: QuickTransfer.windowsReplaceKey)
            defer { UserDefaults.standard.removeObject(forKey: QuickTransfer.windowsReplaceKey) }
            try await scene { folder, _, browser in
                let source = folder.appendingPathComponent("origen/Fotos"), target = folder.appendingPathComponent("destino/Fotos")
                try write("nuevo", source.appendingPathComponent("b.jpg"))
                try write("mío", target.appendingPathComponent("a.jpg"))
                let operations = FileOperationManager()
                operations.conflictPolicy = .replace
                _ = await browser.transfer(sources: [source], destination: folder.appendingPathComponent("destino"), move: false, operations: operations)
                #expect(read(target.appendingPathComponent("b.jpg")) == "nuevo")
                browser.undoLastAction()
                try await Task.sleep(for: .milliseconds(300))
                #expect(read(target.appendingPathComponent("a.jpg")) == "mío", "⌘Z borró lo que ya estaba en el destino")
                #expect(read(source.appendingPathComponent("b.jpg")) == "nuevo")
                #expect(browser.errorMessage != nil, "no se explica por qué no se deshace")
            }
        }

        // Lo mismo moviendo: lo del destino no se va al origen.
        @Test func undoMoveWithReplaceKeepsWhatWasThere() async throws {
            UserDefaults.standard.set(true, forKey: QuickTransfer.windowsReplaceKey)
            defer { UserDefaults.standard.removeObject(forKey: QuickTransfer.windowsReplaceKey) }
            try await scene { folder, _, browser in
                let source = folder.appendingPathComponent("origen/Fotos"), target = folder.appendingPathComponent("destino/Fotos")
                try write("nuevo", source.appendingPathComponent("b.jpg"))
                try write("mío", target.appendingPathComponent("a.jpg"))
                let operations = FileOperationManager()
                operations.conflictPolicy = .replace
                _ = await browser.transfer(sources: [source], destination: folder.appendingPathComponent("destino"), move: true, operations: operations)
                browser.undoLastAction()
                try await Task.sleep(for: .milliseconds(300))
                #expect(read(target.appendingPathComponent("a.jpg")) == "mío")
                #expect(read(target.appendingPathComponent("b.jpg")) == "nuevo")
            }
        }

        // Mover y copiar normales se deshacen.
        @Test func undoPlainMoveAndCopy() async throws {
            try await scene { folder, bin, browser in
                let file = folder.appendingPathComponent("a.txt"), other = folder.appendingPathComponent("sub")
                try write("a", file)
                try fm.createDirectory(at: other, withIntermediateDirectories: true)
                _ = await browser.transfer(sources: [file], destination: other, move: true, operations: FileOperationManager())
                #expect(!exists(file))
                browser.undoLastAction()
                try await wait { exists(file) }
                #expect(read(file) == "a" && !exists(other.appendingPathComponent("a.txt")))
                _ = await browser.transfer(sources: [file], destination: other, move: false, operations: FileOperationManager())
                browser.undoLastAction()
                try await wait { !exists(other.appendingPathComponent("a.txt")) }
                #expect(read(file) == "a" && !exists(other.appendingPathComponent("a.txt")))
                #expect(read(bin.appendingPathComponent("a.txt")) == "a")
            }
        }

        // Renombrar varios intercambiando nombres (a↔b) y ⌘Z.
        @Test func undoBatchRenameThatSwapsNames() async throws {
            try await scene { folder, _, browser in
                for i in 1...3 { try write("\(i)", folder.appendingPathComponent("f\(i).txt")) }
                browser.reload()
                try await wait { browser.items.count == 3 }
                browser.sortCriteria = [SortCriterion(field: .name, ascending: true)]
                browser.sortedAgain()
                browser.selection = Set(browser.items.map(\.url))
                var request = BatchRenameRequest()
                request.pattern = "f{index}"; request.startIndex = 2 // f1→f2, f2→f3, f3→f4
                browser.batchRename(request)
                #expect(read(folder.appendingPathComponent("f2.txt")) == "1" && read(folder.appendingPathComponent("f4.txt")) == "3")
                browser.undoLastAction()
                for i in 1...3 { #expect(read(folder.appendingPathComponent("f\(i).txt")) == "\(i)") }
                #expect(!exists(folder.appendingPathComponent("f4.txt")))
            }
        }
    }
}
