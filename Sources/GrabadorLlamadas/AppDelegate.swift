import AppKit
import AVFoundation
import Carbon.HIToolbox
import ServiceManagement

final class AppDelegate: NSObject, NSApplicationDelegate {

    private enum Estado { case libre, grabando, procesando }

    private var estado: Estado = .libre { didSet { refrescarIcono() } }

    private let recorder = Recorder()
    // La captura rápida lleva su propio estado: si usara el `estado` de acá, sacar una
    // foto en medio de una llamada apagaría el punto rojo del ícono.
    private let captura = CapturaRapida()
    private var atajo: AtajoGlobal?
    private var atajoOcupado = false
    private var statusItem: NSStatusItem!
    private var cronometro: Timer?
    private var procesos: [Process] = []

    // Preferencias simples
    private var conPantalla: Bool {
        get { UserDefaults.standard.bool(forKey: "conPantalla") }
        set { UserDefaults.standard.set(newValue, forKey: "conPantalla") }
    }
    private var abrirResumen: Bool {
        get { UserDefaults.standard.object(forKey: "abrirResumen") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "abrirResumen") }
    }

    private var raizGrabaciones: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return docs.appendingPathComponent("Grabaciones de llamadas", isDirectory: true)
    }

    // MARK: - Ciclo de vida

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.imagePosition = .imageLeading
        refrescarIcono()
        armarMenu()

        recorder.onFalloInesperado = { [weak self] error in
            guard let self else { return }
            self.cronometro?.invalidate()
            self.estado = .libre
            self.armarMenu()
            self.alerta("Se cortó la grabación", error.localizedDescription)
        }

        try? FileManager.default.createDirectory(at: raizGrabaciones, withIntermediateDirectories: true)

        captura.hayLlamadaEnCurso = { [weak self] in self?.recorder.grabando ?? false }
        captura.onCambio = { [weak self] in self?.armarMenu() }
        captura.arrancar()

        // ⌥⌘C. Si otra app ya lo tiene, RegisterEventHotKey falla y no dice quién: el aviso
        // va en el título del ítem del menú, porque una alerta en cada arranque sería peor
        // que el problema.
        atajo = AtajoGlobal(tecla: UInt32(kVK_ANSI_C),
                            modificadores: UInt32(optionKey | cmdKey)) { [weak self] in
            self?.captura.abrir()
        }
        atajoOcupado = (atajo == nil)
        armarMenu()
    }

    func applicationWillTerminate(_ notification: Notification) {
        if recorder.grabando {
            let sem = DispatchSemaphore(value: 0)
            Task { await recorder.parar(); sem.signal() }
            _ = sem.wait(timeout: .now() + 8)
        }
    }

    // MARK: - Interfaz

    private func refrescarIcono() {
        guard let boton = statusItem?.button else { return }
        let (simbolo, descripcion): (String, String) = {
            switch estado {
            case .libre:      return ("waveform", "Listo para grabar")
            case .grabando:   return ("record.circle.fill", "Grabando")
            case .procesando: return ("ellipsis.circle", "Procesando")
            }
        }()
        let img = NSImage(systemSymbolName: simbolo, accessibilityDescription: descripcion)
        img?.isTemplate = (estado != .grabando)
        boton.image = img
        boton.contentTintColor = (estado == .grabando) ? .systemRed : nil
        if estado != .grabando { boton.title = "" }
    }

    private func armarMenu() {
        let menu = NSMenu()

        switch estado {
        case .libre:
            menu.addItem(item("Grabar llamada", #selector(accionGrabar), key: "r"))
        case .grabando:
            menu.addItem(item("Detener y transcribir", #selector(accionParar), key: "r"))
        case .procesando:
            let m = NSMenuItem(title: "Transcribiendo…", action: nil, keyEquivalent: "")
            m.isEnabled = false
            menu.addItem(m)
        }

        var titulo = "Captura rápida"
        let sinSubir = captura.pendientes
        if sinSubir > 0 { titulo += " (\(sinSubir) sin subir)" }
        if atajoOcupado { titulo += " — ⌥⌘C ocupado" }
        let cap = NSMenuItem(title: titulo, action: #selector(accionCaptura), keyEquivalent: "c")
        cap.keyEquivalentModifierMask = [.command, .option]
        cap.target = self
        menu.addItem(cap)

        if sinSubir > 0 {
            menu.addItem(item("Reintentar las capturas sin subir", #selector(accionReintentarCapturas)))
        }

        menu.addItem(.separator())

        let pantalla = item("Incluir pantalla", #selector(accionTogglePantalla))
        pantalla.state = conPantalla ? .on : .off
        pantalla.isEnabled = (estado == .libre)
        menu.addItem(pantalla)

        let resumen = item("Abrir el resumen al terminar", #selector(accionToggleResumen))
        resumen.state = abrirResumen ? .on : .off
        menu.addItem(resumen)

        let inicio = item("Abrir al iniciar sesión", #selector(accionToggleInicio))
        inicio.state = (SMAppService.mainApp.status == .enabled) ? .on : .off
        menu.addItem(inicio)

        menu.addItem(.separator())

        let recientes = NSMenuItem(title: "Grabaciones recientes", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        let carpetas = (try? FileManager.default.contentsOfDirectory(
            at: raizGrabaciones, includingPropertiesForKeys: nil))?
            .filter { $0.hasDirectoryPath }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
            .prefix(10) ?? []
        if carpetas.isEmpty {
            let vacio = NSMenuItem(title: "Todavía no hay ninguna", action: nil, keyEquivalent: "")
            vacio.isEnabled = false
            sub.addItem(vacio)
        } else {
            for c in carpetas {
                let mi = NSMenuItem(title: c.lastPathComponent, action: #selector(accionAbrirCarpeta(_:)), keyEquivalent: "")
                mi.target = self
                mi.representedObject = c
                sub.addItem(mi)
            }
        }
        recientes.submenu = sub
        menu.addItem(recientes)

        menu.addItem(item("Abrir carpeta de grabaciones", #selector(accionAbrirRaiz)))
        menu.addItem(item("Revisar permisos…", #selector(accionRevisarPermisos)))
        menu.addItem(item("Configurar el token de capturas…", #selector(accionToken)))

        menu.addItem(.separator())
        menu.addItem(item("Salir", #selector(accionSalir), key: "q"))

        statusItem.menu = menu
    }

    private func item(_ titulo: String, _ sel: Selector, key: String = "") -> NSMenuItem {
        let mi = NSMenuItem(title: titulo, action: sel, keyEquivalent: key)
        mi.target = self
        return mi
    }

    // MARK: - Acciones

    @objc private func accionTogglePantalla() { conPantalla.toggle(); armarMenu() }
    @objc private func accionToggleResumen() { abrirResumen.toggle(); armarMenu() }

    @objc private func accionAbrirRaiz() {
        NSWorkspace.shared.open(raizGrabaciones)
    }

    @objc private func accionAbrirCarpeta(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        NSWorkspace.shared.open(url)
    }

    @objc private func accionSalir() { NSApp.terminate(nil) }

    /// Sin esto la app no está en la barra después de un reinicio, y el primer síntoma
    /// es "no veo el botón".
    @objc private func accionToggleInicio() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            alerta("No se pudo cambiar el arranque automático", error.localizedDescription)
        }
        armarMenu()
    }

    @objc private func accionCaptura() { captura.abrir() }

    @objc private func accionReintentarCapturas() { captura.subirCola(manual: true) }

    /// El token nunca pasa por un archivo ni por el historial del shell: se pega acá y va
    /// derecho al Keychain, escrito por la propia app para que después pueda leerlo sin
    /// que macOS pregunte nada.
    @objc private func accionToken() {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = "Token de la captura rápida"
        a.informativeText = "Pegá el CERO_CAPTURAS_TOKEN del cockpit. Se guarda en el Keychain "
            + "de esta Mac; no queda en ningún archivo del repo."
        let campo = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        campo.placeholderString = Llavero.leerToken() == nil
            ? "pegalo acá"
            : "ya hay uno guardado — pegá otro para reemplazarlo"
        a.accessoryView = campo
        a.addButton(withTitle: "Guardar")
        a.addButton(withTitle: "Cancelar")
        a.window.initialFirstResponder = campo
        guard a.runModal() == .alertFirstButtonReturn else { return }
        do {
            try Llavero.guardarToken(campo.stringValue)
            if Config.urlCockpit == nil {
                alerta("Token guardado, pero falta la URL del cockpit",
                       "Agregá CERO_OPS_URL a ~/Library/Application Support/GrabadorLlamadas/config.")
            } else {
                captura.subirCola(manual: true)
            }
        } catch {
            alerta("No se pudo guardar el token", error.localizedDescription)
        }
        armarMenu()
    }

    @objc private func accionRevisarPermisos() {
        let items = Diagnostico.correr(pidiendoPermisos: true)
        let faltan = items.filter { !$0.ok }
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = faltan.isEmpty ? "Todo listo para grabar" : "Falta algo"
        a.informativeText = Diagnostico.texto(items)
        a.alertStyle = faltan.isEmpty ? .informational : .warning
        if faltan.contains(where: { $0.que.contains("Grabación de Pantalla") }) {
            a.informativeText += "\nDespués de activar el permiso de pantalla, cerrá la app y volvé a abrirla."
            a.addButton(withTitle: "Abrir Ajustes")
            a.addButton(withTitle: "Cerrar")
            if a.runModal() == .alertFirstButtonReturn,
               let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                NSWorkspace.shared.open(url)
            }
        } else {
            a.addButton(withTitle: "Entendido")
            a.runModal()
        }
    }

    @objc private func accionGrabar() {
        Task { @MainActor in
            guard await Recorder.pedirPermisoMicrofono() else {
                alertaPermiso(
                    "Falta el permiso de Micrófono",
                    "Sin micrófono se graba a los demás pero no a vos.",
                    panel: "Privacy_Microphone"
                )
                return
            }

            // Sin entrada de audio no hay nada que grabar de tu lado. Pasa seguido cuando
            // se desconectan los AirPods, o en una Mac mini sin micrófono incorporado.
            if AVCaptureDevice.default(for: .audio) == nil {
                NSApp.activate(ignoringOtherApps: true)
                let a = NSAlert()
                a.messageText = "No hay ningún micrófono conectado"
                a.informativeText = "Se va a grabar sólo lo que suene en la Mac: los demás sí, "
                    + "vos no. Conectá auriculares o un micrófono si querés que también se "
                    + "grabe tu voz."
                a.alertStyle = .warning
                a.addButton(withTitle: "Grabar igual")
                a.addButton(withTitle: "Cancelar")
                guard a.runModal() == .alertFirstButtonReturn else { return }
            }

            let carpeta = raizGrabaciones.appendingPathComponent(nombreDeSesion(), isDirectory: true)
            do {
                try await recorder.empezar(carpeta: carpeta, conPantalla: conPantalla)
                estado = .grabando
                armarMenu()
                arrancarCronometro()
            } catch Recorder.RecorderError.sinPermisoPantalla {
                alertaPermiso(
                    "Falta el permiso de Grabación de Pantalla",
                    "macOS pide este permiso incluso para capturar sólo el audio del sistema.\n\n"
                    + "1. Activá «Grabador de Llamadas» en la lista.\n"
                    + "2. Cerrá la app (Salir) y volvé a abrirla: macOS no aplica este permiso "
                    + "hasta que la app reinicia.",
                    panel: "Privacy_ScreenCapture"
                )
            } catch {
                alerta("No se pudo empezar a grabar", error.localizedDescription)
            }
        }
    }

    @objc private func accionParar() {
        cronometro?.invalidate()
        cronometro = nil
        Task { @MainActor in
            estado = .procesando
            armarMenu()
            let carpeta = await recorder.parar()
            guard let carpeta else {
                estado = .libre
                armarMenu()
                return
            }
            procesar(carpeta: carpeta)
        }
    }

    private func arrancarCronometro() {
        cronometro = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            guard let self, let inicio = self.recorder.inicio else { return }
            let t = Int(Date().timeIntervalSince(inicio))
            self.statusItem.button?.title = String(format: " %d:%02d", t / 60, t % 60)
        }
        RunLoop.main.add(cronometro!, forMode: .common)
    }

    private func nombreDeSesion() -> String {
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyy-MM-dd HH-mm"
        return fmt.string(from: Date())
    }

    // MARK: - Post-proceso

    private func procesar(carpeta: URL) {
        guard let script = Bundle.main.url(forResource: "procesar", withExtension: "sh") else {
            estado = .libre
            armarMenu()
            alerta("Falta el script de proceso", "No se encontró procesar.sh dentro de la app.")
            NSWorkspace.shared.open(carpeta)
            return
        }

        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/zsh")
        p.arguments = [script.path, carpeta.path]
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        p.environment = env

        let log = carpeta.appendingPathComponent("proceso.log")
        FileManager.default.createFile(atPath: log.path, contents: nil)
        if let fh = try? FileHandle(forWritingTo: log) {
            p.standardOutput = fh
            p.standardError = fh
        }

        p.terminationHandler = { [weak self] proc in
            DispatchQueue.main.async {
                guard let self else { return }
                self.procesos.removeAll { $0 == proc }
                self.estado = .libre
                self.armarMenu()

                let resumen = carpeta.appendingPathComponent("resumen.md")
                if proc.terminationStatus == 0, FileManager.default.fileExists(atPath: resumen.path) {
                    NSSound(named: "Glass")?.play()
                    if self.abrirResumen { NSWorkspace.shared.open(resumen) }
                } else {
                    NSWorkspace.shared.open(carpeta)
                    self.alerta(
                        "La grabación se guardó, pero falló el post-proceso",
                        "El audio está intacto en la carpeta. Mirá proceso.log para ver qué pasó."
                    )
                }
            }
        }

        do {
            try p.run()
            procesos.append(p)
        } catch {
            estado = .libre
            armarMenu()
            alerta("No se pudo lanzar el post-proceso", error.localizedDescription)
            NSWorkspace.shared.open(carpeta)
        }
    }

    // MARK: - Alertas

    private func alerta(_ titulo: String, _ detalle: String) {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = titulo
        a.informativeText = detalle
        a.alertStyle = .warning
        a.addButton(withTitle: "Entendido")
        a.runModal()
    }

    private func alertaPermiso(_ titulo: String, _ detalle: String, panel: String) {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = titulo
        a.informativeText = detalle
        a.alertStyle = .warning
        a.addButton(withTitle: "Abrir Ajustes")
        a.addButton(withTitle: "Cancelar")
        if a.runModal() == .alertFirstButtonReturn,
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(panel)") {
            NSWorkspace.shared.open(url)
        }
    }
}
