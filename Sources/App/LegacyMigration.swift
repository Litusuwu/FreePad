import Foundation

/// La app se llamaba "Launchpad" (bundle ID local.estudio.Launchpad) antes de ser FreePad.
/// En el primer arranque copia la disposición y los ajustes de la versión anterior, si existen.
/// Se ejecuta antes que nada (incluido el idioma, que se lee de AppleLanguages al arrancar).
enum LegacyMigration {
    static let legacyBundleID = "local.estudio.Launchpad"

    static func run() {
        migrateDefaults()
        migrateLayout()
    }

    private static func migrateDefaults() {
        guard let newID = Bundle.main.bundleIdentifier, newID != legacyBundleID else { return }
        let defaults = UserDefaults.standard
        let current = defaults.persistentDomain(forName: newID) ?? [:]
        guard current.isEmpty,
              let legacy = defaults.persistentDomain(forName: legacyBundleID), !legacy.isEmpty else { return }
        defaults.setPersistentDomain(legacy, forName: newID)
    }

    private static func migrateLayout() {
        let fm = FileManager.default
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let old = base.appendingPathComponent("Launchpad/layout.json")
        let new = LayoutStore.fileURL
        guard !fm.fileExists(atPath: new.path), fm.fileExists(atPath: old.path) else { return }
        try? fm.createDirectory(at: LayoutStore.directory, withIntermediateDirectories: true)
        try? fm.copyItem(at: old, to: new)
    }
}
