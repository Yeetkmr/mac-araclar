import AppKit
import ServiceManagement
import SwiftUI

/// Ayar penceresi. Açıkken adacık da açık kalır, seçilen renk anında orada görünür.
struct Ayarlar: View {
    @ObservedObject var durum: Durum
    @ObservedObject var calan: Calan
    @ObservedObject var skor: Skor
    @ObservedObject var sayac: Sayac
    @ObservedObject var kelime: KelimeSor
    @Yerel private var oto = Guncelleyici.acikMi
    @Yerel private var sekme = 0
    @Yerel private var kelimeNotu = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Picker("", selection: $sekme) {
                Text("Özellikler").tag(0)
                Text("Renkler").tag(1)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            if sekme == 0 { ozellikler } else { renkler }
        }
        .padding(20)
        .frame(width: 350)
        .fixedSize()
    }

    @ViewBuilder private var renkler: some View {
        Group {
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
            Button("Siyah ve mora dön") {
                durum.sec(.zemin, .black)
                durum.cam = false
                durum.hepsiniBoya(Palet.mor)
            }
        }
    }

    @ViewBuilder private var calismaAyarlari: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle("Çalışma sayacı (⌃⌘A başlatır)", isOn: $durum.sayacAcik)
                .onChange(of: durum.sayacAcik) { _, a in if !a { sayac.dur() } }
            if durum.sayacAcik {
                Picker("Süre", selection: $sayac.calismaDk) {
                    Text("25 dk, 5 mola").tag(25)
                    Text("50 dk, 10 mola").tag(50)
                    Text("90 dk, 15 mola").tag(90)
                }
                HStack {
                    TextField("Geri sayım, örneğin sınav adı", text: $sayac.hedefAd)
                    DatePicker("", selection: $sayac.hedefTarih, displayedComponents: .date).labelsHidden()
                }
                Toggle("Süre bitince ses çal", isOn: $sayac.sesli)
            }
        }
    }

    @ViewBuilder private var kelimeAyarlari: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle("Pano'daki kelimeleri sor", isOn: $kelime.acik)
            if kelime.acik {
                HStack {
                    Picker("Sıklık", selection: $kelime.aralik) {
                        Text("15 dakikada bir").tag(15)
                        Text("30 dakikada bir").tag(30)
                        Text("Saatte bir").tag(60)
                    }
                    Button("Şimdi sor") { kelimeNotu = kelime.sor(hemen: true) ? "" : "Önce Pano'ya kelime ekle: seç, ⌃⌘K." }
                }
                if !kelimeNotu.isEmpty { Text(kelimeNotu).font(.caption).foregroundStyle(.secondary) }
            }
        }
    }

    @ViewBuilder private var ozellikler: some View {
        Group {
            calismaAyarlari
            Divider()
            kelimeAyarlari
            Divider()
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
            Toggle("Ses ve şarj göstergesi", isOn: $durum.sistemAcik)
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
                Spacer()
                Button("Adacık'tan çık") { NSApp.terminate(nil) }
            }
        }
    }

    private func secili(_ c: NSColor) -> Bool {
        durum.kaynak == .sabit && durum.secilen[.cizgi].onaltilik == c.onaltilik
    }

    private func bag(_ o: Oge) -> Binding<Color> {
        Binding(get: { Color(nsColor: durum.secilen[o]) }, set: { durum.sec(o, NSColor($0)) })
    }
}
