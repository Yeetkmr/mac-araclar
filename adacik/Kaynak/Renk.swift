import AppKit
import ImageIO
import SwiftUI

/// Rengi ayrı ayrı seçilebilen parçalar.
enum Oge: String, CaseIterable {
    case zemin, cizgi, sure, dugme, baslik, yazi

    var ad: String {
        switch self {
        case .zemin: return "Arka plan"
        case .cizgi: return "Ses çizgileri"
        case .sure: return "Süre çubuğu"
        case .dugme: return "Düğmeler"
        case .baslik: return "Şarkı adı"
        case .yazi: return "Sanatçı ve süre yazısı"
        }
    }
}

/// Vurgu renginin nereden geldiği.
enum Kaynak: String, CaseIterable {
    case sabit, kapak, duvar

    var ad: String {
        switch self {
        case .sabit: return "Seçtiğim renk"
        case .kapak: return "Albüm kapağı"
        case .duvar: return "Duvar kâğıdı"
        }
    }
}

struct HazirRenk: Identifiable {
    let ad: String
    let renk: NSColor
    var id: String { ad }
}

struct Palet: Equatable {
    var renk: [Oge: NSColor]

    subscript(_ o: Oge) -> NSColor {
        get { renk[o] ?? .white }
        set { renk[o] = newValue }
    }

    static let mor = NSColor(srgbRed: 0.66, green: 0.42, blue: 1.00, alpha: 1)

    /// Tek renkten uyumlu bir takım çıkarır. Yazılar okunaklı kalsın diye açık ve soluk tonları kullanır.
    static func uret(_ v: NSColor, zemin: NSColor = .black) -> Palet {
        Palet(renk: [
            .zemin: zemin, .cizgi: v, .sure: v, .dugme: v,
            .baslik: v.karistir(.white, 0.62), .yazi: v.karistir(.white, 0.25).karistir(.black, 0.22),
        ])
    }

    static let hazir: [HazirRenk] = [
        HazirRenk(ad: "Mor", renk: mor),
        HazirRenk(ad: "Lavanta", renk: NSColor(srgbRed: 0.79, green: 0.71, blue: 1.00, alpha: 1)),
        HazirRenk(ad: "Pembe", renk: NSColor(srgbRed: 1.00, green: 0.47, blue: 0.76, alpha: 1)),
        HazirRenk(ad: "Kırmızı", renk: NSColor(srgbRed: 1.00, green: 0.38, blue: 0.40, alpha: 1)),
        HazirRenk(ad: "Turuncu", renk: NSColor(srgbRed: 1.00, green: 0.60, blue: 0.28, alpha: 1)),
        HazirRenk(ad: "Yeşil", renk: NSColor(srgbRed: 0.38, green: 0.87, blue: 0.51, alpha: 1)),
        HazirRenk(ad: "Turkuaz", renk: NSColor(srgbRed: 0.27, green: 0.85, blue: 0.85, alpha: 1)),
        HazirRenk(ad: "Mavi", renk: NSColor(srgbRed: 0.35, green: 0.64, blue: 1.00, alpha: 1)),
        HazirRenk(ad: "Beyaz", renk: NSColor(srgbRed: 0.95, green: 0.95, blue: 0.97, alpha: 1)),
    ]
}

enum Resim {
    /// Görseli küçük boyutta çözer. Büyük kapaklar animasyonu takmasın diye hep küçültülür.
    static func kucult(_ veri: Data, _ boy: Int) -> CGImage? {
        guard let k = CGImageSourceCreateWithData(veri as CFData, nil) else { return nil }
        return kucult(k, boy)
    }

    static func kucult(_ url: URL, _ boy: Int) -> CGImage? {
        guard let k = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return kucult(k, boy)
    }

    private static func kucult(_ k: CGImageSource, _ boy: Int) -> CGImage? {
        let s: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: boy,
        ]
        return CGImageSourceCreateThumbnailAtIndex(k, 0, s as CFDictionary)
    }

    /// Görseldeki en belirgin canlı renk. Görsel renksizse nil.
    static func baskinRenk(_ g: CGImage) -> NSColor? {
        let n = 32
        var p = [UInt8](repeating: 0, count: n * n * 4)
        guard let alan = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let cizildi: Bool = p.withUnsafeMutableBytes { b in
            guard let c = CGContext(
                data: b.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                space: alan, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return false }
            c.draw(g, in: CGRect(x: 0, y: 0, width: n, height: n))
            return true
        }
        guard cizildi else { return nil }

        var agirlik = [Double](repeating: 0, count: 24)
        var doygunluk = [Double](repeating: 0, count: 24)
        for i in stride(from: 0, to: p.count, by: 4) {
            let r = Double(p[i]) / 255, y = Double(p[i + 1]) / 255, m = Double(p[i + 2]) / 255
            let buyuk = max(r, y, m), fark = buyuk - min(r, y, m)
            guard buyuk > 0.12, fark > 0.06 else { continue }
            var ton: Double
            if buyuk == r { ton = (y - m) / fark } else if buyuk == y { ton = 2 + (m - r) / fark } else { ton = 4 + (r - y) / fark }
            if ton < 0 { ton += 6 }
            let kutu = min(23, Int(ton * 4))
            let doy = fark / buyuk
            let a = doy * buyuk
            agirlik[kutu] += a
            doygunluk[kutu] += a * doy
        }
        guard let en = agirlik.indices.max(by: { agirlik[$0] < agirlik[$1] }), agirlik[en] > 8 else { return nil }
        let ton = (Double(en) + 0.5) / 24
        let doy = min(0.72, max(0.42, doygunluk[en] / agirlik[en]))
        return NSColor(colorSpace: .sRGB, hue: ton, saturation: doy, brightness: 1, alpha: 1)
    }
}

extension NSColor {
    func karistir(_ o: NSColor, _ oran: CGFloat) -> NSColor {
        guard let x = usingColorSpace(.sRGB), let y = o.usingColorSpace(.sRGB) else { return self }
        func k(_ p: CGFloat, _ q: CGFloat) -> CGFloat { p + (q - p) * oran }
        return NSColor(srgbRed: k(x.redComponent, y.redComponent), green: k(x.greenComponent, y.greenComponent),
                       blue: k(x.blueComponent, y.blueComponent), alpha: 1)
    }

    var onaltilik: String {
        guard let c = usingColorSpace(.sRGB) else { return "A86BFF" }
        return String(format: "%02X%02X%02X", Int((c.redComponent * 255).rounded()),
                      Int((c.greenComponent * 255).rounded()), Int((c.blueComponent * 255).rounded()))
    }

    static func onaltilik(_ s: String) -> NSColor? {
        guard s.count == 6, let v = Int(s, radix: 16) else { return nil }
        return NSColor(srgbRed: CGFloat((v >> 16) & 255) / 255, green: CGFloat((v >> 8) & 255) / 255,
                       blue: CGFloat(v & 255) / 255, alpha: 1)
    }
}
