import Foundation
import Security

/// El último paso de una actualización: cambiar la app vieja por la nueva sin quedarse sin ninguna y sin fallar en silencio.
/// Antes lo hacía un guion con Explorer ya cerrado: si macOS no lo dejaba, volvía a abrirse la vieja y no se sabía por qué.
/// Ahora se cambia con Explorer abierto: si falla, no se cierra y dice la causa.
enum UpdateInstaller {
    /// Espera a que se cierre Explorer, abre la nueva y borra lo que sobra. $1 proceso · $2 app · $3… lo que se borra.
    static let relaunchScript = """
    pid="$1"; app="$2"; shift 2
    while kill -0 "$pid" 2>/dev/null; do sleep 0.2; done
    ${OPEN:-/usr/bin/open} "$app"
    rm -rf "$@"
    """

    enum Problem: LocalizedError, Equatable {
        /// macOS lo impide: falta el permiso «Administración de apps» (EPERM).
        case blockedByMacOS
        /// Tu usuario no puede escribir ahí, o es un disco de solo lectura.
        case folder(String)

        var errorDescription: String? {
            switch self {
            case .blockedByMacOS:
                let name = SystemSettingsNames.text("APPLICATION_BUNDLES") ?? String(localized: "App Management")
                return String(localized: "macOS doesn’t let Explorer replace itself. Turn on Explorer in “\(name)” and try again.")
            case .folder(let path):
                return String(localized: "Your user can’t change the apps in “\(path)”. Download the new version and replace Explorer by hand.")
            }
        }
    }

    /// Cambia `old` por `new` de golpe y devuelve dónde quedó la vieja. Si no se puede, `old` sigue en su sitio.
    static func replace(_ old: URL, with new: URL) throws -> URL {
        let fm = FileManager.default, folder = old.deletingLastPathComponent()
        let staged = folder.appendingPathComponent(".Explorer-\(UUID().uuidString).app")
        do { try fm.moveItem(at: new, to: staged) } catch { // puede venir de otro disco: ahí se copia
            try? fm.removeItem(at: staged)
            throw Problem.folder(folder.path)
        }
        if renamex_np(staged.path, old.path, UInt32(RENAME_SWAP)) == 0 { return staged }
        var code = errno
        if code == ENOTSUP || code == EINVAL { // discos que no saben intercambiar (exFAT)
            let aside = folder.appendingPathComponent(".Explorer-\(UUID().uuidString).app")
            if rename(old.path, aside.path) == 0 {
                if rename(staged.path, old.path) == 0 { return aside }
                code = errno
                rename(aside.path, old.path)
            } else { code = errno }
        }
        try? fm.removeItem(at: staged)
        throw code == EPERM ? Problem.blockedByMacOS : Problem.folder(folder.path)
    }

    /// Dónde está de verdad la app. Si se abrió sin moverla a Aplicaciones con el Finder, macOS la ejecuta desde una
    /// copia de solo lectura («AppTranslocation») y ahí no se puede cambiar nada.
    static func realLocation(of app: URL = Bundle.main.bundleURL) -> URL {
        typealias Original = @convention(c) (CFURL, UnsafeMutablePointer<Unmanaged<CFError>?>?) -> Unmanaged<CFURL>?
        guard app.path.contains("/AppTranslocation/"),
              let security = dlopen("/System/Library/Frameworks/Security.framework/Security", RTLD_LAZY),
              let symbol = dlsym(security, "SecTranslocateCreateOriginalPathForURL") else { return app }
        return unsafeBitCast(symbol, to: Original.self)(app as CFURL, nil)?.takeRetainedValue() as URL? ?? app
    }

    enum Trust { case trusted, otherCertificate, rejected }

    /// Certificado con el que se publican las versiones (`Scripts/publish_release.sh` comprueba que sea este).
    static let publishedCertificate = "b887112e45b810b8ce104becb1e75d18f7123fb6"

    /// `otherCertificate`: es una versión publicada de verdad, pero la instalada va firmada con otro certificado (se
    /// compiló en este Mac, o es de antes de la 1.55). Se puede poner, avisando de que macOS volverá a pedir los permisos.
    static func trust(_ app: URL, current: URL = Bundle.main.bundleURL, published: String = publishedCertificate) -> Trust {
        if isTrusted(app, current: current) { return .trusted }
        guard let new = code(app), let installed = code(current), let id = identifier(installed) else { return .rejected }
        var requirement: SecRequirement?
        guard SecRequirementCreateWithString("identifier \"\(id)\" and certificate leaf = H\"\(published)\"" as CFString, [], &requirement) == errSecSuccess,
              let requirement,
              SecStaticCodeCheckValidity(new, SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate), requirement) == errSecSuccess
        else { return .rejected }
        return .otherCertificate
    }

    /// La app descargada está entera (firma válida), es Explorer y, si la instalada va firmada con un certificado,
    /// lleva el mismo. Una firmada sin certificado no se puede comparar: ahí solo se puede pedir lo primero.
    static func isTrusted(_ app: URL, current: URL = Bundle.main.bundleURL) -> Bool {
        guard let new = code(app), SecStaticCodeCheckValidity(new, SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate), nil) == errSecSuccess,
              identifier(new) != nil else { return false }
        guard let installed = code(current), let id = identifier(installed) else { return true }
        guard identifier(new) == id else { return false }
        guard hasCertificate(installed) else { return true }
        var requirement: SecRequirement?
        guard SecCodeCopyDesignatedRequirement(installed, [], &requirement) == errSecSuccess, let requirement else { return true }
        return SecStaticCodeCheckValidity(new, [], requirement) == errSecSuccess
    }

    private static func code(_ url: URL) -> SecStaticCode? {
        var code: SecStaticCode?
        return SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess ? code : nil
    }

    private static func information(_ code: SecStaticCode) -> [String: Any] {
        var info: CFDictionary?
        SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info)
        return info as? [String: Any] ?? [:]
    }

    private static func identifier(_ code: SecStaticCode) -> String? { information(code)[kSecCodeInfoIdentifier as String] as? String }
    private static func hasCertificate(_ code: SecStaticCode) -> Bool {
        (information(code)[kSecCodeInfoCertificates as String] as? [Any])?.isEmpty == false
    }
}
