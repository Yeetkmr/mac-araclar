import AppKit
import ServiceManagement
import SwiftUI

/// Ayar penceresi. Açıkken adacık da açık kalır, seçilen renk anında orada görünür.
struct Ayarlar: View {
    @ObservedObject var durum: Durum
    @ObservedObject var calan: Calan
    @ObservedObject var skor: Skor
    @Yerel private var oto = Guncelleyici.acikMi

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let h = calan.hata {
                Text(h).foregroundStyle(.red)
            } else if calan.parca == nil {
                Text("Renkleri canlı görmek için bir şarkı aç.").foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Hepsini birden").font(.headline)
                HStack(spacing: 8) {
                    ForEach(Palet.hazir) { h in
                        Button { durum.hepsiniBoya(h.renk) } label: {
                            Circle().fill(Color(nsColor: h.renk)).frame(width: 24, height: 24)
                                .overlay(Circle().strokeBorder(.primary.opacity(0.2)))
                                .overlay {
                                    if secili(h.renk) { Circle().strokeBorder(.primary, lineWidth: 2).padding(-4) }
                                }
                        }
                        .buttonStyle(.plain)
                        .help(h.ad)
                        .accessibilityLabel(h.ad)
                    }
                }
                Text("Arka plan dışındaki her şeyi bu rengin tonlarına çevirir.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                Text("Tek tek").font(.headline)
                ForEach(Oge.allCases, id: \.self) { o in
                    ColorPicker(selection: bag(o), supportsOpacity: false) {
                        Text(o.ad).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                Toggle("Arka plan buzlu cam olsun", isOn: $durum.cam)
            }

            Divider()

            Picker("Vurgu rengi", selection: $durum.kaynak) {
                ForEach(Kaynak.allCases, id: \.self) { Text($0.ad).tag($0) }
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Toggle("Canlı skor: Arsenal ve Fenerbahçe", isOn: $durum.skorAcik)
                    Spacer()
                    Button("Dene") { skor.dene() }
                }
                if durum.skorAcik, let s = skor.siradaki {
                    Text("Sıradaki: \(s)").font(.caption).foregroundStyle(.secondary)
                }
            }
            Toggle("Dosya rafı", isOn: $durum.rafAcik)
            Toggle("Mac açılınca başlat", isOn: Binding(
                get: { SMAppService.mainApp.status == .enabled },
                set: { ac in
                    if ac { try? SMAppService.mainApp.register() } else { try? SMAppService.mainApp.unregister() }
                    durum.objectWillChange.send()
                }))

            Toggle("Otomatik güncelle (sürüm \(Guncelleyici.surum))", isOn: $oto)
                .onChange(of: oto) { _, y in Guncelleyici.acikMi = y }

            HStack {
                Button("Siyah ve mora dön") {
                    durum.sec(.zemin, .black)
                    durum.cam = false
                    durum.hepsiniBoya(Palet.mor)
                }
                Spacer()
                Button("Adacık'tan çık") { NSApp.terminate(nil) }
            }
        }
        .padding(20)
        .frame(width: 330)
        .fixedSize()
    }

    private func secili(_ c: NSColor) -> Bool {
        durum.kaynak == .sabit && durum.secilen[.cizgi].onaltilik == c.onaltilik
    }

    private func bag(_ o: Oge) -> Binding<Color> {
        Binding(get: { Color(nsColor: durum.secilen[o]) }, set: { durum.sec(o, NSColor($0)) })
    }
}
