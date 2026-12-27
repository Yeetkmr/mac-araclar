import AppKit

/// Yiğit'in GitHub deposundaki sürüme bakar, yenisi varsa indirip bu Mac'te derleyerek kurar.
/// Derleme başarısız olursa çalışan sürüm yerinde kalır.
@MainActor
final class Guncelleyici {
    private static let depo = "Yeetkmr/mac-araclar"
    private let klasor: String
    /// Kullanıcının işini bölmemek için: yalnızca uygun anda kurulur.
    private let uygunMu: () -> Bool
    private var suruyor = false

    static var acikMi: Bool {
        get { UserDefaults.standard.object(forKey: "otoGuncelle") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "otoGuncelle") }
    }

    static var surum: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0" }

    init(klasor: String, uygunMu: @escaping () -> Bool) {
        self.klasor = klasor
        self.uygunMu = uygunMu
    }

    func basla() {
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 20_000_000_000)
            while let s = self {
                await s.bak()
                try? await Task.sleep(nanoseconds: 3 * 3600 * 1_000_000_000)
            }
        }
    }

    private func bak() async {
        guard Self.acikMi, !suruyor else { return }
        suruyor = true
        defer { suruyor = false }
        do {
            guard let adres = URL(string: "https://raw.githubusercontent.com/\(Self.depo)/main/\(klasor)/SURUM") else { return }
            var istek = URLRequest(url: adres)
            istek.cachePolicy = .reloadIgnoringLocalCacheData
            let (veri, cevap) = try await URLSession.shared.data(for: istek)
            guard (cevap as? HTTPURLResponse)?.statusCode == 200 else { return }
            let yeni = String(decoding: veri, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            guard yeni.count < 12, yeni.allSatisfy({ $0.isNumber || $0 == "." }),
                  yeni.compare(Self.surum, options: .numeric) == .orderedDescending,
                  UserDefaults.standard.string(forKey: "kurulamayanSurum") != yeni else { return }

            guard let paket = URL(string: "https://codeload.github.com/\(Self.depo)/zip/refs/heads/main") else { return }
            let (inen, c2) = try await URLSession.shared.download(from: paket)
            guard (c2 as? HTTPURLResponse)?.statusCode == 200 else { return }
            let yer = FileManager.default.temporaryDirectory.appendingPathComponent("guncelleme-" + UUID().uuidString)
            try FileManager.default.createDirectory(at: yer, withIntermediateDirectories: true)
            guard await calistir("/usr/bin/ditto", ["-xk", inen.path, yer.path]) == 0 else { return }

            while !uygunMu() { try await Task.sleep(nanoseconds: 30_000_000_000) }
            let betik = yer.appendingPathComponent("mac-araclar-main/\(klasor)/kur.sh").path
            // Başarılıysa kurulum bu uygulamayı kapatıp yenisini açar, yani buradan sonrası yalnızca hatada çalışır.
            if await calistir("/bin/bash", [betik]) != 0 {
                UserDefaults.standard.set(yeni, forKey: "kurulamayanSurum")
                // Neden kurulamadığı sonradan bulunabilsin.
                let f = FileManager.default
                let g = f.urls(for: .libraryDirectory, in: .userDomainMask)[0].appendingPathComponent("Logs/mac-araclar", isDirectory: true)
                try? f.createDirectory(at: g, withIntermediateDirectories: true)
                let hedef = g.appendingPathComponent(klasor + ".txt")
                try? f.removeItem(at: hedef)
                try? f.copyItem(at: yer.appendingPathComponent("mac-araclar-main/\(klasor)/kurulum-kaydi.txt"), to: hedef)
            }
        } catch {}
    }

    private func calistir(_ yol: String, _ arg: [String]) async -> Int32 {
        await withCheckedContinuation { d in
            let p = Process()
            p.executableURL = URL(fileURLWithPath: yol)
            p.arguments = arg
            p.standardInput = FileHandle.nullDevice
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            p.terminationHandler = { d.resume(returning: $0.terminationStatus) }
            do { try p.run() } catch {
                p.terminationHandler = nil
                d.resume(returning: -1)
            }
        }
    }
}
