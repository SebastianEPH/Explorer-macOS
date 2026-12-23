import Foundation
import SwiftUI

/// Fork: en «Este Mac» y AirDrop la barra de flechas, ruta y «Buscar por nombre de archivo» no servía
/// (no son carpetas). Se quita en las dos páginas. `pages.hideTopBar` apagado = la barra en «Este Mac»
/// (en AirDrop nunca, ahí la pidió quitar el usuario desde el principio).
/// Fork: botones de la barra de arriba que no sirven en las páginas (Este Mac, Red, AirDrop): no son
/// carpetas, así que «Archivos ocultos», «Actualizar» y «Terminal» no hacen nada ahí. `pages.hideFolderButtons`
/// apagado = se ven siempre, como antes.
enum PageToolbar {
    static let key = "pages.hideFolderButtons"
    /// ¿Se oculta un botón de carpeta en esta ubicación?
    static func hidesFolderButtons(at url: URL, defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: key) && HomePage.isHome(url)
    }
}

enum PageTopBar {
    static let key = "pages.hideTopBar"
    /// true = mostrar la barra también en las páginas.
    static func showsOnPages(_ defaults: UserDefaults = .standard) -> Bool { !defaults.bool(forKey: key) }
}
