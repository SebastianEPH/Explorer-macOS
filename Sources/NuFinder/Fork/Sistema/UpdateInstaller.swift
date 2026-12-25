import Foundation
import Security

/// El último paso de una actualización: cambiar la app vieja por la nueva sin quedarse sin ninguna.
enum UpdateInstaller {
    /// $1 app nueva · $2 dónde va · $3 carpeta de trabajo · $4 app actual · $5 proceso que tiene que cerrarse.
    /// Antes borraba la app actual y luego movía la nueva: si eso fallaba, no quedaba Explorer. Ahora la actual
    /// se aparta y, si la nueva no se puede poner en su sitio, vuelve.
    static let script = """
    while kill -0 "$5" 2>/dev/null; do sleep 0.2; done
    mkdir -p "$3/anterior"
    xattr -dr com.apple.quarantine "$1" 2>/dev/null
    if [ "$2" != "$4" ] && [ -e "$2" ]; then mkdir -p "$3/otra" && mv "$2" "$3/otra/"; fi
    if mv "$4" "$3/anterior/app" && mv "$1" "$2"; then
      ${OPEN:-/usr/bin/open} "$2"
      rm -rf "$3"
    else
      if [ -e "$3/anterior/app" ]; then rm -rf "$2"; mv "$3/anterior/app" "$4"; fi
      ${OPEN:-/usr/bin/open} "$4"
      exit 1
    fi
    """

    /// Instalada con `Scripts/install_local.sh` y el certificado propio de este Mac (`Scripts/local_signing.sh`).
    static func isSignedOnThisMac(_ app: URL = Bundle.main.bundleURL) -> Bool {
        guard let code = code(app), let certificate = (information(code)[kSecCodeInfoCertificates as String] as? [SecCertificate])?.first else { return false }
        return SecCertificateCopySubjectSummary(certificate) as String? == "Explorer Firma (este Mac)"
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
