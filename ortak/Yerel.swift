import SwiftUI

/// Yeni SDK'da `@State` bir makro ve eklentisi yalnızca tam Xcode ile geliyor.
/// Bu ad doğrudan eski sarmalayıcıya gider, komut satırı araçlarıyla da derlenir. `@State` yerine hep bunu kullan.
typealias Yerel<Deger> = SwiftUI.State<Deger>
