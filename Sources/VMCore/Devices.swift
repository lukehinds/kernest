import Virtualization

extension Library {
    public func configuration(_ machine: Machine) throws -> VZVirtualMachineConfiguration {
        try machine.check()
        let folder = directory(machine)
        let config = VZVirtualMachineConfiguration()
        config.cpuCount = machine.cpus
        config.directorySharingDevices = machine.sharingDevices()
        config.memorySize = UInt64(machine.memory) * gib
        let drive = try VZDiskImageStorageDeviceAttachment(url: folder.appending(path: "Disk.img"), readOnly: false)
        config.storageDevices = [VZVirtioBlockDeviceConfiguration(attachment: drive)]
        config.keyboards = [VZUSBKeyboardConfiguration()]
        config.pointingDevices = [VZUSBScreenCoordinatePointingDeviceConfiguration()]
        config.entropyDevices = [VZVirtioEntropyDeviceConfiguration()]
        if machine.network {
            let nic = VZVirtioNetworkDeviceConfiguration()
            guard let address = VZMACAddress(string: machine.address) else { throw VMError("Invalid MAC address.") }
            nic.macAddress = address
            nic.attachment = VZNATNetworkDeviceAttachment()
            config.networkDevices = [nic]
        }
        let sound = VZVirtioSoundDeviceConfiguration()
        let output = VZVirtioSoundDeviceOutputStreamConfiguration()
        output.sink = VZHostAudioOutputStreamSink()
        sound.streams = [output]
        config.audioDevices = [sound]

        switch machine.guest {
        case .linux:
            guard let identifier = VZGenericMachineIdentifier(dataRepresentation: machine.identity) else {
                throw VMError("Invalid Linux machine identifier.")
            }
            let platform = VZGenericPlatformConfiguration()
            platform.machineIdentifier = identifier
            config.platform = platform
            let efi = VZEFIBootLoader()
            let store = folder.appending(path: "EFI")
            guard FileManager.default.fileExists(atPath: store.path) else { throw VMError("Missing EFI variable store.") }
            efi.variableStore = VZEFIVariableStore(url: store)
            config.bootLoader = efi
            let graphics = VZVirtioGraphicsDeviceConfiguration()
            graphics.scanouts = [VZVirtioGraphicsScanoutConfiguration(widthInPixels: 1440, heightInPixels: 900)]
            config.graphicsDevices = [graphics]
            if let iso = machine.iso {
                let image = try VZDiskImageStorageDeviceAttachment(url: iso, readOnly: true)
                config.storageDevices.insert(VZUSBMassStorageDeviceConfiguration(attachment: image), at: 0)
            }
            if machine.seedDigest != nil {
                let seed = try VZDiskImageStorageDeviceAttachment(url: folder.appending(path: "Seed.iso"), readOnly: true)
                config.storageDevices.append(VZVirtioBlockDeviceConfiguration(attachment: seed))
            }
        case .mac:
            guard let data = machine.hardware, let model = VZMacHardwareModel(dataRepresentation: data),
                  model.isSupported, let identifier = VZMacMachineIdentifier(dataRepresentation: machine.identity) else {
                throw VMError("This virtual Mac’s hardware is unavailable on this host.")
            }
            let platform = VZMacPlatformConfiguration()
            platform.hardwareModel = model
            platform.machineIdentifier = identifier
            let aux = folder.appending(path: "AuxiliaryStorage")
            guard FileManager.default.fileExists(atPath: aux.path) else { throw VMError("Missing Mac auxiliary storage.") }
            platform.auxiliaryStorage = VZMacAuxiliaryStorage(contentsOf: aux)
            config.platform = platform
            config.bootLoader = VZMacOSBootLoader()
            let graphics = VZMacGraphicsDeviceConfiguration()
            graphics.displays = [VZMacGraphicsDisplayConfiguration(widthInPixels: 1920, heightInPixels: 1200, pixelsPerInch: 144)]
            config.graphicsDevices = [graphics]
            config.pointingDevices.append(VZMacTrackpadConfiguration())
            config.keyboards.append(VZMacKeyboardConfiguration())
        }
        try config.validate()
        return config
    }
}
