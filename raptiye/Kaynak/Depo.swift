import AppKit
import ImageIO
import UniformTypeIdentifiers

enum Kagit: String, Codable, CaseIterable {
    case gece, mor, lavanta, sari, pembe, beyaz

    var ad: String {
        switch self {
        case .gece: return "Siyah, mor yazı"
        case .mor: return "Mor"
        case .lavanta: return "Lavanta"
        case .sari: return "Sarı"
        case .pembe: return "Pembe"
        case .beyaz: return "Beyaz"
        }
    }

    var zemin: NSColor {
        switch self {
        case .gece: return NSColor(srgbRed: 0.06, green: 0.04, blue: 0.09, alpha: 1)
        case .mor: return NSColor(srgbRed: 0.47, green: 0.27, blue: 0.80, alpha: 1)
        case .lavanta: return NSColor(srgbRed: 0.87, green: 0.81, blue: 1.00, alpha: 1)
        case .sari: return NSColor(srgbRed: 1.00, green: 0.91, blue: 0.55, alpha: 1)
        case .pembe: return NSColor(srgbRed: 1.00, green: 0.80, blue: 0.89, alpha: 1)
        case .beyaz: return NSColor(srgbRed: 0.98, green: 0.97, blue: 0.96, alpha: 1)
        }
    }

    var yazi: NSColor {
        switch self {
        case .gece: return NSColor(srgbRed: 0.84, green: 0.72, blue: 1.00, alpha: 1)
        case .mor: return .white
        default: return NSColor(srgbRed: 0.17, green: 0.10, blue: 0.25, alpha: 1)
        }
    }
}

struct Parca: Codable, Identifiable, Equatable {
    var id = UUID()
    /// Boşsa nottur, doluysa klasördeki fotoğrafın adıdır.
    var foto: String?
    var metin = ""
    var x: Double = 0
    var y: Double = 0
    var en: Double = 220
    var boy: Double = 200
    var aci: Double = 0
    var kagit = Kagit.gece
    var yaziBoyu: Double = 17
    var cerceve = true
    var kilitli = false

    /// Eğik dururken köşeler pencereden taşmasın diye bırakılan boşluk.
    var pay: Double { 24 + 0.06 * max(en, boy) }
    var pencere: NSRect { NSRect(x: x - pay, y: y - pay, width: en + 2 * pay, height: boy + 2 * pay) }
}

@MainActor
final class Depo: ObservableObject {
    @Published private(set) var parcalar: [Parca] = []
    private var isi: DispatchWorkItem?

    static let klasor = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Raptiye", isDirectory: true)
    private static let dosya = klasor.appendingPathComponent("duvar.json")

    init() {
        try? FileManager.default.createDirectory(at: Self.klasor, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        if let d = try? Data(contentsOf: Self.dosya), let p = try? JSONDecoder().decode([Parca].self, from: d) { parcalar = p }
    }

    func al(_ id: UUID) -> Parca? { parcalar.first { $0.id == id } }

    func degistir(_ id: UUID, _ f: (inout Parca) -> Void) {
        guard let i = parcalar.firstIndex(where: { $0.id == id }) else { return }
        var p = parcalar[i]
        f(&p)
        guard p != parcalar[i] else { return }
        parcalar[i] = p
        kaydet()
    }

    /// Yeni parçayı ekranın ortasına, öncekilerin üstüne binmeyecek biçimde koyar.
    @discardableResult
    func ekle(_ y: Parca) -> UUID {
        var p = y
        let f = NSEvent.mouseLocation
        let e = (NSScreen.screens.first { $0.frame.contains(f) } ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1200, height: 700)
        let kay = Double(parcalar.count % 6) * 28
        p.x = e.midX - p.en / 2 + kay
        p.y = e.midY - p.boy / 2 - kay
        p.aci = [-2.5, 1.5, -1, 2.5, -1.8, 1][parcalar.count % 6]
        parcalar.append(p)
        kaydet()
        return p.id
    }

    /// Fotoğrafın bir kopyasını saklar, aslı silinse de duvarda kalır.
    @discardableResult
    func fotoEkle(_ veri: Data) -> Bool {
        guard let k = CGImageSourceCreateWithData(veri as CFData, nil),
              let c = CGImageSourceCreateThumbnailAtIndex(k, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: 1800,
              ] as CFDictionary) else { return false }
        let ad = UUID().uuidString + ".png"
        guard let d = NSBitmapImageRep(cgImage: c).representation(using: .png, properties: [:]),
              (try? d.write(to: Self.klasor.appendingPathComponent(ad), options: .atomic)) != nil else { return false }
        let oran = Double(c.width) / Double(max(1, c.height))
        let en = oran >= 1 ? 280.0 : 280.0 * oran
        ekle(Parca(foto: ad, en: en, boy: en / oran))
        return true
    }

    func sil(_ id: UUID) {
        guard let p = al(id) else { return }
        if let f = p.foto { try? FileManager.default.trashItem(at: Self.klasor.appendingPathComponent(f), resultingItemURL: nil) }
        parcalar.removeAll { $0.id == id }
        kaydet()
    }

    private func kaydet() {
        isi?.cancel()
        let i = DispatchWorkItem { [weak self] in self?.diskeYaz() }
        isi = i
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: i)
    }

    func diskeYaz() {
        isi?.cancel()
        guard let d = try? JSONEncoder().encode(parcalar) else { return }
        try? d.write(to: Self.dosya, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: Self.dosya.path)
    }
}
