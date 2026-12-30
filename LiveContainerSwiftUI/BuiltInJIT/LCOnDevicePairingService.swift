//
//  LCOnDevicePairingService.swift
//  LiveContainerSwiftUI
//
//  On-device RemotePairing host for iOS/iPadOS 27+: advertises
//  `_remotepairing-pairable-host._tcp.` over Bonjour so the user can pair
//  directly in Settings → Privacy & Security → Developer Mode without a PC.
//

import Darwin
import Foundation
import Network
import UIKit
import idevice

enum LCOnDevicePairingPhase: Equatable {
    case idle
    case waitingForSettings
    case pairing
    case success(deviceName: String)
    case failed(String)

    var isRunning: Bool {
        switch self {
        case .waitingForSettings, .pairing:
            return true
        default:
            return false
        }
    }
}

@MainActor
final class LCOnDevicePairingService: ObservableObject {
    static let shared = LCOnDevicePairingService()

    @Published private(set) var phase: LCOnDevicePairingPhase = .idle

    let hostname = "AltContainer"

    private let localNetwork = LCLocalNetworkProbe()
    private var netService: NetService?
    private var listenerFD: Int32 = -1
    private var operationID: UUID?
    private var backgroundTaskID: UIBackgroundTaskIdentifier = .invalid

    private init() {}

    func startLocalPairing() {
        guard !phase.isRunning else { return }
        let opID = UUID()
        operationID = opID
        phase = .waitingForSettings
        beginBackgroundTask()

        Task {
            let allowed = await localNetwork.request()
            guard self.operationID == opID else { return }
            guard allowed else {
                self.cleanup()
                self.phase = .failed("Cần cấp quyền Mạng cục bộ (Local Network) trong Cài đặt iOS rồi thử lại.")
                return
            }
            self.runPairingLoop(operationID: opID)
        }
    }

    func cancel() {
        operationID = nil
        cleanup()
        phase = .idle
    }

    func reset() {
        guard !phase.isRunning else { return }
        phase = .idle
    }

    private func cleanup() {
        netService?.stop()
        netService = nil
        if listenerFD >= 0 {
            Darwin.shutdown(listenerFD, SHUT_RDWR)
            Darwin.close(listenerFD)
            listenerFD = -1
        }
        endBackgroundTask()
    }

    private func beginBackgroundTask() {
        endBackgroundTask()
        backgroundTaskID = UIApplication.shared.beginBackgroundTask(withName: "AltContainerOnDevicePairing") { [weak self] in
            Task { @MainActor in
                self?.endBackgroundTask()
            }
        }
    }

    private func endBackgroundTask() {
        guard backgroundTaskID != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTaskID)
        backgroundTaskID = .invalid
    }

    private func runPairingLoop(operationID: UUID) {
        let hostName = self.hostname
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Self.performPairing(
                hostname: hostName,
                onListenerReady: { fd, serviceID, txt in
                    DispatchQueue.main.sync {
                        guard self.operationID == operationID else { return false }
                        self.listenerFD = Darwin.dup(fd)
                        let svc = NetService(
                            domain: "",
                            type: "_remotepairing-pairable-host._tcp.",
                            name: serviceID,
                            port: Int32(Self.listenerPort(fd))
                        )
                        svc.setTXTRecord(NetService.data(fromTXTRecord: txt))
                        self.netService = svc
                        svc.publish()
                        return true
                    }
                },
                onPeerConnected: {
                    DispatchQueue.main.sync {
                        guard self.operationID == operationID else { return false }
                        self.phase = .pairing
                        return true
                    }
                },
                isActive: {
                    DispatchQueue.main.sync { self.operationID == operationID }
                }
            )

            DispatchQueue.main.async {
                guard self.operationID == operationID else { return }
                self.operationID = nil
                self.cleanup()
                switch result {
                case .success(let name):
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                    self.phase = .success(deviceName: name)
                case .failure(let msg):
                    UINotificationFeedbackGenerator().notificationOccurred(.error)
                    self.phase = .failed(msg)
                }
            }
        }
    }

    private enum PairingResult {
        case success(String)
        case failure(String)
    }

    nonisolated private static func performPairing(
        hostname: String,
        onListenerReady: (Int32, String, [String: Data]) -> Bool,
        onPeerConnected: () -> Bool,
        isActive: () -> Bool
    ) -> PairingResult {
        var host: OpaquePointer?
        var serviceIDPtr: UnsafeMutablePointer<CChar>?
        var txtPtr: UnsafeMutablePointer<UInt8>?
        var txtLen: UInt = 0
        var altIRK = [UInt8](repeating: 0, count: 16)

        let prepErr = altIRK.withUnsafeMutableBufferPointer { irkBuf in
            hostname.withCString { namePtr in
                "Mac17,7".withCString { modelPtr in
                    pairable_host_prepare(
                        namePtr,
                        modelPtr,
                        true,
                        &host,
                        &serviceIDPtr,
                        &txtPtr,
                        &txtLen,
                        irkBuf.baseAddress
                    )
                }
            }
        }
        if let prepErr {
            return .failure(consumeError(prepErr, fallback: "Failed to prepare pairing host"))
        }
        guard let host, let serviceIDPtr, let txtPtr else {
            pairable_host_free(host)
            idevice_string_free(serviceIDPtr)
            idevice_data_free(txtPtr, UInt(txtLen))
            return .failure("Pairing host did not return Bonjour data.")
        }
        defer {
            pairable_host_free(host)
            idevice_string_free(serviceIDPtr)
            idevice_data_free(txtPtr, UInt(txtLen))
        }

        let serviceID = String(cString: serviceIDPtr)
        let txtData = Data(bytes: txtPtr, count: Int(txtLen))
        guard let txt = bonjourTXT(from: txtData) else {
            return .failure("Invalid Bonjour TXT payload.")
        }

        let listener: Int32
        do {
            listener = try makeListener()
        } catch {
            return .failure("Failed to open listener socket: \(error.localizedDescription)")
        }
        defer { Darwin.close(listener) }

        guard onListenerReady(listener, serviceID, txt) else {
            return .failure("Pairing cancelled.")
        }

        let conn = Darwin.accept(listener, nil, nil)
        guard conn >= 0 else {
            return .failure(errno == EBADF ? "Pairing cancelled." : "Accept failed: \(String(cString: strerror(errno)))")
        }
        defer { Darwin.close(conn) }

        guard onPeerConnected() else {
            return .failure("Pairing cancelled.")
        }

        var peer: UnsafeMutablePointer<RpPairingPeerDeviceC>?
        var pairingFile: OpaquePointer?
        let acceptErr = pairable_host_accept_fd(host, conn, { _, _ in }, nil, &peer, &pairingFile)
        if let acceptErr {
            return .failure(consumeError(acceptErr, fallback: "Pairing handshake failed"))
        }
        guard let pairingFile else {
            rppairing_peer_device_free(peer)
            return .failure("No pairing file returned.")
        }
        defer {
            rp_pairing_file_free(pairingFile)
            rppairing_peer_device_free(peer)
        }

        guard isActive() else { return .failure("Pairing cancelled.") }

        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("altcontainer-pair-\(UUID().uuidString).plist")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        if let writeErr = tempURL.path.withCString({ rp_pairing_file_write(pairingFile, $0) }) {
            return .failure(consumeError(writeErr, fallback: "Failed to write pairing file"))
        }

        do {
            try LCBuiltInPairingStore.shared.replacePairingFile(with: tempURL)
        } catch {
            return .failure("Failed to save pairing file: \(error.localizedDescription)")
        }

        let name = peer?.pointee.name.flatMap { String(validatingUTF8: $0) } ?? UIDevice.current.name
        return .success(name.isEmpty ? UIDevice.current.name : name)
    }

    nonisolated private static func makeListener() throws -> Int32 {
        let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw POSIXError(.EIO) }
        var reuse: Int32 = 1
        _ = Darwin.setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr = in_addr(s_addr: INADDR_ANY)

        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bound == 0, Darwin.listen(fd, 1) == 0 else {
            let err = POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            Darwin.close(fd)
            throw err
        }
        return fd
    }

    nonisolated private static func listenerPort(_ fd: Int32) -> UInt16 {
        var addr = sockaddr_in()
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        let ok = withUnsafeMutablePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.getsockname(fd, $0, &len)
            }
        }
        return ok == 0 ? UInt16(bigEndian: addr.sin_port) : 0
    }

    nonisolated private static func bonjourTXT(from data: Data) -> [String: Data]? {
        guard let plist = try? PropertyListSerialization.propertyList(from: data, format: nil),
              let dict = plist as? [String: Any] else { return nil }
        return dict.reduce(into: [:]) { acc, entry in
            if let s = entry.value as? String {
                acc[entry.key] = Data(s.utf8)
            } else if let d = entry.value as? Data {
                acc[entry.key] = d
            } else if let n = entry.value as? NSNumber {
                acc[entry.key] = Data(n.stringValue.utf8)
            }
        }
    }

    nonisolated private static func consumeError(_ err: UnsafeMutablePointer<IdeviceFfiError>, fallback: String) -> String {
        let msg = err.pointee.message.flatMap { String(validatingUTF8: $0) } ?? fallback
        idevice_error_free(err)
        return msg
    }
}

@MainActor
private final class LCLocalNetworkProbe {
    private var browser: NWBrowser?
    private var listener: NWListener?
    private var continuation: CheckedContinuation<Bool, Never>?

    func request() async -> Bool {
        await withCheckedContinuation { continuation in
            self.continuation = continuation
            let params = NWParameters.tcp
            params.includePeerToPeer = true

            let listener = try? NWListener(using: params)
            listener?.service = NWListener.Service(name: "AltContainerPairingProbe", type: "_stikpairprobe._tcp")
            listener?.newConnectionHandler = { $0.cancel() }
            listener?.stateUpdateHandler = { [weak self] state in
                if case .failed = state {
                    Task { @MainActor in self?.finish(false) }
                }
            }
            self.listener = listener

            let browser = NWBrowser(for: .bonjour(type: "_stikpairprobe._tcp", domain: nil), using: params)
            browser.stateUpdateHandler = { [weak self] state in
                if case .failed = state {
                    Task { @MainActor in self?.finish(false) }
                }
            }
            browser.browseResultsChangedHandler = { [weak self] results, _ in
                if !results.isEmpty {
                    Task { @MainActor in self?.finish(true) }
                }
            }
            self.browser = browser

            listener?.start(queue: .main)
            browser.start(queue: .main)

            DispatchQueue.main.asyncAfter(deadline: .now() + 25) { [weak self] in
                self?.finish(false)
            }
        }
    }

    private func finish(_ authorized: Bool) {
        guard let continuation else { return }
        self.continuation = nil
        browser?.cancel()
        browser = nil
        listener?.cancel()
        listener = nil
        continuation.resume(returning: authorized)
    }
}
