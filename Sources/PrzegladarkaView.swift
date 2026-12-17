// BHD-70 – przeglądarka brzmień: pasek nad panelem i strona z kafelkami.
//
// Wzór: przeglądarka BH TS-10. Pasek pokazuje, co instrument ma wybrane,
// strzałki ◀ ▶ i kółko myszy przechodzą do sąsiedniego brzmienia, a przycisk
// PRZEGLĄDARKA zamienia panel na stronę ze wszystkimi brzmieniami: jeden wiersz
// to jeden bank, osiem kafelków jak osiem przycisków NUMBER.
//
// Dane i wybieranie: BibliotekaBrzmien.swift.

import SwiftUI
import AppKit

// MARK: - Pasek nad panelem

struct PasekBrzmien: View {
    @ObservedObject var biblioteka: BibliotekaBrzmien
    @Binding var przegladarka: Bool
    let gotowy: Bool

    var body: some View {
        HStack(spacing: 10) {
            przelacznik
            Spacer(minLength: 6)
            strzalka("chevron.left", tr("Poprzednie brzmienie", "Previous sound")) { biblioteka.krok(-1) }
            nazwa
            strzalka("chevron.right", tr("Następne brzmienie", "Next sound")) { biblioteka.krok(1) }
            gwiazdka
            Spacer(minLength: 6)
            Text(stan)
                .font(.system(size: 10, design: .monospaced))
                .foregroundColor(biblioteka.wybieram ? Theme.accent : Theme.faint)
                .lineLimit(1)
                .frame(width: 210, alignment: .trailing)
        }
    }

    /// PANEL | PRZEGLĄDARKA
    private var przelacznik: some View {
        HStack(spacing: 0) {
            zakladka(tr("PANEL", "PANEL"), wybrana: !przegladarka) { przegladarka = false }
            zakladka(tr("PRZEGLĄDARKA", "BROWSER"), wybrana: przegladarka) { przegladarka = true }
        }
        .background(RoundedRectangle(cornerRadius: 5).fill(Theme.surface.opacity(0.85)))
        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Theme.line, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 5))
        .frame(width: 210, alignment: .leading)
    }

    private func zakladka(_ tekst: String, wybrana: Bool, akcja: @escaping () -> Void) -> some View {
        Button(action: akcja) {
            Text(tekst)
                .font(.system(size: 9, weight: .medium, design: .monospaced))
                .tracking(1.2)
                .foregroundColor(wybrana ? Theme.bg : Theme.text2)
                .padding(.horizontal, 11).padding(.vertical, 5)
                .background(wybrana ? Theme.accent : Color.clear)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func strzalka(_ ikona: String, _ podpowiedz: String, akcja: @escaping () -> Void) -> some View {
        Button(action: akcja) {
            Image(systemName: ikona)
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(dostepna ? Theme.text2 : Theme.faint.opacity(0.4))
                .frame(width: 24, height: 24)
                .background(RoundedRectangle(cornerRadius: 4).fill(Theme.surface.opacity(0.85)))
                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Theme.line, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .disabled(!dostepna)
        .help(podpowiedz)
    }

    private var dostepna: Bool { gotowy && biblioteka.pamiecWazna && biblioteka.obslugiwanyFirmware }

    /// Nazwa wybranego brzmienia w okienku jak wyświetlacz D-70
    private var nazwa: some View {
        let b = biblioteka.biezace
        return HStack(spacing: 10) {
            Text(b?.numerNaEkranie ?? biblioteka.opisKarty ?? "—")
                .foregroundColor(Theme.accent.opacity(0.6))
                .frame(width: 52, alignment: .leading)
            Text(b?.nazwa ?? "")
                .foregroundColor(Theme.accent)
            Spacer(minLength: 0)
        }
        .font(.system(size: 14, weight: .medium, design: .monospaced))
        .lineLimit(1)
        .padding(.horizontal, 10)
        .frame(width: 240, height: 26)
        .background(RoundedRectangle(cornerRadius: 3).fill(Color(hex: 0x06090D)))
        .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Theme.line, lineWidth: 1))
        // Kółko myszy przechodzi po brzmieniach, kliknięcie otwiera przeglądarkę
        .overlay(KolkoMyszy(krok: { biblioteka.krok($0) },
                            klik: { przegladarka.toggle() }))
        .help(tr("Kółko myszy: następne / poprzednie brzmienie. Kliknięcie: przeglądarka.",
                 "Mouse wheel: next / previous sound. Click: browser."))
    }

    private var gwiazdka: some View {
        let b = biblioteka.biezace
        let jest = b.map { biblioteka.ulubione($0) } ?? false
        return Button {
            if let b { biblioteka.przelaczUlubione(b) }
        } label: {
            Image(systemName: jest ? "star.fill" : "star")
                .font(.system(size: 12))
                .foregroundColor(jest ? Theme.accent : Theme.faint)
                .frame(width: 24, height: 24)
        }
        .buttonStyle(.plain)
        .disabled(b == nil)
        .help(tr("Dodaj do ulubionych / usuń z ulubionych", "Add to / remove from favourites"))
    }

    private var stan: String {
        if !gotowy { return "" }
        if !biblioteka.obslugiwanyFirmware { return tr("nazwy tylko z firmware 1.19", "names need firmware 1.19") }
        if !biblioteka.pamiecWazna { return tr("brak brzmień w pamięci", "no sounds in memory") }
        if biblioteka.wybieram { return tr("wybieram…", "selecting…") }
        guard let s = biblioteka.stan else { return "" }
        if s.karta { return tr("brzmienie z karty", "sound from the card") }
        return s.rodzaj == .wystep ? tr("występ (PERFORMANCE)", "performance")
                                   : tr("patch (PATCH)", "patch")
    }
}

// MARK: - Strona przeglądarki (w miejscu panelu)

struct PrzegladarkaView: View {
    @ObservedObject var biblioteka: BibliotekaBrzmien
    let gotowy: Bool

    enum Zrodlo: Hashable {
        case wszystkie, ulubione
        /// bank 1–8; dla patchy także A/B
        case bank(Int, b: Bool)
    }

    @State private var rodzaj: Brzmienie.Rodzaj = .wystep
    @State private var zrodlo: Zrodlo = .wszystkie
    @State private var szukaj = ""
    @State private var nadKafelkiem: String?
    /// Rodzaj ustawiamy raz, na to, co gra instrument – potem decyduje użytkownik
    @State private var ustawionyRodzaj = false

    var body: some View {
        ZStack {
            Theme.bg
            if !gotowy || biblioteka.wystepy.isEmpty && biblioteka.obslugiwanyFirmware {
                komunikat(tr("Instrument się uruchamia…", "The instrument is starting up…"), nil)
            } else if !biblioteka.obslugiwanyFirmware {
                komunikat(tr("Przeglądarka czyta nazwy brzmień z firmware'u 1.19.",
                             "The browser reads sound names from firmware 1.19."),
                          tr("Ten instrument gra na innej wersji, która układa pamięć inaczej. Brzmienia wybieraj na panelu.",
                             "This instrument runs another version, which lays out its memory differently. Select sounds on the panel."))
            } else if !biblioteka.pamiecWazna {
                komunikat(tr("W pamięci instrumentu nie ma jeszcze brzmień.",
                             "There are no sounds in the instrument's memory yet."),
                          tr("Wgraj je przyciskiem SYSEX na panelu – opis w instrukcji („Jak wgrać brzmienia”).",
                             "Load them with the SYSEX button on the panel – see \"Loading your sounds\" in the guide."))
            } else {
                HStack(spacing: 0) {
                    boczna
                        .frame(width: 196)
                    Rectangle().fill(Theme.line).frame(width: 1)
                    siatka
                }
            }
        }
        .onAppear { dopasujRodzaj() }
        .onChange(of: biblioteka.stan) { _ in dopasujRodzaj() }
    }

    private func dopasujRodzaj() {
        guard !ustawionyRodzaj, let s = biblioteka.stan else { return }
        rodzaj = s.rodzaj
        ustawionyRodzaj = true
    }

    private func komunikat(_ tytul: String, _ opis: String?) -> some View {
        VStack(spacing: 10) {
            Text(tytul)
                .font(.system(size: 15, weight: .medium))
                .foregroundColor(Theme.text)
            if let opis {
                Text(opis)
                    .font(.system(size: 12))
                    .foregroundColor(Theme.muted)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 520)
            }
        }
        .padding(30)
    }

    // MARK: Lewa kolumna: rodzaj, szukanie, źródła

    private var boczna: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 0) {
                zakladkaRodzaju(tr("WYSTĘPY", "PERFORMANCES"), .wystep)
                zakladkaRodzaju(tr("PATCHE", "PATCHES"), .patch)
            }
            .background(RoundedRectangle(cornerRadius: 5).fill(Theme.surface))
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Theme.line, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 5))

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11))
                    .foregroundColor(Theme.faint)
                TextField(tr("Szukaj nazwy", "Search names"), text: $szukaj)
                    .onSubmit { Self.zwolnijPoleSzukania() }
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundColor(Theme.text)
                if !szukaj.isEmpty {
                    Button { szukaj = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundColor(Theme.faint)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 5).fill(Theme.surface2))
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Theme.line, lineWidth: 1))

            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    pozycja(.wszystkie, tr("Wszystkie", "All"), lista.count)
                    pozycja(.ulubione, tr("Ulubione", "Favourites"),
                            lista.filter { biblioteka.ulubione($0) }.count)
                    Rectangle().fill(Theme.line).frame(height: 1).padding(.vertical, 4)
                    ForEach(banki, id: \.self) { z in
                        if case let .bank(n, b) = z {
                            pozycja(z, rodzaj == .wystep ? "Bank \(n)" : "\(b ? "B" : "A") · Bank \(n)", nil)
                        }
                    }
                }
            }
            Spacer(minLength: 0)
            Text(tr("Strzałki ← → ↑ ↓ na klawiaturze przechodzą po kafelkach i od razu zmieniają brzmienie.",
                    "The arrow keys ← → ↑ ↓ move across the tiles and change the sound right away."))
                .font(.system(size: 10))
                .foregroundColor(Theme.faint)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
    }

    private func zakladkaRodzaju(_ tekst: String, _ r: Brzmienie.Rodzaj) -> some View {
        Button {
            rodzaj = r
            zrodlo = .wszystkie
        } label: {
            Text(tekst)
                .font(.system(size: 9, weight: .medium, design: .monospaced))
                .tracking(1.0)
                .foregroundColor(rodzaj == r ? Theme.bg : Theme.text2)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
                .background(rodzaj == r ? Theme.accent : Color.clear)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var banki: [Zrodlo] {
        rodzaj == .wystep ? (1...8).map { .bank($0, b: false) }
                          : (1...8).map { .bank($0, b: false) } + (1...8).map { .bank($0, b: true) }
    }

    private func pozycja(_ z: Zrodlo, _ tekst: String, _ ile: Int?) -> some View {
        Button { zrodlo = z } label: {
            HStack {
                Text(tekst)
                    .font(.system(size: 12))
                    .foregroundColor(zrodlo == z ? Theme.accent : Theme.text2)
                Spacer()
                if let ile {
                    Text("\(ile)")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundColor(Theme.faint)
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 4)
                .fill(zrodlo == z ? Theme.accent.opacity(0.12) : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: Siatka: jeden wiersz = jeden bank

    private var lista: [Brzmienie] { rodzaj == .wystep ? biblioteka.wystepy : biblioteka.patche }

    private var widoczne: [Brzmienie] {
        let fraza = szukaj.trimmingCharacters(in: .whitespaces).lowercased()
        return lista.filter { b in
            switch zrodlo {
            case .wszystkie: break
            case .ulubione: if !biblioteka.ulubione(b) { return false }
            case let .bank(n, bb): if b.bank != n || b.bankB != bb { return false }
            }
            if fraza.isEmpty { return true }
            return b.nazwa.lowercased().contains(fraza) || b.numerKrotki.lowercased().contains(fraza)
        }
    }

    private struct Wiersz: Identifiable {
        let id: String
        let opis: String
        let brzmienia: [Brzmienie]
    }

    /// Ulubione i wyniki szukania idą ciasno po osiem; reszta – bank w wierszu
    private var wiersze: [Wiersz] {
        let w = widoczne
        if zrodlo == .ulubione || !szukaj.isEmpty {
            return stride(from: 0, to: w.count, by: 8).map { i in
                Wiersz(id: "r\(i)", opis: "", brzmienia: Array(w[i ..< min(i + 8, w.count)]))
            }
        }
        var wynik: [Wiersz] = []
        var i = 0
        while i < w.count {
            let b = w[i]
            var j = i
            while j < w.count && w[j].bank == b.bank && w[j].bankB == b.bankB { j += 1 }
            let opis = b.rodzaj == .wystep ? "I:\(b.bank)·" : "\(b.bankB ? "B" : "A")\(b.bank)·"
            wynik.append(Wiersz(id: opis, opis: opis, brzmienia: Array(w[i ..< j])))
            i = j
        }
        return wynik
    }

    private var siatka: some View {
        let biezacy = biblioteka.wskazane?.klucz
        return ScrollViewReader { przewin in
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    if wiersze.isEmpty {
                        Text(zrodlo == .ulubione && szukaj.isEmpty
                             ? tr("Nie masz jeszcze ulubionych. Gwiazdka na kafelku albo na pasku dodaje brzmienie.",
                                  "No favourites yet. The star on a tile or on the bar adds a sound.")
                             : tr("Nic nie pasuje.", "Nothing matches."))
                            .font(.system(size: 12))
                            .foregroundColor(Theme.muted)
                            .padding(.top, 30)
                            .frame(maxWidth: .infinity)
                    }
                    ForEach(wiersze) { w in
                        HStack(spacing: 6) {
                            Text(w.opis)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundColor(Theme.faint)
                                .frame(width: 30, alignment: .leading)
                            ForEach(w.brzmienia) { b in
                                kafelek(b, wybrany: b.klucz == biezacy)
                                    .id(b.klucz)
                            }
                            Spacer(minLength: 0)
                        }
                    }
                }
                .padding(14)
            }
            .onAppear {
                if let biezacy { przewin.scrollTo(biezacy, anchor: .center) }
            }
            // Strzałki prowadzą wybór poza ekran – przewijamy tylko tyle, ile trzeba
            .onChange(of: biezacy) { k in
                if let k { withAnimation(.easeOut(duration: 0.15)) { przewin.scrollTo(k) } }
            }
            .background(KlawiszeStrzalek { strzalka($0) })
        }
    }

    /// Strzałki chodzą po tym, co widać: ← → po kolei (na końcu wiersza do
    /// następnego), ↑ ↓ o wiersz, w tej samej kolumnie. Każdy krok od razu
    /// wybiera brzmienie; przytrzymana strzałka nie robi kolejki – instrument
    /// dostaje to, na czym się zatrzymała.
    private func strzalka(_ k: KlawiszeStrzalek.Kierunek) {
        let w = wiersze
        guard let pierwszy = w.first?.brzmienia.first else { return }
        let klucz = biblioteka.wskazane?.klucz
        guard let r0 = w.firstIndex(where: { $0.brzmienia.contains { $0.klucz == klucz } }),
              let c0 = w[r0].brzmienia.firstIndex(where: { $0.klucz == klucz }) else {
            // Wybranego nie widać (inny rodzaj, filtr) – zaczynamy od pierwszego kafelka
            biblioteka.wybierz(pierwszy)
            return
        }
        var r = r0, c = c0
        switch k {
        case .lewo:
            if c > 0 { c -= 1 } else if r > 0 { r -= 1; c = w[r].brzmienia.count - 1 } else { return }
        case .prawo:
            if c + 1 < w[r].brzmienia.count { c += 1 } else if r + 1 < w.count { r += 1; c = 0 } else { return }
        case .gora:
            guard r > 0 else { return }
            r -= 1; c = min(c, w[r].brzmienia.count - 1)
        case .dol:
            guard r + 1 < w.count else { return }
            r += 1; c = min(c, w[r].brzmienia.count - 1)
        }
        biblioteka.wybierz(w[r].brzmienia[c])
    }

    /// Po kliknięciu kafelka albo Return w polu szukania strzałki mają wrócić do siatki
    static func zwolnijPoleSzukania() {
        if let okno = NSApp.keyWindow, okno.firstResponder is NSTextView {
            okno.makeFirstResponder(nil)
        }
    }

    private func kafelek(_ b: Brzmienie, wybrany: Bool) -> some View {
        let ulub = biblioteka.ulubione(b)
        let nad = nadKafelkiem == b.klucz
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 0) {
                Text(b.numerKrotki)
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundColor(wybrany ? Theme.accent : Theme.faint)
                Spacer(minLength: 0)
                Button { biblioteka.przelaczUlubione(b) } label: {
                    Image(systemName: ulub ? "star.fill" : "star")
                        .font(.system(size: 9))
                        .foregroundColor(ulub ? Theme.accent : Theme.faint.opacity(nad ? 0.9 : 0.35))
                        .frame(width: 16, height: 14)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(tr("Ulubione", "Favourite"))
            }
            Text(b.nazwa)
                .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                .foregroundColor(wybrany ? Theme.accent : b.pusty ? Theme.faint : Theme.text2)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .padding(.horizontal, 7).padding(.vertical, 5)
        .frame(width: 92, height: 44, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 4)
            .fill(wybrany ? Theme.accent.opacity(0.14) : nad ? Theme.surface : Theme.surface2))
        .overlay(RoundedRectangle(cornerRadius: 4)
            .strokeBorder(wybrany ? Theme.accent : nad ? Theme.accent.opacity(0.4) : Theme.line,
                          lineWidth: 1))
        .contentShape(Rectangle())
        .onHover { nadKafelkiem = $0 ? b.klucz : (nadKafelkiem == b.klucz ? nil : nadKafelkiem) }
        .onTapGesture {
            Self.zwolnijPoleSzukania()
            biblioteka.wybierz(b)
        }
        .help("\(b.numerNaEkranie) \(b.nazwa)")
    }
}

// MARK: - Strzałki na klawiaturze

/// Strzałki dla siatki kafelków. Program ma działać od macOS 13, gdzie SwiftUI nie
/// ma jeszcze obsługi klawiszy, więc słuchamy ich przez AppKit – tylko w oknie,
/// w którym jest przeglądarka, i tylko dopóki jest na ekranie. W polu szukania
/// z wpisanym tekstem ← → zostają dla kursora tekstu.
struct KlawiszeStrzalek: NSViewRepresentable {
    enum Kierunek { case lewo, prawo, gora, dol }
    let akcja: (Kierunek) -> Void

    func makeNSView(context: Context) -> Widok {
        let v = Widok()
        v.akcja = akcja
        return v
    }

    func updateNSView(_ v: Widok, context: Context) {
        v.akcja = akcja
    }

    static func dismantleNSView(_ v: Widok, coordinator: ()) {
        v.zdejmij()
    }

    final class Widok: NSView {
        var akcja: (Kierunek) -> Void = { _ in }
        private var monitor: Any?

        // Myszy nie zabiera – klikać mają się kafelki
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            zdejmij()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
                guard let self, let okno = self.window, e.window === okno else { return e }
                if !e.modifierFlags.intersection([.command, .option, .control]).isEmpty { return e }
                let k: Kierunek
                switch e.keyCode {
                case 123: k = .lewo
                case 124: k = .prawo
                case 125: k = .dol
                case 126: k = .gora
                default: return e
                }
                if let pole = okno.firstResponder as? NSTextView, !pole.string.isEmpty,
                   k == .lewo || k == .prawo {
                    return e
                }
                self.akcja(k)
                return nil
            }
        }

        func zdejmij() {
            if let m = monitor {
                NSEvent.removeMonitor(m)
                monitor = nil
            }
        }
    }
}

// MARK: - Kółko myszy nad nazwą

/// SwiftUI na Macu nie daje kółka myszy, więc łapiemy je zwykłym widokiem AppKit.
struct KolkoMyszy: NSViewRepresentable {
    let krok: (Int) -> Void
    let klik: () -> Void

    func makeNSView(context: Context) -> Widok {
        let v = Widok()
        v.krok = krok
        v.klik = klik
        return v
    }

    func updateNSView(_ v: Widok, context: Context) {
        v.krok = krok
        v.klik = klik
    }

    final class Widok: NSView {
        var krok: (Int) -> Void = { _ in }
        var klik: () -> Void = {}
        private var zebrane: CGFloat = 0

        override func scrollWheel(with e: NSEvent) {
            if e.hasPreciseScrollingDeltas {
                // gładzik: zbieramy drobne ruchy, krok co kawałek
                zebrane += e.scrollingDeltaY
                while zebrane >= 14 { zebrane -= 14; krok(-1) }
                while zebrane <= -14 { zebrane += 14; krok(1) }
                if e.phase == .ended || e.momentumPhase == .ended { zebrane = 0 }
            } else if e.scrollingDeltaY != 0 {
                // kółko: jeden ząbek = jedno brzmienie, w dół = następne
                krok(e.scrollingDeltaY < 0 ? 1 : -1)
            }
        }

        override func mouseDown(with e: NSEvent) { klik() }
    }
}
