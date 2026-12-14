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
        for machine in items.machines where !sessions.contains(where: { $0.machine.id == machine.id }) {
            sessions.append(Session(machine))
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
    private var immersive: Bool { fullScreen && workspace.current?.vm != nil }

    var body: some View {
        NavigationSplitView(columnVisibility: $visibility) {
            List(selection: $workspace.selection) {
                Label("New Machine", systemImage: "plus.circle.fill").tag(Destination.new)
                Section("Virtual Machines") {
                    if workspace.sessions.isEmpty {
                        Text("No machines yet").font(.callout).foregroundStyle(.secondary)
                    }
                    ForEach(workspace.sessions) { session in
                        SidebarRow(session: session).tag(Destination.machine(session.machine.id))
                    }
                }
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 194, ideal: 226, max: 300)
            .safeAreaInset(edge: .bottom) {
                HStack(spacing: 10) {
                    Image(systemName: "desktopcomputer").font(.title2)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("This Mac").fontWeight(.medium)
                        Text("\(ProcessInfo.processInfo.processorCount) cores · \(ProcessInfo.processInfo.physicalMemory / gib) GiB RAM")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                }.padding(18)
            }
        } detail: {
            if let session = workspace.current {
                MachineView(session: session, workspace: workspace, immersive: immersive).id(session.machine.id)
            } else {
                Welcome(workspace: workspace)
            }
        }
        .navigationTitle(workspace.current?.machine.name ?? "Kernest")
        .alert("Machine library", isPresented: .presenting($workspace.error)) {
            Button("OK") {}
        } message: { Text(workspace.error ?? "") }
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
            Badge(source: session.machine.source, size: 29)
            VStack(alignment: .leading, spacing: 3) {
                Text(session.machine.name).lineLimit(1)
                HStack(spacing: 5) {
                    Circle().fill(session.phase == .paused ? Color.orange : (session.active || session.remote != nil) ? .green : .secondary)
                        .frame(width: 6, height: 6)
                    Text(session.remote.map { $0.headless ? "Headless" : $0.phase } ?? session.phase.rawValue).font(.caption)
                }.opacity(0.8)
            }
        }.padding(.vertical, 4)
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
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .leading) {
                Landscape()
                VStack(alignment: .leading, spacing: 14) {
                    Image(systemName: "square.3.layers.3d")
                        .font(.system(size: 33, weight: .semibold)).foregroundStyle(Color(rgb: 0x8cf6e4))
                    Text("Create a virtual\nmachine").font(.system(size: 34, weight: .bold, design: .rounded))
                }.foregroundStyle(.white).padding(.leading, 34)
            }
            .frame(height: 228)
            .clipShape(RoundedRectangle(cornerRadius: 19))
            Text("Choose an operating system").font(.title3.bold()).padding(.top, 28).padding(.bottom, 14)
            HStack(spacing: 14) {
                ForEach(Source.allCases) { item in
                    Button { source = item } label: { Choice(source: item) }
                        .buttonStyle(.plain)
                }
            }
            HStack(spacing: 6) {
                Image(systemName: "cpu")
                Text("Apple Virtualization · ARM64 guests")
            }.font(.callout).foregroundStyle(.secondary).padding(.top, 18)
        }
        .padding(.horizontal, 28).padding(.vertical, 18)
        .frame(maxWidth: 970)
        .sheet(item: $source) { item in
            Editor(workspace: workspace, source: item)
        }
    }
}

private struct Choice: View {
    let source: Source
    @State private var hover = false
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Badge(source: source)
            Text(source.rawValue).font(.title3.weight(.semibold))
            Text(source.detail).foregroundStyle(.secondary).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 2)
            HStack {
                Text(source.action)
                Spacer()
                Image(systemName: "arrow.right")
            }.font(.callout.weight(.semibold)).foregroundStyle(Color.accentColor)
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).frame(height: 200)
        .background(.background, in: RoundedRectangle(cornerRadius: 15))
        .overlay(RoundedRectangle(cornerRadius: 15).stroke(hover ? Color.accentColor : Color.secondary.opacity(0.22)))
        .contentShape(Rectangle())
        .onHover { hover = $0 }
    }
}
