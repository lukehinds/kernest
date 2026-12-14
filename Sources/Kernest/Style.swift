import SwiftUI
import VMCore

extension Color {
    private static func adaptive(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            NSColor(Color(rgb: appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light))
        })
    }

    static let canvas = adaptive(0xf6f7f8, 0x181a1e)
    static let surface = adaptive(0xffffff, 0x22252a)
    static let detail = adaptive(0x58636e, 0xb1b9c3)
    static let sea = adaptive(0x007569, 0x59deca)
    static let onSea = adaptive(0xffffff, 0x0c3533)
}

extension View {
    func panel() -> some View {
        let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)
        return background(Color.surface, in: shape)
            .overlay(shape.strokeBorder(.primary.opacity(0.085)))
            .shadow(color: .black.opacity(0.035), radius: 2, y: 1)
    }
}

enum Distribution: String, CaseIterable {
    case ubuntu, debian, fedora, archlinux, alpinelinux, linux, mac

    init(_ machine: Machine) {
        if machine.guest == .mac { self = .mac; return }
        let candidates = [machine.iso?.lastPathComponent, machine.sourceImage.map { ($0 as NSString).lastPathComponent }, machine.name]
        for candidate in candidates.compactMap({ $0 }) {
            let words = candidate.lowercased().split(whereSeparator: { !$0.isLetter })
            for word in words {
                switch word {
                case "alpine", "alpinelinux": self = .alpinelinux
                case "arch", "archlinux": self = .archlinux
                case "ubuntu", "ubuntustudio", "kubuntu", "xubuntu", "lubuntu": self = .ubuntu
                case "debian": self = .debian
                case "fedora": self = .fedora
                default: continue
                }
                return
            }
        }
        self = .linux
    }

    var color: Color {
        switch self {
        case .alpinelinux: Color(rgb: 0x0d597f)
        case .ubuntu: Color(rgb: 0xe95420)
        case .debian: Color(rgb: 0xa81d33)
        case .archlinux: Color(rgb: 0x1789c5)
        case .fedora: Color(rgb: 0x3666ad)
        case .linux: Color(rgb: 0x354558)
        case .mac: Color(rgb: 0x675ac7)
        }
    }

    @MainActor static let icons: [Distribution: NSImage] = {
        var result = [Distribution: NSImage]()
        for item in allCases {
            guard let url = Bundle.main.url(forResource: item.rawValue, withExtension: "svg", subdirectory: "Distributions"),
                  let icon = NSImage(contentsOf: url) else { continue }
            result[item] = icon
        }
        return result
    }()
}

struct Badge: View {
    let distribution: Distribution
    let size: CGFloat

    init(machine: Machine, size: CGFloat = 42) {
        distribution = Distribution(machine)
        self.size = size
    }

    init(source: Source, size: CGFloat = 42) {
        distribution = source == .mac ? .mac : source == .alpine ? .alpinelinux : .linux
        self.size = size
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
        ZStack {
            shape.fill(distribution.color.gradient)
            shape.strokeBorder(.white.opacity(0.12))
            if let icon = Distribution.icons[distribution] {
                Image(nsImage: icon).renderingMode(.template).resizable().scaledToFit()
                    .frame(width: size * 0.66, height: size * 0.66)
            } else {
                Image(systemName: distribution == .mac ? "apple.logo" : "terminal.fill")
                    .font(.system(size: size * 0.52, weight: .medium))
            }
        }.frame(width: size, height: size).foregroundStyle(.white).accessibilityHidden(true)
    }
}

struct StatusLabel: View {
    let session: Session
    private var phase: String {
        if session.shutdownRequested { return "Shutting down" }
        return session.remote?.phase ?? session.phase.rawValue
    }
    private var color: Color {
        switch phase {
        case "Running": .green
        case "Stopped": .secondary
        case "Paused": .orange
        default: .sea
        }
    }

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 7, height: 7)
                .overlay(Circle().strokeBorder(.primary.opacity(0.1)))
            Text(phase).lineLimit(1)
        }.animation(.easeInOut(duration: 0.18), value: phase)
    }
}

struct CopyButton: View {
    let title: String
    let value: String
    @State private var copied = false

    var body: some View {
        Button {
            let board = NSPasteboard.general
            board.clearContents()
            copied = board.setString(value, forType: .string)
        } label: {
            Label(copied ? "Copied" : title, systemImage: copied ? "checkmark" : "doc.on.doc")
                .labelStyle(.iconOnly).frame(width: 18, height: 18)
        }.buttonStyle(.borderless).help(copied ? "Copied" : title)
        .task(id: copied) {
            guard copied else { return }
            try? await Task.sleep(for: .seconds(1.5))
            copied = false
        }
    }
}
