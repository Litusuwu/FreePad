import SwiftUI
import AppKit
import ServiceManagement

struct SettingsView: View {
    @Bindable var settings: AppSettings
    let pinchAvailable: Bool
    let onResetLayout: () -> Void

    @State private var recording = false
    @State private var monitor: Any?
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?
    @State private var systemPinchOn = SystemPinchGesture.isEnabled
    @State private var systemPinchOwned = SystemPinchGesture.wasDisabledByFreePad

    var body: some View {
        Form {
            Section("Cuadrícula") {
                Stepper("Filas: \(settings.rows)", value: $settings.rows, in: 3 ... 8)
                Stepper("Columnas: \(settings.columns)", value: $settings.columns, in: 4 ... 11)
                Button("Restablecer disposición…") { confirmReset() }
            }

            Section("Fondo y Dock") {
                Picker("Fondo", selection: $settings.liveBackdrop) {
                    Text("Lo que hay detrás").tag(true)
                    Text("Fondo de pantalla").tag(false)
                }
                .pickerStyle(.segmented)
                Toggle("Mostrar el Dock al abrir FreePad", isOn: $settings.showDock)
                if settings.showDock && !WindowFrames.isTrusted {
                    HStack {
                        Text("Necesita el permiso de Accesibilidad para devolver las ventanas a su tamaño al cerrar.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Dar permiso…") {
                            WindowFrames.requestPermission()
                            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
                        }
                    }
                }
            }

            Section("Liquid Glass") {
                Picker("Vidrio", selection: $settings.clearGlass) {
                    Text("Normal").tag(false)
                    Text("Transparente").tag(true)
                }
                .pickerStyle(.segmented)
                Picker("Tinte", selection: $settings.tint) {
                    ForEach(GlassTint.allCases) { t in
                        Text(t.label).tag(t)
                    }
                }
                GlassPreview(glass: settings.glass)
                    .frame(height: 64)
                Text("Con *Reducir transparencia* o *Reducir movimiento* (Accesibilidad > Pantalla) el vidrio y las animaciones se adaptan solos.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section("Abrir FreePad") {
                LabeledContent("Atajo de teclado") {
                    Button { toggleRecording() } label: {
                        if recording { Text("Pulsa el atajo…") } else { Text(verbatim: settings.hotKeyDisplay) }
                    }
                        .buttonStyle(.bordered)
                }
                Toggle("Pellizco con 4-5 dedos en el trackpad", isOn: $settings.pinchEnabled)
                    .disabled(!pinchAvailable)
                if settings.pinchEnabled && pinchAvailable {
                    LabeledContent("Sensibilidad") {
                        Slider(value: $settings.pinchSensitivity, in: 0 ... 1)
                            .frame(width: 180)
                    }
                    if systemPinchOn {
                        LabeledContent {
                            Button("Desactivar") { SystemPinchGesture.disable(); refreshSystemPinch() }
                        } label: {
                            Text("El gesto “Apps” de macOS usa el mismo pellizco: se abrirían los dos.")
                                .font(.footnote)
                                .foregroundStyle(.orange)
                        }
                    } else if systemPinchOwned {
                        LabeledContent {
                            Button("Restaurar") { SystemPinchGesture.restore(); refreshSystemPinch() }
                        } label: {
                            Text("FreePad desactivó el gesto “Apps” de macOS para que no se abran los dos.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                if !pinchAvailable {
                    Text("MultitouchSupport no está disponible en esta versión de macOS.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Text("También se abre haciendo clic en su icono del Dock.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section("General") {
                Picker("Idioma", selection: $settings.language) {
                    Text("Como el sistema").tag("system")
                    Text(verbatim: "English").tag("en")
                    Text(verbatim: "Español").tag("es")
                }
                if settings.language != settings.launchLanguage {
                    HStack {
                        Text("El idioma cambia al reiniciar FreePad.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Reiniciar") { AppSettings.relaunch() }
                    }
                }
                Toggle("Abrir al iniciar sesión", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, on in setLaunchAtLogin(on) }
                if let loginError {
                    Text(loginError).font(.footnote).foregroundStyle(.red)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { refreshSystemPinch() }
        .onChange(of: settings.pinchEnabled) { refreshSystemPinch() }
        .frame(width: 460)
        .onDisappear { stopRecording() }
    }

    private func refreshSystemPinch() {
        systemPinchOn = SystemPinchGesture.isEnabled
        systemPinchOwned = SystemPinchGesture.wasDisabledByFreePad
    }

    private func toggleRecording() {
        recording ? stopRecording() : startRecording()
    }

    private func startRecording() {
        recording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
            let code = Int(event.keyCode)
            if code == 53 && mods.isEmpty {      // Esc cancela
                stopRecording()
                return nil
            }
            // Hace falta un modificador (salvo teclas F)
            guard !mods.isEmpty || HotKey.isFunctionKey(code) else { NSSound.beep(); return nil }
            settings.hotKeyDisplay = HotKey.display(keyCode: code, modifiers: mods, characters: event.charactersIgnoringModifiers)
            settings.hotKeyModifiers = Int(mods.rawValue)
            settings.hotKeyCode = code
            stopRecording()
            return nil
        }
    }

    private func stopRecording() {
        recording = false
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    private func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            loginError = nil
        } catch {
            loginError = String(localized: "No se pudo cambiar: \(error.localizedDescription). Mueve la app a /Applications y prueba de nuevo.")
            launchAtLogin = SMAppService.mainApp.status == .enabled
        }
    }

    private func confirmReset() {
        let alert = NSAlert()
        alert.messageText = String(localized: "¿Restablecer la disposición?")
        alert.informativeText = String(localized: "Se perderán el orden y las carpetas que hayas creado.")
        alert.addButton(withTitle: String(localized: "Restablecer"))
        alert.addButton(withTitle: String(localized: "Cancelar"))
        alert.buttons.first?.hasDestructiveAction = true
        if alert.runModal() == .alertFirstButtonReturn { onResetLayout() }
    }
}

/// Muestra el vidrio elegido sobre un fondo de colores.
private struct GlassPreview: View {
    let glass: Glass

    var body: some View {
        ZStack {
            LinearGradient(colors: [.purple, .blue, .teal, .orange], startPoint: .topLeading, endPoint: .bottomTrailing)
            HStack(spacing: 12) {
                Image(systemName: "magnifyingglass")
                Text("Buscar")
                Spacer()
            }
            .font(.system(size: 13))
            .padding(.horizontal, 12)
            .frame(width: 220, height: 30)
            .glassEffect(glass, in: .capsule)
        }
        .clipShape(.rect(cornerRadius: 10))
        .environment(\.colorScheme, .dark)
    }
}
