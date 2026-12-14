import SwiftUI
import VMCore
import Virtualization

enum Destination: Hashable {
    case new
    case machine(UUID)
}

@Observable @MainActor
final class Workspace {
    var sessions: [Session] = []
    var selection: Destination? = .new
    var editing: Session?
    var editShares = false
    var busy = false
    var error: String?
    var current: Session? { sessions.first { .machine($0.machine.id) == selection } }
    var active: Bool { busy || sessions.contains(where: { $0.active }) }

    init() {
        do {
            let items = try Library().load()
            sessions = items.machines.map { Session($0) }
            if !items.errors.isEmpty { error = items.errors.joined(separator: "\n") }
            if let first = sessions.first { selection = .machine(first.machine.id) }
        } catch { self.error = error.localizedDescription }
    }

    func refreshLibrary() {
        guard let items = try? Library().load() else { return }
        for machine in items.machines {
            if let session = sessions.first(where: { $0.machine.id == machine.id }) {
                if session.machine != machine { session.machine = machine }
            } else {
                sessions.append(Session(machine))
            }
        }
    }

    func add(_ machine: Machine) {
        let session = Session(machine)
        sessions.append(session)
        selection = .machine(machine.id)
        session.start()
    }

    func trash(_ session: Session) {
        guard !session.active else { return }
        do {
            try Library().trash(session.machine)
            sessions.removeAll { $0 === session }
            selection = sessions.first.map { .machine($0.machine.id) } ?? .new
        } catch { self.error = error.localizedDescription }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, ObservableObject {
    let workspace = Workspace()

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard workspace.active else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "Kernest is still in use"
        alert.informativeText = "Stop all virtual machines and finish or cancel any installation before quitting."
        alert.runModal()
        return .terminateCancel
    }
}

@main struct Kernest: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate

    var body: some Scene {
        Window("Kernest", id: "library") {
            MainView(workspace: delegate.workspace)
                .frame(minWidth: 890, minHeight: 570)
        }
        .defaultSize(width: 1110, height: 730)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Virtual Machine") { delegate.workspace.selection = .new }
                    .keyboardShortcut("n")
            }
            SidebarCommands()
        }
    }
}

struct MainView: View {
    @Bindable var workspace: Workspace
    @State private var visibility = NavigationSplitViewVisibility.all
    @State private var beforeFullScreen = NavigationSplitViewVisibility.all
    @State private var fullScreen = false
    @State private var query = ""
    private var visibleSessions: [Session] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if term.isEmpty { return workspace.sessions }
        return workspace.sessions.filter {
            $0.machine.name.localizedCaseInsensitiveContains(term) ||
            $0.machine.guest.rawValue.localizedCaseInsensitiveContains(term)
        }
    }
    private var immersive: Bool { fullScreen && workspace.current?.vm != nil }

    var body: some View {
        NavigationSplitView(columnVisibility: $visibility) {
            List(selection: $workspace.selection) {
                HStack {
                    Label("New Machine", systemImage: "plus.circle.fill").fontWeight(.medium)
                    Spacer()
                    Text("⌘N").font(.caption).foregroundStyle(.secondary)
                }.padding(.vertical, 5).tag(Destination.new)
                Section("Virtual Machines") {
                    if visibleSessions.isEmpty {
                        Text(workspace.sessions.isEmpty ? "No machines yet" : "No matches").font(.callout).foregroundStyle(.secondary)
                    }
                    ForEach(visibleSessions) { session in
                        SidebarRow(session: session).tag(Destination.machine(session.machine.id))
                            .contextMenu {
                                Button("Edit Settings…", systemImage: "slider.horizontal.3") {
                                    workspace.editing = session
                                }
                                Button("Show in Finder", systemImage: "folder") {
                                    NSWorkspace.shared.activateFileViewerSelecting([Library().directory(session.machine)])
                                }
                            }
                    }
                }
            }
            .listStyle(.sidebar)
            .searchable(text: $query, placement: .sidebar, prompt: "Find a machine")
            .navigationSplitViewColumnWidth(min: 208, ideal: 238, max: 310)
            .safeAreaInset(edge: .bottom) {
                HStack(spacing: 10) {
                    Image(systemName: "desktopcomputer").font(.title2).foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("This Mac").fontWeight(.medium)
                        Text("\(ProcessInfo.processInfo.processorCount) cores · \(ProcessInfo.processInfo.physicalMemory / gib) GiB RAM")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                }.padding(16).overlay(alignment: .top) { Divider() }
            }
        } detail: {
            if let session = workspace.current {
                MachineView(session: session, workspace: workspace, immersive: immersive).id(session.machine.id)
            } else {
                Welcome(workspace: workspace)
            }
        }
        .tint(.sea)
        .navigationTitle(workspace.current?.machine.name ?? "Kernest")
        .onChange(of: workspace.sessions.count) { old, new in
            if new > old, let selected = workspace.current, !visibleSessions.contains(where: { $0 === selected }) {
                query = ""
            }
        }
        .alert("Machine library", isPresented: .presenting($workspace.error)) {
            Button("OK") {}
        } message: { Text(workspace.error ?? "") }
        .sheet(item: $workspace.editing, onDismiss: { workspace.editShares = false }) { session in
            Editor(workspace: workspace, source: session.machine.source, existing: session, showShares: workspace.editShares)
        }
        .background(CloseGuard(active: workspace.active))
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didEnterFullScreenNotification)) { _ in
            fullScreen = true
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didExitFullScreenNotification)) { _ in
            fullScreen = false
        }
        .onChange(of: immersive) { _, enabled in
            if enabled {
                beforeFullScreen = visibility
                visibility = .detailOnly
            } else {
                visibility = beforeFullScreen
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            workspace.refreshLibrary()
        }
        .task {
            while !Task.isCancelled {
                if !workspace.busy { workspace.refreshLibrary() }
                for session in workspace.sessions { session.refresh() }
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }
}

extension Binding where Value == Bool {
    static func presenting(_ message: Binding<String?>) -> Self {
        Binding(get: { message.wrappedValue != nil }, set: { if !$0 { message.wrappedValue = nil } })
    }
}

private struct CloseGuard: NSViewRepresentable {
    var active: Bool
    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ view: NSView, context: Context) {
        DispatchQueue.main.async {
            view.window?.standardWindowButton(.closeButton)?.isEnabled = !active
        }
    }
}

struct SidebarRow: View {
    let session: Session
    var body: some View {
        HStack(spacing: 9) {
            Badge(machine: session.machine, size: 32)
            VStack(alignment: .leading, spacing: 3) {
                Text(session.machine.name).fontWeight(.medium).lineLimit(1)
                StatusLabel(session: session).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if session.remote?.headless == true {
                Image(systemName: "terminal").font(.callout).foregroundStyle(.secondary)
                    .help("Headless").accessibilityLabel("Headless")
            }
            if session.machine.project != nil {
                Image(systemName: "doc.text").font(.callout).foregroundStyle(.secondary).help("YAML project")
            }
        }.padding(.vertical, 6)
    }
}

extension Machine {
    var source: Source {
        if guest == .mac { return .mac }
        return iso?.lastPathComponent.hasPrefix("alpine-virt-") == true ? .alpine : .linux
    }
}

struct Welcome: View {
    let workspace: Workspace
    @State private var source: Source?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                ZStack(alignment: .leading) {
                    Landscape()
                    VStack(alignment: .leading, spacing: 16) {
                        Label("Kernest", systemImage: "square.3.layers.3d")
                            .font(.headline).foregroundStyle(Color(rgb: 0x98f2dc))
                        Text("New virtual machine")
                            .font(.system(size: 28, weight: .semibold))
                            .foregroundStyle(.white).frame(maxWidth: 300, alignment: .leading)
                    }.padding(28)
                }.frame(height: 158).clipShape(RoundedRectangle(cornerRadius: 19))
                HStack {
                    Text("Choose an image").font(.title3.bold())
                    Spacer()
                    Label("Apple silicon · ARM64", systemImage: "cpu").foregroundStyle(Color.detail).font(.callout)
                }
                VStack(spacing: 10) {
                    ForEach(Source.allCases) { item in
                        Button { source = item } label: { Choice(source: item) }.buttonStyle(.plain)
                    }
                }
            }.padding(30).frame(maxWidth: 950).frame(maxWidth: .infinity)
        }.background(Color.canvas)
        .sheet(item: $source) { item in
            Editor(workspace: workspace, source: item)
        }
    }
}

private struct Choice: View {
    let source: Source
    @State private var hover = false
    var body: some View {
        HStack(spacing: 14) {
            Badge(source: source, size: 46)
            VStack(alignment: .leading, spacing: 5) {
                Text(source.rawValue).font(.headline)
                Text(source.detail).font(.callout).foregroundStyle(Color.detail).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Text(source.action).font(.callout.weight(.medium)).foregroundStyle(Color.sea)
            Image(systemName: "chevron.right").font(.callout.bold()).foregroundStyle(.tertiary)
        }.padding(17).panel()
        .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(hover ? Color.sea : .clear))
        .contentShape(Rectangle()).onHover { hover = $0 }
    }
}
