import SwiftUI
import UniformTypeIdentifiers
import Virtualization
import VMCore

struct Editor: View {
    let workspace: Workspace
    let source: Source
    let existing: Session?
    @Environment(\.dismiss) private var dismiss
    @State private var draft: Machine
    @State private var media: URL?
    @State private var error: String?
    @State private var task: Task<Void, Never>?
    @State private var progress: Progress?
    @State private var cancelling = false
    @State private var findingImage = false
    @State private var sharing = false

    init(workspace: Workspace, source: Source, existing: Session? = nil) {
        self.workspace = workspace
        self.source = source
        self.existing = existing
        var machine = Machine(source.guest, name: source.rawValue)
        if source == .alpine {
            machine.cpus = min(2, Machine.maxCPU)
            machine.memory = min(2, Machine.maxMemory)
            machine.disk = 12
        }
        _draft = State(initialValue: existing?.machine ?? machine)
        _media = State(initialValue: existing?.machine.iso)
    }

    var creating: Bool { existing == nil }
    var isMac: Bool { source == .mac }
    var downloading: Bool { creating && source == .alpine }
    var freeSpace: Int? {
        guard let value = try? Library().root.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity
        else { return nil }
        return value / Int(gib)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 13) {
                Badge(source: source)
                VStack(alignment: .leading, spacing: 3) {
                    Text(creating ? "Set up \(source.rawValue)" : "Machine settings").font(.title2.bold())
                    Text(isMac ? "Apple silicon · macOS" : "ARM64 · Linux").foregroundStyle(.secondary)
                }
            }.padding(20)
            Divider()
            if task == nil {
                Picker("Settings", selection: $sharing) {
                    Text("General").tag(false)
                    Text("Shared Volumes (\(draft.sharedFolders.count))").tag(true)
                }
                .labelsHidden().pickerStyle(.segmented).padding(.horizontal, 20).padding(.top, 12)
                Form {
                    if sharing {
                        SharedFolders(machine: $draft)
                    } else {
                        generalSettings
                    }
                }.formStyle(.grouped).frame(height: 400)
            } else {
                status.padding(26).frame(width: 500, height: 210)
            }
            Divider()
            HStack {
                Spacer()
                Button(cancelling ? "Cancelling…" : "Cancel") {
                    if let task {
                        cancelling = true
                        task.cancel()
                        progress?.cancel()
                    } else { dismiss() }
                }.disabled(cancelling).keyboardShortcut(.cancelAction)
                if task == nil {
                    Button(creating ? (isMac ? "Install macOS" : "Create & Start") : "Save") { submit() }
                        .keyboardShortcut(.defaultAction)
                        .disabled((creating && !downloading && media == nil) ||
                                  draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }.padding(16)
        }
        .frame(width: 500)
        .interactiveDismissDisabled(task != nil)
        .alert("Couldn’t complete setup", isPresented: .presenting($error)) {
            Button("OK") {}
        } message: { Text(error ?? "") }
    }

    @ViewBuilder private var generalSettings: some View {
        Section {
            TextField("Name", text: $draft.name)
            if downloading {
                Text("Downloads Alpine’s latest stable ARM64 virtual ISO and checks its SHA-256 digest. Log in as root with no password. Run setup-alpine to install to disk.")
                    .font(.callout).foregroundStyle(.secondary)
            } else if creating || !isMac {
                mediaPicker
            }
        }
        Section {
            Stepper("CPU cores", value: $draft.cpus, in: draft.minimumCPU...max(draft.minimumCPU, Machine.maxCPU))
                .overlay(alignment: .trailing) { Text("\(draft.cpus)").monospacedDigit().padding(.trailing, 30) }
            Stepper("Memory", value: $draft.memory, in: draft.minimumMemory...max(draft.minimumMemory, Machine.maxMemory))
                .overlay(alignment: .trailing) { Text("\(draft.memory) GiB").monospacedDigit().padding(.trailing, 30) }
            if creating {
                Stepper("Disk capacity", value: $draft.disk, in: draft.guest.diskRange, step: 4)
                    .overlay(alignment: .trailing) { Text("\(draft.disk) GiB").monospacedDigit().padding(.trailing, 30) }
            } else {
                LabeledContent("Disk capacity", value: "\(draft.disk) GiB")
            }
            Toggle("Share Mac network (NAT)", isOn: $draft.network)
        } header: { Text("Hardware") } footer: {
            if let freeSpace {
                Text("\(freeSpace) GiB free on this Mac. The disk grows as you use it." +
                     (draft.disk > freeSpace ? " The full capacity exceeds available space." : ""))
                    .foregroundStyle(draft.disk > freeSpace ? Color.orange : .secondary)
            }
        }
    }

    @ViewBuilder private var mediaPicker: some View {
        LabeledContent(isMac ? "Restore image" : "Linux ISO") {
            Text(media?.lastPathComponent ?? (creating ? "None selected" : "Ejected"))
                .lineLimit(1).truncationMode(.middle).help(media?.path ?? "")
            Button("Choose…") {
                let panel = NSOpenPanel()
                panel.allowedContentTypes = [UTType(filenameExtension: isMac ? "ipsw" : "iso") ?? .data]
                if panel.runModal() == .OK { media = panel.url }
            }
            if !creating && media != nil {
                Button("Eject") { media = nil }
            }
        }
        if isMac {
            Button(findingImage ? "Checking for updates…" : "Download compatible IPSW from Apple ↗") {
                findingImage = true
                VZMacOSRestoreImage.fetchLatestSupported { result in
                    DispatchQueue.main.async {
                        findingImage = false
                        do { NSWorkspace.shared.open(try result.get().url) }
                        catch { self.error = error.localizedDescription }
                    }
                }
            }
            .buttonStyle(.link).disabled(findingImage)
            Text("Choose the IPSW after the download finishes. Installation requires substantial free space.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var status: some View {
        VStack(spacing: 16) {
            if let progress {
                TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                    VStack(spacing: 12) {
                        Text("Installing macOS · \(progress.fractionCompleted.formatted(.percent))")
                        ProgressView(value: progress.fractionCompleted)
                    }
                }
                Text("Keep this Mac awake until installation finishes.").foregroundStyle(.secondary)
            } else {
                ProgressView()
                Text(downloading ? "Downloading and verifying Alpine Linux…" : "Preparing virtual hardware…")
            }
        }
    }

    private func submit() {
        draft.name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        draft.iso = isMac ? nil : media
        if let existing {
            do {
                guard !existing.active else { throw VMError("Stop this machine before editing it.") }
                _ = try Library().configuration(draft)
                try Library().save(draft)
                existing.machine = draft
                dismiss()
            } catch { self.error = error.localizedDescription }
            return
        }
        workspace.busy = true
        task = Task { @MainActor in
            defer {
                workspace.busy = false
                task = nil
                progress = nil
                cancelling = false
            }
            do {
                try draft.check()
                if downloading {
                    let folder = URL.applicationSupportDirectory.appending(path: "Kernest/Media")
                    draft.iso = try await alpineISO(in: folder)
                }
                try Task.checkCancellation()
                let machine = try await Library().create(draft, restore: isMac ? media : nil) { progress = $0 }
                dismiss()
                workspace.add(machine)
            } catch {
                if Task.isCancelled { dismiss() }
                else { self.error = error.localizedDescription }
            }
        }
    }
}
