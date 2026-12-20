import AppKit
import SwiftUI

/// Fork: en la Papelera quedaban cosas sin borrar (bloqueadas, de solo lectura, o de otro dueño,
/// p. ej. de root o copiadas de otro disco). Como Windows, que borra sin quejarse:
/// 1. sin permisos: se desbloquean (`chflags nouchg`) y se les da escritura (`chmod u+rwX`) y se reintenta;
/// 2. si aún falla: como administrador con un ayudante que **solo** borra dentro de una papelera
///    (`helperPath`, lo comprueba él mismo con rutas reales). Va en la regla de sudo de Explorer
///    (`AdminAuthorization`): Touch ID una sola vez y después nunca más se pide.
/// `trash.adminDelete` apagado = original (lo que no se puede borrar se queda y se avisa).
enum TrashAdminDelete {
    static let key = "trash.adminDelete"
    static func isOn(_ defaults: UserDefaults = .standard) -> Bool { defaults.bool(forKey: key) }
    static let helperPath = "/usr/local/libexec/explorer-trash-delete"

    /// Ayudante (lo instala root junto con la regla de sudo). Rechaza todo lo que no esté dentro de
    /// `~/.Trash` del usuario o de `/Volumes/*/.Trashes/<uid>`, después de resolver enlaces.
    static let helperScript = """
    #!/bin/sh
    # Explorer: borra para siempre SOLO dentro de la Papelera del usuario. Uso: <usuario> <ruta>...
    u="$1"; shift
    [ -n "$u" ] || exit 64
    if [ -n "$SUDO_USER" ] && [ "$SUDO_USER" != "$u" ]; then exit 77; fi
    home=$(/usr/bin/dscl . -read "/Users/$u" NFSHomeDirectory | /usr/bin/awk '{print $2}')
    uid=$(/usr/bin/id -u "$u") || exit 67
    [ -n "$home" ] || exit 67
    status=0
    for p in "$@"; do
      name=$(/usr/bin/basename "$p")
      case "$name" in .|..|'') echo "rechazado: $p" >&2; status=1; continue;; esac
      parent=$(cd "$(/usr/bin/dirname "$p")" 2>/dev/null && pwd -P) || { status=1; continue; }
      ok=0
      case "$parent/" in "$home/.Trash/"*) ok=1;; /Volumes/*/.Trashes/"$uid"/*) ok=1;; esac
      [ "$ok" = 1 ] || { echo "fuera de la Papelera: $p" >&2; status=1; continue; }
      /usr/bin/chflags -R -P noschg,nouchg "$parent/$name" 2>/dev/null
      /bin/rm -rf "$parent/$name" || status=1
    done
    exit $status
    """

    /// Guion de root que instala el ayudante (va dentro de `installRuleScript`).
    static func installHelperScript() -> String {
        "/bin/mkdir -p /usr/local/libexec && printf '%s\\n' \(SMBServer.quoted(helperScript)) > \(helperPath) && "
            + "/usr/sbin/chown root:wheel \(helperPath) && /bin/chmod 0755 \(helperPath)"
    }

    /// Paso 1 (sin permisos): desbloquea y da escritura a lo que es del usuario, y reintenta.
    nonisolated static func unlockAndRemove(_ url: URL) throws {
        let p = Process()
        p.executableURL = URL(filePath: "/bin/sh")
        p.arguments = ["-c", "/usr/bin/chflags -R -P nouchg \"$1\" 2>/dev/null; /bin/chmod -R u+rwX \"$1\" 2>/dev/null; "
                       + "/bin/chmod u+rwx \"$(dirname \"$1\")\" 2>/dev/null", "sh", url.path]
        try p.run(); p.waitUntilExit()
        try FileManager.default.removeItem(at: url)
    }

    /// Paso 2: como administrador, todo junto (un solo permiso). nil = bien.
    nonisolated(unsafe) static var runAsAdmin: @Sendable ([URL]) -> String? = { urls in
        let args = ([NSUserName()] + urls.map(\.path)).map(SMBServer.quoted).joined(separator: " ")
        return AdminAuthorization.run("$SUDO \(helperPath) \(args)")
    }
}

struct TrashAdminDeleteToggle: View {
    @AppStorage(TrashAdminDelete.key) private var on = false

    var body: some View {
        Toggle(isOn: $on) {
            Label("Delete everything in the Trash, even locked items", systemImage: "lock.open.trianglebadge.exclamationmark")
            Text("Locked, read-only or other users’ items in the Trash are deleted too. If administrator permission is needed, Touch ID is asked once and then never again (Settings → System → Permissions). Off: they stay in the Trash, as before.")
        }
        HStack(spacing: 6) {
            Image(systemName: "lock.fill").foregroundStyle(.secondary)
            Image(systemName: "arrow.right").font(.caption2).foregroundStyle(.secondary)
            Image(systemName: on ? "trash.slash.fill" : "lock.fill").foregroundStyle(on ? Color.red : Color.secondary)
        }
        .accessibilityHidden(true)
    }
}
