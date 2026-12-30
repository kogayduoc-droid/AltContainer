//
//  LCTXMJITScriptRunner.swift
//  LiveContainerSwiftUI
//
//  iOS 26+ TXM Universal JIT script runner (JavaScriptCore + debugserver
//  prepare_memory_region + RemotePairing heartbeat keepalive). Enables apps
//  like Husk, Dolphin, MeloNX, UTM, and Geode to allocate TXM executable
//  memory regions while running inside a Multitask LiveProcess.
//

import Foundation
import JavaScriptCore
import idevice

// MARK: - Debug Heartbeat KeepAlive

final class LCDebugHeartbeatKeepAlive {
    private static let defaultInterval: UInt64 = 2
    private static let maxInterval: UInt64 = 3

    private let queue = DispatchQueue(label: "com.altcontainer.jit.heartbeat", qos: .utility)
    private let stateLock = NSLock()
    private let startupSemaphore = DispatchSemaphore(value: 0)
    private let stoppedSemaphore = DispatchSemaphore(value: 0)
    private let connect: () throws -> (client: OpaquePointer, cleanup: () -> Void)
    private var startupError: Error?
    private var stopRequested = false

    init(connect: @escaping () throws -> (client: OpaquePointer, cleanup: () -> Void)) {
        self.connect = connect
    }

    func start() throws {
        startupError = nil
        queue.async { [weak self] in
            self?.run()
        }
        startupSemaphore.wait()
        if let startupError {
            throw startupError
        }
    }

    func stop() {
        stateLock.lock()
        stopRequested = true
        stateLock.unlock()
        _ = stoppedSemaphore.wait(timeout: .now() + .seconds(Int(Self.maxInterval + 1)))
    }

    private func shouldStop() -> Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return stopRequested
    }

    private func run() {
        let client: OpaquePointer
        let cleanup: () -> Void
        do {
            let res = try connect()
            client = res.client
            cleanup = res.cleanup
        } catch {
            startupError = error
            startupSemaphore.signal()
            stoppedSemaphore.signal()
            return
        }

        defer {
            heartbeat_client_free(client)
            cleanup()
            stoppedSemaphore.signal()
        }

        startupSemaphore.signal()
        var interval = Self.defaultInterval

        while !shouldStop() {
            var suggested: UInt64 = 0
            let err = heartbeat_get_marco(client, interval, &suggested)
            if shouldStop() { break }

            if let err {
                let msg = err.pointee.message.flatMap { String(validatingUTF8: $0) } ?? ""
                idevice_error_free(err)
                if msg.contains("HeartbeatSleepyTime") {
                    break
                }
                interval = Self.defaultInterval
                continue
            }

            interval = min(max(suggested, 1), Self.maxInterval)
            if let poloErr = heartbeat_send_polo(client) {
                idevice_error_free(poloErr)
                interval = Self.defaultInterval
            }
        }
    }
}

// MARK: - TXM JIT Page Writer & JSContext Runner

enum LCTXMJITScriptRunner {
    private static let jitPageSize: UInt64 = 16_384

    static var isTXMOS: Bool {
        ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 26
    }

    private static func hexChar(_ v: UInt8) -> UInt8 {
        v < 10 ? (v + 48) : (v + 87)
    }

    private static func fillAddress(into buf: inout [UInt8], at index: Int, address: UInt64) {
        let masks: [UInt64] = [
            0xf00000000, 0x0f0000000, 0x00f000000,
            0x000f00000, 0x0000f0000, 0x00000f000,
            0x000000f00, 0x0000000f0, 0x00000000f,
        ]
        for (offset, mask) in masks.enumerated() {
            let shift = UInt64((masks.count - 1 - offset) * 4)
            buf[index + offset] = hexChar(UInt8((address & mask) >> shift))
        }
    }

    private static func writeChecksum(into buf: inout [UInt8], at startIndex: Int) {
        var sum: UInt8 = 0
        var i = startIndex
        while buf[i] != 35 { // '#'
            sum &+= buf[i]
            i += 1
        }
        buf[i + 1] = hexChar((sum & 0xf0) >> 4)
        buf[i + 2] = hexChar(sum & 0x0f)
    }

    private static func prepareMemoryRegion(
        startAddr: UInt64,
        regionSize: UInt64,
        debugProxy: OpaquePointer,
        context: JSContext?
    ) -> String {
        guard regionSize > 0 else { return "OK" }
        let pageCount = Int(((regionSize - 1) / jitPageSize) + 1)
        var buffer = [UInt8](repeating: 0, count: pageCount * 19)

        var addr = startAddr
        for idx in 0..<pageCount {
            let s = idx * 19
            buffer[s + 0] = 36  // '$'
            buffer[s + 1] = 77  // 'M'
            fillAddress(into: &buffer, at: s + 2, address: addr)
            buffer[s + 11] = 44 // ','
            buffer[s + 12] = 49 // '1'
            buffer[s + 13] = 58 // ':'
            buffer[s + 14] = 54 // '6'
            buffer[s + 15] = 57 // '9'
            buffer[s + 16] = 35 // '#'
            writeChecksum(into: &buffer, at: s + 1)
            addr += jitPageSize
        }

        let batchSize = 128
        for batchStart in stride(from: 0, to: pageCount, by: batchSize) {
            let count = min(batchSize, pageCount - batchStart)
            let byteOffset = batchStart * 19
            let byteCount = count * 19

            let sendErr = buffer.withUnsafeBytes { raw -> UnsafeMutablePointer<IdeviceFfiError>? in
                let base = raw.bindMemory(to: UInt8.self).baseAddress!
                return debug_proxy_send_raw(debugProxy, base.advanced(by: byteOffset), UInt(byteCount))
            }
            if let sendErr {
                let msg = sendErr.pointee.message.flatMap { String(validatingUTF8: $0) } ?? "prepare_memory_region failed"
                idevice_error_free(sendErr)
                if let context {
                    context.exception = JSValue(object: msg, in: context)
                }
                return ""
            }

            for _ in 0..<count {
                var resp: UnsafeMutablePointer<CChar>?
                let readErr = debug_proxy_read_response(debugProxy, &resp)
                if let resp { idevice_string_free(resp) }
                if let readErr {
                    let msg = readErr.pointee.message.flatMap { String(validatingUTF8: $0) } ?? "prepare_memory_region read failed"
                    idevice_error_free(readErr)
                    if let context {
                        context.exception = JSValue(object: msg, in: context)
                    }
                    return ""
                }
            }
        }
        return "OK"
    }

    /// Runs the Universal TXM JIT script (or a custom app script) inside JSContext.
    /// Returns true if the script itself already confirmed detach (`D` -> `OK`).
    static func run(
        script: String,
        pid: Int32,
        debugProxy: OpaquePointer,
        log: @escaping (String) -> Void
    ) -> Bool {
        var didConfirmDetach = false
        guard let context = JSContext() else { return false }

        let getPidFn: @convention(block) () -> Int = {
            Int(pid)
        }

        let sendCommandFn: @convention(block) (String?) -> String = { commandStr in
            guard let commandStr else { return "" }
            guard let cmd = debugserver_command_new(commandStr, nil, 0) else {
                context.exception = JSValue(object: "Failed to allocate command", in: context)
                return ""
            }
            var resp: UnsafeMutablePointer<CChar>?
            let err = debug_proxy_send_command(debugProxy, cmd, &resp)
            debugserver_command_free(cmd)
            if let err {
                let msg = err.pointee.message.flatMap { String(validatingUTF8: $0) } ?? "Command failed"
                idevice_error_free(err)
                if let resp { idevice_string_free(resp) }
                context.exception = JSValue(object: msg, in: context)
                return ""
            }
            let str = resp.map { String(cString: $0) } ?? ""
            if let resp { idevice_string_free(resp) }
            if commandStr == "D", str == "OK" {
                didConfirmDetach = true
            }
            return str
        }

        let prepareRegionFn: @convention(block) (UInt64, UInt64) -> String = { startAddr, size in
            prepareMemoryRegion(startAddr: startAddr, regionSize: size, debugProxy: debugProxy, context: context)
        }

        let logFn: @convention(block) (String) -> Void = { msg in
            log(msg)
        }

        let hasTXMFn: @convention(block) () -> Bool = {
            isTXMOS
        }

        let resumeAppFn: @convention(block) () -> String = {
            ""
        }

        context.setObject(getPidFn, forKeyedSubscript: "get_pid" as NSString)
        context.setObject(sendCommandFn, forKeyedSubscript: "send_command" as NSString)
        context.setObject(prepareRegionFn, forKeyedSubscript: "prepare_memory_region" as NSString)
        context.setObject(logFn, forKeyedSubscript: "log" as NSString)
        context.setObject(hasTXMFn, forKeyedSubscript: "hasTXM" as NSString)
        context.setObject(resumeAppFn, forKeyedSubscript: "resume_app" as NSString)

        _ = context.evaluateScript(script)
        if let exc = context.exception {
            log("JIT script exception: \(exc)")
        }
        return didConfirmDetach
    }

    // StikDebug Universal TXM JIT Script (handles brk #0xf00d CMD_PREPARE_REGION / CMD_DETACH / CMD_NEW_BREAKPOINTS)
    static let universalTXMScript: String = #"""
const CMD_DETACH = 0;
const CMD_PREPARE_REGION = 1;
const CMD_NEW_BREAKPOINTS = 2;
const commands = {
    [CMD_DETACH]: JIT26Detach,
    [CMD_PREPARE_REGION]: JIT26PrepareRegion,
    [CMD_NEW_BREAKPOINTS]: JIT26NewBreakpoints
};
const legacyCommands = {
    [0x68]: JIT26NewBreakpoints,
    [0x69]: JIT26HandleBrk0x69,
    [0xf00d]: JIT26HandleBrk0xf00d
};

let tid, x0, x1, x16, pc;
let detached = false;
let continuesWithSignal = true;
let pid = get_pid();
let attachResponse = send_command(`vAttach;${pid.toString(16)}`);
log(`TXM JIT attached pid=${pid} resp=${attachResponse}`);

let totalBreakpoints = 0;
while (!detached) {
    totalBreakpoints++;
    let brkResponse = send_command(`c`);
    if (!brkResponse || brkResponse.startsWith('W') || brkResponse.startsWith('X')) {
        log(`Target exited: ${brkResponse}`);
        detached = true;
        break;
    }

    let tmpMatch = /T[0-9a-f]+thread:(?<tid>[0-9a-f]+);/.exec(brkResponse);
    tid = tmpMatch ? tmpMatch.groups['tid'] : null;
    tmpMatch = /20:(?<reg>[0-9a-f]{16});/.exec(brkResponse);
    pc = tmpMatch ? tmpMatch.groups['reg'] : null;
    tmpMatch = /10:(?<reg>[0-9a-f]{16});/.exec(brkResponse);
    x16 = tmpMatch ? tmpMatch.groups['reg'] : null;
    if (!tid || !pc || !x16) {
        continue;
    }
    pc = littleEndianHexStringToNumber(pc);
    x16 = littleEndianHexStringToNumber(x16);

    let instructionResponse = send_command(`m${pc.toString(16)},4`);
    if (!instructionResponse || instructionResponse.length < 8) {
        continue;
    }
    let instrU32 = littleEndianHexToU32(instructionResponse);

    if ((instrU32 & 0xFFE0001F) >>> 0 != 0xD4200000) {
        if (continuesWithSignal) {
            let signum = /^T(?<sig>[a-z0-9;]{2})/.exec(brkResponse);
            signum = signum ? signum.groups['sig'] : null;
            if (signum) {
                send_command(`vCont;S${signum}:${tid}`);
            }
        }
        continue;
    }

    let brkImmediate = extractBrkImmediate(instrU32);
    if (legacyCommands[brkImmediate] != undefined) {
        tmpMatch = /00:(?<reg>[0-9a-f]{16});/.exec(brkResponse);
        x0 = tmpMatch ? tmpMatch.groups['reg'] : null;
        tmpMatch = /01:(?<reg>[0-9a-f]{16});/.exec(brkResponse);
        x1 = tmpMatch ? tmpMatch.groups['reg'] : null;
        if (!x0 || !x1) {
            continue;
        }
        x0 = littleEndianHexStringToNumber(x0);
        x1 = littleEndianHexStringToNumber(x1);

        let pcPlus4 = numberToLittleEndianHexString(pc + 4n);
        send_command(`P20=${pcPlus4};thread:${tid};`);

        const command = legacyCommands[brkImmediate];
        command(brkResponse);
    }
}

function JIT26Detach() {
    send_command(`D`);
    detached = true;
}

function JIT26NewBreakpoints(brkResponse) {
    let memResponse = send_command(`m${x0.toString(16)},${x1}`);
    let scriptText = hexToAscii(memResponse);
    try {
        eval(scriptText);
    } catch (err) {
        log(`Custom JIT script error: ${err}`);
    }
}

function JIT26HandleBrk0x69(brkResponse) {
    send_command(`P0=E0000069;thread:${tid};`);
}

function JIT26HandleBrk0xf00d(brkResponse) {
    const command = commands[x16];
    if (command !== undefined) {
        command(brkResponse);
    }
}

function JIT26PrepareRegion(brkResponse) {
    if (x0 == 0n && x1 == 0n) {
        return;
    }

    let jitPageAddress = x0;
    if (x0 == 0n) {
        let requestRXResponse = send_command(`_M${x1.toString(16)},rx`);
        if (!requestRXResponse || requestRXResponse.length === 0) {
            log(`Failed to allocate RX memory`);
            return;
        }
        jitPageAddress = BigInt(`0x${requestRXResponse}`);
    }

    prepare_memory_region(jitPageAddress, x1);
    send_command(`P0=${numberToLittleEndianHexString(jitPageAddress)};thread:${tid};`);
}

function littleEndianHexStringToNumber(hexStr) {
    const bytes = [];
    for (let i = 0; i < hexStr.length; i += 2) {
        bytes.push(parseInt(hexStr.substr(i, 2), 16));
    }
    let num = 0n;
    for (let i = 4; i >= 0; i--) {
        num = (num << 8n) | BigInt(bytes[i]);
    }
    return num;
}

function numberToLittleEndianHexString(num) {
    const bytes = [];
    for (let i = 0; i < 5; i++) {
        bytes.push(Number(num & 0xFFn));
        num >>= 8n;
    }
    while (bytes.length < 8) {
        bytes.push(0);
    }
    return bytes.map(b => b.toString(16).padStart(2, '0')).join('');
}

function littleEndianHexToU32(hexStr) {
    return parseInt(hexStr.match(/../g).reverse().join(''), 16);
}

function extractBrkImmediate(u32) {
    return (u32 >> 5) & 0xFFFF;
}

function hexToAscii(hexStr) {
    let str = '';
    for (let i = 0; i < hexStr.length; i += 2) {
        const byte = parseInt(hexStr.substr(i, 2), 16);
        if (byte === 0) break;
        str += String.fromCharCode(byte);
    }
    return str;
}
"""#
}
