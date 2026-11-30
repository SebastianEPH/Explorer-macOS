import Foundation

/// Fork: «Renombrar» no hacía nada. El campo aparecía, pero al cerrarse el menú contextual macOS
/// devuelve el foco a la lista justo después: el campo se quedaba visible sin foco, lo que se
/// escribía iba a la lista e Intro volvía a pedir el renombrado sin terminarlo.
/// Ahora, si el campo pierde el foco en el primer momento (`grace`) sin que se haya escrito nada,
/// lo recupera. Después, perder el foco se comporta como siempre.
enum RenameGuard {
    static let grace: TimeInterval = 1.5

    static func shouldRefocus(focused: Bool, appearedAt: Date, now: Date = Date(), nameChanged: Bool, stillRenaming: Bool) -> Bool {
        !focused && stillRenaming && !nameChanged && now.timeIntervalSince(appearedAt) <= grace
    }
}
