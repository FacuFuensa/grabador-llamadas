import AppKit
import AVFoundation
import Foundation

// MARK: - Config

/// Lee el mismo `config` que usa procesar.sh, sin depender de un shell.
enum Config {

    static var soporte: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/GrabadorLlamadas", isDirectory: true)
    }

    static func valor(_ clave: String) -> String? {
        guard let texto = try? String(contentsOf: soporte.appendingPathComponent("config"),
                                      encoding: .utf8) else { return nil }
        for linea in texto.split(separator: "\n") {
            let l = linea.trimmingCharacters(in: .whitespaces)
            guard !l.hasPrefix("#"), let igual = l.firstIndex(of: "=") else { continue }
            guard String(l[l.startIndex..<igual]).trimmingCharacters(in: .whitespaces) == clave
            else { continue }
            var v = String(l[l.index(after: igual)...]).trimmingCharacters(in: .whitespaces)
            if v.count >= 2, v.hasPrefix("\""), v.hasSuffix("\"") { v = String(v.dropFirst().dropLast()) }
            return v.isEmpty ? nil : v
        }
        return nil
    }

    /// `autor` del contrato: mateo | joaco | facu. Sale de AUTOR y, si no está, se deriva
    /// de NOMBRE. Nunca se manda un valor inventado: esa columna tiene un check del lado
    /// del server, y una nota rechazada por el nombre del autor sería peor que una nota
    /// sin autor.
    static var autor: String? {
        let alias = ["mateo": "mateo", "joaco": "joaco", "joaquin": "joaco", "facu": "facu"]
        for candidato in [valor("AUTOR"), valor("NOMBRE")] {
            guard let c = candidato?
                .folding(options: .diacriticInsensitive, locale: Locale(identifier: "es"))
                .lowercased() else { continue }
            if let exacto = alias[c] { return exacto }
            if let porPrefijo = alias.first(where: { c.hasPrefix($0.key) })?.value { return porPrefijo }
        }
        return nil
    }

    static var urlCockpit: String? {
        guard var u = valor("CERO_OPS_URL") else { return nil }
        while u.hasSuffix("/") { u.removeLast() }
        return u.isEmpty ? nil : u
    }
}

// MARK: - Lo que no es interfaz

/// Sacar la foto, dejar la nota en disco y subirla. Sin AppKit de por medio salvo NSScreen,
/// para que el modo headless (`--capturar`) use exactamente el mismo camino que la ventana.
enum Captura {

    static var borrador: URL { Config.soporte.appendingPathComponent("captura-borrador", isDirectory: true) }
    static var cola: URL { Config.soporte.appendingPathComponent("capturas-pendientes", isDirectory: true) }

    /// 20 MB por adjunto y 4 adjuntos, como fija el contrato de /api/pendientes/ingest.
    static let topeAdjunto = 20 * 1024 * 1024
    static let topeAdjuntos = 4
    /// Una pantalla 5K en PNG se acerca peligrosamente al tope. Por encima de esto se
    /// re-encodea a JPEG, que también está en la whitelist de mimes del contrato.
    static let topeAntesDeJPEG = 8 * 1024 * 1024

    // MARK: Foto

    /// Congela la pantalla donde está el puntero. Devuelve el archivo, o nil si falló.
    @discardableResult
    static func sacarFoto(en carpeta: URL) -> URL? {
        let fm = FileManager.default
        try? fm.createDirectory(at: carpeta, withIntermediateDirectories: true)
        let destino = carpeta.appendingPathComponent("captura.png")
        try? fm.removeItem(at: destino)

        var argumentos = ["-x", "-t", "png"]
        if let rect = rectangroDelPuntero() { argumentos.append(rect) }
        argumentos.append(destino.path)

        guard correr("/usr/sbin/screencapture", argumentos),
              fm.fileExists(atPath: destino.path),
              let tamano = try? fm.attributesOfItem(atPath: destino.path)[.size] as? Int,
              tamano > 0
        else { return nil }

        if tamano > topeAntesDeJPEG, let jpg = aJPEG(destino) { return jpg }
        return destino
    }

    /// `screencapture -D` numera displays por el orden del sistema, que no tiene por qué
    /// coincidir con el de NSScreen.screens. En vez de adivinar el mapeo se pasa el
    /// rectángulo: screencapture lo espera con origen arriba-izquierda de la pantalla
    /// principal, y NSScreen usa abajo-izquierda, así que hay que dar vuelta la Y.
    /// Con un monitor a la izquierda del principal la x es negativa, y por eso el valor va
    /// pegado a la bandera (`-R-1920,0,…`) y no como argumento aparte.
    private static func rectangroDelPuntero() -> String? {
        let puntero = NSEvent.mouseLocation
        guard let principal = NSScreen.screens.first else { return nil }
        guard let pantalla = NSScreen.screens.first(where: { $0.frame.contains(puntero) })
                ?? NSScreen.main else { return nil }
        let f = pantalla.frame
        let x = Int(f.origin.x.rounded())
        let y = Int((principal.frame.maxY - f.maxY).rounded())
        return "-R\(x),\(y),\(Int(f.width.rounded())),\(Int(f.height.rounded()))"
    }

    private static func aJPEG(_ png: URL) -> URL? {
        guard let datos = try? Data(contentsOf: png),
              let rep = NSBitmapImageRep(data: datos),
              let jpeg = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.8])
        else { return nil }
        let destino = png.deletingLastPathComponent().appendingPathComponent("captura.jpg")
        guard (try? jpeg.write(to: destino)) != nil else { return nil }
        try? FileManager.default.removeItem(at: png)
        return destino
    }

    // MARK: Cola

    /// Mueve el borrador a la cola y le escribe el `captura.json`. El json se escribe
    /// ÚLTIMO a propósito: su presencia es lo que marca que la carpeta está lista para
    /// subir, así un cierre a mitad de camino no deja una nota a medias en la cola.
    @discardableResult
    static func encolar(texto: String, proyecto: String?) throws -> URL {
        let fm = FileManager.default
        let id = UUID().uuidString
        try fm.createDirectory(at: cola, withIntermediateDirectories: true)
        let destino = cola.appendingPathComponent(id, isDirectory: true)

        if fm.fileExists(atPath: borrador.path) {
            try fm.moveItem(at: borrador, to: destino)
        } else {
            try fm.createDirectory(at: destino, withIntermediateDirectories: true)
        }

        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]
        var cuerpo: [String: Any] = [
            "texto": texto,
            "capturado_en": iso.string(from: Date()),
            "id_externo": "captura-\(id)"
        ]
        if let proyecto { cuerpo["proyecto"] = proyecto }
        if let autor = Config.autor { cuerpo["autor"] = autor }

        let datos = try JSONSerialization.data(withJSONObject: cuerpo, options: [.prettyPrinted])
        try datos.write(to: destino.appendingPathComponent("captura.json"))
        return destino
    }

    /// Carpetas listas para subir. Las que tienen `error.txt` sólo entran si el reintento
    /// es a mano: un 401 no se arregla intentando de nuevo cada cinco minutos.
    static func pendientes(incluyendoFallidas: Bool = false) -> [URL] {
        let fm = FileManager.default
        let carpetas = (try? fm.contentsOfDirectory(at: cola, includingPropertiesForKeys: nil)) ?? []
        return carpetas.filter { c in
            guard c.hasDirectoryPath,
                  fm.fileExists(atPath: c.appendingPathComponent("captura.json").path)
            else { return false }
            if incluyendoFallidas { return true }
            return !fm.fileExists(atPath: c.appendingPathComponent("error.txt").path)
        }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    static func cuantasPendientes() -> Int { pendientes(incluyendoFallidas: true).count }

    // MARK: Subida

    enum Resultado {
        case subida
        case rechazada(String)   // 4xx: no se arregla reintentando
        case reintentar(String)  // red caída, 5xx: queda en la cola
        case sinConfigurar
    }

    static func subirPendientes(manual: Bool = false,
                                alTerminar: @escaping (Int, Int) -> Void = { _, _ in }) {
        let carpetas = pendientes(incluyendoFallidas: manual)
        guard !carpetas.isEmpty else { alTerminar(0, 0); return }
        DispatchQueue.global(qos: .utility).async {
            var ok = 0, mal = 0
            for c in carpetas {
                switch subir(carpeta: c) {
                case .subida: ok += 1
                default: mal += 1
                }
            }
            DispatchQueue.main.async { alTerminar(ok, mal) }
        }
    }

    /// Sincrónica a propósito: la usan la cola (en background) y el modo headless, que no
    /// tiene run loop donde esperar un callback.
    static func subir(carpeta: URL) -> Resultado {
        let fm = FileManager.default
        guard let base = Config.urlCockpit else { return .sinConfigurar }
        guard let token = Llavero.leerToken() else { return .sinConfigurar }
        guard let datos = try? Data(contentsOf: carpeta.appendingPathComponent("captura.json")),
              var cuerpo = (try? JSONSerialization.jsonObject(with: datos)) as? [String: Any]
        else { return .rechazada("captura.json ilegible") }

        var adjuntos: [[String: String]] = []
        for (nombre, mime) in [("captura.png", "image/png"),
                               ("captura.jpg", "image/jpeg"),
                               ("dictado.m4a", "audio/mp4")] {
            let f = carpeta.appendingPathComponent(nombre)
            guard let d = try? Data(contentsOf: f), !d.isEmpty, d.count <= topeAdjunto else { continue }
            adjuntos.append(["data_base64": d.base64EncodedString(), "mime": mime, "nombre": nombre])
        }
        if !adjuntos.isEmpty { cuerpo["adjuntos"] = Array(adjuntos.prefix(topeAdjuntos)) }

        guard let url = URL(string: base + "/api/pendientes/ingest"),
              let json = try? JSONSerialization.data(withJSONObject: cuerpo)
        else { return .rechazada("no se pudo armar el pedido") }

        var pedido = URLRequest(url: url)
        pedido.httpMethod = "POST"
        pedido.setValue("application/json", forHTTPHeaderField: "Content-Type")
        pedido.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        pedido.httpBody = json
        pedido.timeoutInterval = 120

        var estado = 0
        var respuesta = ""
        var fallo: Error?
        let semaforo = DispatchSemaphore(value: 0)
        URLSession.shared.dataTask(with: pedido) { datos, resp, error in
            estado = (resp as? HTTPURLResponse)?.statusCode ?? 0
            respuesta = String(data: datos ?? Data(), encoding: .utf8)?.prefix(500).description ?? ""
            fallo = error
            semaforo.signal()
        }.resume()
        _ = semaforo.wait(timeout: .now() + 150)

        if (200..<300).contains(estado) {
            try? fm.removeItem(at: carpeta)
            return .subida
        }
        let detalle = fallo?.localizedDescription ?? "HTTP \(estado) \(respuesta)"
        // Un 401 (token mal) o un 400 (body inválido) no se arreglan reintentando. Se deja
        // la marca para que el reintento automático la saltee, pero NO se borra nada: el
        // material es lo único que no se puede perder.
        if (400..<500).contains(estado), estado != 408, estado != 429 {
            try? detalle.write(to: carpeta.appendingPathComponent("error.txt"),
                               atomically: true, encoding: .utf8)
            return .rechazada(detalle)
        }
        return .reintentar(detalle)
    }

    // MARK: Transcripción

    /// Mismo whisper y mismo modelo que usa procesar.sh para las llamadas.
    static func transcribir(audio: URL) -> String? {
        let fm = FileManager.default
        let modelo = Config.soporte.appendingPathComponent("models/ggml-large-v3-turbo.bin")
        guard fm.fileExists(atPath: modelo.path),
              let ffmpeg = binario("ffmpeg"), let whisper = binario("whisper-cli")
        else { return nil }

        let wav = audio.deletingPathExtension().appendingPathExtension("wav")
        defer { try? fm.removeItem(at: wav) }
        guard correr(ffmpeg, ["-y", "-nostdin", "-loglevel", "error", "-i", audio.path,
                              "-ar", "16000", "-ac", "1", "-c:a", "pcm_s16le", wav.path])
        else { return nil }

        let base = audio.deletingPathExtension().path
        let nucleos = String(max(2, ProcessInfo.processInfo.activeProcessorCount - 2))
        guard correr(whisper, ["-m", modelo.path, "-f", wav.path, "-l", "es",
                               "-otxt", "-of", base, "-np", "-t", nucleos])
        else { return nil }

        let txt = URL(fileURLWithPath: base + ".txt")
        defer { try? fm.removeItem(at: txt) }
        guard let crudo = try? String(contentsOf: txt, encoding: .utf8) else { return nil }
        // whisper corta en líneas por segmento; para una nota de dos frases eso es ruido.
        let limpio = crudo.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        return limpio.isEmpty ? nil : limpio
    }

    // MARK: Procesos

    /// La app corre con un PATH mínimo, así que no alcanza con el nombre del binario.
    static func binario(_ nombre: String) -> String? {
        let fm = FileManager.default
        return ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/usr/sbin", "/bin"]
            .map { "\($0)/\(nombre)" }
            .first { fm.isExecutableFile(atPath: $0) }
    }

    @discardableResult
    static func correr(_ ruta: String, _ argumentos: [String]) -> Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: ruta)
        p.arguments = argumentos
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do {
            try p.run()
            p.waitUntilExit()
            return p.terminationStatus == 0
        } catch {
            return false
        }
    }
}
