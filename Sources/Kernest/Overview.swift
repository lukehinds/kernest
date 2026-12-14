import SwiftUI
import VMCore

struct Overview: View {
    let machine: Machine
    let remote: RuntimeInfo?
    let edit: () -> Void
    let manage: () -> Void
    let start: () -> Void
    let shutdown: () -> Void
    let force: () -> Void
    let eject: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                header
                VStack(spacing: 13) {
                    HStack {
                        Text(remote == nil ? "Configuration" : "Next boot").font(.title3.bold())
                        Spacer()
                        Button("Edit Settings", systemImage: "slider.horizontal.3", action: edit)
                    }
                    HStack(spacing: 0) {
                        metric("Processor", "cpu", "\(machine.cpus) cores", .blue)
                        Divider()
                        metric("Memory", "memorychip", "\(machine.memory) GiB", .indigo)
                        Divider()
                        metric("Disk", "internaldrive", "\(machine.disk) GiB", .orange)
                        Divider()
                        metric("Network", "network", machine.network ? "NAT" : "Offline", .teal)
                    }.padding(.vertical, 17).panel()
                }
                VStack(alignment: .leading, spacing: 12) {
                    Text("Devices").font(.title3.bold())
                    VStack(spacing: 0) {
                        if machine.guest == .linux {
                            device("opticaldisc", title: "Installer", value: machine.iso?.lastPathComponent ?? "Ejected") {
                                if machine.iso != nil && remote == nil {
                                    Button("Eject", systemImage: "eject", action: eject)
                                } else if machine.iso == nil { Button("Choose…", action: edit) }
                            }
                            Divider().padding(.leading, 52)
                        }
                        device("folder", title: "Shared volumes", value: shareSummary) {
                            Button("Manage…", action: manage)
                        }
                        if !machine.sharedFolders.isEmpty {
                            MountHint(guest: machine.guest).font(.callout).foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 52).padding(.bottom, 16)
                        }
                        if let file = machine.project {
                            Divider().padding(.leading, 52)
                            device("doc.text", title: "Project", value: file.path) {
                                Button("Reveal") { NSWorkspace.shared.activateFileViewerSelecting([file]) }
                            }
                        }
                    }.panel()
                }
                HStack(spacing: 7) {
                    Image(systemName: "number")
                    Text(machine.id.uuidString).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                    Spacer()
                    Button("Show in Finder", systemImage: "folder") {
                        NSWorkspace.shared.activateFileViewerSelecting([Library().directory(machine)])
                    }.buttonStyle(.link)
                }.foregroundStyle(.secondary)
            }.padding(28).frame(maxWidth: 960)
        }
    }

    private var shareSummary: String {
        let names = machine.sharedFolders.map { $0.name + ($0.readOnly ? " (read only)" : "") }
        return names.isEmpty ? "None" : names.joined(separator: ", ")
    }

    private var header: some View {
        ZStack(alignment: .leading) {
            Landscape()
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 6) {
                    Circle().fill(remote == nil ? .white.opacity(0.6) : Color(rgb: 0x78f2c3)).frame(width: 7, height: 7)
                    Text(remote?.phase ?? "Stopped").fontWeight(.medium)
                    Text("·")
                    Text(remote?.headless == true ? "Headless" : "\(machine.guest.rawValue) ARM64")
                }.font(.callout).foregroundStyle(.white.opacity(0.9))
                Text(machine.name).font(.system(size: 32, weight: .bold, design: .rounded))
                    .lineLimit(1).minimumScaleFactor(0.7).foregroundStyle(.white).help(machine.name)
                if let remote {
                    HStack {
                        Button("Shut Down", systemImage: "power", action: shutdown).disabled(remote.phase != "Running")
                        Button("Force Stop…", action: force)
                    }.buttonStyle(.borderedProminent)
                } else {
                    Button(action: start) {
                        Label("Start Machine", systemImage: "play.fill")
                            .font(.body.weight(.semibold)).padding(.horizontal, 16).padding(.vertical, 10)
                            .foregroundStyle(Color(rgb: 0x112751))
                            .background(Color(rgb: 0x98f2dc), in: Capsule())
                    }.buttonStyle(.plain)
                }
            }.padding(26).frame(maxWidth: 370, alignment: .leading)
        }.frame(height: 185).clipShape(RoundedRectangle(cornerRadius: 19))
    }

    private func metric(_ title: String, _ icon: String, _ value: String, _ tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 5) {
                Image(systemName: icon).foregroundStyle(tint)
                Text(title).foregroundStyle(.secondary)
            }.font(.callout.weight(.medium))
            Text(value).font(.system(size: 20, weight: .semibold, design: .rounded)).monospacedDigit()
        }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 17)
    }

    private func device<Control: View>(_ symbol: String, title: String, value: String,
                                       @ViewBuilder control: () -> Control) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.title3).foregroundStyle(.secondary).frame(width: 24)
            Text(title).fontWeight(.medium)
            Spacer()
            Text(value).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).help(value)
            control()
        }.padding(.horizontal, 16).padding(.vertical, 14)
    }
}

extension View {
    func panel() -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return background(Color(nsColor: .controlBackgroundColor), in: shape)
            .overlay(shape.strokeBorder(.primary.opacity(0.09)))
            .shadow(color: .black.opacity(0.03), radius: 5, y: 2)
    }
}
