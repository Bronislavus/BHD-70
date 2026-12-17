// BHD-70 – przeglądarka brzmień: co jest w pamięci instrumentu i jak to wybrać.
//
// Nazwy czytamy wprost z pamięci z baterią (tej samej, którą zapisuje SysEx),
// a to, co jest teraz wybrane, z pamięci roboczej procesora. Emulator oddaje
// kopię obu kilka razy na sekundę (bhd70_pamiec), więc lista zmienia się sama,
// gdy ktoś wgra nowe brzmienia albo przemianuje występ na panelu.
//
// Wybieramy tak, jak zrobiłaby to ręka na panelu: PERFORMANCE albo PATCH,
// w razie potrzeby A/B i INT/CARD, potem BANK i NUMBER. Działa więc bez względu
// na ustawienia MIDI (po zestawie Rolanda Control CH = Off i Program Change
// do instrumentu nie dochodzi).
//
// Układ pamięci jest ustalony dla firmware'u 1.19 (zrzuty pamięci po wyborze
// różnych brzmień, grudzień 2026). Starsze wersje układają pamięć inaczej –
// dla nich przeglądarka mówi wprost, że nie umie.

import Foundation
import SwiftUI

/// Jedno brzmienie z pamięci D-70.
public struct Brzmienie: Identifiable, Equatable, Hashable {
    public enum Rodzaj: Int { case wystep, patch }

    public let rodzaj: Rodzaj
    /// 0–63 dla występów; 0–127 dla patchy (64–127 to bank B)
    public let indeks: Int
    public let nazwa: String

    public var id: String { klucz }
    /// Bank 1–8 i numer 1–8, tak jak na przyciskach BANK i NUMBER
    public var bank: Int { (indeks % 64) / 8 + 1 }
    public var numer: Int { indeks % 8 + 1 }
    /// Patch z banku B
    public var bankB: Bool { rodzaj == .patch && indeks >= 64 }
    /// Pusty patch – firmware nazywa takie „-◆-◆-◆-B21”
    public var pusty: Bool { nazwa.hasPrefix("-◆-◆-◆-") }

    /// Numer jak na wyświetlaczu D-70: „I:54”, „I:A11”, „I:B88”
    public var numerNaEkranie: String {
        switch rodzaj {
        case .wystep: return "I:\(bank)\(numer)"
        case .patch: return "I:\(bankB ? "B" : "A")\(bank)\(numer)"
        }
    }
    /// Krótki numer na kafelku: „54”, „A11”
    public var numerKrotki: String {
        switch rodzaj {
        case .wystep: return "\(bank)\(numer)"
        case .patch: return "\(bankB ? "B" : "A")\(bank)\(numer)"
        }
    }
    /// Klucz ulubionych – miejsce w pamięci, nie nazwa: „P54”, „A11”, „B88”
    public var klucz: String {
        rodzaj == .wystep ? "P\(bank)\(numer)" : numerKrotki
    }
}

/// Co instrument ma teraz wybrane (z pamięci roboczej procesora).
public struct StanWyboru: Equatable {
    public var rodzaj: Brzmienie.Rodzaj
    public var indeks: Int
    /// Patch z banku B (tylko w trybie patchy)
    public var bankB: Bool
    /// Wybrana karta (INT/CARD) – brzmień z karty przeglądarka nie zna
    public var karta: Bool
}

/// Wszystko dzieje się w wątku głównym – jak w PanelModel.
public final class BibliotekaBrzmien: ObservableObject {
    @Published public private(set) var wystepy: [Brzmienie] = []
    @Published public private(set) var patche: [Brzmienie] = []
    @Published public private(set) var stan: StanWyboru?
    /// Czy w pamięci są brzmienia w znanym układzie
    @Published public private(set) var pamiecWazna = false
    /// Przeglądarka umie czytać tylko firmware 1.19
    @Published public private(set) var obslugiwanyFirmware = true
    /// Trwa wybieranie (naciskanie przycisków panelu)
    @Published public private(set) var wybieram = false
    @Published public private(set) var ulubione: Set<String> = []

    private let silnik: Silnik?
    private var bateria = [UInt8](repeating: 0, count: Silnik.pamiecBateriaBajtow)
    private var robocza = [UInt8](repeating: 0, count: Silnik.pamiecRoboczaBajtow)
    private var licznik: UInt32 = 0
    private var skrotNazw = 0
    private var zegar: Timer?
    /// Brzmienie czekające na wybranie – szybkie klikanie ◀ ▶ nie robi kolejki,
    /// liczy się ostatnie
    private var cel: Brzmienie?
    /// Ostatnio zlecone brzmienie: od niego liczą się ◀ ▶ i strzałki, zanim
    /// instrument je pokaże (przeglądarka od razu je podświetla)
    @Published private var zlecone: Brzmienie?

    private static let kluczUlubionych = "ulubioneBrzmienia"
    /// Ulubione wspólne dla programu i wtyczki – w ustawieniach grupy aplikacji
    private static var ustawienia: UserDefaults {
        if let grupa = Bundle.main.object(forInfoDictionaryKey: "BHAppGroup") as? String,
           let u = UserDefaults(suiteName: grupa) { return u }
        return .standard
    }

    public init(silnik: Silnik?) {
        self.silnik = silnik
        obslugiwanyFirmware = (silnik?.wersjaFirmware ?? "v119") == "v119"
        ulubione = Set(Self.ustawienia.stringArray(forKey: Self.kluczUlubionych) ?? [])
        zegar = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            self?.odczyt()
        }
    }

    deinit { zegar?.invalidate() }

    // MARK: Odczyt pamięci

    private func odczyt() {
        guard let silnik, obslugiwanyFirmware else { return }
        let nowy = silnik.pamiec(bateria: &bateria, robocza: &robocza)
        guard nowy != 0, nowy != licznik else { return }
        licznik = nowy
        // Nazwy przeliczamy tylko wtedy, gdy się zmieniły
        var h = Hasher()
        h.combine(bateria[Uklad.wystepy ..< Uklad.wystepy + 64 * Uklad.wystepKrok])
        h.combine(bateria[Uklad.patcheA ..< Uklad.patcheA + 16 * Uklad.patchKrok])
        h.combine(bateria[Uklad.patcheReszta ..< Uklad.patcheReszta + 112 * Uklad.patchKrok])
        let skrot = h.finalize()
        if skrot != skrotNazw {
            skrotNazw = skrot
            przeliczNazwy()
        }
        let s = Self.czytajStan(robocza)
        if s != stan { stan = s }
    }

    /// Gdzie co leży – firmware 1.19
    private enum Uklad {
        static let wystepy = 0x0EC0, wystepKrok = 0xB2           // 64 występy
        static let patcheA = 0x3B40                                // A11–A28
        static let patcheReszta = 0x4000                           // A31–B88
        static let patchKrok = 0x42
        static let dlugoscNazwy = 10
        // pamięć robocza (adres − 0xC000)
        static let tryb = 0x1396        // bit 6: tryb występów
        static let flagi = 0x1397       // bit 3: bank B, bit 4: karta
        static let wybrany = 0x1437     // indeks wybranego brzmienia
    }

    private func przeliczNazwy() {
        var w: [Brzmienie] = []
        for i in 0..<64 {
            w.append(Brzmienie(rodzaj: .wystep, indeks: i,
                               nazwa: nazwa(Uklad.wystepy + i * Uklad.wystepKrok)))
        }
        var p: [Brzmienie] = []
        for i in 0..<128 {
            let adres = i < 16 ? Uklad.patcheA + i * Uklad.patchKrok
                               : Uklad.patcheReszta + (i - 16) * Uklad.patchKrok
            p.append(Brzmienie(rodzaj: .patch, indeks: i, nazwa: nazwa(adres)))
        }
        // Pusta pamięć (instrument bez wgranych brzmień) albo inny układ: w nazwach
        // są wtedy znaki spoza alfabetu wyświetlacza
        let dobre = w.filter { Self.wygladaNaNazwe($0.nazwa) }.count
        pamiecWazna = dobre >= 48
        wystepy = w
        patche = p
    }

    private func nazwa(_ adres: Int) -> String {
        var s = ""
        for k in 0..<Uklad.dlugoscNazwy {
            let c = bateria[adres + k]
            switch c {
            case 0x20...0x7E: s.append(Character(UnicodeScalar(c)))
            case 0x7F: s.append("◆")          // tak rysuje go wyświetlacz D-70
            default: s.append("·")
            }
        }
        while s.hasSuffix(" ") { s.removeLast() }
        return s
    }

    private static func wygladaNaNazwe(_ s: String) -> Bool {
        !s.isEmpty && !s.contains("·")
    }

    private static func czytajStan(_ r: [UInt8]) -> StanWyboru? {
        let indeks = Int(r[Uklad.wybrany])
        guard indeks < 128 else { return nil }
        let wystep = r[Uklad.tryb] & 0x40 != 0
        let flagi = r[Uklad.flagi]
        // Zaraz po rozruchu firmware nie ustawił jeszcze ani trybu występów, ani
        // trybu patchy (bit 1) – wtedy wybór jest nieznany, a nie „A11”
        guard wystep || flagi & 0x02 != 0 else { return nil }
        return StanWyboru(rodzaj: wystep ? .wystep : .patch,
                          indeks: indeks,
                          bankB: flagi & 0x08 != 0,
                          karta: flagi & 0x10 != 0)
    }

    // MARK: Co jest wybrane

    /// Brzmienie, które instrument ma teraz wybrane (nil: karta albo nie wiadomo)
    public var biezace: Brzmienie? {
        guard let stan, !stan.karta else { return nil }
        switch stan.rodzaj {
        case .wystep: return stan.indeks < 64 ? wystepy[safe: stan.indeks] : nil
        case .patch: return patche[safe: stan.indeks]
        }
    }

    /// To, co przeglądarka pokazuje jako wybrane: zlecone, a gdy nic nie czeka – bieżące
    public var wskazane: Brzmienie? { zlecone ?? biezace }

    /// Opis na pasek, gdy nie ma nazwy: brzmienie z karty
    public var opisKarty: String? {
        guard let stan, stan.karta else { return nil }
        let i = stan.indeks % 64
        return "C:\(stan.rodzaj == .patch ? (stan.bankB ? "B" : "A") : "")\(i / 8 + 1)\(i % 8 + 1)"
    }

    // MARK: Ulubione

    public func ulubione(_ b: Brzmienie) -> Bool { ulubione.contains(b.klucz) }

    public func przelaczUlubione(_ b: Brzmienie) {
        if ulubione.contains(b.klucz) { ulubione.remove(b.klucz) } else { ulubione.insert(b.klucz) }
        Self.ustawienia.set(Array(ulubione).sorted(), forKey: Self.kluczUlubionych)
    }

    // MARK: Wybieranie

    /// Następne / poprzednie brzmienie tego samego rodzaju co bieżące
    public func krok(_ o: Int) {
        guard pamiecWazna else { return }
        let od = cel ?? zlecone ?? biezace
        let rodzaj = od?.rodzaj ?? stan?.rodzaj ?? .wystep
        let lista = rodzaj == .wystep ? wystepy : patche
        guard !lista.isEmpty else { return }
        let i = od.map { $0.indeks } ?? 0
        let n = (i + o + lista.count) % lista.count
        wybierz(lista[n])
    }

    /// Wybiera brzmienie tak, jak zrobiłaby to ręka na panelu
    public func wybierz(_ b: Brzmienie) {
        cel = b
        zlecone = b
        guard !wybieram else { return }
        wybieram = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            while let c = cel {
                cel = nil
                await naciskaj(c)
            }
            wybieram = false
            // Instrument pokazuje już swój wybór – od niego liczymy dalej
            try? await Task.sleep(nanoseconds: 400_000_000)
            if !wybieram { zlecone = nil }
        }
    }

    // Przyciski panelu: KEY0 PERFORMANCE bit 7, PATCH 6, A/B 4, INT/CARD 3;
    // KEY1 BANK 1–8 i KEY2 NUMBER 1–8 – bity 7…0
    //
    // Zaraz po zmianie brzmienia firmware przez chwilę przeładowuje głosy i potrafi
    // przegapić krótkie naciśnięcie (próba w emulatorze: PATCH 0,18 s po NUMBER
    // przepadł, po 0,35 s albo przy dłuższym naciśnięciu – nie). Dlatego
    // naciskamy dłużej, po każdym wyborze sprawdzamy, czy się udał, i w razie
    // czego powtarzamy raz.
    private func naciskaj(_ b: Brzmienie) async {
        for _ in 0..<2 {
            await sekwencja(b)
            for _ in 0..<8 {
                try? await Task.sleep(nanoseconds: 120_000_000)
                odczyt()
                if trafione(b) {
                    // chwila dla firmware'u, zanim ruszy następny wybór
                    try? await Task.sleep(nanoseconds: 250_000_000)
                    return
                }
            }
            // Użytkownik chce już czegoś innego – nie upieramy się przy tym
            if cel != nil { return }
        }
    }

    private func trafione(_ b: Brzmienie) -> Bool {
        guard let s = stan else { return false }
        return !s.karta && s.rodzaj == b.rodzaj && s.indeks == b.indeks
    }

    private func sekwencja(_ b: Brzmienie) async {
        guard silnik != nil else { return }
        let przed = stan
        await nacisnij(0, b.rodzaj == .wystep ? 7 : 6)
        // Bank A/B patchy widać dopiero w trybie patchy – po przejściu z występów
        // czekamy, aż instrument pokaże swój stan
        var s = przed
        if b.rodzaj == .patch && przed?.rodzaj != .patch {
            try? await Task.sleep(nanoseconds: 350_000_000)
            odczyt()
            s = stan
        }
        if s?.karta == true {
            await nacisnij(0, 3)
        }
        if b.rodzaj == .patch, let s, s.rodzaj == .patch, s.bankB != b.bankB {
            await nacisnij(0, 4)
        }
        await nacisnij(1, UInt8(8 - b.bank))
        await nacisnij(2, UInt8(8 - b.numer))
    }

    private func nacisnij(_ port: UInt8, _ bit: UInt8) async {
        silnik?.przycisk(bank: port, bit: bit, wcisniety: true)
        try? await Task.sleep(nanoseconds: 120_000_000)
        silnik?.przycisk(bank: port, bit: bit, wcisniety: false)
        try? await Task.sleep(nanoseconds: 100_000_000)
    }
}

private extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}
