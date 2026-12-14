import SwiftUI
import VMCore

struct Overview: View {
    let session: Session
    let edit: () -> Void
    let manage: () -> Void
    let console: () -> Void
    let shutdown: () -> Void
    let force: () -> Void
    let eject: () -> Void

    private var machine: Machine { session.machine }
    private var host: ProcessInfo { .processInfo }
    private var active: Bool { session.active || session.remote != nil }
    private var pending: Bool { session.bootSettings.map { $0 != machine } ?? false }
    @State private var allocated: Int?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                header
                VStack(spacing: 12) {
                    HStack {
                        Text(pending || session.remote != nil ? "Next boot" : "Hardware").font(.headline)
                        Spacer()
                        Button("Edit Settings", systemImage: "slider.horizontal.3", action: edit)
                            .buttonStyle(.borderless)
                    }
                    HStack(spacing: 12) {
                        metric("CPU", "cpu", machine.cpus, machine.cpus == 1 ? "core" : "cores",
                               "\(host.processorCount) cores on this Mac", Double(machine.cpus) / Double(host.processorCount))
                        metric("Memory", "memorychip", machine.memory, "GiB",
                               "\(host.physicalMemory / gib) GiB on this Mac", Double(machine.memory) / Double(host.physicalMemory / gib))
                        metric("Storage", "internaldrive", machine.disk, "GiB",
                               allocated.map { ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .binary) + " on disk" } ?? "Virtual capacity",
                               allocated.map { Double($0) / (Double(machine.disk) * Double(gib)) })
                    }
                }
                VStack(alignment: .leading, spacing: 12) {
                    Text("Connections & devices").font(.headline)
                    VStack(spacing: 0) {
                        device("network", title: "Network", value: machine.network ? "Shared (NAT)" : "Offline") {
                            if machine.network {
                                Text(machine.address).font(.system(.callout, design: .monospaced))
                                    .foregroundStyle(Color.detail).textSelection(.enabled)
                                CopyButton(title: "Copy MAC address", value: machine.address)
                            }
                        }
                        if machine.guest == .linux {
                            separator
                            device("opticaldisc", title: "Installer", value: machine.iso?.lastPathComponent ?? "Ejected") {
                                if machine.iso != nil && !active {
                                    Button("Eject", systemImage: "eject", action: eject)
                                } else if machine.iso == nil { Button("Choose…", action: edit) }
                            }
                        }
                        separator
                        device("folder", title: "Shared volumes", value: shareSummary) {
                            Button("Manage…", action: manage)
                        }
                        if !machine.sharedFolders.isEmpty {
                            MountHint(guest: machine.guest)
                                .padding(.horizontal, 14).padding(.vertical, 11)
                                .background(.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
                                .padding(.horizontal, 16).padding(.bottom, 16)
                        }
                        if let file = machine.project {
                            separator
                            device("doc.text", title: "YAML project", value: file.path) {
                                Button("Reveal") { NSWorkspace.shared.activateFileViewerSelecting([file]) }
                            }
                        }
                    }.panel()
                }
                HStack(spacing: 7) {
                    Text(machine.id.uuidString).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                    CopyButton(title: "Copy machine UUID", value: machine.id.uuidString)
                    Spacer()
                    Button("Show in Finder", systemImage: "folder") {
                        NSWorkspace.shared.activateFileViewerSelecting([Library().directory(machine)])
                    }.buttonStyle(.borderless)
                }.foregroundStyle(Color.detail)
            }.padding(30).frame(maxWidth: 950).frame(maxWidth: .infinity)
        }
        .background(Color.canvas)
        .task(id: active) {
            repeat {
                let disk = Library().directory(machine).appending(path: "Disk.img")
                allocated = try? disk.resourceValues(forKeys: [.fileAllocatedSizeKey]).fileAllocatedSize
                guard active else { break }
                try? await Task.sleep(for: .seconds(5))
            } while !Task.isCancelled
        }
    }

    private var separator: some View { Divider().padding(.leading, 52) }

    private var shareSummary: String {
        let names = machine.sharedFolders.map { $0.name + ($0.readOnly ? " (read only)" : "") }
        return names.isEmpty ? "None" : names.joined(separator: ", ")
    }

    private var header: some View {
        HStack(spacing: 16) {
            Badge(machine: machine, size: 54)
            VStack(alignment: .leading, spacing: 6) {
                Text(machine.name).font(.system(size: 25, weight: .semibold))
                    .lineLimit(1).truncationMode(.middle).help(machine.name)
                HStack(spacing: 8) {
                    StatusLabel(session: session).fixedSize()
                    Text("·")
                    if session.remote?.headless == true {
                        ViewThatFits(in: .horizontal) {
                            Text("Headless · \(machine.guest.rawValue) ARM64").fixedSize()
                            Text("Headless")
                        }
                    } else {
                        Text("\(machine.guest.rawValue) ARM64")
                    }
                }.font(.callout).foregroundStyle(Color.detail).lineLimit(1)
            }
            Spacer(minLength: 0)
            if let remote = session.remote {
                Button("Shut Down", systemImage: "power", action: shutdown).disabled(remote.phase != "Running")
                Menu {
                    Button("Force Stop…", role: .destructive, action: force)
                } label: { Label("Power options", systemImage: "ellipsis") }
                .labelStyle(.iconOnly).fixedSize()
            } else {
                Button {
                    if session.active { console() } else { session.start() }
                } label: {
                    Label(session.active ? "Console" : "Start", systemImage: session.active ? "terminal" : "play.fill")
                        .font(.body.weight(.semibold)).padding(.horizontal, 18).frame(height: 34)
                        .foregroundStyle(Color.onSea).background(Color.sea, in: RoundedRectangle(cornerRadius: 9))
                }.buttonStyle(.plain)
            }
        }
    }

    private func metric(_ title: String, _ icon: String, _ value: Int, _ unit: String,
                        _ detail: String, _ fraction: Double?) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: icon).font(.callout.weight(.medium)).foregroundStyle(Color.detail)
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(value.formatted()).font(.system(size: 24, weight: .semibold)).monospacedDigit()
                Text(unit).foregroundStyle(Color.detail)
            }
            GeometryReader { geometry in
                Capsule().fill(.primary.opacity(0.085))
                if let fraction {
                    Capsule().fill(Color.sea).frame(width: geometry.size.width * min(1, max(0, fraction)))
                }
            }.frame(height: 4).accessibilityHidden(true)
            Text(detail).font(.callout).foregroundStyle(Color.detail).lineLimit(1).minimumScaleFactor(0.85)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(16).panel()
    }

    private func device<Control: View>(_ symbol: String, title: String, value: String,
                                       @ViewBuilder control: () -> Control) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.title3).foregroundStyle(Color.detail).frame(width: 24)
            Text(title).fontWeight(.medium).frame(width: 116, alignment: .leading)
            Text(value).foregroundStyle(Color.detail).lineLimit(1).truncationMode(.middle).help(value)
            Spacer(minLength: 0)
            control()
        }.padding(.horizontal, 16).frame(minHeight: 50)
    }
}
