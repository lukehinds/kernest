# Kernest

Kernest is a native virtual machine manager for Apple silicon Macs running macOS 14 or later. It uses Apple's [Virtualization framework](https://developer.apple.com/documentation/virtualization) for the VM, display, keyboard, pointer, sound and networking. Kernest runs ARM64 Linux and supports installing macOS from a compatible IPSW. Windows and x86 guests are currently outside the supported guest set.

## Run

Open `Kernest.app` or build from source with Xcode 16 or later selected as the active developer directory.

```sh
make run
```

The Makefile builds `Kernest.app` and the companion `kernest` CLI and signs both locally with the virtualization entitlement. Use `make app` to build without launching the GUI, or `make cli` for just the command-line tool. A plain `swift run` executable lacks that entitlement. SwiftPM downloads [Yams](https://github.com/jpsim/Yams) for the CLI on the first build.

## Start a VM

Select **New Machine** in the sidebar or press ⌘N. You can edit the CPU count, memory, disk capacity and shared networking before starting.

- **Alpine Linux** downloads the current stable ARM64 virtual ISO from [Alpine](https://alpinelinux.org/downloads/) and verifies its SHA-256 against the official release index. This boots a text console. Log in as `root` with no password. Changes in the live environment disappear on reboot. For a persistent system, run `setup-alpine`, choose the virtual disk (normally `vda`) and use `sys` mode. Shut down with `poweroff`, then choose **Eject** in Kernest and start the machine again.
- **Linux** accepts a local UEFI-bootable ARM64 or aarch64 ISO. Choose a desktop distribution with VirtIO graphics support for a graphical guest. Install to the virtual disk, shut down, eject the ISO and start again. If you move the installer, use **Edit Settings** to select its new location or eject it.
- **macOS** accepts a local IPSW. The download link asks Apple for a compatible image and opens the download in your browser. Select the completed file and choose **Install macOS**. Leave enough host disk space for both the download and the installed system. The installer checks Apple's hardware, CPU and memory requirements. After installation the VM starts in Setup Assistant.

Search the sidebar by name or guest OS. The icon uses the installer filename, YAML image or VM name when it recognises a distribution. Kernest bundles [Simple Icons artwork and credits](Resources/Distributions/NOTICE.md).

Use **Overview** and **Console** in the toolbar to switch views while a local VM runs. The CPU and memory bars compare the configured allocations with this Mac’s capacity. Storage shows how much space the disk image occupies on this Mac. Guest file system usage can differ.

The console forwards input to the selected guest. Use the toolbar to pause, resume or request shutdown. Some guests ignore shutdown requests. Shut down inside the guest when possible. **Force Stop** is equivalent to disconnecting power. Stop active machines before quitting the app.

## Edit a machine

Choose **Edit Settings** in the overview, press ⌘E, or right-click a sidebar entry. The console also has a **Settings** button. You can change the name, CPU count, memory, network, installer and shared folders. Changes saved while running take effect after a full shutdown and start. A guest restart alone keeps the current virtual hardware.

Stop the machine to grow its raw disk. Growth is permanent. Back up the VM first and expand the partition and file system inside the guest afterwards. Kernest refuses to shrink disks.

## Full screen

While a guest is running, click **Full Screen** in the toolbar or use the green window button. The console hides the sidebar, toolbar and status bar. Move the pointer to the top-right corner to reveal **Exit Full Screen**, or use the macOS window controls. The previous sidebar layout returns on exit.

## Shared volumes

In setup or machine settings, select **Shared Volumes** and choose **Add Host Folder**. You can select several folders or mounted volumes. Give each a distinct guest name. Each starts read-only. Clearing **Read only** lets the guest edit and delete host files in that folder. Removing a share leaves the host files intact.

Kernest uses [Apple’s VirtioFS support](https://developer.apple.com/documentation/virtualization/shared-directories). On Linux, run the following as root in the guest after boot.

```sh
mkdir -p /mnt/host && mount -t virtiofs kernest /mnt/host
ls /mnt/host
```

Each share appears under its guest name. The Linux kernel needs VirtioFS support. macOS 13 and later mount the shares automatically. Both GUI and headless sessions use the saved shares. If a volume is offline or inaccessible, reconnect it, grant the required access, or remove its share before starting.

## Headless CLI

The CLI and GUI share a library. Use `status` for all VMs or pass a name or UUID for one. Duplicate names require a UUID.

```sh
./kernest --help
./kernest stop --help
./kernest status
./kernest start "Build server"
./kernest status "Build server"
./kernest stop "Build server"
```

`start` returns after Apple Virtualization starts the VM. The guest continues running in a background process without a window. Guest services such as SSH may take longer to come up. Configure remote access in the guest first. To use the graphical console again, stop the headless session and start it from the GUI.

`stop` requests guest shutdown and waits up to 30 seconds. It can also stop a GUI session. Resume paused VMs first. If the guest ignores shutdown, `./kernest stop --force "Build server"` cuts power and may lose data. Kernest blocks duplicate starts and removal while a VM runs.

To add an existing headless image, use a partitioned raw ARM64 Linux disk with a UEFI bootloader and VirtIO drivers. The command copies the disk into the library, preserves its byte size and leaves the source untouched. Capacity in the GUI rounds up to whole GiB. Compressed downloads and QCOW2 images must be converted to raw first. Firmware and guest compatibility can only be established by booting.

```sh
./kernest import "Build server" /path/to/server.img
./kernest start "Build server"
```

### Resource flags

Use `--cpus`, `--memory`, `--disk` and `--network nat|off` with `create`, `import`, `edit` or `start`. Sizes use whole GiB. Both `4` and `4GiB` work. Saved values persist across boots, including flags passed to `start`. Use `info` to see them.

```sh
./kernest create dev --iso ~/Downloads/linux-arm64.iso --cpus 2 --memory 4 --disk 32
./kernest edit dev --cpus 4 --memory 8GiB --network nat
./kernest info dev
./kernest start dev
```

Omit `--iso` to download Alpine. Use `edit dev --eject` to remove the installer or `edit dev --name new-name` to rename the VM. For an interactive install, open the created VM in the GUI.

## YAML projects

Run these commands from the project directory with the CLI on your PATH, or use its full path. `init` creates `kernest.yaml` without replacing an existing file.

```sh
kernest init
kernest validate
kernest up
kernest halt
```

Each command also accepts a file path, such as `./kernest up Examples/kernest.yaml`. [The example project](Examples/kernest.yaml) boots Alpine live and shares its own folder read-only.

```yaml
name: dev
image: alpine
cpus: 2
memory: 2GiB
disk: 12GiB
network: nat
shares:
  - path: .
    name: source
    readOnly: true
```

- Use `alpine`, a local ARM64 ISO, or a bootable raw Linux disk (`.img` or `.raw`) for `image`. Paths resolve relative to the YAML file.
- `up` uses the file's absolute path to identify the VM. It reuses the disk and never reattaches an ejected installer. A name already used by another machine causes an error.
- Halt before applying YAML changes. The next `up` reapplies declared settings, preserving omitted resources. Use `shares: []` to remove all shares. A new image or first-boot script requires a new project path and VM name.
- `halt` preserves the disk. If a guest ignores shutdown, `halt --force` cuts power.

### First boot

[The cloud example](Examples/cloud.yaml) uses a raw Linux image with [cloud-init NoCloud](https://cloudinit.readthedocs.io/en/latest/reference/datasources/nocloud.html). Supply your own `server.raw` alongside the example.

```yaml
name: build-server
image: ./server.raw
provision: |
  mkdir -p /opt/build
  uname -m > /opt/build/architecture
```

Kernest attaches a read-only CIDATA image. Cloud-init runs the script in the guest on first boot. A shebang or `#cloud-config` block is also accepted. The seed stays on disk with the VM, so avoid embedding secrets. Review scripts and host shares before running a project. `up` reports VM startup, not cloud-init completion. Check `cloud-init status --wait` inside the guest.

## Files and storage

Machines live in `~/Library/Application Support/Kernest/Machines/`. Each UUID folder holds a sparse raw disk, configuration and firmware state. You can increase capacity with the VM stopped. Actual space use grows as the guest writes data. Monitor free space on the Mac, especially if virtual capacity exceeds available storage.

Use **Show in Finder** on a stopped machine to locate its files. Back up the whole folder with the VM stopped. **Move to Trash** moves the machine and its disk together. Alpine downloads are cached separately under `~/Library/Application Support/Kernest/Media/`. Local ISO files are referenced in place. Guest networking uses NAT by default and can be switched off in settings.

## Verify

```sh
make test
make smoke
make smoke ISO="/absolute/path/to/linux-arm64.iso"
```

The unit tests cover validation, library recovery, sharing, locking, shutdown notifications and ISO integrity. The signed smoke test creates a temporary 2 GiB Linux VM. With no arguments it downloads Alpine, redirects the test copy’s serial console to VirtIO, signs in and tests shared folder permissions from inside the guest. With an explicit ISO it skips login and leaves the file untouched. Both paths exercise pause, resume, stop, headless CLI control, duplicate start prevention and the disk-only configuration. The CLI test uses `KERNEST_LIBRARY` to isolate its temporary machines from the normal library.
