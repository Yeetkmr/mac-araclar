import AppKit
import SwiftUI

struct CanliMac: Identifiable, Equatable {
    let id: String
    var evLogo: String
    var depLogo: String
    var evSkor: String
    var depSkor: String
}

/// Arsenal ve Fenerbahçe maçlarını izler. Yalnızca maç oynanırken gösterir.
/// Kaynak: ESPN'in açık ama belgesiz skor adresleri. Bir gün değişirse burası sessizce boş kalır.
@MainActor
final class Skor: ObservableObject {
    private struct Mac { let id: String, lig: String, tarih: Date }

    @Published private(set) var canli: [CanliMac] = []
    @Published private(set) var logolar: [String: CGImage] = [:]
    @Published private(set) var siradaki: String?
    var acikMi: () -> Bool = { true }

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
        let yakin = fikstur.values.filter {
            !bitti.contains($0.id) && $0.tarih < simdi.addingTimeInterval(180) && $0.tarih > simdi.addingTimeInterval(-4 * 3600)
        }.sorted { $0.tarih < $1.tarih }
        for m in yakin { await macBak(m) }
        if !yakin.isEmpty { return 15 }

        let sonraki = fikstur.values.map { $0.tarih.timeIntervalSince(simdi) - 150 }.filter { $0 > 0 }.min() ?? 600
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
                    yeni[id] = Mac(id: id, lig: lig, tarih: d)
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
        let k = CanliMac(id: m.id, evLogo: ev.logo, depLogo: dep.logo, evSkor: ev.skor, depSkor: dep.skor)
        if let i = canli.firstIndex(where: { $0.id == m.id }) {
            if canli[i] != k { canli[i] = k }
        } else {
            canli.append(k)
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
            if let i = canli.firstIndex(where: { $0.id == "deneme" }) { canli[i].depSkor = "2" }
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            canli.removeAll { $0.id == "deneme" }
        }
    }
}

struct SkorGorunumu: View {
    @ObservedObject var skor: Skor
    @ObservedObject var durum: Durum
    static let en: CGFloat = 88

    var body: some View {
        HStack(spacing: 0) {
            ForEach(skor.canli) { m in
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
                .transition(.opacity)
            }
        }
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
