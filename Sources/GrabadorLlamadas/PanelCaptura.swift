import AppKit
import AVFoundation
import Foundation

/// NSTextView con texto de pista, que AppKit no trae de fábrica.
final class TextoConPista: NSTextView {
    var pista = ""

    override func draw(_ dirty: NSRect) {
        super.draw(dirty)
        guard string.isEmpty else { return }
        let atributos: [NSAttributedString.Key: Any] = [
            .font: font ?? NSFont.systemFont(ofSize: 13),
            .foregroundColor: NSColor.placeholderTextColor
        ]
        pista.draw(at: NSPoint(x: textContainerInset.width + 5, y: textContainerInset.height + 1),
                   withAttributes: atributos)
    }

    override func didChangeText() {
        super.didChangeText()
        needsDisplay = true
    }
}

/// La ventanita de la captura rápida.
///
/// Estado propio, aparte del `Estado` del AppDelegate: ese maneja el ícono ∿ / grabando /
/// procesando de las llamadas, y si la captura lo tocara, sacar una foto en medio de una
/// llamada apagaría el punto rojo.
final class CapturaRapida: NSObject, NSWindowDelegate, NSTextViewDelegate {

    /// La captura consulta, no manda: el micrófono es de la llamada si hay una en curso.
    var hayLlamadaEnCurso: () -> Bool = { false }
    /// Para que el menú refresque el contador de pendientes.
    var onCambio: () -> Void = {}

    private static let pistaTeclas = "⌘R dictar · ↩ mandar · esc descartar"

    private var panel: NSPanel?
    private var imagen: URL?
    private var texto: TextoConPista!
    private var proyectos: NSPopUpButton!
    private var botonGrabar: NSButton!
    private var botonMandar: NSButton!
    private var estado: NSTextField!

    private var grabador: AVAudioRecorder?
    private var audio: URL?
    private var inicio: Date?
    private var cronometro: Timer?
    private var reintentos: Timer?
    private var mandado = false
    private var transcribiendo = false

    // MARK: - Ciclo

    func arrancar() {
        // Lo que quedó de una sesión anterior sube apenas se abre la app.
        subirCola()
        reintentos = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in
            self?.subirCola()
        }
    }

    var pendientes: Int { Captura.cuantasPendientes() }

    func subirCola(manual: Bool = false) {
        Captura.subirPendientes(manual: manual) { [weak self] ok, mal in
            guard let self else { return }
            if ok > 0 { NSSound(named: "Glass")?.play() }
            if mal > 0 { NSSound(named: "Funk")?.play() }
            self.onCambio()
        }
    }

    // MARK: - Abrir

    func abrir() {
        if let p = panel {
            NSApp.activate(ignoringOtherApps: true)
            p.makeKeyAndOrderFront(nil)
            return
        }

        // La foto va PRIMERO. Si activáramos la app antes, la ventanita saldría en la
        // captura — que es justo lo que este modo viene a evitar.
        try? FileManager.default.removeItem(at: Captura.borrador)
        guard let png = Captura.sacarFoto(en: Captura.borrador) else {
            NSApp.activate(ignoringOtherApps: true)
            let a = NSAlert()
            a.messageText = "No se pudo sacar la captura"
            a.informativeText = "Suele ser el permiso de Grabación de Pantalla: activá "
                + "«Grabador de Llamadas» en Ajustes y volvé a abrir la app.\n\n"
                + "Es el mismo permiso que usa la grabación de llamadas."
            a.alertStyle = .warning
            a.addButton(withTitle: "Abrir Ajustes")
            a.addButton(withTitle: "Cancelar")
            if a.runModal() == .alertFirstButtonReturn,
               let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                NSWorkspace.shared.open(url)
            }
            return
        }
        imagen = png
        mandado = false
        armarPanel(png)
    }

    private func armarPanel(_ png: URL) {
        let ancho: CGFloat = 440, margen: CGFloat = 16, fila: CGFloat = 28, altoTexto: CGFloat = 88
        let util = ancho - margen * 2
        let img = NSImage(contentsOf: png)
        let relacion = (img?.size.height ?? 9) / max(img?.size.width ?? 16, 1)
        let altoMini = max(80, min(200, (util * relacion).rounded()))

        let yAbajo = margen
        let yTexto = yAbajo + fila + 12
        let yGrabar = yTexto + altoTexto + 12
        let yMini = yGrabar + fila + 12
        let alto = yMini + altoMini + margen

        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: ancho, height: alto),
                        styleMask: [.titled, .closable, .utilityWindow],
                        backing: .buffered, defer: false)
        p.title = "Captura rápida"
        p.isFloatingPanel = true
        p.level = .floating
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        p.delegate = self
        guard let v = p.contentView else { return }

        let mini = NSImageView(frame: NSRect(x: margen, y: yMini, width: util, height: altoMini))
        mini.image = img
        mini.imageScaling = .scaleProportionallyUpOrDown
        mini.wantsLayer = true
        mini.layer?.borderWidth = 1
        mini.layer?.borderColor = NSColor.separatorColor.cgColor
        mini.layer?.cornerRadius = 5
        mini.toolTip = "Click para verla en grande"
        mini.addGestureRecognizer(NSClickGestureRecognizer(target: self, action: #selector(verImagen)))
        v.addSubview(mini)

        botonGrabar = NSButton(title: "● Grabar", target: self, action: #selector(alternarGrabacion))
        botonGrabar.frame = NSRect(x: margen, y: yGrabar, width: 130, height: fila)
        botonGrabar.bezelStyle = .rounded
        // ⌘R y no la barra espaciadora: el foco arranca en el campo de texto, donde la
        // barra escribe un espacio.
        botonGrabar.keyEquivalent = "r"
        botonGrabar.keyEquivalentModifierMask = [.command]
        if hayLlamadaEnCurso() {
            botonGrabar.isEnabled = false
            botonGrabar.toolTip = "El micrófono lo está usando la llamada que estás grabando."
        }
        v.addSubview(botonGrabar)

        estado = NSTextField(labelWithString: hayLlamadaEnCurso()
            ? "el micrófono está en la llamada — escribilo"
            : Self.pistaTeclas)
        estado.frame = NSRect(x: margen + 130 + 10, y: yGrabar + 5,
                              width: util - 130 - 10, height: 18)
        estado.font = .systemFont(ofSize: 11)
        estado.textColor = .secondaryLabelColor
        estado.lineBreakMode = .byTruncatingTail
        v.addSubview(estado)

        let scroll = NSScrollView(frame: NSRect(x: margen, y: yTexto, width: util, height: altoTexto))
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.drawsBackground = true
        let tv = TextoConPista(frame: NSRect(x: 0, y: 0, width: util, height: altoTexto))
        tv.pista = "Qué viste… (arrancá con ops, arq, platform o app)"
        tv.font = .systemFont(ofSize: 13)
        tv.isRichText = false
        tv.delegate = self
        tv.isVerticallyResizable = true
        tv.autoresizingMask = [.width]
        tv.textContainer?.widthTracksTextView = true
        tv.textContainer?.containerSize = NSSize(width: util, height: .greatestFiniteMagnitude)
        scroll.documentView = tv
        texto = tv
        v.addSubview(scroll)

        proyectos = NSPopUpButton(frame: NSRect(x: margen, y: yAbajo, width: 170, height: fila))
        // "Automático" no manda `proyecto`: el server lo resuelve de la primera palabra.
        proyectos.addItems(withTitles: ["Automático", "cero-platform", "cero-arq",
                                        "cero-ops", "cero-app", "general"])
        v.addSubview(proyectos)

        botonMandar = NSButton(title: "Mandar", target: self, action: #selector(mandar))
        botonMandar.frame = NSRect(x: ancho - margen - 110, y: yAbajo, width: 110, height: fila)
        botonMandar.bezelStyle = .rounded
        botonMandar.keyEquivalent = "\r"
        v.addSubview(botonMandar)

        let destino = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) })
            ?? NSScreen.main
        if let f = destino?.visibleFrame {
            p.setFrameOrigin(NSPoint(x: (f.midX - ancho / 2).rounded(),
                                     y: (f.midY - alto / 2).rounded()))
        }

        panel = p
        NSApp.activate(ignoringOtherApps: true)
        p.makeKeyAndOrderFront(nil)
        p.makeFirstResponder(tv)
    }

    @objc private func verImagen() {
        if let i = imagen { NSWorkspace.shared.open(i) }
    }

    // MARK: - Teclado

    func textView(_ view: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)):
            mandar()
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            // NSTextView se come el Escape para el autocompletado si no lo atajamos acá.
            panel?.performClose(nil)
            return true
        default:
            return false
        }
    }

    // MARK: - Dictado

    @objc private func alternarGrabacion() {
        if grabador != nil { pararYTranscribir(); return }
        guard !hayLlamadaEnCurso(), !transcribiendo else { return }

        Task { @MainActor in
            guard await Recorder.pedirPermisoMicrofono() else {
                estado.stringValue = "falta el permiso de micrófono"
                return
            }
            let destino = Captura.borrador.appendingPathComponent("dictado.m4a")
            try? FileManager.default.removeItem(at: destino)
            // 16 kHz mono: es a lo que whisper resamplea igual, y el adjunto pesa nada.
            let ajustes: [String: Any] = [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 16000.0,
                AVNumberOfChannelsKey: 1,
                AVEncoderBitRateKey: 32000
            ]
            do {
                let g = try AVAudioRecorder(url: destino, settings: ajustes)
                guard g.record() else { throw NSError(domain: "captura", code: 1) }
                grabador = g
                audio = destino
                inicio = Date()
                botonGrabar.title = "■ Parar  0:00"
                estado.stringValue = "grabando…"
                arrancarCronometro()
            } catch {
                estado.stringValue = "no se pudo grabar"
            }
        }
    }

    private func arrancarCronometro() {
        cronometro = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            guard let self, let i = self.inicio else { return }
            let t = Int(Date().timeIntervalSince(i))
            self.botonGrabar.title = String(format: "■ Parar  %d:%02d", t / 60, t % 60)
        }
    }

    private func pararYTranscribir(luegoMandar: Bool = false) {
        cronometro?.invalidate()
        cronometro = nil
        grabador?.stop()
        grabador = nil
        botonGrabar.title = "● Grabar"

        guard let a = audio, FileManager.default.fileExists(atPath: a.path) else {
            if luegoMandar { mandar() }
            return
        }

        transcribiendo = true
        botonGrabar.isEnabled = false
        botonMandar.isEnabled = false
        estado.stringValue = "transcribiendo…"

        DispatchQueue.global(qos: .userInitiated).async {
            let dictado = Captura.transcribir(audio: a)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.transcribiendo = false
                self.botonGrabar.isEnabled = !self.hayLlamadaEnCurso()
                self.botonMandar.isEnabled = true
                if let dictado, !dictado.isEmpty {
                    self.agregar(dictado)
                    self.estado.stringValue = Self.pistaTeclas
                } else {
                    self.estado.stringValue = "no se entendió nada — escribilo a mano"
                }
                if luegoMandar { self.mandar() }
            }
        }
    }

    private func agregar(_ dictado: String) {
        let actual = texto.string.trimmingCharacters(in: .whitespacesAndNewlines)
        texto.string = actual.isEmpty ? dictado : actual + " " + dictado
        texto.needsDisplay = true
        texto.setSelectedRange(NSRange(location: texto.string.count, length: 0))
    }

    // MARK: - Mandar

    @objc private func mandar() {
        // Enter mientras grabás corta, transcribe y recién ahí manda.
        if grabador != nil { pararYTranscribir(luegoMandar: true); return }
        guard !transcribiendo, !mandado else { return }

        let t = texto.string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty || imagen != nil else { return }

        let proyecto = proyectos.indexOfSelectedItem > 0 ? proyectos.titleOfSelectedItem : nil
        do {
            _ = try Captura.encolar(texto: t, proyecto: proyecto)
        } catch {
            estado.stringValue = "no se pudo guardar la nota"
            return
        }

        mandado = true
        panel?.performClose(nil)
        // El POST va después de que el material ya está en disco: si la red falla, la nota
        // queda en la cola y se reintenta sola.
        subirCola()
    }

    // MARK: - Cierre

    func windowWillClose(_ notification: Notification) {
        cronometro?.invalidate()
        cronometro = nil
        grabador?.stop()
        grabador = nil
        // Descartar es descartar: la captura muestra lo que había en pantalla y no tiene
        // por qué quedar dando vueltas en el disco.
        if !mandado { try? FileManager.default.removeItem(at: Captura.borrador) }
        panel = nil
        imagen = nil
        audio = nil
        onCambio()
    }
}
