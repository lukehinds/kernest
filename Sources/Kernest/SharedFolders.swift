import SwiftUI
import VMCore

struct SharedFolders: View {
    @Binding var machine: Machine

    var body: some View {
        Section {
            ForEach($machine.sharedFolders) { $folder in
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Image(systemName: "folder.fill").foregroundStyle(Color.sea)
                        TextField("Guest name", text: $folder.name).labelsHidden()
                        Toggle("Read only", isOn: $folder.readOnly).toggleStyle(.checkbox)
                        Button("Remove", systemImage: "minus.circle") {
                            let id = folder.id
                            machine.sharedFolders.removeAll { $0.id == id }
                        }
                        .buttonStyle(.borderless).labelStyle(.iconOnly).help("Remove share")
                    }
                    Text(folder.url.path).font(.caption).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle).help(folder.url.path)
                }
            }
            Button("Add Host Folder…", systemImage: "folder.badge.plus") {
                let panel = NSOpenPanel()
                panel.canChooseDirectories = true
                panel.canChooseFiles = false
                panel.allowsMultipleSelection = true
                panel.prompt = "Share"
                guard panel.runModal() == .OK else { return }
                for url in panel.urls {
                    let folder = SharedFolder(url: url)
                    if !machine.sharedFolders.contains(where: { $0.url == folder.url }) {
                        machine.sharedFolders.append(folder)
                    }
                }
            }
        } header: { Text("Shared volumes") } footer: {
            VStack(alignment: .leading, spacing: 5) {
                Text("Turn off Read only to let the guest change or delete files on this Mac.")
                if !machine.sharedFolders.isEmpty { MountHint(guest: machine.guest) }
            }
        }
    }
}

struct MountHint: View {
    let guest: Guest
    var body: some View {
        if guest == .mac {
            Text("macOS 13 and later mount shared folders automatically in Finder.")
        } else {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Run as root in the Linux guest").font(.caption).foregroundStyle(Color.detail)
                    Text(Machine.linuxMount).font(.system(.callout, design: .monospaced))
                        .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                CopyButton(title: "Copy mount command", value: Machine.linuxMount)
            }
        }
    }
}
