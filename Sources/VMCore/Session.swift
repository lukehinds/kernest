import Foundation
import Observation
import Virtualization

@Observable @MainActor
package final class Session: NSObject, Identifiable, @preconcurrency VZVirtualMachineDelegate {
    package enum Phase: String {
        case stopped = "Stopped", starting = "Starting", running = "Running", pausing = "Pausing"
        case paused = "Paused", resuming = "Resuming", stopping = "Stopping"
    }
    package var machine: Machine
    package private(set) var bootSettings: Machine?
    package var vm: VZVirtualMachine?
    package var phase = Phase.stopped {
        didSet { try? lease?.publish(phase.rawValue) }
    }
    package var remote: RuntimeInfo?
    private var lease: MachineLock?
    package var error: String?
    package var shutdownRequested = false
    package var active: Bool { phase != .stopped }

    private let library: Library

    package init(_ machine: Machine, library: Library = Library()) {
        self.library = library
        self.machine = machine
        remote = try? library.runtime(machine)
    }

    package func refresh() {
        guard !active else { return }
        let info = try? library.runtime(machine)
        if info != remote { remote = info }
    }

    package func start(headless: Bool = false) {
        guard !active else { return }
        do {
            error = nil
            let lock = try MachineLock(library.directory(machine))
            guard try library.resolve(machine.id.uuidString) == machine else {
                throw VMError("The VM configuration changed. Reload it before starting.")
            }
            let config = try library.configuration(machine)
            try lock.listen(headless: headless) { [weak self, weak lock] force in
                guard let self, let lock, self.lease === lock else { return }
                if force { self.forceStop() } else { self.shutdown() }
            }
            lease = lock
            remote = nil
            let vm = VZVirtualMachine(configuration: config)
            bootSettings = machine
            self.vm = vm
            vm.delegate = self
            phase = .starting
            vm.start { [weak self] result in
                guard let self, self.vm === vm else { return }
                switch result {
                case .success: self.phase = .running
                case .failure(let error): self.finish(vm, error)
                }
            }
        } catch { self.error = error.localizedDescription }
    }

    package func togglePause() {
        guard let vm, !shutdownRequested else { return }
        let pausing = phase == .running
        guard pausing ? vm.canPause : vm.canResume else { return }
        phase = pausing ? .pausing : .resuming
        let complete: (Result<Void, Error>) -> Void = { [weak self] result in
            guard let self, self.vm === vm else { return }
            if case .failure(let error) = result { self.error = error.localizedDescription }
            self.phase = vm.state == .paused ? .paused : .running
        }
        if pausing { vm.pause(completionHandler: complete) }
        else { vm.resume(completionHandler: complete) }
    }

    package func shutdown() {
        guard let vm, vm.canRequestStop else {
            error = "This guest can’t receive a shutdown request. Shut down inside the guest or use Force Stop."
            return
        }
        do {
            try vm.requestStop()
            shutdownRequested = true
            try? lease?.publish("Shutting down")
        } catch { self.error = error.localizedDescription }
    }

    package func forceStop() {
        guard let vm, vm.canStop else { return }
        phase = .stopping
        vm.stop { [weak self] error in
            guard let self, self.vm === vm else { return }
            if let error, vm.state == .paused || vm.state == .running {
                self.phase = vm.state == .paused ? .paused : .running
                self.error = error.localizedDescription
            } else {
                self.finish(vm, error)
            }
        }
    }

    private func finish(_ sender: VZVirtualMachine, _ error: Error? = nil) {
        guard sender === vm else { return }
        vm = nil
        bootSettings = nil
        if let latest = try? library.stored(machine) { machine = latest }
        lease = nil
        phase = .stopped
        shutdownRequested = false
        if let error { self.error = error.localizedDescription }
    }

    package func guestDidStop(_ virtualMachine: VZVirtualMachine) { finish(virtualMachine) }

    package func virtualMachine(_ virtualMachine: VZVirtualMachine, didStopWithError error: Error) {
        finish(virtualMachine, error)
    }

    package func virtualMachine(_ virtualMachine: VZVirtualMachine, networkDevice: VZNetworkDevice,
                        attachmentWasDisconnectedWithError error: Error) {
        self.error = "Network disconnected. " + error.localizedDescription
    }
}
