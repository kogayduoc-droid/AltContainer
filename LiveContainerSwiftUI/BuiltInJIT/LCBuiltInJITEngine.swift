//
//  LCBuiltInJITEngine.swift
//  LiveContainerSwiftUI
//
//  Built-in on-device JIT enabler powered by idevice FFI (RemotePairing tunnel,
//  automatic Personalized / Cryptex Developer Disk Image mounting, and debugserver
//  attach/detach for both Multitask LiveProcess PIDs and self-process).
//

import Darwin
import Foundation
import Network
import UIKit
import UniformTypeIdentifiers
import idevice

@_silgen_name("csops")
private func lc_csops(_ pid: pid_t, _ ops: UInt32, _ useraddr: UnsafeMutableRawPointer?, _ usersize: Int) -> Int32

private let lcCSDebuggedFlag: UInt32 = 0x10000000

// MARK: - Pairing File Storage (Shared via App Group)

final class LCBuiltInPairingStore: ObservableObject {
    static let shared = LCBuiltInPairingStore()

    @Published private(set) var hasPairingFile: Bool = false
    @Published private(set) var pairingFileDescription: String = ""

    private let fileManager = FileManager.default

    var directoryURL: URL {
        let dir = LCPath.lcGroupDocPath.appendingPathComponent("BuiltInJIT", isDirectory: true)
        if !fileManager.fileExists(atPath: dir.path) {
            try? fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    var pairingFileURL: URL {
        directoryURL.appendingPathComponent("pairingFile.plist")
    }

    var ddiDirectoryURL: URL {
        let dir = directoryURL.appendingPathComponent("DDI", isDirectory: true)
        if !fileManager.fileExists(atPath: dir.path) {
            try? fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    private init() {
        refreshStatus()
    }

    func refreshStatus() {
        let exists = fileManager.fileExists(atPath: pairingFileURL.path)
        let desc: String
        if exists,
           let attrs = try? fileManager.attributesOfItem(atPath: pairingFileURL.path),
           let modDate = attrs[.modificationDate] as? Date {
            let formatter = DateFormatter()
            formatter.dateStyle = .short
            formatter.timeStyle = .short
            desc = formatter.string(from: modDate)
        } else {
            desc = ""
        }
        if Thread.isMainThread {
            hasPairingFile = exists
            pairingFileDescription = desc
        } else {
            DispatchQueue.main.async {
                self.hasPairingFile = exists
                self.pairingFileDescription = desc
            }
        }
    }

    func replacePairingFile(with sourceURL: URL) throws {
        let scoped = sourceURL.startAccessingSecurityScopedResource()
        defer { if scoped { sourceURL.stopAccessingSecurityScopedResource() } }

        let tempURL = directoryURL.appendingPathComponent("pairingFile-\(UUID().uuidString).tmp")
        defer { try? fileManager.removeItem(at: tempURL) }

        if fileManager.fileExists(atPath: tempURL.path) {
            try fileManager.removeItem(at: tempURL)
        }
        try fileManager.copyItem(at: sourceURL, to: tempURL)

        // Validate that libidevice_ffi can parse the pairing file before accepting it
        var parsed: OpaquePointer?
        let ffiErr = tempURL.path.withCString { rp_pairing_file_read($0, &parsed) }
        if let ffiErr {
            let msg = ffiErr.pointee.message.flatMap { String(validatingUTF8: $0) } ?? "Invalid pairing file"
            idevice_error_free(ffiErr)
            throw NSError(domain: "AltContainerJIT", code: -10, userInfo: [NSLocalizedDescriptionKey: msg])
        }
        if let parsed {
            rp_pairing_file_free(parsed)
        }

        if fileManager.fileExists(atPath: pairingFileURL.path) {
            try fileManager.removeItem(at: pairingFileURL)
        }
        try fileManager.moveItem(at: tempURL, to: pairingFileURL)
        refreshStatus()
    }

    func removePairingFile() {
        try? fileManager.removeItem(at: pairingFileURL)
        refreshStatus()
    }
}

// MARK: - Pairing File Picker Presenter

final class LCPairingFilePickerPresenter: NSObject, UIDocumentPickerDelegate {
    static let shared = LCPairingFilePickerPresenter()
    private var onResult: ((Result<Void, Error>) -> Void)?

    func presentPicker(onResult: @escaping (Result<Void, Error>) -> Void) {
        self.onResult = onResult
        DispatchQueue.main.async {
            guard let presenter = lcTopViewController() else { return }
            var types: [UTType] = [.propertyList, .xml, .data, .item]
            if let mp = UTType(filenameExtension: "mobiledevicepairing"), !types.contains(mp) {
                types.insert(mp, at: 0)
            }
            let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
            picker.delegate = self
            picker.allowsMultipleSelection = false
            presenter.present(picker, animated: true)
        }
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let url = urls.first else { return }
        do {
            try LCBuiltInPairingStore.shared.replacePairingFile(with: url)
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            onResult?(.success(()))
        } catch {
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            onResult?(.failure(error))
        }
        onResult = nil
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        onResult = nil
    }
}

// MARK: - RemotePairing Bonjour Port Resolver

final class LCRemotePairingPortResolver {
    static let fallbackPort: UInt16 = 49152

    private let queue = DispatchQueue(label: "com.altcontainer.remotePairingDiscovery")
    private let semaphore = DispatchSemaphore(value: 0)
    private var browser: NWBrowser?
    private var connection: NWConnection?
    private var selectedLoopback = false
    private var resolvedPort: UInt16?
    private var finished = false

    static func resolve(portOverride: String, timeout: TimeInterval = 4.0) -> (port: UInt16, source: String) {
        let trimmed = portOverride.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty, let port = UInt16(trimmed), port != 0 {
            return (port, "Manual")
        }
        let worker = LCRemotePairingPortResolver()
        worker.queue.async { worker.start() }
        _ = worker.semaphore.wait(timeout: .now() + timeout)
        return worker.queue.sync {
            worker.finish()
            if let port = worker.resolvedPort {
                return (port, "Bonjour")
            }
            return (fallbackPort, "Fallback")
        }
    }

    private func start() {
        guard !finished else { return }
        let params = NWParameters.tcp
        params.includePeerToPeer = true
        let browser = NWBrowser(for: .bonjour(type: "_remotepairing._tcp", domain: "local."), using: params)
        self.browser = browser
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            guard let self, !self.finished else { return }
            let candidates = results.compactMap { result -> (NWEndpoint, Bool)? in
                guard case .service = result.endpoint else { return nil }
                let isLoopback = result.interfaces.contains { $0.name.hasPrefix("lo") }
                return (result.endpoint, isLoopback)
            }
            guard let chosen = candidates.first(where: { $0.1 }) ?? candidates.first else { return }
            if self.connection != nil && (self.selectedLoopback || !chosen.1) { return }
            self.selectedLoopback = chosen.1
            self.connection?.cancel()
            let conn = NWConnection(to: chosen.0, using: params)
            self.connection = conn
            conn.pathUpdateHandler = { [weak self, weak conn] path in
                guard let self, let conn, self.connection === conn, !self.finished else { return }
                if path.status == .satisfied { self.capturePort(from: conn) }
            }
            conn.stateUpdateHandler = { [weak self, weak conn] state in
                guard let self, let conn, self.connection === conn, !self.finished else { return }
                switch state {
                case .ready, .waiting:
                    self.capturePort(from: conn)
                case .failed:
                    self.finish()
                default:
                    break
                }
            }
            conn.start(queue: self.queue)
        }
        browser.stateUpdateHandler = { [weak self] state in
            if case .failed = state { self?.finish() }
        }
        browser.start(queue: queue)
    }

    private func capturePort(from conn: NWConnection) {
        guard case .hostPort(_, let port) = conn.currentPath?.remoteEndpoint,
              port.rawValue != 0 else { return }
        resolvedPort = port.rawValue
        finish()
    }

    private func finish() {
        guard !finished else { return }
        finished = true
        browser?.cancel()
        connection?.cancel()
        semaphore.signal()
    }
}

// MARK: - Developer Disk Image Variant

enum LCBuiltInDDIVariant: String {
    case iOSPersonalized = "Xcode_iOS_DDI_Personalized"
    case iOSCryptex = "Xcode_iOS_DDI_Cryptex"

    var usesCryptex: Bool { self == .iOSCryptex }

    var files: [(name: String, filename: String)] {
        let base = [
            ("Build Manifest", "BuildManifest.plist"),
            ("Image", "Image.dmg"),
            ("TrustCache", "Image.dmg.trustcache"),
        ]
        if usesCryptex {
            return base + [
                ("Cryptex Info", "Image.dmg.cryptex_info"),
                ("Root Hash", "Image.dmg.root_hash"),
            ]
        }
        return base
    }
}

// MARK: - Built-in JIT Engine

final class LCBuiltInJITEngine {
    static let shared = LCBuiltInJITEngine()

    static let defaultTargetIP = "10.7.0.1"
    static let targetIPKey = "LCBuiltInJITTargetIP"
    static let portOverrideKey = "LCBuiltInJITPortOverride"

    private struct TunnelHandles {
        var adapter: OpaquePointer?
        var handshake: OpaquePointer?

        mutating func free() {
            if let handshake {
                rsd_handshake_free(handshake)
                self.handshake = nil
            }
            if let adapter {
                adapter_free(adapter)
                self.adapter = nil
            }
        }
    }

    private init() {}

    static var targetIPAddress: String {
        let raw = LCUtils.appGroupUserDefault.string(forKey: targetIPKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return raw.isEmpty ? defaultTargetIP : raw
    }

    static var portOverride: String {
        LCUtils.appGroupUserDefault.string(forKey: portOverrideKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    static func isJITEnabledOnSelf() -> Bool {
        var flags: UInt32 = 0
        _ = lc_csops(getpid(), 0, &flags, MemoryLayout<UInt32>.size)
        return (flags & lcCSDebuggedFlag) != 0
    }

    // MARK: - Public Async Entrypoints

    func testConnection(log: @escaping (String) -> Void) async throws -> String {
        let variant = try await ensureDDIMounted(log: log)
        return "Connected (\(variant.rawValue))"
    }

    /// Enables JIT on an external process (e.g., Multitask LiveProcess PID).
    /// On iOS 26+ (TXM) or when a custom JIT script is provided, stays attached
    /// running the Universal TXM JIT script with a heartbeat keepalive so apps
    /// like Husk/Dolphin/MeloNX/UTM can allocate executable TXM memory regions.
    func enableJIT(forPID pid: Int32, scriptBase64: String? = nil, log: @escaping (String) -> Void) async throws {
        _ = try await ensureDDIMounted(log: log)

        let resolvedScript: String? = {
            if let b64 = scriptBase64, !b64.isEmpty,
               let data = Data(base64Encoded: b64),
               let decoded = String(data: data, encoding: .utf8),
               !decoded.isEmpty {
                return decoded
            }
            if LCTXMJITScriptRunner.isTXMOS {
                return LCTXMJITScriptRunner.universalTXMScript
            }
            return nil
        }()

        try await Task.detached(priority: .userInitiated) {
            log("Connecting debug proxy for PID \(pid)...")
            var tunnel = try self.openTunnelWithRetry(hostname: "AltContainerJIT", log: log)
            defer { tunnel.free() }
            guard let adapter = tunnel.adapter, let handshake = tunnel.handshake else {
                throw self.makeError("Tunnel handles unavailable")
            }

            var debugProxy: OpaquePointer?
            if let err = debug_proxy_connect_rsd(adapter, handshake, &debugProxy) {
                throw self.consumeError(err, fallback: "Failed to connect debug proxy")
            }
            guard let debugProxy else {
                throw self.makeError("Debug proxy handle was not created")
            }
            defer { debug_proxy_free(debugProxy) }

            debug_proxy_send_ack(debugProxy)
            debug_proxy_send_ack(debugProxy)
            _ = try? self.sendCommand("QStartNoAckMode", debugProxy: debugProxy)
            debug_proxy_set_ack_mode(debugProxy, 0)

            if let script = resolvedScript {
                log("Starting TXM Universal JIT debugger loop for PID \(pid)...")
                let heartbeat = LCDebugHeartbeatKeepAlive { [self] in
                    var hbTunnel = try self.openTunnelWithRetry(hostname: "AltContainerHB") { _ in }
                    guard let hbAdapter = hbTunnel.adapter, let hbHandshake = hbTunnel.handshake else {
                        hbTunnel.free()
                        throw self.makeError("Heartbeat tunnel unavailable")
                    }
                    var hbClient: OpaquePointer?
                    if let err = heartbeat_connect_rsd(hbAdapter, hbHandshake, &hbClient) {
                        hbTunnel.free()
                        throw self.consumeError(err, fallback: "Failed to connect heartbeat")
                    }
                    guard let hbClient else {
                        hbTunnel.free()
                        throw self.makeError("Heartbeat client unavailable")
                    }
                    return (hbClient, {
                        var t = hbTunnel
                        t.free()
                    })
                }
                try? heartbeat.start()
                defer { heartbeat.stop() }

                let didDetach = LCTXMJITScriptRunner.run(
                    script: script,
                    pid: pid,
                    debugProxy: debugProxy,
                    log: log
                )
                if !didDetach {
                    var breakByte: UInt8 = 0x03
                    if let err = debug_proxy_send_raw(debugProxy, &breakByte, 1) {
                        idevice_error_free(err)
                    }
                    usleep(500)
                    _ = try? self.sendCommand("D", debugProxy: debugProxy)
                }
                log("TXM JIT session ended for PID \(pid).")
                return
            }

            let attachCmd = "vAttach;\(String(UInt32(pid), radix: 16))"
            let attachResp = try self.sendCommand(attachCmd, debugProxy: debugProxy)
            log("Attach response: \(attachResp ?? "<nil>")")
            guard Self.isConfirmedAttach(attachResp) else {
                throw self.makeError("Debugger did not confirm attach (\(attachResp ?? "nil"))")
            }

            let detachResp = try self.sendCommand("D", debugProxy: debugProxy)
            log("Detach response: \(detachResp ?? "<nil>")")
            guard detachResp == "OK" else {
                throw self.makeError("Debugger did not confirm detach (\(detachResp ?? "nil"))")
            }
            log("JIT enabled for PID \(pid)!")
        }.value
    }

    /// Enables JIT on the current AltContainer process (getpid()) by pipelining
    /// `$vAttach;<hex>#<csum>$D#<csum>` in a single TCP write so debugserver
    /// attaches (setting CS_DEBUGGED) and immediately detaches to resume us.
    func enableJITForSelf(log: @escaping (String) -> Void) async throws -> Bool {
        if Self.isJITEnabledOnSelf() {
            log("JIT is already active on this process.")
            return true
        }

        _ = try await ensureDDIMounted(log: log)

        let selfPID = getpid()
        return try await Task.detached(priority: .userInitiated) {
            log("Enabling Built-in JIT for PID \(selfPID)...")
            var tunnel = try self.openTunnelWithRetry(hostname: "AltContainerJIT", log: log)
            defer { tunnel.free() }
            guard let adapter = tunnel.adapter, let handshake = tunnel.handshake else {
                throw self.makeError("Tunnel handles unavailable")
            }

            var debugProxy: OpaquePointer?
            if let err = debug_proxy_connect_rsd(adapter, handshake, &debugProxy) {
                throw self.consumeError(err, fallback: "Failed to connect debug proxy")
            }
            guard let debugProxy else {
                throw self.makeError("Debug proxy handle was not created")
            }
            defer { debug_proxy_free(debugProxy) }

            debug_proxy_send_ack(debugProxy)
            debug_proxy_send_ack(debugProxy)
            _ = try? self.sendCommand("QStartNoAckMode", debugProxy: debugProxy)
            debug_proxy_set_ack_mode(debugProxy, 0)

            let hexPID = String(UInt32(selfPID), radix: 16)
            let packet = Self.gdbPacket("vAttach;\(hexPID)") + Self.gdbPacket("D")
            var bytes = Array(packet.utf8)
            let sendErr = bytes.withUnsafeMutableBufferPointer { buf in
                debug_proxy_send_raw(debugProxy, buf.baseAddress, UInt(buf.count))
            }
            if let sendErr {
                throw self.consumeError(sendErr, fallback: "Failed to send self-attach packets")
            }

            // Wait briefly for debugserver to finish vAttach + D and resume our threads
            for _ in 0..<25 {
                if Self.isJITEnabledOnSelf() {
                    log("Built-in JIT enabled successfully!")
                    return true
                }
                Thread.sleep(forTimeInterval: 0.06)
            }

            if Self.isJITEnabledOnSelf() {
                log("Built-in JIT enabled successfully!")
                return true
            }
            throw self.makeError("Timed out waiting for CS_DEBUGGED confirmation. Make sure LocalDevVPN / Loopback VPN is connected.")
        }.value
    }

    // MARK: - DDI Check, Download & Mount

    private func ensureDDIMounted(log: @escaping (String) -> Void) async throws -> LCBuiltInDDIVariant {
        let checkResult: (variant: LCBuiltInDDIVariant, mounted: Bool) = try await Task.detached(priority: .userInitiated) {
            var tunnel = try self.openTunnelWithRetry(hostname: "AltContainerDDI", log: log)
            defer { tunnel.free() }
            guard let adapter = tunnel.adapter, let handshake = tunnel.handshake else {
                throw self.makeError("Tunnel handles unavailable")
            }

            let variant = try self.detectDDIVariant(adapter: adapter, handshake: handshake)
            let mounted = (try? self.isDDIMounted(variant: variant, adapter: adapter, handshake: handshake)) ?? false
            return (variant, mounted)
        }.value

        if checkResult.mounted {
            log("Developer Disk Image is already mounted.")
            return checkResult.variant
        }

        log("Preparing Developer Disk Image (\(checkResult.variant.rawValue))...")
        let ddiDir = try await downloadDDIFilesIfNeeded(for: checkResult.variant, log: log)

        try await Task.detached(priority: .userInitiated) {
            log("Mounting Developer Disk Image...")
            var tunnel = try self.openTunnelWithRetry(hostname: "AltContainerMount", log: log)
            defer { tunnel.free() }
            guard let adapter = tunnel.adapter, let handshake = tunnel.handshake else {
                throw self.makeError("Tunnel handles unavailable")
            }

            do {
                if checkResult.variant.usesCryptex {
                    try self.installCryptexDDI(from: ddiDir.path, adapter: adapter, handshake: handshake)
                } else {
                    try self.mountPersonalizedDDI(from: ddiDir, adapter: adapter, handshake: handshake)
                }
                log("Developer Disk Image mounted.")
            } catch {
                if (try? self.isDDIMounted(variant: checkResult.variant, adapter: adapter, handshake: handshake)) == true {
                    log("Developer Disk Image is mounted.")
                    return
                }
                throw error
            }
        }.value

        return checkResult.variant
    }

    private func downloadDDIFilesIfNeeded(for variant: LCBuiltInDDIVariant, log: @escaping (String) -> Void) async throws -> URL {
        let fm = FileManager.default
        let dir = LCBuiltInPairingStore.shared.ddiDirectoryURL.appendingPathComponent(variant.rawValue, isDirectory: true)
        if !fm.fileExists(atPath: dir.path) {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }

        for file in variant.files {
            let dest = dir.appendingPathComponent(file.filename)
            if fm.fileExists(atPath: dest.path) { continue }
            log("Downloading DDI \(file.name)...")
            let url = URL(string: "https://raw.githubusercontent.com/doronz88/DeveloperDiskImage/main/PersonalizedImages/\(variant.rawValue)/\(file.filename)")!
            let (tempURL, response) = try await URLSession.shared.download(from: url)
            defer { try? fm.removeItem(at: tempURL) }
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                throw makeError("Failed to download DDI file \(file.filename)")
            }
            if fm.fileExists(atPath: dest.path) {
                try fm.removeItem(at: dest)
            }
            try fm.moveItem(at: tempURL, to: dest)
        }
        return dir
    }

    private func detectDDIVariant(adapter: OpaquePointer, handshake: OpaquePointer) throws -> LCBuiltInDDIVariant {
        var lockdown: OpaquePointer?
        if let err = lockdownd_connect_rsd(adapter, handshake, &lockdown) {
            throw consumeError(err, fallback: "Failed to connect to lockdownd")
        }
        guard let lockdown else { throw makeError("Lockdownd handle unavailable") }
        defer { lockdownd_client_free(lockdown) }

        var versionPlist: plist_t?
        defer { plist_free(versionPlist) }
        if let err = lockdownd_get_value(lockdown, "ProductVersion", nil, &versionPlist) {
            throw consumeError(err, fallback: "Failed to query iOS version")
        }
        if let versionPlist,
           let ptr = plist_get_string_ptr(versionPlist, nil),
           let versionStr = String(validatingUTF8: ptr) {
            let parts = versionStr.split(separator: ".")
            let major = parts.first.flatMap { Int($0) } ?? 18
            let minor = parts.dropFirst().first.flatMap { Int($0) } ?? 0
            if major > 26 || (major == 26 && minor >= 4) {
                return .iOSCryptex
            }
            return .iOSPersonalized
        }

        let osVer = ProcessInfo.processInfo.operatingSystemVersion
        if osVer.majorVersion > 26 || (osVer.majorVersion == 26 && osVer.minorVersion >= 4) {
            return .iOSCryptex
        }
        return .iOSPersonalized
    }

    private func isDDIMounted(variant: LCBuiltInDDIVariant, adapter: OpaquePointer, handshake: OpaquePointer) throws -> Bool {
        if variant.usesCryptex {
            var installed: UnsafeMutablePointer<InstalledCryptexC>?
            defer { cryptexd_free_installed_cryptex(installed) }
            if let err = cryptexd_installed_ddi(adapter, handshake, &installed) {
                idevice_error_free(err)
            } else if installed != nil {
                return true
            }
        }

        var mounter: OpaquePointer?
        if let err = image_mounter_connect_rsd(adapter, handshake, &mounter) {
            throw consumeError(err, fallback: "Failed to connect to image mounter")
        }
        guard let mounter else { return false }
        defer { image_mounter_free(mounter) }

        var devices: UnsafeMutablePointer<plist_t?>?
        var count = 0
        if let err = image_mounter_copy_devices(mounter, &devices, &count) {
            let nsErr = consumeError(err, fallback: "Failed to query mounted DDI")
            if nsErr.code == 14 || nsErr.code == 29 { return false }
            throw nsErr
        }
        if let devices {
            for i in 0..<count {
                plist_free(devices[i])
            }
            idevice_data_free(
                UnsafeMutableRawPointer(devices).assumingMemoryBound(to: UInt8.self),
                UInt(count * MemoryLayout<plist_t?>.stride)
            )
        }
        return count > 0
    }

    private func installCryptexDDI(from directoryPath: String, adapter: OpaquePointer, handshake: OpaquePointer) throws {
        var assets: OpaquePointer?
        if let err = cryptex1_assets_load(directoryPath, &assets) {
            throw consumeError(err, fallback: "Failed to load Cryptex DDI assets")
        }
        guard let assets else { throw makeError("Cryptex DDI assets handle unavailable") }
        defer { cryptex1_assets_free(assets) }

        if let err = cryptexd_install_ddi(adapter, handshake, assets, nil) {
            throw consumeError(err, fallback: "Failed to install Cryptex DDI")
        }
    }

    private func mountPersonalizedDDI(from dir: URL, adapter: OpaquePointer, handshake: OpaquePointer) throws {
        let imageData = try Data(contentsOf: dir.appendingPathComponent("Image.dmg"), options: .mappedIfSafe)
        let trustData = try Data(contentsOf: dir.appendingPathComponent("Image.dmg.trustcache"), options: .mappedIfSafe)
        let manifestData = try Data(contentsOf: dir.appendingPathComponent("BuildManifest.plist"), options: .mappedIfSafe)

        var lockdown: OpaquePointer?
        if let err = lockdownd_connect_rsd(adapter, handshake, &lockdown) {
            throw consumeError(err, fallback: "Failed to connect to lockdownd")
        }
        guard let lockdown else { throw makeError("Lockdownd handle unavailable") }
        defer { lockdownd_client_free(lockdown) }

        var ecidPlist: plist_t?
        if let err = lockdownd_get_value(lockdown, "UniqueChipID", nil, &ecidPlist) {
            throw consumeError(err, fallback: "Failed to query UniqueChipID")
        }
        defer { plist_free(ecidPlist) }
        var ecid: UInt64 = 0
        plist_get_uint_val(ecidPlist, &ecid)
        guard ecid != 0 else { throw makeError("Invalid UniqueChipID") }

        var mounter: OpaquePointer?
        if let err = image_mounter_connect_rsd(adapter, handshake, &mounter) {
            throw consumeError(err, fallback: "Failed to connect to image mounter")
        }
        guard let mounter else { throw makeError("Image mounter handle unavailable") }
        defer { image_mounter_free(mounter) }

        let mountErr = imageData.withUnsafeBytes { imgBuf in
            trustData.withUnsafeBytes { tcBuf in
                manifestData.withUnsafeBytes { manBuf in
                    image_mounter_mount_personalized_rsd(
                        mounter,
                        adapter,
                        handshake,
                        imgBuf.bindMemory(to: UInt8.self).baseAddress,
                        imageData.count,
                        tcBuf.bindMemory(to: UInt8.self).baseAddress,
                        trustData.count,
                        manBuf.bindMemory(to: UInt8.self).baseAddress,
                        manifestData.count,
                        nil,
                        ecid
                    )
                }
            }
        }
        if let mountErr {
            throw consumeError(mountErr, fallback: "Failed to mount Personalized DDI")
        }
    }

    // MARK: - Tunnel & Debug Proxy Helpers

    private func openTunnelWithRetry(hostname: String, log: (String) -> Void) throws -> TunnelHandles {
        var lastError: Error?
        for attempt in 0..<3 {
            do {
                return try createTunnel(hostname: hostname, log: log)
            } catch {
                lastError = error
                if attempt < 2 {
                    Thread.sleep(forTimeInterval: 0.45)
                }
            }
        }
        throw lastError ?? makeError("Failed to establish RemotePairing tunnel")
    }

    private func createTunnel(hostname: String, log: (String) -> Void) throws -> TunnelHandles {
        let pairingURL = LCBuiltInPairingStore.shared.pairingFileURL
        guard FileManager.default.fileExists(atPath: pairingURL.path) else {
            throw makeError("Pairing file not found. Import a pairing file or run On-Device Pairing (iOS 27+) in Built-in JIT Settings.")
        }

        var pairingFile: OpaquePointer?
        if let err = pairingURL.path.withCString({ rp_pairing_file_read($0, &pairingFile) }) {
            throw consumeError(err, fallback: "Failed to read pairing file")
        }
        guard let pairingFile else {
            throw makeError("Pairing file handle was not created")
        }
        defer { rp_pairing_file_free(pairingFile) }

        let targetIP = Self.targetIPAddress
        let resolved = LCRemotePairingPortResolver.resolve(portOverride: Self.portOverride)
        log("Connecting to \(targetIP):\(resolved.port) (\(resolved.source))...")

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        guard targetIP.withCString({ inet_pton(AF_INET, $0, &addr.sin_addr) }) == 1 else {
            throw makeError("Invalid Target IP: \(targetIP)")
        }
        addr.sin_port = resolved.port.bigEndian

        var tunnel = TunnelHandles()
        let ffiErr = hostname.withCString { namePtr in
            withUnsafePointer(to: &addr) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                    tunnel_create_rppairing(
                        sockPtr,
                        socklen_t(MemoryLayout<sockaddr_in>.size),
                        namePtr,
                        pairingFile,
                        nil,
                        nil,
                        &tunnel.adapter,
                        &tunnel.handshake
                    )
                }
            }
        }
        if let ffiErr {
            tunnel.free()
            throw consumeError(ffiErr, fallback: "Failed to create tunnel (check Loopback VPN / LocalDevVPN)")
        }
        guard tunnel.adapter != nil, tunnel.handshake != nil else {
            tunnel.free()
            throw makeError("Tunnel returned empty handles")
        }
        return tunnel
    }

    private func sendCommand(_ command: String, debugProxy: OpaquePointer) throws -> String? {
        guard let handle = debugserver_command_new(command, nil, 0) else {
            throw makeError("Failed to allocate command: \(command)")
        }
        var response: UnsafeMutablePointer<CChar>?
        let err = debug_proxy_send_command(debugProxy, handle, &response)
        debugserver_command_free(handle)

        if let err {
            if let response { idevice_string_free(response) }
            throw consumeError(err, fallback: "Command failed: \(command)")
        }
        defer { if let response { idevice_string_free(response) } }
        return response.map { String(cString: $0) }
    }

    private static func gdbPacket(_ payload: String) -> String {
        let sum = payload.utf8.reduce(UInt8(0)) { $0 &+ $1 }
        return String(format: "$%@#%02x", payload, sum)
    }

    private static func isConfirmedAttach(_ response: String?) -> Bool {
        guard let response else { return false }
        if response == "OK" { return true }
        guard let first = response.first, first == "S" || first == "T" else { return false }
        let hex = response.dropFirst().prefix(2)
        return hex.count == 2 && UInt8(hex, radix: 16) != nil
    }

    private func makeError(_ message: String, code: Int = -1) -> NSError {
        NSError(domain: "AltContainerJIT", code: code, userInfo: [NSLocalizedDescriptionKey: message])
    }

    private func consumeError(_ err: UnsafeMutablePointer<IdeviceFfiError>, fallback: String) -> NSError {
        let code = Int(err.pointee.code)
        let detail = err.pointee.message.flatMap { String(validatingUTF8: $0) } ?? fallback
        idevice_error_free(err)
        let msg = detail == fallback ? fallback : "\(fallback): \(detail)"
        return makeError(msg, code: code)
    }
}
