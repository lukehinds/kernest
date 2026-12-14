import SwiftUI
import VMCore

extension Color {
    init(rgb: UInt32) {
        self.init(red: Double(rgb >> 16) / 255,
                  green: Double((rgb >> 8) & 255) / 255,
                  blue: Double(rgb & 255) / 255)
    }
}

/// Vector illustration drawn in a 900 × 300 coordinate system.
struct Landscape: View {
    var body: some View {
        Canvas { ctx, size in
            ctx.scaleBy(x: size.width / 900, y: size.height / 300)
            func polygon(_ points: [(CGFloat, CGFloat)], _ color: UInt32) {
                var p = Path()
                p.addLines(points.map { CGPoint(x: $0.0, y: $0.1) })
                p.closeSubpath()
                ctx.fill(p, with: .color(Color(rgb: color)))
            }
            func dot(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ color: Color) {
                ctx.fill(Path(ellipseIn: CGRect(x: x-r, y: y-r, width: r*2, height: r*2)), with: .color(color))
            }
            let sky = Path(CGRect(x: 0, y: 0, width: 900, height: 300))
            ctx.fill(sky, with: .linearGradient(
                Gradient(colors: [0x344793, 0x459ccd, 0x81d8dc, 0xffdfb7].map(Color.init(rgb:))),
                startPoint: CGPoint(x: 620, y: -25), endPoint: CGPoint(x: 640, y: 198)))
            for n in 1...69 {
                dot(CGFloat(n * 193 % 900), CGFloat(n * n * 71 % 91), n % 3 == 0 ? 1.2 : 0.7, .white.opacity(0.7))
            }
            for (r, opacity) in [(90.0, 0.08), (67.0, 0.15), (48.0, 1.0)] {
                dot(701, 113, r, Color(rgb: 0xffefbf).opacity(opacity))
            }
            polygon([(309,203),(476,110),(526,146),(640,84),(709,150),(786,102),(900,132),(900,221)],0x6aa2c4)
            polygon([(561,150),(640,84),(612,130),(627,126),(602,156)],0xa9d8e1)
            polygon([(278,211),(470,130),(483,132),(552,68),(575,95),(588,99),(646,158),(663,157),(753,204)],0x3972ab)
            polygon([(552,68),(535,112),(545,104),(523,142),(534,138),(484,195),(411,194)],0x29528f)
            polygon([(502,114),(552,68),(575,95),(588,99),(613,125),(582,110),(584,122),(559,101),(549,113),(546,93),(526,117),(529,106)],0xd9f9fc)
            polygon([(604,209),(682,166),(708,159),(781,91),(800,108),(829,89),(900,137),(900,222)],0x31619a)
            polygon([(690,179),(781,91),(761,143),(770,133),(736,183)],0x234780)
            polygon([(747,123),(781,91),(800,108),(790,108),(781,104),(765,126),(766,117)],0xbce9f3)
            polygon([(331,215),(473,146),(579,182),(604,173),(670,201),(900,190),(900,226)],0x226191)
            let lake = Path(CGRect(x: 0, y: 205, width: 900, height: 95))
            ctx.fill(lake, with: .linearGradient(Gradient(colors: [Color(rgb: 0x87e4df), Color(rgb: 0x2877ad)]),
                       startPoint: CGPoint(x: 0, y: 205), endPoint: CGPoint(x: 0, y: 300)))
            for n in 0..<46 {
                let x = CGFloat(435 + n * 131 % 465)
                let y = CGFloat(208 + n * 47 % 90)
                let w = CGFloat(n * 71 % 45 + 6)
                polygon([(x,y),(x+w,y),(x+w/2,y+1.5)],0xb5f0e6)
            }
            for n in 0..<13 {
                let y = CGFloat(207 + n * 4)
                let x = CGFloat(695 + n * 37 % 19)
                let w = CGFloat(22 - n)
                polygon([(x-w,y),(x+w,y),(x+w/2,y+2),(x-w/2,y+2)],0xffedb5)
            }
            func forest(_ start: Int, _ end: Int, _ y: CGFloat, _ slope: CGFloat, _ color: UInt32) {
                for n in stride(from: start, to: end, by: 5) {
                    let x = CGFloat(n)
                    let base = y + slope * CGFloat(n - start)
                    let h = CGFloat(11 + n * 31 % 34)
                    polygon([(x-9,base+3),(x-4,base-h*0.4),(x-7,base-h*0.35),(x,base-h),
                             (x+7,base-h*0.35),(x+4,base-h*0.4),(x+9,base+3)],color)
                }
            }
            polygon([(739,218),(900,155),(900,222)],0x155077)
            forest(769,901,207,-0.39,0x155077)
            polygon([(0,113),(422,179),(606,230),(0,263)],0x164473)
            forest(377,565,168,0.28,0x164473)
            polygon([(695,300),(900,220),(900,300)],0x102654)
            forest(761,904,278,-0.39,0x102654)
            polygon([(0,163),(408,224),(622,300),(0,300)],0x112653)
            forest(336,579,199,0.36,0x112653)
            ctx.fill(sky, with: .linearGradient(Gradient(colors: [
                Color(rgb: 0x101f4c).opacity(0.96), Color(rgb: 0x16275d).opacity(0.82), .clear
            ]), startPoint: CGPoint(x: 0, y: 155), endPoint: CGPoint(x: 565, y: 155)))
        }
        .accessibilityHidden(true)
    }
}

enum Source: String, CaseIterable, Identifiable {
    case alpine = "Alpine Linux", linux = "Linux", mac = "macOS"
    var id: Self { self }
    var guest: Guest { self == .mac ? .mac : .linux }
    var detail: String {
        switch self {
        case .alpine: "Download a lightweight Linux VM with a text console."
        case .linux: "Install from an ARM64 Linux ISO on your Mac."
        case .mac: "Install from a compatible macOS restore image."
        }
    }
    var action: String {
        switch self {
        case .alpine: "Quick start"
        case .linux: "Choose ISO"
        case .mac: "Choose IPSW"
        }
    }
    var symbol: String {
        switch self {
        case .alpine: "mountain.2.fill"
        case .linux: "terminal.fill"
        case .mac: "apple.logo"
        }
    }
    var colors: [Color] {
        switch self {
        case .alpine: [Color(rgb: 0x35c2cb), Color(rgb: 0x0664b2)]
        case .linux: [Color(rgb: 0xffb04e), Color(rgb: 0xe95729)]
        case .mac: [Color(rgb: 0x9992ff), Color(rgb: 0x5142c2)]
        }
    }
}

struct Badge: View {
    let source: Source
    var size: CGFloat = 42
    var body: some View {
        Image(systemName: source.symbol)
            .font(.system(size: size * 0.52, weight: .medium))
            .foregroundStyle(.white).frame(width: size, height: size)
            .background(LinearGradient(colors: source.colors, startPoint: .topLeading, endPoint: .bottomTrailing),
                        in: RoundedRectangle(cornerRadius: size * 0.25))
    }
}
