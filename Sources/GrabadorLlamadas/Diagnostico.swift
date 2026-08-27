import AVFoundation
import CoreGraphics
import Foundation

/// Chequeo de todo lo que hace falta para poder grabar.
///
/// Ojo: los permisos se evalúan contra el proceso responsable. Corrido desde una terminal
/// hereda los permisos de ésta y da falsos positivos; el resultado que vale es el de la app
/// lanzada desde el Finder.
enum Diagnostico {

    struct Item {
        let ok: Bool
        let que: String
        let detalle: String
    }

    static func correr(pidiendoPermisos: Bool = false) -> [Item] {
        var items: [Item] = []
        let fm = FileManager.default

        if pidiendoPermisos, !CGPreflightScreenCaptureAccess() {
            // Dispara el diálogo del sistema y agrega la app a la lista de Ajustes.
            _ = CGRequestScreenCaptureAccess()
        }
        let pantalla = CGPreflightScreenCaptureAccess()
        items.append(Item(ok: pantalla, que: "Permiso de Grabación de Pantalla",
                          detalle: pantalla ? "" : "activalo en Ajustes y reabrí la app"))

        let estadoMic = AVCaptureDevice.authorizationStatus(for: .audio)
        if pidiendoPermisos, estadoMic == .notDetermined {
            let sem = DispatchSemaphore(value: 0)
            AVCaptureDevice.requestAccess(for: .audio) { _ in sem.signal() }
            _ = sem.wait(timeout: .now() + 30)
        }
        let micOK = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        items.append(Item(ok: micOK, que: "Permiso de Micrófono",
                          detalle: micOK ? "" : "activalo en Ajustes"))

        let entrada = AVCaptureDevice.default(for: .audio)
        items.append(Item(ok: entrada != nil, que: "Micrófono conectado",
                          detalle: entrada?.localizedName
                            ?? "sin entrada: se graba a los demás pero no a vos"))

        let modelo = fm.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/GrabadorLlamadas/models/ggml-large-v3-turbo.bin")
        let hayModelo = fm.fileExists(atPath: modelo.path)
        items.append(Item(ok: hayModelo, que: "Modelo de whisper",
                          detalle: hayModelo ? "" : "corré Scripts/instalar.sh"))

        func hay(_ binario: String) -> Bool {
            ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin"].contains {
                fm.isExecutableFile(atPath: "\($0)/\(binario)")
            }
        }
        for bin in ["ffmpeg", "whisper-cli"] {
            items.append(Item(ok: hay(bin), que: bin,
                              detalle: hay(bin) ? "" : "corré Scripts/instalar.sh"))
        }
        let claude = rutaDeClaude()
        items.append(Item(ok: claude != nil, que: "CLI de claude",
                          detalle: claude ?? "sin esto hay transcripción pero no resumen"))

        // La captura rápida es opcional: si no está configurada no cuenta como falta.
        // Configurada a medias sí, porque ahí sí hay algo roto.
        let token = Llavero.leerToken() != nil
        let cockpit = Config.urlCockpit
        let capturaOK: Bool
        let capturaDetalle: String
        switch (cockpit, token) {
        case (nil, false):
            capturaOK = true;  capturaDetalle = "sin configurar (opcional)"
        case (nil, true):
            capturaOK = false; capturaDetalle = "hay token pero falta CERO_OPS_URL en el config"
        case (.some(let u), false):
            capturaOK = false; capturaDetalle = "falta el token: menú → Configurar el token de capturas… (\(u))"
        case (.some(let u), true):
            capturaOK = true;  capturaDetalle = u
        }
        items.append(Item(ok: capturaOK, que: "Captura rápida", detalle: capturaDetalle))

        let scripts = Bundle.main.url(forResource: "procesar", withExtension: "sh") != nil
        items.append(Item(ok: scripts, que: "Scripts dentro de la app",
                          detalle: scripts ? "" : "recompilá con Scripts/build.sh"))

        return items
    }

    /// Busca `claude` donde suele quedar instalado: la app corre con un PATH mínimo
    /// y no lo encuentra si está bajo nvm o en ~/.local/bin.
    private static func rutaDeClaude() -> String? {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        var candidatos = [
            home.appendingPathComponent(".claude/local/claude").path,
            home.appendingPathComponent(".local/bin/claude").path,
            "/opt/homebrew/bin/claude",
            "/usr/local/bin/claude"
        ]
        let nvm = home.appendingPathComponent(".nvm/versions/node")
        if let versiones = try? fm.contentsOfDirectory(at: nvm, includingPropertiesForKeys: nil) {
            candidatos += versiones.map { $0.appendingPathComponent("bin/claude").path }
        }
        return candidatos.first { fm.isExecutableFile(atPath: $0) }
    }

    static func texto(_ items: [Item]) -> String {
        items.map {
            "\($0.ok ? "OK  " : "FALTA") \($0.que)\($0.detalle.isEmpty ? "" : " — \($0.detalle)")"
        }.joined(separator: "\n") + "\n"
    }
}
