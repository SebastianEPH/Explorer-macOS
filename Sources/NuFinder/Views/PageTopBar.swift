import Foundation
import SwiftUI

/// Fork: en «Este Mac» y AirDrop la barra de flechas, ruta y «Buscar por nombre de archivo» no servía
/// (no son carpetas). Se quita en las dos páginas. `pages.hideTopBar` apagado = la barra en «Este Mac»
/// (en AirDrop nunca, ahí la pidió quitar el usuario desde el principio).
enum PageTopBar {
    static let key = "pages.hideTopBar"
    /// true = mostrar la barra también en las páginas.
    static func showsOnPages(_ defaults: UserDefaults = .standard) -> Bool { !defaults.bool(forKey: key) }
}
