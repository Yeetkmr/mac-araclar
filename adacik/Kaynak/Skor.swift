import AppKit
import SwiftUI

struct CanliMac: Identifiable, Equatable {
    let id: String
    var evLogo: String
    var depLogo: String
    var evSkor: String
    var depSkor: String
    /// İlk maç solda, aynı anda ikincisi varsa sağda durur. Maç bitene kadar yeri değişmez.
    var sag = false
    /// Doluysa az önce gol atan takımımızın logosu.
    var gol: String?
}

/// Arsenal ve Fenerbahçe maçlarını izler. Yalnızca maç oynanırken gösterir.
/// Kaynak: ESPN'in açık ama belgesiz skor adresleri. Bir gün değişirse burası sessizce boş kalır.
@MainActor
final class Skor: ObservableObject {
    private struct Mac { let id: String, lig: String, tarih: Date, ad: String }

    @Published private(set) var canli: [CanliMac] = []
    @Published private(set) var logolar: [String: CGImage] = [:]
    @Published private(set) var siradaki: String?
    var acikMi: () -> Bool = { true }
    /// Maça on beş dakika kala.
    var hatirlat: ((String) -> Void)?
    private var golIsleri: [String: DispatchWorkItem] = [:]
    private var hatirlatilan: Set<String> = []

    private static let takimlar = ["359", "436"]
    private static let kok = "https://site.api.espn.com/apis/site/v2/sports/soccer/"
    private var fikstur: [String: Mac] = [:]
    private var fiksturZamani = Date.distantPast
    private var bitti: Set<String> = []
    private var bitisAni: [String: Date] = [:]
    private var gorev: Task<Void, Never>?

    func basla() {
        gorev?.cancel()
        gorev = Task { @MainActor [weak self] in
            while !Task.isCancelled, let bekle = await self?.tur() {
                try? await Task.sleep(nanoseconds: UInt64(bekle * 1_000_000_000))
            }
        }
    }

    /// Bir kez bakar, sonraki bakışa kaç saniye olduğunu döner.
    private func tur() async -> Double {
        guard acikMi() else {
            if !canli.isEmpty { canli = [] }
            return 30
        }
        if Date().timeIntervalSince(fiksturZamani) > 6 * 3600 { await fiksturAl() }

        let simdi = Date()
        for m in fikstur.values where !hatirlatilan.contains(m.id) {
            let k = m.tarih.timeIntervalSince(simdi)
            guard k > 60, k <= 15 * 60 else { continue }
            hatirlatilan.insert(m.id)
            hatirlat?("\(m.ad), \(Int((k / 60).rounded())) min")
        }
        let yakin = fikstur.values.filter {
            !bitti.contains($0.id) && $0.tarih < simdi.addingTimeInterval(180) && $0.tarih > simdi.addingTimeInterval(-4 * 3600)
        }.sorted { $0.tarih < $1.tarih }
        for m in yakin { await macBak(m) }
        if !yakin.isEmpty { return 15 }

        // Hem hatırlatma anına hem maç başına zamanında uyanır.
        let anlar: [Double] = fikstur.values.flatMap { m -> [Double] in
            let k = m.tarih.timeIntervalSince(simdi)
            return [k - 895, k - 150]
        }
        let sonraki = anlar.filter { $0 > 0 }.min() ?? 600
        return min(600, max(15, sonraki))
    }

    private func json(_ yol: String) async -> [String: Any]? {
        guard let u = URL(string: Self.kok + yol) else { return nil }
        var i = URLRequest(url: u, timeoutInterval: 12)
        i.cachePolicy = .reloadIgnoringLocalCacheData
        guard let (d, c) = try? await URLSession.shared.data(for: i), (c as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return (try? JSONSerialization.jsonObject(with: d)) as? [String: Any]
    }

    private static let bicim: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd'T'HH:mm'Z'"
        return f
    }()

    private func fiksturAl() async {
        var yeni: [String: Mac] = [:]
        var tamam = true
        var enYakin: (Date, String)?
        for t in Self.takimlar {
            // İlki gelecek maçlar, ikincisi oynanan ve sürenler.
            for ek in ["?fixture=true", ""] {
                guard let j = await json("all/teams/\(t)/schedule" + ek) else { tamam = false; continue }
                for e in j["events"] as? [[String: Any]] ?? [] {
                    guard let id = e["id"] as? String, let s = e["date"] as? String, let d = Self.bicim.date(from: s),
                          let lig = (e["league"] as? [String: Any])?["slug"] as? String,
                          d > Date().addingTimeInterval(-4 * 3600) else { continue }
                    let tam = e["name"] as? String ?? ""
                    let p = (e["shortName"] as? String ?? tam).components(separatedBy: " @ ")
                    yeni[id] = Mac(id: id, lig: lig, tarih: d, ad: Self.macAdi(tam, kisa: p))
                    if d > Date(), d < enYakin?.0 ?? .distantFuture { enYakin = (d, e["name"] as? String ?? "") }
                }
            }
        }
        if !yeni.isEmpty { fikstur = yeni }
        // Alınamadıysa beş dakika sonra yeniden dener.
        fiksturZamani = tamam ? Date() : Date().addingTimeInterval(-6 * 3600 + 300)
        if let (d, ad) = enYakin {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US")
            f.dateFormat = "EEE, MMM d, HH:mm"
            let p = ad.components(separatedBy: " at ")
            siradaki = (p.count == 2 ? "\(p[1]) - \(p[0])" : ad) + ", " + f.string(from: d)
        }
    }

    /// ESPN "deplasman at ev" yazar, biz ev sahibini başa alırız.
    private static func macAdi(_ tam: String, kisa: [String]) -> String {
        let p = tam.components(separatedBy: " at ")
        let uzun = p.count == 2 ? "\(p[1]) - \(p[0])" : tam
        return uzun.count > 24 && kisa.count == 2 ? "\(kisa[1]) - \(kisa[0])" : uzun
    }

    private static func bizim(_ logo: String) -> Bool { takimlar.contains { logo.hasSuffix("/\($0).png") } }

    /// Skor değiştiyse yazar, gol bizimse kutlar.
    private func skorYaz(_ i: Int, _ ev: String, _ dep: String) {
        var k = canli[i]
        let evGol = (Int(ev) ?? 0) > (Int(k.evSkor) ?? 0) && Self.bizim(k.evLogo)
        let depGol = (Int(dep) ?? 0) > (Int(k.depSkor) ?? 0) && Self.bizim(k.depLogo)
        k.evSkor = ev
        k.depSkor = dep
        if evGol { k.gol = k.evLogo } else if depGol { k.gol = k.depLogo }
        if canli[i] != k { canli[i] = k }
        guard evGol || depGol else { return }
        let id = k.id
        golIsleri[id]?.cancel()
        let bitir = DispatchWorkItem { [weak self] in
            guard let self, let j = self.canli.firstIndex(where: { $0.id == id }) else { return }
            withAnimation(Durum.kapanma) { self.canli[j].gol = nil }
        }
        golIsleri[id] = bitir
        DispatchQueue.main.asyncAfter(deadline: .now() + 7, execute: bitir)
    }

    /// Boş tarafa yerleştirir, önce sol dolar.
    private func macEkle(_ m: CanliMac) {
        guard canli.count < 2 else { return }
        var y = m
        y.sag = canli.contains { !$0.sag }
        canli.append(y)
    }

    private func macBak(_ m: Mac) async {
        guard let e = await json("\(m.lig)/scoreboard/\(m.id)"),
              let y = (e["competitions"] as? [[String: Any]])?.first,
              let takim = y["competitors"] as? [[String: Any]] else { return }
        let durum = (e["status"] ?? y["status"]) as? [String: Any]
        let hal = (durum?["type"] as? [String: Any])?["state"] as? String
        let goruluyor = canli.contains { $0.id == m.id }

        switch hal {
        case "in": break
        case "post":
            // Bitince skor on dakika daha durur. Hiç canlı görülmediyse gösterilmez.
            guard goruluyor else { bitti.insert(m.id); return }
            let b = bitisAni[m.id] ?? Date()
            bitisAni[m.id] = b
            if Date().timeIntervalSince(b) > 600 {
                bitti.insert(m.id)
                canli.removeAll { $0.id == m.id }
                return
            }
        default:
            canli.removeAll { $0.id == m.id }
            return
        }

        func bul(_ taraf: String) -> (skor: String, logo: String) {
            let c = takim.first { $0["homeAway"] as? String == taraf }
            let t = c?["team"] as? [String: Any]
            let s = c?["score"] as? String ?? (c?["score"] as? [String: Any])?["displayValue"] as? String ?? "0"
            return (s, t?["logo"] as? String ?? "")
        }
        let ev = bul("home"), dep = bul("away")
        await logoAl(ev.logo)
        await logoAl(dep.logo)
        if let i = canli.firstIndex(where: { $0.id == m.id }) {
            skorYaz(i, ev.skor, dep.skor)
        } else {
            macEkle(CanliMac(id: m.id, evLogo: ev.logo, depLogo: dep.logo, evSkor: ev.skor, depSkor: dep.skor))
        }
    }

    /// Koyu zemine uygun logo varsa onu kullanır.
    private func logoAl(_ s: String) async {
        guard !s.isEmpty, logolar[s] == nil else { return }
        for a in [s.replacingOccurrences(of: "/500/", with: "/500-dark/"), s] {
            guard let u = URL(string: a), let (d, c) = try? await URLSession.shared.data(from: u),
                  (c as? HTTPURLResponse)?.statusCode == 200, let g = Resim.kucult(d, 72) else { continue }
            logolar[s] = g
            return
        }
    }

    /// Maç beklemeden görünümü denemek için.
    func dene() {
        Task { @MainActor in
            func l(_ n: Int) -> String { "https://a.espncdn.com/i/teamlogos/soccer/500/\(n).png" }
            for n in [359, 363, 436, 432] { await logoAl(l(n)) }
            canli.removeAll { $0.id.hasPrefix("deneme") }
            macEkle(CanliMac(id: "deneme1", evLogo: l(359), depLogo: l(363), evSkor: "1", depSkor: "0"))
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            macEkle(CanliMac(id: "deneme2", evLogo: l(436), depLogo: l(432), evSkor: "1", depSkor: "1"))
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            if let i = canli.firstIndex(where: { $0.id == "deneme1" }) { skorYaz(i, "2", "0") }
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            if let i = canli.firstIndex(where: { $0.id == "deneme2" }) { skorYaz(i, "2", "1") }
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            canli.removeAll { $0.id.hasPrefix("deneme") }
        }
    }
}

struct SkorGorunumu: View {
    @ObservedObject var skor: Skor
    @ObservedObject var durum: Durum
    static let en: CGFloat = 88
    /// Golde dışa doğru eklenen bölüm.
    static let golEn: CGFloat = 96

    var body: some View {
        ZStack {
            ForEach(skor.canli) { m in
                let en = m.sag ? durum.sagEn : durum.solEn
                // Skor adacığa yapışık durur, gol bölümü hep dış tarafta açılır.
                HStack(spacing: 0) {
                    if !m.sag, let g = m.gol { golYazisi(g) }
                    skorYazisi(m)
                    if m.sag, let g = m.gol { golYazisi(g) }
                }
                .fixedSize()
                .frame(width: en, height: durum.barBoyu, alignment: m.sag ? .leading : .trailing)
                .offset(x: (m.sag ? 1 : -1) * (durum.ortaEn + en) / 2)
                .transition(.opacity)
            }
        }
    }

    private func skorYazisi(_ m: CanliMac) -> some View {
        HStack(spacing: 6) {
            logo(m.evLogo)
            Text("\(m.evSkor)-\(m.depSkor)")
                .font(.system(size: 13, weight: .bold).monospacedDigit())
                .foregroundStyle(Color(nsColor: durum.palet[.baslik]))
                .contentTransition(.numericText())
                .animation(.spring(response: 0.4, dampingFraction: 0.6), value: m)
                .fixedSize()
            logo(m.depLogo)
        }
        .frame(width: Self.en)
    }

    /// Atan takımın logosu ve GOOOL! yazısı. Logo bar sınırını aşmadan hafifçe sallanır.
    private func golYazisi(_ takim: String) -> some View {
        HStack(spacing: 6) {
            logo(takim)
                .phaseAnimator([-9.0, 9.0]) { v, a in
                    v.rotationEffect(.degrees(a))
                } animation: { _ in
                    .easeInOut(duration: 0.28)
                }
            Text("GOOOL!")
                .font(.system(size: 13, weight: .heavy))
                .foregroundStyle(Color(nsColor: durum.palet[.cizgi]))
                .fixedSize()
        }
        .frame(width: Self.golEn)
        .transition(.opacity)
    }

    @ViewBuilder private func logo(_ s: String) -> some View {
        let b = max(14, durum.barBoyu - 8)
        if let g = skor.logolar[s] {
            Image(decorative: g, scale: 1).resizable().interpolation(.high).scaledToFit().frame(width: b, height: b)
        } else {
            Circle().fill(Color(nsColor: durum.palet[.yazi]).opacity(0.4)).frame(width: b, height: b)
        }
    }
}
