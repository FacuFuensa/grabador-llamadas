import AppKit
import AVFoundation
import ServiceManagement

final class AppDelegate: NSObject, NSApplicationDelegate {

    private enum Estado { case libre, grabando, procesando }

    private var estado: Estado = .libre { didSet { refrescarIcono() } }

    private let recorder = Recorder()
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
