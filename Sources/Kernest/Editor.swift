import SwiftUI
import UniformTypeIdentifiers
import Virtualization
import VMCore

struct Editor: View {
    let workspace: Workspace
    let source: Source
    let existing: Session?
    @State private var original: Machine?
    @Environment(\.dismiss) private var dismiss
    @State private var draft: Machine
    @State private var media: URL?
    @State private var error: String?
    @State private var task: Task<Void, Never>?
    @State private var progress: Progress?
    @State private var cancelling = false
    @State private var findingImage = false
    @State private var sharing: Bool
    @State private var confirmGrowth = false

    init(workspace: Workspace, source: Source, existing: Session? = nil, showShares: Bool = false) {
        self.workspace = workspace
        self.source = source
        self.existing = existing
        _original = State(initialValue: existing?.machine)
        _sharing = State(initialValue: showShares)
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
    var running: Bool { existing?.active == true || existing?.remote != nil }
    var minimumDisk: Int { original?.disk ?? draft.guest.diskRange.lowerBound }
    var saveLabel: String {
        if creating { return isMac ? "Install macOS" : "Create & Start" }
        return running ? "Save for Next Boot" : "Save Changes"
    }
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
                if let original { Badge(machine: original) }
                else { Badge(source: source) }
                VStack(alignment: .leading, spacing: 3) {
                    Text(creating ? "Set up \(source.rawValue)" : "Machine settings").font(.title2.bold())
                    Text(original?.name ?? (isMac ? "Apple silicon · macOS" : "ARM64 · Linux"))
                        .foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                if running {
                    Label("Next boot", systemImage: "clock").font(.callout.weight(.medium))
                        .foregroundStyle(Color.sea).padding(.horizontal, 10).padding(.vertical, 6)
                        .background(Color.sea.opacity(0.1), in: Capsule())
                }
            }.padding(20)
            if task == nil {
                Picker("Settings", selection: $sharing) {
                    Text("General").tag(false)
                    Text("Shared Volumes (\(draft.sharedFolders.count))").tag(true)
                }
                .labelsHidden().pickerStyle(.segmented).padding(.horizontal, 20).padding(.bottom, 6)
                Form {
                    if sharing {
                        SharedFolders(machine: $draft)
                    } else {
                        generalSettings
                    }
                }.formStyle(.grouped).scrollContentBackground(.hidden).frame(height: 390)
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
                    Button(saveLabel) {
                        if !creating && draft.disk > minimumDisk { confirmGrowth = true }
                        else { submit() }
                    }
                    .keyboardShortcut(.defaultAction)
                    .disabled((creating && !downloading && media == nil) ||
                              draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }.padding(16)
        }
        .frame(width: 540)
        .background(Color.canvas).tint(.sea)
        .interactiveDismissDisabled(task != nil)
        .alert("Grow disk to \(draft.disk) GiB?", isPresented: $confirmGrowth) {
            Button("Cancel", role: .cancel) {}
            Button("Grow Disk") { submit() }
        } message: {
            Text("This cannot be undone. Expand the partition and file system in the guest to use the extra space.")
        }
        .alert("Couldn’t save machine", isPresented: .presenting($error)) {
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
            ResourceControl("CPU cores", icon: "cpu", value: $draft.cpus,
                            minimum: draft.minimumCPU, maximum: Machine.maxCPU)
            ResourceControl("Memory", icon: "memorychip", value: $draft.memory,
                            minimum: draft.minimumMemory, maximum: Machine.maxMemory, unit: "GiB")
            ResourceControl("Disk capacity", icon: "internaldrive", value: $draft.disk,
                            minimum: minimumDisk, maximum: draft.guest.diskRange.upperBound, unit: "GiB")
                .disabled(running)
            Toggle("Share Mac network (NAT)", isOn: $draft.network)
        } header: { Text("Hardware") } footer: {
            if running {
                Text("Changes apply after shutdown and start. Stop the machine to grow its disk.")
            } else if let freeSpace {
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
        if let existing, let original {
            do {
                try Library().update(draft, replacing: original)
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
                    let folder = Library().mediaFolder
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

private struct ResourceControl: View {
    let title: String
    let icon: String
    @Binding var value: Int
    let range: ClosedRange<Int>
    let unit: String

    init(_ title: String, icon: String, value: Binding<Int>, minimum: Int, maximum: Int, unit: String = "") {
        self.title = title
        self.icon = icon
        _value = value
        range = minimum...max(minimum, maximum)
        self.unit = unit
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon).foregroundStyle(Color.sea).frame(width: 20)
            Text(title).frame(width: 94, alignment: .leading)
            if range.lowerBound < range.upperBound {
                Slider(value: Binding(get: { Double(min(max(value, range.lowerBound), range.upperBound)) },
                                      set: { value = Int($0.rounded()) }),
                       in: Double(range.lowerBound)...Double(range.upperBound))
                    .tint(.sea).accessibilityLabel(title).frame(maxWidth: .infinity)
            }
            TextField(title, value: $value, format: .number.grouping(.never))
                .labelsHidden().monospacedDigit().multilineTextAlignment(.trailing)
                .textFieldStyle(.roundedBorder).frame(width: 55)
            Text(unit).font(.callout).foregroundStyle(.secondary).frame(width: 22)
            Stepper(title, value: $value, in: range).labelsHidden()
        }
    }
}
