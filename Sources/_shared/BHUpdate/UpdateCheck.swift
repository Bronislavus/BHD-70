// ─────────────────────────────────────────────────────────────
// Wspólny plik serii BH – oryginał: ~/Developer/shared/BHUpdate/UpdateCheck.swift
// W projektach jest KOPIA (Sources/_shared), nadpisywana przy każdym budowaniu.
//
// Powiadomienie o nowej wersji – TYLKO wersje ze strony (build.sh).
// Program raz na dobę pobiera https://www.bronislawhonca.pl/wersje.json, porównuje numer wersji
// i – jeśli jest nowsza – pokazuje okno z opisem zmian i przyciskiem „Pobierz” (DMG w przeglądarce).
// Nie wysyła żadnych danych o użytkowniku. Wersje z App Store (piaskownica / flaga APPSTORE)
// nie sprawdzają niczego – aktualizuje je sam sklep (wymóg Apple).
// ─────────────────────────────────────────────────────────────
import SwiftUI
import AppKit

enum BHUpdate {
    static let feedURL = URL(string: "https://www.bronislawhonca.pl/wersje.json")!
    static let minInterval: TimeInterval = 20 * 3600     // automatycznie najwyżej raz na ~dobę

    /// Czy ta kompilacja w ogóle może sprawdzać wersje (nie: App Store / piaskownica)
    static var isAvailable: Bool {
        #if APPSTORE
        return false
        #elseif BH_DIRECT
        // Wersja ze strony, ale w piaskownicy (np. z wtyczką AUv3) – potrzebuje uprawnienia network.client
        return true
        #else
        return ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] == nil
        #endif
    }

    /// „1.10” > „1.9”, „1.2.1” > „1.2”
    static func isNewer(_ a: String, than b: String) -> Bool {
        let x = a.split(separator: ".").map { Int($0) ?? 0 }
        let y = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(x.count, y.count) {
            let l = i < x.count ? x[i] : 0, r = i < y.count ? y[i] : 0
            if l != r { return l > r }
        }
        return false
    }
}

/// Wpis jednego programu w wersje.json (klucz = identyfikator pakietu, np. pl.bronek.auhost)
struct BHReleaseInfo: Decodable {
    let version: String
    let url: String
    let notes_pl: String?
    let notes_en: String?
}

private struct BHReleaseFeed: Decodable {
    let apps: [String: BHReleaseInfo]
}

/// Ustawienie „Sprawdzaj automatycznie” (osobny obiekt – bez @State, jak w całej serii)
final class BHUpdateSettings: ObservableObject {
    @Published var automatic: Bool {
        didSet { UserDefaults.standard.set(automatic, forKey: "updates.automatic") }
    }
    init() {
        automatic = UserDefaults.standard.object(forKey: "updates.automatic") as? Bool ?? true
    }
}

final class BHUpdateChecker {
    static let shared = BHUpdateChecker()
    let settings = BHUpdateSettings()
    private var running = false
    private let defaults = UserDefaults.standard

    /// Przy starcie programu: po cichu, najwyżej raz na dobę, z pominięciem wersji „Pomiń”
    func checkOnLaunch() {
        guard BHUpdate.isAvailable, settings.automatic else { return }
        let last = defaults.double(forKey: "updates.lastCheck")
        guard Date().timeIntervalSince1970 - last > BHUpdate.minInterval else { return }
        // chwilę po starcie, żeby nie spowalniać otwierania okna
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { self.check(manual: false) }
    }

    /// Z menu „Sprawdź uaktualnienia…” – zawsze pokazuje wynik
    func check(manual: Bool) {
        guard BHUpdate.isAvailable, !running else { return }
        running = true
        var request = URLRequest(url: BHUpdate.feedURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("BH-UpdateCheck", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: request) { data, _, error in
            let info: BHReleaseInfo? = data
                .flatMap { try? JSONDecoder().decode(BHReleaseFeed.self, from: $0) }
                .flatMap { $0.apps[Bundle.main.bundleIdentifier ?? ""] }
            DispatchQueue.main.async {
                self.running = false
                self.defaults.set(Date().timeIntervalSince1970, forKey: "updates.lastCheck")
                self.handle(info: info, failed: data == nil || error != nil, manual: manual)
            }
        }.resume()
    }

    private func handle(info: BHReleaseInfo?, failed: Bool, manual: Bool) {
        let current = Credits.version
        guard let info, BHUpdate.isNewer(info.version, than: current) else {
            if manual {
                alert(title: failed ? tr("Nie udało się sprawdzić", "Couldn't check for updates")
                                    : tr("Masz najnowszą wersję", "You're up to date"),
                      text: failed ? tr("Sprawdź połączenie z internetem i spróbuj ponownie.",
                                        "Check your internet connection and try again.")
                                   : tr("\(Credits.appName) \(current) jest aktualny.",
                                        "\(Credits.appName) \(current) is the latest version."))
            }
            return
        }
        // Wersja pominięta przez użytkownika – nie przypominamy przy automatycznym sprawdzaniu
        if !manual, defaults.string(forKey: "updates.skipVersion") == info.version { return }

        let notes = (Lang.isPolish ? info.notes_pl : info.notes_en) ?? info.notes_en ?? info.notes_pl ?? ""
        let a = NSAlert()
        a.messageText = tr("Dostępna jest nowa wersja \(Credits.appName) \(info.version)",
                           "A new version of \(Credits.appName) is available: \(info.version)")
        a.informativeText = tr("Masz wersję \(current).", "You have version \(current).")
            + (notes.isEmpty ? "" : "\n\n" + notes)
        a.addButton(withTitle: tr("Pobierz", "Download"))
        a.addButton(withTitle: tr("Później", "Later"))
        a.addButton(withTitle: tr("Pomiń tę wersję", "Skip This Version"))
        NSApp.activate(ignoringOtherApps: true)
        switch a.runModal() {
        case .alertFirstButtonReturn:
            if let url = URL(string: info.url) { NSWorkspace.shared.open(url) }
        case .alertThirdButtonReturn:
            defaults.set(info.version, forKey: "updates.skipVersion")
        default:
            break
        }
    }

    private func alert(title: String, text: String) {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        NSApp.activate(ignoringOtherApps: true)
        a.runModal()
    }
}

/// Pozycje menu programu: „Sprawdź uaktualnienia…” i „Sprawdzaj automatycznie”.
/// W wersji z App Store nic nie pokazuje.
struct UpdateMenuItems: View {
    @ObservedObject private var settings = BHUpdateChecker.shared.settings

    var body: some View {
        if BHUpdate.isAvailable {
            Button(tr("Sprawdź uaktualnienia…", "Check for Updates…")) {
                BHUpdateChecker.shared.check(manual: true)
            }
            Toggle(tr("Sprawdzaj automatycznie", "Check Automatically"), isOn: $settings.automatic)
        }
    }
}
