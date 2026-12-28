import SwiftUI

/// Essai : la lumière de l'encoche sur trois fonds, deux fois plus grande que nature,
/// pour la regarder sur les Mac de GitHub comme sur un écran Retina.
struct NeonBench: View {
    let meter: LevelMeter
    private let gray = RGB(r: 0.74, g: 0.76, b: 0.82), blue = RGB(r: 0.42, g: 0.49, b: 0.95)

    var body: some View {
        VStack(spacing: 0) {
            ForEach(0..<3, id: \.self) { ground in
                HStack(spacing: 0) {
                    cell(ground) { sample { Halo(meter: meter, tint: gray, shape: $0, shown: true) } }
                    cell(ground) { sample { Halo(meter: meter, tint: blue, shape: $0, shown: true) } }
                    cell(ground) { alert(.charge(BatteryState(percent: 64, charging: true, plugged: true)), "64 %") }
                }
            }
            HStack(spacing: 0) {
                cell(0) { alert(.charge(BatteryState(percent: 20, charging: false, plugged: false)), "20 %") }
                cell(1) { alert(.charge(BatteryState(percent: 10, charging: false, plugged: false)), "10 %") }
                cell(0) { alert(.sound(SoundOutput(name: "", link: .bluetooth, charge: AccessoryCharge(single: 85))), "85 %", tall: 58) }
            }
            ZStack(alignment: .top) {
                paper(0)
                let shape = NotchShape(top: 10, bottom: 24)
                ZStack {
                    Halo(meter: meter, tint: blue, shape: shape, shown: true)
                    shape.fill(Color.black)
                }
                .frame(width: 600, height: 208)
            }
        }
        .foregroundStyle(Color.white)
    }

    private func paper(_ ground: Int) -> some View {
        let pairs: [[Color]] = [[Color(red: 0.07, green: 0.10, blue: 0.17), Color(red: 0.19, green: 0.26, blue: 0.38)],
                                [Color(red: 0.27, green: 0.23, blue: 0.59), Color(red: 0.78, green: 0.40, blue: 0.47)],
                                [Color(red: 0.93, green: 0.93, blue: 0.95), Color(red: 0.86, green: 0.90, blue: 0.96)]]
        return LinearGradient(colors: pairs[ground], startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    private func cell<Content: View>(_ ground: Int, @ViewBuilder _ content: () -> Content) -> some View {
        ZStack(alignment: .top) {
            paper(ground)
            content().scaleEffect(2, anchor: .top)
        }
        .frame(width: 640, height: 190)
        .clipped()
    }

    private func alert(_ alert: Activity, _ text: String, tall: CGFloat = 32) -> some View {
        sample(text, tall: tall) { AlertOutline(alert: alert, shape: $0, shown: true) }
    }

    private func sample<Light: View>(_ text: String? = nil, tall: CGFloat = 32, _ light: (NotchShape) -> Light) -> some View {
        let shape = NotchShape(top: 12, bottom: tall > 40 ? 18 : 14)
        return ZStack(alignment: .top) {
            light(shape)
            shape.fill(Color.black)
            HStack {
                RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color(red: 0.77, green: 0.7, blue: 0.62)).frame(width: 22, height: 22)
                Spacer()
                if let text = text { Text(text).font(.system(size: 11, weight: .semibold)) }
            }
            .padding(.horizontal, ActivityStrip.inset)
            .frame(height: 32)
        }
        .frame(width: 289, height: tall)
    }
}
