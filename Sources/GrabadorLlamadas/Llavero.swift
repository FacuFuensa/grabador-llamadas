import Foundation
import Security

/// El token de capturas vive en el Keychain, nunca en el repo ni en el `config`, que es
/// un archivo de texto plano al lado de las transcripciones.
///
/// El ítem lo crea ESTA app y no el CLI `security` a propósito: un ítem creado por
/// `security` deja una ACL que sólo habilita a `security`, y la app se comería un diálogo
/// de llavero en cada lectura. Creado con SecItemAdd desde el propio binario, la app es
/// dueña del ítem y lee sin preguntar nada.
///
/// En una Mac sin certificado de firma la app queda firmada ad-hoc y su identidad es el
/// hash del binario: después de un rebuild macOS pregunta una vez y hay que darle
/// "Permitir siempre". Con un certificado Apple Development no pasa nunca, porque el
/// requisito queda atado al Team ID.
enum Llavero {

    static let servicio = "cero-capturas"

    enum Falla: LocalizedError {
        case vacio
        case sistema(OSStatus)

        var errorDescription: String? {
            switch self {
            case .vacio:
                return "El token está vacío."
            case .sistema(let st):
                let msg = SecCopyErrorMessageString(st, nil) as String? ?? "código \(st)"
                return "El llavero rechazó la operación: \(msg)"
            }
        }
    }

    private static func base() -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: servicio,
         kSecAttrAccount as String: NSUserName()]
    }

    static func leerToken() -> String? {
        var consulta = base()
        consulta[kSecReturnData as String] = true
        consulta[kSecMatchLimit as String] = kSecMatchLimitOne
        var salida: CFTypeRef?
        guard SecItemCopyMatching(consulta as CFDictionary, &salida) == errSecSuccess,
              let datos = salida as? Data,
              let texto = String(data: datos, encoding: .utf8)?
                  .trimmingCharacters(in: .whitespacesAndNewlines),
              !texto.isEmpty
        else { return nil }
        return texto
    }

    static func guardarToken(_ crudo: String) throws {
        let token = crudo.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { throw Falla.vacio }
        let datos = Data(token.utf8)

        let estado = SecItemUpdate(base() as CFDictionary,
                                   [kSecValueData as String: datos] as CFDictionary)
        if estado == errSecItemNotFound {
            var nuevo = base()
            nuevo[kSecValueData as String] = datos
            nuevo[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlocked
            nuevo[kSecAttrLabel as String] = "Grabador de Llamadas — token de capturas"
            let alta = SecItemAdd(nuevo as CFDictionary, nil)
            guard alta == errSecSuccess else { throw Falla.sistema(alta) }
        } else if estado != errSecSuccess {
            throw Falla.sistema(estado)
        }
    }

    static func borrarToken() {
        SecItemDelete(base() as CFDictionary)
    }
}
