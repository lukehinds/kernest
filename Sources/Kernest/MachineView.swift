import SwiftUI
import VMCore

struct MachineView: View {
    @Bindable var session: Session
    let workspace: Workspace
    let immersive: Bool
    @State private var showExit = true
    @State private var settings = false
    @State private var trash = false
    @State private var force = false

    var machine: Machine { session.machine }

    var body: some View {
        Group {
            if let vm = session.vm {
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
                            Text(session.shutdownRequested ? "Shutdown requested" : session.phase.rawValue)
                            Spacer()
                            if machine.source == .alpine { Text("Live ISO · Log in as root · Run setup-alpine to install") }
                            else { Text("\(machine.guest.rawValue) · \(machine.cpus) cores · \(machine.memory) GiB RAM") }
                        }.font(.callout).foregroundStyle(.secondary).padding(.horizontal, 16).padding(.vertical, 9)
                    }
                }
            } else { overview }
        }
        .toolbar(immersive ? .hidden : .automatic, for: .windowToolbar)
        .toolbar {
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
                Button("Settings", systemImage: "slider.horizontal.3") { settings = true }
                Menu {
                    Button("Show in Finder", systemImage: "folder") {
                        NSWorkspace.shared.activateFileViewerSelecting([Library().directory(machine)])
                    }
                    Divider()
                    Button("Move to Trash…", systemImage: "trash", role: .destructive) { trash = true }
                } label: { Label("More", systemImage: "ellipsis.circle") }
            }
        }
        .sheet(isPresented: $settings) {
            Editor(workspace: workspace, source: machine.source, existing: session)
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
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                ZStack(alignment: .leading) {
                    Landscape()
                    VStack(alignment: .leading, spacing: 12) {
                        Text("\(machine.guest.rawValue) · \(session.remote?.phase ?? "Stopped")").foregroundStyle(.white.opacity(0.85))
                        Text(machine.name).font(.system(size: 30, weight: .bold, design: .rounded))
                            .foregroundStyle(.white).lineLimit(2)
                        if let remote = session.remote {
                            Text(remote.headless ? "Headless session" : "Open in another window").foregroundStyle(.white)
                            HStack {
                                Button("Shut Down") { requestRemoteStop(force: false) }
                                    .disabled(remote.phase != "Running")
                                Button("Force Stop…") { force = true }
                            }.buttonStyle(.borderedProminent)
                        } else {
                            Button("Start", systemImage: "play.fill") { session.start() }
                                .buttonStyle(.borderedProminent).controlSize(.large)
                        }
                    }.frame(maxWidth: 300, alignment: .leading).padding(32)
                }.frame(height: 230).clipShape(RoundedRectangle(cornerRadius: 18))
                HStack {
                    Text("Configuration").font(.title3.bold())
                    Spacer()
                    if session.remote == nil { Button("Edit…") { settings = true } }
                }
                Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 14) {
                    GridRow {
                        Label("\(machine.cpus) CPU cores", systemImage: "cpu")
                        Label("\(machine.memory) GiB RAM", systemImage: "memorychip")
                        Label("\(machine.disk) GiB disk", systemImage: "internaldrive")
                        Label(machine.network ? "Shared NAT" : "Offline", systemImage: "network")
                    }
                }
                if !machine.sharedFolders.isEmpty {
                    Divider()
                    Label("Shared volumes", systemImage: "folder").font(.headline)
                    ForEach(machine.sharedFolders) { folder in
                        HStack {
                            Text(folder.name).help(folder.url.path)
                            Spacer()
                            Text(folder.readOnly ? "Read only" : "Read & write").foregroundStyle(.secondary)
                        }
                    }
                    MountHint(guest: machine.guest).foregroundStyle(.secondary)
                }
                if let iso = machine.iso, session.remote == nil {
                    Divider()
                    HStack {
                        Label(iso.lastPathComponent, systemImage: "opticaldisc").lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Button("Eject ISO", systemImage: "eject") {
                            var updated = machine
                            updated.iso = nil
                            do {
                                try Library().save(updated)
                                session.machine = updated
                            } catch { session.error = error.localizedDescription }
                        }
                    }
                    Text("After installing Linux, eject the ISO before starting from the virtual disk.")
                        .foregroundStyle(.secondary)
                }
            }.padding(30).frame(maxWidth: 970)
        }
    }
}
