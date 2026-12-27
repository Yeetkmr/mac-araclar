import AppKit
import SwiftUI

struct CanliMac: Identifiable, Equatable {
    let id: String
    var evLogo: String
    var depLogo: String
    var evSkor: String
    var depSkor: String
    /// Arsenal ya da Fenerbahçe'nin attığı son gol: hangi taraf ve kaçıncı kutlama.
    var golEv = 0
    var golDep = 0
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
    var gol: (() -> Void)?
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
            hatirlat?("\(m.ad), \(Int((k / 60).rounded())) dk")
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
            f.locale = Locale(identifier: "tr_TR")
            f.dateFormat = "d MMMM EEEE HH.mm"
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
        if evGol { k.golEv += 1 }
        if depGol { k.golDep += 1 }
        if canli[i] != k { canli[i] = k }
        if evGol || depGol { gol?() }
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
            canli.append(CanliMac(id: m.id, evLogo: ev.logo, depLogo: dep.logo, evSkor: ev.skor, depSkor: dep.skor))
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
            let a = "https://a.espncdn.com/i/teamlogos/soccer/500/359.png", f = "https://a.espncdn.com/i/teamlogos/soccer/500/436.png"
            await logoAl(a)
            await logoAl(f)
            canli.removeAll { $0.id == "deneme" }
            canli.append(CanliMac(id: "deneme", evLogo: a, depLogo: f, evSkor: "1", depSkor: "1"))
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            if let i = canli.firstIndex(where: { $0.id == "deneme" }) { skorYaz(i, "1", "2") }
            try? await Task.sleep(nanoseconds: 9_000_000_000)
            canli.removeAll { $0.id == "deneme" }
        }
    }
}

struct SkorGorunumu: View {
    @ObservedObject var skor: Skor
    @ObservedObject var durum: Durum
    static let en: CGFloat = 88
    static let golEk: CGFloat = 20

    var body: some View {
        HStack(spacing: 0) {
            ForEach(skor.canli) { m in
                HStack(spacing: 6) {
                    logo(m.evLogo, m.golEv)
                    Text("\(m.evSkor)-\(m.depSkor)")
                        .font(.system(size: 13, weight: .bold).monospacedDigit())
                        .scaleEffect(durum.golBuyuk ? 1.35 : 1)
                        .padding(.horizontal, durum.golBuyuk ? 5 : 0)
                        .foregroundStyle(Color(nsColor: durum.palet[durum.golBuyuk ? .cizgi : .baslik]))
                        .contentTransition(.numericText())
                        .animation(.spring(response: 0.4, dampingFraction: 0.6), value: m)
                        .fixedSize()
                    logo(m.depLogo, m.golDep)
                }
                .frame(width: Self.en + (durum.golBuyuk ? Self.golEk : 0))
                .transition(.opacity)
            }
        }
    }

    /// Gol sayısı artınca logo birkaç kez zıplar.
    private func logo(_ s: String, _ gol: Int) -> some View {
        logoResmi(s).phaseAnimator([CGFloat(0), -5, 2, -4, 1], trigger: gol) { v, y in
            v.offset(y: y).rotationEffect(.degrees(Double(y) * 2.5))
        } animation: { _ in
            .spring(response: 0.22, dampingFraction: 0.5)
        }
    }

    @ViewBuilder private func logoResmi(_ s: String) -> some View {
        let b = max(14, durum.barBoyu - 8)
        if let g = skor.logolar[s] {
            Image(decorative: g, scale: 1).resizable().interpolation(.high).scaledToFit().frame(width: b, height: b)
        } else {
            Circle().fill(Color(nsColor: durum.palet[.yazi]).opacity(0.4)).frame(width: b, height: b)
        }
    }
}
