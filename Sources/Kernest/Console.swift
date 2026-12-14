import SwiftUI
import Virtualization

struct Console: NSViewRepresentable {
    let vm: VZVirtualMachine
    func makeNSView(context: Context) -> VZVirtualMachineView {
        let view = VZVirtualMachineView()
        view.virtualMachine = vm
        view.capturesSystemKeys = true
        view.automaticallyReconfiguresDisplay = true
        DispatchQueue.main.async { view.window?.makeFirstResponder(view) }
        return view
    }
    func updateNSView(_ view: VZVirtualMachineView, context: Context) {
        if view.virtualMachine !== vm { view.virtualMachine = vm }
    }
    static func dismantleNSView(_ view: VZVirtualMachineView, coordinator: ()) {
        view.virtualMachine = nil
    }
}
