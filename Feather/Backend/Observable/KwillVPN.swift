//
//  KwillVPN.swift
//  Kwill
//

import Foundation
import NetworkExtension
import UIKit

/// Kwill's own local VPN. It only leads back to this iPhone, and Kwill turns it on
/// while it installs with On-Device or iDevice, so no other VPN app is needed.
@MainActor
final class KwillVPN: ObservableObject {
	static let shared = KwillVPN()
	
	enum Failure: LocalizedError {
		case unavailable
		case didNotConnect
		
		var errorDescription: String? {
			switch self {
			case .unavailable:
				.localized("This copy of Kwill was signed without its VPN.")
			case .didNotConnect:
				.localized("Kwill's VPN didn't connect. Another VPN may be in the way.")
			}
		}
	}
	
	/// The extension's identifier, which changes along with Kwill's when it's signed
	private static let _extensionID: String? = {
		guard
			let folder = Bundle.main.builtInPlugInsURL,
			let info = NSDictionary(contentsOf: folder.appendingPathComponent("KwillTunnel.appex/Info.plist"))
		else {
			return nil
		}
		return info["CFBundleIdentifier"] as? String
	}()
	
	/// Whether this copy has the VPN and was signed with Apple's permission to use it
	static let isAvailable: Bool = {
		guard
			_extensionID != nil,
			let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
			let granted = CertificateReader(url).decoded?.Entitlements?["com.apple.developer.networking.networkextension"]?.value as? [Any]
		else {
			return false
		}
		return granted.contains { ($0 as? String)?.hasPrefix("packet-tunnel-provider") == true }
	}()
	
	/// Whether iOS was already asked to allow it
	@Published private(set) var isAllowed = false
	
	private var _manager: NETunnelProviderManager?
	private var _watcher: Task<Void, Never>?
	private var _backgroundTask: UIBackgroundTaskIdentifier = .invalid
	
	func refresh() async {
		guard Self.isAvailable else { return }
		let manager = try? await NETunnelProviderManager.loadAllFromPreferences().first
		isAllowed = manager != nil
	}
	
	/// Turns it on and waits until it's connected. The first time, iOS asks for permission.
	func connect() async throws {
		guard Self.isAvailable, let extensionID = Self._extensionID else { throw Failure.unavailable }
		
		// the last one's countdown shouldn't turn this one off
		_watcher?.cancel()
		
		// The first try can fail for no lasting reason, such as right after Kwill was
		// updated or another VPN was on, and the next one works.
		var problem: Error = Failure.didNotConnect
		for _ in 1...3 {
			// read again every time, because iOS refuses to start an outdated one
			let manager = try await _loadManager(for: extensionID)
			_manager = manager
			isAllowed = true
			do {
				if try await _start(manager.connection) {
					turnOffWhenIdle()
					return
				}
				problem = Failure.didNotConnect
			} catch let error as CancellationError {
				throw error
			} catch {
				problem = error
			}
			manager.connection.stopVPNTunnel()
			try await Task.sleep(nanoseconds: 500_000_000)
		}
		throw problem
	}
	
	/// One try. False when it stopped by itself or took too long.
	private func _start(_ connection: NEVPNConnection) async throws -> Bool {
		// one that's still turning off ignores being started
		let settled = Date().addingTimeInterval(5)
		while connection.status == .disconnecting, Date() < settled {
			try await Task.sleep(nanoseconds: 100_000_000)
		}
		if connection.status == .connected { return true }
		
		try connection.startVPNTunnel()
		let started = Date()
		var hasBegun = false
		while Date().timeIntervalSince(started) < 7 {
			switch connection.status {
			case .connected:
				return true
			case .disconnected, .invalid:
				if hasBegun || Date().timeIntervalSince(started) > 2 { return false }
			default:
				hasBegun = true
			}
			try await Task.sleep(nanoseconds: 100_000_000)
		}
		return false
	}
	
	private func _loadManager(for extensionID: String) async throws -> NETunnelProviderManager {
		let manager = try await NETunnelProviderManager.loadAllFromPreferences().first ?? NETunnelProviderManager()
		let current = manager.protocolConfiguration as? NETunnelProviderProtocol
		
		// saving can ask for permission, so only do it when something is different
		if current?.providerBundleIdentifier != extensionID || !manager.isEnabled {
			let settings = NETunnelProviderProtocol()
			settings.providerBundleIdentifier = extensionID
			settings.serverAddress = .localized("This iPhone")
			manager.protocolConfiguration = settings
			manager.localizedDescription = "Kwill"
			manager.isEnabled = true
			try await manager.saveToPreferences()
			// iOS refuses to start one that wasn't read again after saving
			try await manager.loadFromPreferences()
		}
		return manager
	}
	
	/// Turns it off and waits until it's really gone. iOS can't replace Kwill while this
	/// is running, because it's part of Kwill. It may be left over from an earlier launch,
	/// so this asks iOS instead of relying on `connect()` having been called.
	func disconnect() async {
		guard Self.isAvailable else { return }
		_watcher?.cancel()
		let saved = try? await NETunnelProviderManager.loadAllFromPreferences().first
		guard let connection = (saved ?? _manager)?.connection else { return }
		
		connection.stopVPNTunnel()
		let giveUp = Date().addingTimeInterval(5)
		while connection.status != .disconnected, connection.status != .invalid, Date() < giveUp {
			try? await Task.sleep(nanoseconds: 200_000_000)
		}
	}
	
	/// Closing Kwill in the middle of something leaves its VPN on, so this runs at launch.
	func turnOffLeftover() async {
		guard
			Self.isAvailable,
			let saved = try? await NETunnelProviderManager.loadAllFromPreferences().first,
			_manager == nil,
			saved.connection.status != .disconnected, saved.connection.status != .invalid
		else {
			return
		}
		_manager = saved
		// waits first, in case something is about to install
		turnOffWhenIdle()
	}
	
	/// Other VPNs can't run at the same time, so this one leaves a few seconds after the
	/// last install. Also called when an install ends, while Kwill is still sure to be awake.
	func turnOffWhenIdle() {
		guard let connection = _manager?.connection else { return }
		_watcher?.cancel()
		_stayAwake()
		_watcher = Task { @MainActor [weak self] in
			var idleSeconds = 0
			while idleSeconds < 3 {
				try? await Task.sleep(nanoseconds: 1_000_000_000)
				guard !Task.isCancelled else { return }
				let isWorking = AppActivityCenter.shared.activities.contains { activity in
					if case .needsYou = activity.stage { return false }
					return !activity.isSettled
				}
				idleSeconds = isWorking ? 0 : idleSeconds + 1
				if idleSeconds == 1 {
					self?._stayAwake()
				}
			}
			connection.stopVPNTunnel()
			// long enough for the request to reach iOS
			try? await Task.sleep(nanoseconds: 500_000_000)
			guard !Task.isCancelled else { return }
			self?._letSleep()
		}
	}
	
	/// iOS pauses Kwill soon after another app is opened. Paused, it couldn't turn the VPN
	/// off, and it would stay on until Kwill was opened again.
	private func _stayAwake() {
		guard _backgroundTask == .invalid else { return }
		_backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "Kwill VPN") { [weak self] in
			MainActor.assumeIsolated {
				self?._letSleep()
			}
		}
	}
	
	private func _letSleep() {
		guard _backgroundTask != .invalid else { return }
		UIApplication.shared.endBackgroundTask(_backgroundTask)
		_backgroundTask = .invalid
	}
}
