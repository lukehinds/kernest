import SwiftUI
import VMCore

struct MachineView: View {
    @Bindable var session: Session
    let workspace: Workspace
    let immersive: Bool
    @State private var showConsole = true
    @State private var showExit = true
    @State private var trash = false
    @State private var force = false

    var machine: Machine { session.machine }
    private var live: Machine { session.bootSettings ?? machine }

    var body: some View {
        Group {
            if let vm = session.vm, showConsole || immersive {
                VStack(spacing: 0) {
                    ZStack {
                        Color.black
                        Console(vm: vm)
                        if session.phase == .paused {
                            Color.black.opacity(0.55)
                            Button("Resume", systemImage: "play.fill", action: session.togglePause)
                                .buttonStyle(.borderedProminent).controlSize(.large)
                        }
                    }
                    .overlay(alignment: .topTrailing) {
                        if immersive {
                            Button("Exit Full Screen", systemImage: "arrow.down.right.and.arrow.up.left") {
                                NSApp.keyWindow?.toggleFullScreen(nil)
                            }
                            .labelStyle(.iconOnly).controlSize(.large).help("Exit Full Screen")
                            .padding(10).opacity(showExit ? 1 : 0.01)
                            .onHover { showExit = $0 }
                            .task {
                                showExit = true
                                try? await Task.sleep(for: .seconds(3))
                                showExit = false
                            }
                        }
                    }
                    if !immersive {
                        HStack {
                            StatusLabel(session: session)
                            Spacer()
                            if live != machine {
                                Label("Changes saved for next boot", systemImage: "clock")
                            } else if live.source == .alpine {
                                Text("Live ISO · Log in as root · Run setup-alpine to install")
                            } else {
                                Label("\(live.cpus) cores", systemImage: "cpu")
                                Label("\(live.memory) GiB", systemImage: "memorychip")
                            }
                            Divider().frame(height: 14)
                            Button("Settings", systemImage: "slider.horizontal.3") { workspace.editing = session }
                                .buttonStyle(.borderless)
                        }.font(.callout).padding(.horizontal, 16).padding(.vertical, 10).background(Color.surface)
                    }
                }
            } else { overview }
        }
        .onChange(of: session.active) { _, _ in showConsole = true }
        .toolbar(immersive ? .hidden : .automatic, for: .windowToolbar)
        .toolbar {
            if session.active {
                Picker("View", selection: $showConsole) {
                    Text("Overview").tag(false)
                    Text("Console").tag(true)
                }.pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            Button("Edit Settings", systemImage: "slider.horizontal.3") { workspace.editing = session }
                .help("Edit Settings").keyboardShortcut("e", modifiers: .command)
            if session.active {
                Button("Full Screen", systemImage: "arrow.up.left.and.arrow.down.right") {
                    NSApp.keyWindow?.toggleFullScreen(nil)
                }.help("Full Screen")
                Button(session.phase == .paused ? "Resume" : "Pause",
                       systemImage: session.phase == .paused ? "play.fill" : "pause.fill",
                       action: session.togglePause)
                    .disabled(session.shutdownRequested || ![.running, .paused].contains(session.phase))
                Menu {
                    Button("Shut Down", systemImage: "power", action: session.shutdown)
                        .disabled(session.phase != .running || session.shutdownRequested)
                    Button("Force Stop…", systemImage: "stop.fill", role: .destructive) { force = true }
                } label: { Label("Power", systemImage: "power") }
                .disabled(![.running, .paused].contains(session.phase))
            } else if session.remote == nil {
                Menu {
                    Button("Show in Finder", systemImage: "folder") {
                        NSWorkspace.shared.activateFileViewerSelecting([Library().directory(machine)])
                    }
                    Divider()
                    Button("Move to Trash…", systemImage: "trash", role: .destructive) { trash = true }
                } label: { Label("More", systemImage: "ellipsis.circle") }
            }
        }
        .alert("Force stop \(machine.name)?", isPresented: $force) {
            Button("Cancel", role: .cancel) {}
            Button("Force Stop", role: .destructive) {
                if session.remote != nil { requestRemoteStop(force: true) }
                else { session.forceStop() }
            }
        } message: { Text("Unsaved work will be lost and the guest disk could be damaged.") }
        .alert("Move \(machine.name) to the Trash?", isPresented: $trash) {
            Button("Cancel", role: .cancel) {}
            Button("Move to Trash", role: .destructive) { workspace.trash(session) }
        } message: { Text("This moves the entire virtual machine, including its disk. Installer files stay in place.") }
        .alert("Virtual machine", isPresented: .presenting($session.error)) {
            Button("OK") {}
        } message: { Text(session.error ?? "") }
    }

    private func requestRemoteStop(force: Bool) {
        do { try session.remote?.requestStop(force: force) }
        catch { session.error = error.localizedDescription }
    }

    var overview: some View {
        Overview(session: session, edit: { workspace.editing = session },
                 manage: { workspace.editShares = true; workspace.editing = session },
                 console: { showConsole = true }, shutdown: { requestRemoteStop(force: false) },
                 force: { force = true }, eject: eject)
    }

    private func eject() {
        var updated = machine
        updated.iso = nil
        do {
            try Library().update(updated, replacing: machine)
            session.machine = updated
        } catch { session.error = error.localizedDescription }
    }
}
