//
//  LCBuiltInJITSettingsView.swift
//  LiveContainerSwiftUI
//
//  Settings screen for Built-in JIT (idevice RemotePairing + automatic DDI
//  mounting) and iOS 27+ On-Device Pairing without a PC.
//

import SwiftUI
import UIKit

struct LCBuiltInJITSettingsView: View {
    @ObservedObject private var pairingStore = LCBuiltInPairingStore.shared
    @ObservedObject private var pairingService = LCOnDevicePairingService.shared

    @AppStorage(LCBuiltInJITEngine.targetIPKey, store: LCUtils.appGroupUserDefault)
    private var targetIP: String = LCBuiltInJITEngine.defaultTargetIP

    @AppStorage(LCBuiltInJITEngine.portOverrideKey, store: LCUtils.appGroupUserDefault)
    private var portOverride: String = ""

    @AppStorage("LCBuiltInJITAutoEnable", store: LCUtils.appGroupUserDefault)
    private var autoEnableJIT: Bool = true

    @State private var isTesting = false
    @State private var isEnablingSelf = false
    @State private var statusLog: String = ""
    @State private var alertMessage: String = ""
    @State private var showAlert: Bool = false
    @State private var jitActiveNow: Bool = LCBuiltInJITEngine.isJITEnabledOnSelf()

    var body: some View {
        Form {
            // MARK: - Status Section
            Section {
                Toggle("Tự động bật JIT khi mở app", isOn: $autoEnableJIT)

                HStack {
                    Text("Pairing File")
                    Spacer()
                    Text(pairingStore.hasPairingFile ? "Đã sẵn sàng" : "Chưa có")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(pairingStore.hasPairingFile ? .green : .orange)
                }

                if pairingStore.hasPairingFile && !pairingStore.pairingFileDescription.isEmpty {
                    HStack {
                        Text("Cập nhật lúc")
                        Spacer()
                        Text(pairingStore.pairingFileDescription)
                            .foregroundColor(.secondary)
                    }
                }

                HStack {
                    Text("Trạng thái JIT hiện tại")
                    Spacer()
                    Text(jitActiveNow ? "Đang bật (CS_DEBUGGED)" : "Chưa bật")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(jitActiveNow ? .green : .secondary)
                }
            } header: {
                Text("Trạng thái Built-in JIT")
            } footer: {
                Text("Tự động kích hoạt Built-in JIT khi mở AltContainer (cần đã có Pairing File và bật Loopback VPN).")
            }

            // MARK: - On-Device Pairing (iOS 27+)
            Section {
                if pairingService.phase.isRunning {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text(pairingService.phase == .pairing
                                 ? "Đang ghép nối với thiết bị…"
                                 : "Đang chờ kết nối từ Cài đặt iOS…")
                                .font(.subheadline.weight(.semibold))
                        }

                        Text("Mở Cài đặt iOS → Quyền riêng tư & Bảo mật → Chế độ nhà phát triển → Ghép nối với \"\(pairingService.hostname)\".")
                            .font(.caption)
                            .foregroundColor(.secondary)

                        HStack(spacing: 12) {
                            Button("Mở Cài đặt iOS") {
                                if let url = URL(string: UIApplication.openSettingsURLString) {
                                    UIApplication.shared.open(url)
                                }
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)

                            Button("Huỷ", role: .cancel) {
                                pairingService.cancel()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                        .padding(.top, 2)
                    }
                    .padding(.vertical, 4)
                } else {
                    Button {
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        pairingService.startLocalPairing()
                    } label: {
                        Label("Pair trực tiếp trên máy (iOS 27+)", systemImage: "iphone.radiowaves.left.and.right")
                    }
                }

                if case .success(let deviceName) = pairingService.phase {
                    Label("Đã pair thành công với \(deviceName)!", systemImage: "checkmark.circle.fill")
                        .foregroundColor(.green)
                        .font(.subheadline)
                } else if case .failed(let message) = pairingService.phase {
                    Text(message)
                        .foregroundColor(.red)
                        .font(.caption)
                }
            } header: {
                Text("Pairing trực tiếp (Không cần PC)")
            } footer: {
                Text("Hỗ trợ iOS / iPadOS 27 trở lên. Với iOS 17.4 – 26, hãy nhập file pairing từ máy tính ở mục bên dưới.")
            }

            // MARK: - Manual Pairing File Import
            Section {
                Button {
                    LCPairingFilePickerPresenter.shared.presentPicker { result in
                        switch result {
                        case .success:
                            alertMessage = "Đã nhập file Pairing thành công!"
                            showAlert = true
                        case .failure(let error):
                            alertMessage = "Không thể nhập file Pairing: \(error.localizedDescription)"
                            showAlert = true
                        }
                    }
                } label: {
                    Label("Nhập file Pairing (.mobiledevicepairing)", systemImage: "doc.badge.plus")
                }

                if pairingStore.hasPairingFile {
                    Button(role: .destructive) {
                        pairingStore.removePairingFile()
                    } label: {
                        Label("Xoá file Pairing", systemImage: "trash")
                    }
                }
            } header: {
                Text("File Pairing thủ công (iOS 17.4+)")
            }

            // MARK: - Tunnel & DDI Controls
            Section {
                HStack {
                    Text("Target IP")
                    Spacer()
                    TextField(LCBuiltInJITEngine.defaultTargetIP, text: $targetIP)
                        .multilineTextAlignment(.trailing)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .keyboardType(.numbersAndPunctuation)
                }

                HStack {
                    Text("Port (Tuỳ chọn)")
                    Spacer()
                    TextField("Tự động (Bonjour)", text: $portOverride)
                        .multilineTextAlignment(.trailing)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .keyboardType(.numberPad)
                }

                Button {
                    runConnectionTest()
                } label: {
                    HStack {
                        Label("Kiểm tra kết nối & Mount DDI", systemImage: "antenna.radiowaves.left.and.right")
                        Spacer()
                        if isTesting {
                            ProgressView()
                        }
                    }
                }
                .disabled(isTesting || isEnablingSelf || !pairingStore.hasPairingFile)

                Button {
                    runSelfJITTest()
                } label: {
                    HStack {
                        Label("Bật JIT ngay cho Alt Container", systemImage: "bolt.fill")
                        Spacer()
                        if isEnablingSelf {
                            ProgressView()
                        }
                    }
                }
                .disabled(isTesting || isEnablingSelf || !pairingStore.hasPairingFile)
            } header: {
                Text("Kết nối Loopback & DDI")
            }

            if !statusLog.isEmpty {
                Section("Nhật ký") {
                    Text(statusLog)
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundColor(.secondary)
                        .textSelection(.enabled)
                }
            }
        }
        .navigationTitle("Built-in JIT")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            pairingStore.refreshStatus()
            jitActiveNow = LCBuiltInJITEngine.isJITEnabledOnSelf()
        }
        .alert("Built-in JIT", isPresented: $showAlert) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(alertMessage)
        }
    }

    private func appendLog(_ line: String) {
        DispatchQueue.main.async {
            if statusLog.isEmpty {
                statusLog = line
            } else {
                statusLog += "\n" + line
            }
        }
    }

    private func runConnectionTest() {
        isTesting = true
        statusLog = ""
        Task {
            do {
                let summary = try await LCBuiltInJITEngine.shared.testConnection { msg in
                    appendLog(msg)
                }
                await MainActor.run {
                    appendLog("✓ \(summary)")
                    isTesting = false
                }
            } catch {
                await MainActor.run {
                    appendLog("✗ \(error.localizedDescription)")
                    isTesting = false
                }
            }
        }
    }

    private func runSelfJITTest() {
        isEnablingSelf = true
        statusLog = ""
        Task {
            do {
                let ok = try await LCBuiltInJITEngine.shared.enableJITForSelf { msg in
                    appendLog(msg)
                }
                await MainActor.run {
                    jitActiveNow = LCBuiltInJITEngine.isJITEnabledOnSelf() || ok
                    isEnablingSelf = false
                }
            } catch {
                await MainActor.run {
                    appendLog("✗ \(error.localizedDescription)")
                    jitActiveNow = LCBuiltInJITEngine.isJITEnabledOnSelf()
                    isEnablingSelf = false
                }
            }
        }
    }
}
