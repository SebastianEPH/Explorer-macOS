import Foundation

/// Fork: mi configuración es la de por defecto. Lo que no esté guardado toma
/// estos valores; lo que cambies en Ajustes se guarda y manda sobre ellos.
enum DefaultSettings {
    /// La configuración del usuario del 22-11-2026, ahora por defecto.
    static var mine: [String: Any] {
        let home = NSHomeDirectory()
        return [
            "appearance.appIcon": "window-square",
            "appearance.appIconBackground": false,
            "appearance.appIconMargin": 0.1,
            "appearance.toolbarColor": "blue",
            "appearance.toolbarColorDark": "blue",
            "contextMenu.hidden": hiddenMenu,
            "customFavoritePaths": ["\(home)/Software Projects", "\(home)/Pictures"],
            "favoriteOrderPaths": [home, "\(home)/Software Projects", "\(home)/Desktop",
                                   "\(home)/Documents", "\(home)/Downloads", "\(home)/Pictures"],
            "files.compactHitArea": true,
            "search.folderOnly": true,
            "toolbar.showsSearchButton": true,
            "toolbar.terminalAppIcon": true,
            "toolbar.edgeMargin": 6.0,
            "files.narrowSizeColumn": true,
            "list.columnsToRight": true,
            "list.grayOutline": true,
            "search.showsScopeMenu": false,
            "files.gridSpacing": 18.0,
            "layout.compactTop": true,
            "layout.path": "buttons",
            "layout.showsTitle": false,
            "preferredTerminalPath": "/Applications/iTerm.app",
            "previewPane.visible": false,
            "showsSplitPane": false,
            "windows.newWindowsClean": true,
            "volumes.openWithSpinner": true,
            "dockMenu.newWindow": true,
            "dockMenu.home": false,
            "dockMenu.favorites": false,
            "dockMenu.disks": true,
            "statusBar.hideWhenNarrow": true,
            "toolbar.showsOperations": false,
            "toolbar.showsSplit": true,
            "view.default": "Icons",
            "view.sameEverywhere": true,
            "files.sortFoldersBySize": true,
            "sort.addedMixesFolders": true,
            "files.folderSizeParallel": 0,
            "volumes.ejectRetries": 3,
            "volumes.clearCaches": true,
            "cache.cleanupDays": 30,
            "trash.deleteInside": true,
            "transfer.windowsReplace": true,
            "operations.showsLog": true,
            "operations.showsBadge": true,
            "files.cutDimming": true,
            "drag.copyWithShift": true,
            "trash.showBar": true,
            "archive.moreFormats": true,
            "archive.showsProgress": true,
            "archive.existingFolder": "ask",
            "files.detectContent": true,
            "files.openPackages": true,
            "files.runCommandFiles": true,
            "middleClick.closesTab": true,
            "tabs.detachByDrag": true,
            "tabs.missingFolder": "message",
            "files.videoThumbnails": true,
            "files.kindColumn": "extension",
            "rename.widen": true,
            "pages.hideFolderButtons": true,
            "files.videoFrameMode": "percent",
            "disks.startupApple": true,
            "disks.info": true,
            "middleClick.folder": "newTab",
            "toolbar.showsNewWindow": true,
            "toolbar.showsRefresh": true,
            "toolbar.iconStyle": "apple",
            "toolbar.showsPathSort": false,
            "toolbar.showsHiddenFiles": true,
            "layout.roundedTabs": true,
            "view.iconSize": 40.0,
            "shortcut.commandPalette": "p",
            "fileViewer.enabled": true,
            "sidebar.networkInExplorer": true,
            "sidebar.airDropInExplorer": true,
            "alerts.centered": true,
            "trash.adminDelete": true,
            "view.friendlyFolderNames": true,
            "files.hideSystemFiles": true,
            "rename.box": true,
            "statusBar.iconSlider": true,
            "toolbar.windowsViewButton": false,
            "menu.organized": true,
            "windows.titleIsFolder": true,
            "menu.extras.options": false,
            "tabs.newTabFolder": HomePage.value,
            "windows.newFolder": HomePage.value,
            "startup.folder": HomePage.value,
            "sidebar.showsHome": true,
            "windows.keys": true,
            "windows.folderViews": true,
            "toolbar.windowsMenus": true,
            "windows.filters": true,
            "windows.groupBy": true,
            "windows.searchSyntax": true,
            "windows.systemClipboard": true,
            "windows.openPrompt": true,
            "windows.dropTargets": true,
            "home.showsFrequent": false,
            "home.showsRecent": false,
            "pages.hideTopBar": true,
            "drag.copyAcrossDisks": true,
            "windows.backspace": "back",
            "windows.gridKeys": true,
            "windows.typeAheadCycle": true,
            "windows.zoomWheel": true,
            "windows.newInline": true,
            "windows.upFromDiskToHome": true,
            "windows.renameStem": true,
            "windows.extensionWarning": true,
            "windows.copyNames": true,
            "windows.selectPasted": true,
            "windows.selectNextAfterDelete": true,
            "windows.selectChildOnUp": true,
            "windows.addressBar": true,
        ]
    }

    private static let hiddenMenu = [
        "archive:alias,archive:batchRename,archive:calculateSize,archive:checksums,archive:compare,archive:compress,archive:copyFileURL,archive:copyFilename,archive:copyPath,archive:duplicate,archive:getInfo,archive:newFile,archive:newFromTemplate,archive:openInTerminal,archive:quickLook,archive:revealInFinder,archive:share,archive:symbolicLink,archive:tags",
        "background:bgCopyFolderPath,background:bgHiddenFiles,background:bgPasteAs,background:bgRevealHidden,background:bgRevealInFinder",
        "file:alias,file:batchRename,file:calculateSize,file:checksums,file:compare,file:compress,file:copyFileURL,file:copyFilename,file:copyPath,file:duplicate,file:getInfo,file:newFile,file:newFolder,file:newFromTemplate,file:openInTerminal,file:quickLook,file:revealInFinder,file:share,file:symbolicLink,file:tags",
        "folder:alias,folder:batchRename,folder:calculateSize,folder:checksums,folder:compress,folder:copyFileURL,folder:copyFilename,folder:duplicate,folder:getInfo,folder:newFromTemplate,folder:quickLook,folder:symbolicLink,folder:tags",
        "image:alias,image:batchRename,image:calculateSize,image:checksums,image:compress,image:copyFileURL,image:copyFilename,image:copyPath,image:duplicate,image:getInfo,image:newFile,image:newFromTemplate,image:openInTerminal,image:quickLook,image:revealInFinder,image:share,image:symbolicLink,image:tags",
    ].joined(separator: ",")

    /// Solo en la app instalada: las pruebas usan los valores de fábrica.
    static var isInstalledApp: Bool { Bundle.main.bundleIdentifier == "com.miguelrodriguez.NuFinder" }

    /// Lo último que dejé configurado: se escribe al cambiar cualquier ajuste y
    /// se carga al arrancar como valor por defecto (gana sobre `mine`).
    static let snapshotFile = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Explorer/Ajustes.plist")

    /// Claves que no son ajustes (tamaño de ventanas, estado de macOS).
    static func isSetting(_ key: String) -> Bool {
        !["NSWindow Frame", "NSSplitView", "com_apple_", "NSNavPanel", "NSToolbar"].contains { key.hasPrefix($0) }
    }

    static func register(_ defaults: UserDefaults = .standard, force: Bool = false, file: URL = snapshotFile) {
        guard force || isInstalledApp else { return }
        var values = mine
        if let data = try? Data(contentsOf: file),
           let saved = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] {
            values.merge(saved) { _, new in new }
        }
        defaults.register(defaults: values)
        if !force { HomePage.migrate(defaults); WindowsFolderViews.migrateAppFolders(defaults); PackageOpen.migrate(defaults); AddedDate.migrate(defaults); startSaving() }
    }

    /// Las ventanas de las pruebas arrancan con mi configuración (la de `mine` y lo que tengo guardado), para
    /// que se vean y se comporten como mi app. Solo lee el archivo: una prueba nunca lo cambia. Lo que la
    /// prueba fije por su cuenta manda. `Scripts/test.sh` lo activa con `EXPLORER_MY_SETTINGS=1`.
    static func useMineInTests(_ defaults: UserDefaults = .standard, file: URL = snapshotFile,
                               asked: Bool = ProcessInfo.processInfo.environment["EXPLORER_MY_SETTINGS"] == "1") {
        guard asked, !isInstalledApp else { return }
        let chosen = defaults.volatileDomain(forName: UserDefaults.registrationDomain)
        var values = mine
        if let data = try? Data(contentsOf: file),
           let saved = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] {
            values.merge(saved) { _, new in new }
        }
        defaults.register(defaults: values.filter { chosen[$0.key] == nil })
    }

    /// Escribe en el archivo lo guardado ahora (solo ajustes).
    static func saveSnapshot(_ defaults: UserDefaults = .standard,
                             domain: String = Bundle.main.bundleIdentifier ?? "Explorer", file: URL = snapshotFile) {
        let values = (defaults.persistentDomain(forName: domain) ?? [:]).filter { isSetting($0.key) }
        guard !values.isEmpty,
              let data = try? PropertyListSerialization.data(fromPropertyList: values, format: .binary, options: 0) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
    }

    nonisolated(unsafe) private static var pending: DispatchWorkItem?
    nonisolated(unsafe) private static var observer: NSObjectProtocol?

    private static func startSaving() {
        guard observer == nil else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { saveSnapshot() } // la primera vez
        observer = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { _ in
            pending?.cancel()
            let work = DispatchWorkItem { saveSnapshot() }
            pending = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: work)
        }
    }
}
