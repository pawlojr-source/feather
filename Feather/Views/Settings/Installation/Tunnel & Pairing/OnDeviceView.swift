//
//  OnDeviceView.swift
//  Kwill
//

import SwiftUI
import NimbleViews
import NimbleExtensions
import IDeviceSwift

// MARK: - View
/// Setup for the On-Device method: a VPN that leads back to this iPhone, and a pairing
/// Kwill makes itself.
struct OnDeviceView: View {
	let onUseServer: () -> Void
	
	@ObservedObject private var _pairing = OnDevicePairing.shared
	@ObservedObject private var _vpn = KwillVPN.shared
	@State private var _isReachable: Bool?
	@State private var _isChecking = false
	@State private var _hasLocalDevVPN = false
	@State private var _isRemovePresenting = false
	
	// MARK: Body
	var body: some View {
		Group {
			Section {
				HStack(spacing: 8) {
					LocalSetupRow(
						number: 1,
						title: KwillVPN.isAvailable ? .localized("Allow Kwill's VPN") : .localized("Connect a Local VPN"),
						state: _isReachable == true || _vpn.isAllowed ? .done : .current,
						isWorking: _isChecking,
						detail: _vpnDetail
					) {
						if KwillVPN.isAvailable {
							_testVPN()
						} else if _hasLocalDevVPN {
							LocalVPN.openApp()
						} else {
							_check()
						}
					}
					VPNHelpButton(onUseServer: onUseServer)
				}
				
				LocalSetupRow(
					number: 2,
					title: .localized("Pair This iPhone"),
					state: _pairing.isPaired && !_pairing.isRunning ? .done : (OnDevicePairing.isSupported ? .current : .locked),
					isWorking: _pairing.isRunning,
					detail: .localized("Join Wi-Fi, then tap to start. Allow Notifications and Local Network if iOS asks.")
				) {
					_pairing.start()
				}
				
				_progress
			} header: {
				Text(.localized("Setup"))
			} footer: {
				Text(.localized("Pairing only happens once. It's kept on this iPhone and left out of backups."))
			}
			
			if _pairing.isPaired, !_pairing.isRunning {
				Section {
					Button(.localized("Pair Again"), systemImage: "arrow.clockwise") {
						_pairing.start()
					}
					Button(.localized("Remove Pairing"), systemImage: "trash", role: .destructive) {
						_isRemovePresenting = true
					}
				}
			}
		}
		.alert(.localized("Remove Pairing"), isPresented: $_isRemovePresenting) {
			Button(.localized("Remove"), role: .destructive) {
				_pairing.removePairing()
			}
			Button(.localized("Cancel"), role: .cancel) {}
		} message: {
			Text(.localized("Kwill won't be able to install with On-Device until you pair again."))
		}
		.task {
			await _vpn.refresh()
		}
		.onAppear {
			_pairing.refresh()
			_hasLocalDevVPN = LocalVPN.hasApp
			_check()
		}
		.onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
			_check()
		}
	}
	
	private var _vpnDetail: String {
		if KwillVPN.isAvailable {
			return .localized("Tap to allow and test it. It only connects this iPhone to itself, and Kwill turns it on just while it installs.")
		}
		return _hasLocalDevVPN
			? .localized("Tap to turn on LocalDevVPN.")
			: .localized("Turn it on, then tap to check again. Tap the info button if you don't have one.")
	}
	
	private func _testVPN() {
		guard !_isChecking else { return }
		_isChecking = true
		Task { @MainActor in
			defer { _isChecking = false }
			do {
				try await KwillVPN.shared.connect()
				_isReachable = await Task.detached { HeartbeatManager.shared.isTunnelReachable() }.value
			} catch {
				UIAlertController.showAlertWithOk(title: .localized("VPN"), message: error.localizedDescription)
			}
		}
	}
	
	/// What to do in Settings while Kwill waits
	@ViewBuilder
	private var _progress: some View {
		switch _pairing.stage {
		case .idle, .starting:
			EmptyView()
		case .waiting(let code):
			VStack(alignment: .leading, spacing: 8) {
				Text(.localized("Your Code"))
					.font(.footnote)
					.foregroundColor(.secondary)
				Text(verbatim: "\(code.prefix(3)) \(code.suffix(3))")
					.font(.system(.largeTitle, design: .monospaced).weight(.semibold))
					.accessibilityLabel(code.map(String.init).joined(separator: " "))
				Text(.localized("Remember it, then open Settings, Privacy & Security, Developer Mode. Tap the option to pair with Kwill and type it in."))
					.font(.footnote)
				if let note = _pairing.note {
					Text(verbatim: note)
						.font(.footnote)
						.foregroundColor(.secondary)
				}
			}
			Button(.localized("Copy Code"), systemImage: "doc.on.doc") {
				UIPasteboard.general.setItems(
					[[UIPasteboard.typeAutomatic: code]],
					options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(300)]
				)
			}
			_cancelButton
		case .failed(let message):
			Text(verbatim: message)
				.font(.footnote)
				.foregroundColor(.red)
		}
	}
	
	private var _cancelButton: some View {
		Button(.localized("Cancel"), role: .cancel) {
			_pairing.cancel()
		}
	}
	
	private func _check() {
		guard !_isChecking else { return }
		_isChecking = true
		Task { @MainActor in
			_isReachable = await Task.detached { HeartbeatManager.shared.isTunnelReachable() }.value
			_isChecking = false
		}
	}
}
