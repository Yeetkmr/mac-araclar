import AppKit
import SwiftUI

@MainActor
final class DuvarDurumu: ObservableObject {
    /// O an yazılan not.
    @Published var duzenlenen: UUID?
    /// Farenin üstünde durduğu parça.
    @Published var ustunde: UUID?
    var notEkle: (() -> Void)?
    var fotoEkle: (() -> Void)?
    var panelAc: (() -> Void)?
    var pencereAyarla: ((UUID) -> Void)?
}

@MainActor
struct ParcaGorunumu: View {
    let id: UUID
    @ObservedObject var depo: Depo
    @ObservedObject var durum: DuvarDurumu
    @State private var bas: (fare: NSPoint, p: Parca)?
    @State private var resim: NSImage?
    @FocusState private var odak: Bool

    var body: some View {
        if let p = depo.al(id) {
            let yaziliyor = durum.duzenlenen == id
            ZStack(alignment: .top) {
                govde(p, yaziliyor)
                    .frame(width: p.en, height: p.boy)
                    .shadow(color: .black.opacity(0.45), radius: bas == nil ? 7 : 16, y: bas == nil ? 4 : 10)
                    .overlay(alignment: .bottomTrailing) { if durum.ustunde == id && !p.kilitli { boyutKolu(p) } }
                raptiye(p).offset(y: -9)
            }
            .rotationEffect(.degrees(yaziliyor ? 0 : p.aci))
            .scaleEffect(bas == nil ? 1 : 1.02)
            .animation(.spring(response: 0.3, dampingFraction: 0.65), value: bas == nil)
            .animation(.spring(response: 0.3, dampingFraction: 0.75), value: yaziliyor)
            .frame(width: p.en + 2 * p.pay, height: p.boy + 2 * p.pay)
            .contextMenu { menu(p) }
            .onAppear { if let f = p.foto { resim = NSImage(contentsOf: Depo.klasor.appendingPathComponent(f)) } }
        }
    }

    @ViewBuilder private func govde(_ p: Parca, _ yaziliyor: Bool) -> some View {
        if p.foto != nil {
            Group {
                if let resim {
                    Color.clear.overlay { Image(nsImage: resim).resizable().interpolation(.high).scaledToFill() }.clipped()
                } else {
                    Color.gray
                }
            }
            .padding(p.cerceve ? 9 : 0)
            .background(p.cerceve ? Color(white: 0.97) : .clear)
            .clipShape(RoundedRectangle(cornerRadius: p.cerceve ? 3 : 10, style: .continuous))
            .contentShape(Rectangle())
            .gesture(tasi(p))
        } else {
            let yazi = Color(nsColor: p.kagit.yazi)
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color(nsColor: p.kagit.zemin))
                if yaziliyor {
                    TextEditor(text: Binding(get: { depo.al(id)?.metin ?? "" }, set: { y in depo.degistir(id) { $0.metin = y } }))
                        .scrollContentBackground(.hidden)
                        .focused($odak)
                        .padding(EdgeInsets(top: 20, leading: 9, bottom: 10, trailing: 9))
                        .onAppear { odak = true }
                } else {
                    Text(p.metin.isEmpty ? "Yazmak için çift tıkla" : p.metin)
                        .opacity(p.metin.isEmpty ? 0.5 : 1)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .padding(EdgeInsets(top: 20, leading: 14, bottom: 10, trailing: 14))
                }
            }
            .font(.system(size: p.yaziBoyu, weight: .medium, design: .rounded))
            .foregroundStyle(yazi)
            .tint(yazi)
            .contentShape(Rectangle())
            .gesture(tasi(p), including: yaziliyor ? .subviews : .all)
            .simultaneousGesture(TapGesture(count: 2).onEnded { if !yaziliyor { durum.duzenlenen = id } })
        }
    }

    private func raptiye(_ p: Parca) -> some View {
        ZStack {
            Circle().fill(Color(red: 0.42, green: 0.22, blue: 0.72)).offset(y: 1.5)
            Circle().fill(Color(red: 0.66, green: 0.42, blue: 1.00))
            Circle().fill(.white.opacity(0.55)).frame(width: 5, height: 5).offset(x: -3, y: -3)
            if p.kilitli { Image(systemName: "lock.fill").font(.system(size: 7)).foregroundStyle(.white) }
        }
        .frame(width: 18, height: 18)
        .shadow(color: .black.opacity(0.5), radius: 2, y: 3)
        .allowsHitTesting(false)
    }

    /// Pencere ekran konumuna göre taşınır, bu yüzden sürüklerken titremez.
    private func tasi(_ p: Parca) -> some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .global)
            .onChanged { _ in
                guard !p.kilitli else { return }
                let f = NSEvent.mouseLocation
                let b = bas ?? (f, p)
                if bas == nil { bas = b }
                depo.degistir(id) {
                    $0.x = b.p.x + f.x - b.fare.x
                    $0.y = b.p.y + f.y - b.fare.y
                }
                durum.pencereAyarla?(id)
            }
            .onEnded { _ in bas = nil }
    }

    private func boyutKolu(_ p: Parca) -> some View {
        Image(systemName: "arrow.up.left.and.arrow.down.right")
            .font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
            .frame(width: 22, height: 22)
            .background(Circle().fill(Color(red: 0.66, green: 0.42, blue: 1.00)))
            .contentShape(Circle())
            .offset(x: 6, y: 6)
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { _ in
                        let f = NSEvent.mouseLocation
                        let b = bas ?? (f, p)
                        if bas == nil { bas = b }
                        depo.degistir(id) {
                            let en = min(1200, max(90, b.p.en + f.x - b.fare.x))
                            // Fotoğraf oranını korur, not serbestçe büyür.
                            let boy = b.p.foto != nil ? en * b.p.boy / b.p.en : min(1000, max(80, b.p.boy - (f.y - b.fare.y)))
                            $0.en = en
                            $0.boy = boy
                            $0.y = b.p.y + b.p.boy - boy
                        }
                        durum.pencereAyarla?(id)
                    }
                    .onEnded { _ in bas = nil }
            )
    }

    @ViewBuilder private func menu(_ p: Parca) -> some View {
        if p.foto == nil {
            Button("Yaz") { durum.duzenlenen = id }
            Picker("Kâğıt", selection: bag(\.kagit)) { ForEach(Kagit.allCases, id: \.self) { Text($0.ad).tag($0) } }
            Picker("Yazı boyu", selection: bag(\.yaziBoyu)) {
                Text("Küçük").tag(13.0)
                Text("Orta").tag(17.0)
                Text("Büyük").tag(24.0)
                Text("Dev").tag(38.0)
            }
        } else {
            Toggle("Beyaz çerçeve", isOn: bag(\.cerceve))
        }
        Picker("Duruş", selection: bag(\.aci)) {
            Text("Düz").tag(0.0)
            Text("Hafif sola").tag(-2.5)
            Text("Hafif sağa").tag(2.5)
            Text("Çok sola").tag(-6.0)
            Text("Çok sağa").tag(6.0)
        }
        Toggle("Yerine kilitle", isOn: bag(\.kilitli))
        Divider()
        Button("Yeni not (⌃⌘N)") { durum.notEkle?() }
        Button("Fotoğraf as (⌃⌘P)") { durum.fotoEkle?() }
        Button("Raptiye ayarları") { durum.panelAc?() }
        Divider()
        Button("Duvardan kaldır", role: .destructive) { depo.sil(id) }
    }

    private func bag<T>(_ y: WritableKeyPath<Parca, T>) -> Binding<T> {
        Binding(get: { (depo.al(id) ?? Parca())[keyPath: y] }, set: { d in depo.degistir(id) { $0[keyPath: y] = d } })
    }
}

/// Uygulama açılınca gelen küçük pencere.
struct AnaPanel: View {
    @ObservedObject var depo: Depo
    @ObservedObject var durum: DuvarDurumu
    @State private var gizli = false
    @State private var hedef = false
    @State private var oto = Guncelleyici.acikMi
    @State private var giris = Giris.acik
    let gizle: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Button { durum.notEkle?() } label: { Label("Not as", systemImage: "note.text.badge.plus").frame(maxWidth: .infinity) }
                Button { durum.fotoEkle?() } label: { Label("Fotoğraf as", systemImage: "photo.badge.plus").frame(maxWidth: .infinity) }
            }
            .controlSize(.large)

            Text(hedef ? "Bırak, asayım" : "Fotoğrafları buraya da sürükleyebilirsin")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 80)
                .background(RoundedRectangle(cornerRadius: 12).fill(Color.purple.opacity(hedef ? 0.25 : 0.08)))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.purple.opacity(0.6), style: StrokeStyle(lineWidth: 1.5, dash: [6, 5])))
                .dropDestination(for: URL.self) { u, _ in
                    u.filter { $0.isFileURL }.compactMap { try? Data(contentsOf: $0) }.reduce(false) { depo.fotoEkle($1) || $0 }
                } isTargeted: { hedef = $0 }

            Toggle("Duvarı geçici olarak gizle", isOn: $gizli).onChange(of: gizli) { _, g in gizle(g) }
            Toggle("Mac açılınca başlat", isOn: $giris).onChange(of: giris) { _, g in Giris.acik = g }
            Toggle("Otomatik güncelle (sürüm \(Guncelleyici.surum))", isOn: $oto).onChange(of: oto) { _, y in Guncelleyici.acikMi = y }

            Text("Yeni not: ⌃⌘N, fotoğraf: ⌃⌘P. Asılı bir şeye sağ tıklayınca rengi, duruşu ve boyu değişir.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)

            HStack {
                Text("Duvarda \(depo.parcalar.count) parça var").foregroundStyle(.secondary)
                Spacer()
                Button("Raptiye'den çık") { NSApp.terminate(nil) }
            }
        }
        .padding(20)
        .frame(width: 360)
        .tint(.purple)
    }
}
