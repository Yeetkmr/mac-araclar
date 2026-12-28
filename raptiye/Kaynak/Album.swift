import AppKit
import Photos
import SwiftUI

/// Photos'taki bir albümden karışık sırayla fotoğraf getirir. Hepsi görülmeden aynı fotoğraf tekrar gelmez.
@MainActor
final class AlbumOkuyucu: ObservableObject {
    @Published private(set) var resim: NSImage?
    /// Her yeni fotoğrafta artar, geçiş animasyonu bununla başlar.
    @Published private(set) var no = 0
    @Published private(set) var uyari: String?
    var gosterildi: ((String) -> Void)?

    private var album: String?
    private var fotolar: PHFetchResult<PHAsset>?
    private var sira: [Int] = []
    private var sonId: String?
    /// Tıklayınca beklemesin diye sıradaki fotoğraf önceden hazırlanır.
    private var hazir: (id: String, resim: NSImage)?
    private var hazirlaniyor = false
    private var bekleyen = false
    private var tur = 0

    static var izinVar: Bool {
        let s = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        return s == .authorized || s == .limited
    }

    func basla(_ a: String, _ foto: String?) {
        guard a != album || fotolar == nil else { return }
        album = a
        tur += 1
        sira = []
        hazir = nil
        hazirlaniyor = false
        bekleyen = false
        guard Self.izinVar else { uyari = "Click to allow access to Photos"; return }
        let k = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [a], options: nil).firstObject
        guard let k else { uyari = "Album not found. Right-click to pick another."; return }
        let o = PHFetchOptions()
        o.predicate = NSPredicate(format: "mediaType == %d", PHAssetMediaType.image.rawValue)
        let f = PHAsset.fetchAssets(in: k, options: o)
        fotolar = f
        guard f.count > 0 else { uyari = "This album has no photos"; return }
        uyari = nil
        // Açılışta en son görünen fotoğrafla devam eder.
        if let foto, let v = PHAsset.fetchAssets(withLocalIdentifiers: [foto], options: nil).firstObject {
            getir(v) { [weak self] r in
                self?.goster(foto, r)
                self?.hazirla()
            }
        } else {
            sonraki()
        }
    }

    func sonraki() {
        guard let f = fotolar, f.count > 0 else { return }
        if let h = hazir {
            hazir = nil
            goster(h.id, h.resim)
            hazirla()
        } else {
            bekleyen = true
            hazirla()
        }
    }

    private func goster(_ id: String, _ r: NSImage?) {
        guard let r else { return }
        sonId = id
        withAnimation(.easeInOut(duration: 0.3)) {
            resim = r
            no += 1
        }
        gosterildi?(id)
    }

    private func hazirla(deneme: Int = 0) {
        guard !hazirlaniyor, hazir == nil, let f = fotolar, f.count > 0 else { return }
        // Silinmiş ya da indirilemeyen fotoğraflar art arda gelirse sonsuza kadar denemez.
        guard deneme < 5 else {
            bekleyen = false
            if resim == nil { uyari = "Couldn't load photos" }
            return
        }
        if sira.isEmpty { sira = Array(0..<f.count).shuffled() }
        var i = sira.removeLast()
        if f.count > 1, f.object(at: i).localIdentifier == sonId {
            if sira.isEmpty { sira = Array(0..<f.count).filter { $0 != i }.shuffled() }
            i = sira.removeLast()
        }
        let v = f.object(at: i)
        let id = v.localIdentifier
        hazirlaniyor = true
        getir(v) { [weak self] r in
            guard let self else { return }
            self.hazirlaniyor = false
            guard let r else { self.hazirla(deneme: deneme + 1); return }
            if self.bekleyen {
                self.bekleyen = false
                self.goster(id, r)
                self.hazirla()
            } else {
                self.hazir = (id, r)
            }
        }
    }

    private func getir(_ v: PHAsset, _ sonuc: @escaping (NSImage?) -> Void) {
        let o = PHImageRequestOptions()
        o.deliveryMode = .highQualityFormat
        o.resizeMode = .fast
        o.isNetworkAccessAllowed = true
        let bu = tur
        PHImageManager.default().requestImage(for: v, targetSize: CGSize(width: 1200, height: 1200), contentMode: .aspectFill, options: o) { r, _ in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    // Bu arada albüm değiştiyse eski sonuç kullanılmaz.
                    if self.tur == bu { sonuc(r) }
                }
            }
        }
    }

    // MARK: Albüm listesi

    static func albumler() -> [(ad: String, id: String)] {
        var l: [(ad: String, id: String)] = []
        func ekle(_ k: PHFetchResult<PHAssetCollection>, _ ad: String?) {
            k.enumerateObjects { c, _, _ in l.append((ad ?? c.localizedTitle ?? "Album", c.localIdentifier)) }
        }
        ekle(PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: .smartAlbumUserLibrary, options: nil), "All Photos")
        ekle(PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: .smartAlbumFavorites, options: nil), "Favorites")
        let ilk = l.count
        ekle(PHAssetCollection.fetchAssetCollections(with: .album, subtype: .any, options: nil), nil)
        let kendi = l[ilk...].sorted { $0.ad.localizedCaseInsensitiveCompare($1.ad) == .orderedAscending }
        return Array(l[..<ilk]) + kendi
    }
}

/// Apple'ın fotoğraf widget'ına benzeyen kart. Tek tık karıştırır.
struct AlbumGorunumu: View {
    let p: Parca
    @ObservedObject var okuyucu: AlbumOkuyucu

    var body: some View {
        ZStack {
            Color(white: 0.12)
            if let r = okuyucu.resim {
                Color.clear
                    .overlay { Image(nsImage: r).resizable().interpolation(.high).scaledToFill() }
                    .clipped()
                    .id(okuyucu.no)
                    .transition(.opacity)
            } else if let u = okuyucu.uyari {
                Text(u).font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.8))
                    .multilineTextAlignment(.center).padding(20)
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: min(p.en, p.boy) * 0.105, style: .continuous))
        .contentShape(Rectangle())
        .onAppear { okuyucu.basla(p.album ?? "", p.albumFoto) }
        .onChange(of: p.album) { _, a in okuyucu.basla(a ?? "", nil) }
        .accessibilityLabel("Shuffled photo")
    }
}
