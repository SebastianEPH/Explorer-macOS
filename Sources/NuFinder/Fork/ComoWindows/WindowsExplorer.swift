import AppKit
import SwiftUI

/// Fork: comportamiento del Explorador de archivos de Windows 11 (teclado, crear, renombrar,
/// pegar, borrar, barra de direcciones). Cada parte tiene su ajuste en Ajustes → Archivos →
/// «Como Windows 11»; todas apagadas = comportamiento original. Encendidas en `DefaultSettings.mine`.
enum WindowsExplorer {
    static let keysKey = "windows.keys"                  // Intro abre, F2, F5, ⌥←/→/↑, Inicio/Fin…
    static let backspaceKey = "windows.backspace"        // "back" | "trash" | "off"
    static let upFromDiskKey = "windows.upFromDiskToHome" // ↑ en la raíz de un disco → «Este Mac» (como «Este equipo»)
    static let newItemsInlineKey = "windows.newInline"   // «Nueva carpeta» creada ya, con el nombre editable
    static let renameStemKey = "windows.renameStem"      // al renombrar, seleccionar el nombre sin la extensión
    static let extensionWarningKey = "windows.extensionWarning"
    static let copyNamesKey = "windows.copyNames"        // «foto - copia.jpg», «foto (2).jpg»
    static let selectPastedKey = "windows.selectPasted"
    static let selectNextAfterDeleteKey = "windows.selectNextAfterDelete"
    static let selectChildOnUpKey = "windows.selectChildOnUp"
    static let addressBarKey = "windows.addressBar"      // cmd, %USERPROFILE%, rutas relativas, apps…
    static let typeAheadCycleKey = "windows.typeAheadCycle"
    static let gridKeysKey = "windows.gridKeys"          // flechas por columnas reales y ⇧ amplía
    static let zoomWheelKey = "windows.zoomWheel"        // ⌘ + rueda = tamaño de iconos

    static func isOn(_ key: String, _ defaults: UserDefaults = .standard) -> Bool { defaults.bool(forKey: key) }

    enum Backspace: String, CaseIterable, Identifiable {
        case off, back, trash
        var id: String { rawValue }
    }

    static func backspace(_ defaults: UserDefaults = .standard) -> Backspace {
        Backspace(rawValue: defaults.string(forKey: backspaceKey) ?? "") ?? .off
    }
}
