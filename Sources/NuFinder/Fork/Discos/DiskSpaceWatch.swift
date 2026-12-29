import AppKit

/// Fork: el espacio libre de los discos solo se leía al conectarlos o quitarlos. Ahora se mira cada
/// pocos segundos (fuera del hilo principal) y se avisa solo cuando cambia.
@MainActor
final class DiskSpaceWatch {
    static let shared = DiskSpaceWatch()
    static let didChange = Notification.Name("explorer.diskSpaceDidChange")

    private var last: [String: Int64] = [:]
    private var task: Task<Void, Never>?

    nonisolated static func changed(_ old: [String: Int64], _ new: [String: Int64]) -> Bool { old != new }

    nonisolated static func read() -> [String: Int64] {
        let volumes = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil, options: [.skipHiddenVolumes]) ?? []
        return volumes.reduce(into: [:]) { result, url in
            if MountedDisks.isMounted(url), let free = VolumeSpace.available(at: url, fresh: true) {
                result[url.path] = free >> 20 // por MB: el disco del sistema cambia unos bytes sin parar
            }
        }
    }

    func start(every seconds: Double = 3) {
        guard task == nil else { return }
        task = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(seconds))
                guard NSApp.isActive || NSApp.windows.contains(where: \.isVisible) else { continue }
                let now = await Task.detached { Self.read() }.value
                guard let self, Self.changed(self.last, now) else { continue }
                self.last = now
                VolumeSpace.forget()
                NotificationCenter.default.post(name: Self.didChange, object: nil)
            }
        }
    }
}
