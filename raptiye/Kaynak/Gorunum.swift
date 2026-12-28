import AppKit
import SwiftUI

@MainActor
final class DuvarDurumu: ObservableObject {
    /// O an yazılan not.
    @Published var duzenlenen: UUID?
    /// Farenin üstünde durduğu parça.
    @Published var ustunde: UUID?
    /// Kolları sağ tıktan açılan albüm kartı. Fare karttan çıkınca kapanır.
    @Published var ayarlanan: UUID?
    var notEkle: (() -> Void)?
    var fotoEkle: (() -> Void)?
    var planEkle: (() -> Void)?
    var albumSec: ((UUID?) -> Void)?
    var panelAc: (() -> Void)?
    var pencereAyarla: ((UUID) -> Void)?
    private var okuyucular: [UUID: AlbumOkuyucu] = [:]

    func okuyucu(_ id: UUID, _ depo: Depo) -> AlbumOkuyucu {
        if let o = okuyucular[id] { return o }
        let o = AlbumOkuyucu()
        o.gosterildi = { [weak depo] f in depo?.degistir(id) { $0.albumFoto = f } }
        okuyucular[id] = o
        return o
    }

    func okuyucuSil(_ id: UUID) { okuyucular[id] = nil }
}

@MainActor
struct ParcaGorunumu: View {
    let id: UUID
    @ObservedObject var depo: Depo
    @ObservedObject var durum: DuvarDurumu
    @Yerel private var bas: (fare: NSPoint, p: Parca)?
    @Yerel private var resim: NSImage?
    /// Döndürme başlarken farenin açısı ve parçanın duruşu.
    @Yerel private var donus: (fare: Double, aci: Double)?
    @Yerel private var yeni = ""
    @FocusState private var odak: Bool

    var body: some View {
        if let p = depo.al(id) {
            let yaziliyor = durum.duzenlenen == id
            ZStack(alignment: .top) {
                govde(p, yaziliyor)
                    .frame(width: p.en, height: p.boy)
                    .shadow(color: .black.opacity(0.45), radius: bas == nil ? 7 : 16, y: bas == nil ? 4 : 10)
                    .overlay(alignment: .bottomTrailing) { if kolVar(p) { boyutKolu(p) } }
                    .overlay(alignment: .topTrailing) { if kolVar(p) && !yaziliyor { dondurmeKolu(p) } }
                if p.album == nil { raptiye(p).offset(y: -9) }
            }
            .rotationEffect(.degrees(yaziliyor ? 0 : p.aci))
            .scaleEffect(bas == nil ? 1 : 1.02)
            .animation(.spring(response: 0.3, dampingFraction: 0.65), value: bas == nil)
            .animation(.spring(response: 0.3, dampingFraction: 0.75), value: yaziliyor)
            .frame(width: p.en + 2 * p.payX, height: p.boy + 2 * p.payY)
            .contextMenu { menu(p) }
            .onAppear { if let f = p.foto { resim = NSImage(contentsOf: Depo.klasor.appendingPathComponent(f)) } }
        }
    }

    @ViewBuilder private func govde(_ p: Parca, _ yaziliyor: Bool) -> some View {
        if p.album != nil {
            AlbumGorunumu(p: p, okuyucu: durum.okuyucu(id, depo))
                .gesture(tasi(p))
                .simultaneousGesture(TapGesture().onEnded {
                    if AlbumOkuyucu.izinVar { durum.okuyucu(id, depo).sonraki() } else { durum.albumSec?(id) }
                })
        } else if p.foto != nil {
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
        } else if p.plan != nil {
            planGovdesi(p, yaziliyor)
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
                    Text(p.metin.isEmpty ? "Double-click to write" : p.metin)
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

    private func planGovdesi(_ p: Parca, _ yaziliyor: Bool) -> some View {
        let yazi = Color(nsColor: p.kagit.yazi)
        let maddeler = p.plan ?? []
        return ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color(nsColor: p.kagit.zemin))
                .contentShape(Rectangle())
                .gesture(tasi(p))
                .simultaneousGesture(TapGesture(count: 2).onEnded { if !yaziliyor { durum.duzenlenen = id } })
            VStack(alignment: .leading, spacing: 7) {
                HStack(alignment: .firstTextBaseline) {
                    Text(Self.gunAdi()).fontWeight(.bold)
                    Spacer()
                    if !maddeler.isEmpty {
                        Text("\(maddeler.filter(\.bitti).count)/\(maddeler.count)").monospacedDigit().opacity(0.7)
                    }
                }
                .allowsHitTesting(false)
                ForEach(maddeler) { m in maddeSatiri(p, m, yaziliyor) }
                if yaziliyor {
                    TextField("New item, press ↩ to add", text: $yeni)
                        .textFieldStyle(.plain)
                        .focused($odak)
                        .onSubmit { yeniyiEkle(); odak = true }
                        .onAppear { odak = true }
                } else if maddeler.isEmpty {
                    Text("Double-click to add items").opacity(0.5).allowsHitTesting(false)
                }
            }
            .padding(EdgeInsets(top: 20, leading: 14, bottom: 10, trailing: 14))
        }
        .font(.system(size: p.yaziBoyu, weight: .medium, design: .rounded))
        .foregroundStyle(yazi)
        .tint(yazi)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .onChange(of: yaziliyor) { _, y in if !y { yeniyiEkle() } }
    }

    @ViewBuilder private func maddeSatiri(_ p: Parca, _ m: Madde, _ yaziliyor: Bool) -> some View {
        HStack(spacing: 8) {
            Button {
                withAnimation(.spring(response: 0.25, dampingFraction: 0.6)) { depo.maddeDegistir(id, m.id) { $0.bitti.toggle() } }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: m.bitti ? "checkmark.circle.fill" : "circle")
                    if !yaziliyor {
                        Text(m.metin).strikethrough(m.bitti).opacity(m.bitti ? 0.5 : 1).lineLimit(1)
                        Spacer(minLength: 0)
                        if m.herGun { Image(systemName: "repeat").font(.system(size: p.yaziBoyu * 0.65)).opacity(0.6) }
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(m.bitti ? "\(m.metin), done" : m.metin)
            if yaziliyor {
                TextField("", text: Binding(
                    get: { depo.al(id)?.plan?.first { $0.id == m.id }?.metin ?? "" },
                    set: { y in depo.maddeDegistir(id, m.id) { $0.metin = y } }))
                    .textFieldStyle(.plain)
                Button { depo.maddeDegistir(id, m.id) { $0.herGun.toggle() } } label: {
                    Image(systemName: "repeat").opacity(m.herGun ? 1 : 0.3)
                }
                .buttonStyle(.plain)
                .help("Repeat every day")
                Button { depo.maddeSil(id, m.id) } label: { Image(systemName: "xmark").opacity(0.6) }
                    .buttonStyle(.plain)
                    .help("Delete item")
            }
        }
        .frame(height: p.yaziBoyu + 6)
    }

    private func yeniyiEkle() {
        depo.maddeEkle(id, yeni)
        yeni = ""
    }

    private static func gunAdi() -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US")
        f.dateFormat = "EEEE, MMMM d"
        return f.string(from: Date())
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

    private func kolVar(_ p: Parca) -> Bool {
        if p.kilitli { return false }
        // Albüm kartı sade durur, kolları yalnızca istenince çıkar.
        if p.album != nil { return durum.ayarlanan == id }
        return durum.ustunde == id || donus != nil
    }

    private func kol(_ s: String) -> some View {
        Image(systemName: s)
            .font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
            .frame(width: 22, height: 22)
            .background(Circle().fill(Color(red: 0.66, green: 0.42, blue: 1.00)))
            .contentShape(Circle())
    }

    /// Tutup çevirince parça ortasından döner. Düz ve dik duruşlara yaklaşınca kendisi oturur.
    private func dondurmeKolu(_ p: Parca) -> some View {
        kol("arrow.triangle.2.circlepath")
            .offset(x: 6, y: -6)
            .help("Drag to rotate, double-click to straighten")
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { _ in
                        let f = NSEvent.mouseLocation
                        let ux = Double(f.x) - p.x - p.en / 2
                        let uy = Double(f.y) - p.y - p.boy / 2
                        let simdi: Double = atan2(uy, ux) * 180 / .pi
                        let b = donus ?? (simdi, p.aci)
                        if donus == nil { donus = b }
                        // Ekranda y yukarı büyür, bu yüzden saat yönü eksidir.
                        let ham: Double = b.aci - (simdi - b.fare)
                        var a = ham.remainder(dividingBy: 360)
                        let dik = (a / 90).rounded() * 90
                        if abs(a - dik) < 3 { a = dik }
                        depo.degistir(id) { $0.aci = a }
                        durum.pencereAyarla?(id)
                    }
                    .onEnded { _ in donus = nil }
            )
            .simultaneousGesture(TapGesture(count: 2).onEnded { dondur { _ in 0 } })
    }

    private func dondur(_ f: (Double) -> Double) {
        guard let p = depo.al(id) else { return }
        let a = f(p.aci).remainder(dividingBy: 360)
        withAnimation(.spring(response: 0.35, dampingFraction: 0.7)) { depo.degistir(id) { $0.aci = a } }
    }

    private func boyutKolu(_ p: Parca) -> some View {
        kol("arrow.up.left.and.arrow.down.right")
            .offset(x: 6, y: 6)
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { _ in
                        let f = NSEvent.mouseLocation
                        let b = bas ?? (f, p)
                        if bas == nil { bas = b }
                        // Farenin yolu parçanın kendi eksenlerine çevrilir, çapraz dururken de doğru büyür.
                        let r = (durum.duzenlenen == id ? 0 : b.p.aci) * .pi / 180
                        let dx = Double(f.x - b.fare.x), dy = Double(b.fare.y - f.y)
                        let ck = cos(r), sk = sin(r)
                        let en = min(1200, max(90, b.p.en + dx * ck + dy * sk))
                        // Fotoğraf oranını korur, not serbestçe büyür.
                        let serbest = min(1000, max(80, b.p.boy - dx * sk + dy * ck))
                        let boy = b.p.foto != nil ? en * b.p.boy / b.p.en : serbest
                        // Karşı köşe yerinde kalsın diye merkez yarı yarıya kayar.
                        let ke = (en - b.p.en) / 2, kb = (boy - b.p.boy) / 2
                        let mx = b.p.x + b.p.en / 2 + ke * ck - kb * sk
                        let my = b.p.y + b.p.boy / 2 - (ke * sk + kb * ck)
                        depo.degistir(id) {
                            $0.en = en
                            $0.boy = boy
                            $0.x = mx - en / 2
                            $0.y = my - boy / 2
                        }
                        durum.pencereAyarla?(id)
                    }
                    .onEnded { _ in bas = nil }
            )
    }

    @ViewBuilder private func menu(_ p: Parca) -> some View {
        if p.album != nil {
            Button("Next photo") { durum.okuyucu(id, depo).sonraki() }
            Button("Change album…") { durum.albumSec?(id) }
            Button("Resize or rotate") { durum.ayarlanan = id }.disabled(p.kilitli)
        } else if p.foto == nil {
            Button("Write") { durum.duzenlenen = id }
            Picker("Paper", selection: bag(\.kagit)) { ForEach(Kagit.allCases, id: \.self) { Text($0.ad).tag($0) } }
            Picker("Text size", selection: bag(\.yaziBoyu)) {
                Text("Small").tag(13.0)
                Text("Medium").tag(17.0)
                Text("Large").tag(24.0)
                Text("Huge").tag(38.0)
            }
        } else {
            Toggle("White frame", isOn: bag(\.cerceve))
        }
        Menu("Rotate") {
            Button("Straighten") { dondur { _ in 0 } }
            Button("A bit left") { dondur { $0 - 5 } }
            Button("A bit right") { dondur { $0 + 5 } }
            Button("Left 90°") { dondur { $0 - 90 } }
            Button("Right 90°") { dondur { $0 + 90 } }
        }
        Toggle("Lock in place", isOn: bag(\.kilitli))
        Divider()
        Button("New note (⌃⌘N)") { durum.notEkle?() }
        Button("Pin a photo (⌃⌘P)") { durum.fotoEkle?() }
        Button("Today's plan (⌃⌘L)") { durum.planEkle?() }
        Button("Pin an album…") { durum.albumSec?(nil) }
        Button("Raptiye Settings") { durum.panelAc?() }
        Divider()
        Button("Remove from wall", role: .destructive) { depo.sil(id) }
    }

    private func bag<T>(_ y: WritableKeyPath<Parca, T>) -> Binding<T> {
        Binding(get: { (depo.al(id) ?? Parca())[keyPath: y] }, set: { d in depo.degistir(id) { $0[keyPath: y] = d } })
    }
}

/// Uygulama açılınca gelen küçük pencere.
struct AnaPanel: View {
    @ObservedObject var depo: Depo
    @ObservedObject var durum: DuvarDurumu
    @Yerel private var gizli = false
    @Yerel private var hedef = false
    @Yerel private var oto = Guncelleyici.acikMi
    @Yerel private var giris = Giris.acik
    let gizle: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Button { durum.notEkle?() } label: { Label("Pin a note", systemImage: "note.text.badge.plus").frame(maxWidth: .infinity) }
                Button { durum.fotoEkle?() } label: { Label("Pin a photo", systemImage: "photo.badge.plus").frame(maxWidth: .infinity) }
            }
            .controlSize(.large)
            HStack(spacing: 10) {
                Button { durum.planEkle?() } label: { Label("Today's plan", systemImage: "checklist").frame(maxWidth: .infinity) }
                Button { durum.albumSec?(nil) } label: { Label("Pin an album", systemImage: "photo.stack").frame(maxWidth: .infinity) }
            }
            .controlSize(.large)

            Text(hedef ? "Drop to pin" : "You can also drag photos here")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 80)
                .background(RoundedRectangle(cornerRadius: 12).fill(Color.purple.opacity(hedef ? 0.25 : 0.08)))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.purple.opacity(0.6), style: StrokeStyle(lineWidth: 1.5, dash: [6, 5])))
                .dropDestination(for: URL.self) { u, _ in
                    u.filter { $0.isFileURL }.compactMap { try? Data(contentsOf: $0) }.reduce(false) { depo.fotoEkle($1) || $0 }
                } isTargeted: { hedef = $0 }

            Toggle("Hide the wall for now", isOn: $gizli).onChange(of: gizli) { _, g in gizle(g) }
            Toggle("Open at login", isOn: $giris).onChange(of: giris) { _, g in Giris.acik = g }
            Toggle("Update automatically (version \(Guncelleyici.surum))", isOn: $oto).onChange(of: oto) { _, y in Guncelleyici.acikMi = y }

            GuncelleDugmesi()

            Text("New note: ⌃⌘N, photo: ⌃⌘P, plan: ⌃⌘L. Hover over an item: the top right handle rotates it, the bottom right one resizes it. Right-click for more.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)

            HStack {
                Text("On the wall: \(depo.parcalar.count)").foregroundStyle(.secondary)
                Spacer()
                Button("Quit Raptiye") { NSApp.terminate(nil) }
            }
        }
        .padding(20)
        .frame(width: 360)
        .tint(.purple)
    }
}
