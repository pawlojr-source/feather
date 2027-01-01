//
//  TVManager.swift
//  Kwill
//

import Foundation
import IDeviceSwift
import NimbleExtensions
import OSLog
import UIKit

/// The paired Apple TVs, and installing apps on them.
@MainActor
final class TVManager: ObservableObject {
	static let shared = TVManager()
	
	struct Job {
		enum Step: Equatable {
			case working(String)
			case sending(Double)
			case installing(Double)
			case failed(String)
		}
		
		let appUUID: String
		let deviceName: String
		var step: Step
		
		var isWorking: Bool {
			if case .failed = step { false } else { true }
		}
	}
	
	/// An app that was installed from here
	struct Installed: Codable {
		let deviceName: String
		/// When it stops opening
		let end: Date
	}
	
	private struct Saved: Codable {
		var devices: [TVDevice] = []
		/// By the app's UUID in the Library
		var installed: [String: Installed] = [:]
	}
	
	@Published private var _saved = Saved()
	/// One at a time, and the last one if it went wrong
	@Published private(set) var job: Job?
	private var _background: UIBackgroundTaskIdentifier = .invalid
	
	var devices: [TVDevice] { _saved.devices }
	var isWorking: Bool { job?.isWorking == true }
	
	private static var _file: URL { TVDevice.folder.appendingPathComponent("devices.json") }
	private static var _profiles: URL { TVDevice.folder.appendingPathComponent("Profiles", isDirectory: true) }
	
	private init() {
		if let data = try? Data(contentsOf: Self._file), let saved = try? JSONDecoder().decode(Saved.self, from: data) {
			_saved = saved
		}
	}
	
	// MARK: Devices
	
	func add(_ device: TVDevice) throws {
		_saved.devices.removeAll { $0.udid == device.udid }
		_saved.devices.append(device)
		try _save()
	}
	
	/// Forgets a TV. tvOS keeps its own side until it's removed there.
	func remove(_ device: TVDevice) {
		_saved.devices.removeAll { $0.udid == device.udid }
		try? FileManager.default.removeItem(at: device.pairingFile)
		device.remoteKeys = nil
		try? _save()
	}
	
	func removeAll() {
		_saved = Saved()
		job = nil
		try? FileManager.default.removeItem(at: TVDevice.folder)
	}
	
	func installed(_ app: AppInfoPresentable) -> Installed? {
		app.uuid.flatMap { _saved.installed[$0] }
	}
	
	private func _save() throws {
		try FileManager.default.createDirectory(at: TVDevice.folder, withIntermediateDirectories: true)
		try JSONEncoder().encode(_saved).write(to: Self._file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
		var folder = TVDevice.folder
		var values = URLResourceValues()
		values.isExcludedFromBackup = true
		try? folder.setResourceValues(values)
	}
	
	// MARK: Installing
	
	func install(_ app: AppInfoPresentable, on device: TVDevice) {
		guard
			!isWorking,
			let uuid = app.uuid,
			let bundle = Storage.shared.getAppDirectory(for: app),
			let identifier = app.identifier
		else {
			return
		}
		job = Job(appUUID: uuid, deviceName: device.name, step: .working(.localized("Looking for %@…", arguments: device.name)))
		
		Task { @MainActor in
			// iOS pauses Kwill soon after it's closed, which would cut the connection
			UIApplication.shared.isIdleTimerDisabled = true
			_background = UIApplication.shared.beginBackgroundTask(withName: "Kwill TV") {
				MainActor.assumeIsolated { self._endBackground() }
			}
			defer {
				UIApplication.shared.isIdleTimerDisabled = false
				_endBackground()
			}
			
			do {
				let end = try await _install(bundle, identifier: identifier, on: device)
				// forget apps that were deleted since
				_saved.installed = _saved.installed.filter { Storage.shared.getImported($0.key) != nil }
				_saved.installed[uuid] = Installed(deviceName: device.name, end: end)
				try? _save()
				job = nil
				UINotificationFeedbackGenerator().notificationOccurred(.success)
			} catch is CancellationError {
				job = nil
			} catch {
				Logger.misc.error("Apple TV: \(error.localizedDescription)")
				job?.step = .failed(error.localizedDescription)
			}
		}
	}
	
	private func _endBackground() {
		guard _background != .invalid else { return }
		UIApplication.shared.endBackgroundTask(_background)
		_background = .invalid
	}
	
	func dismissProblem() {
		if !isWorking { job = nil }
	}
	
	/// - Returns: When the app stops opening
	private func _install(_ bundle: URL, identifier: String, on device: TVDevice) async throws -> Date {
		// first, so nothing changes on the account when the TV is off
		_ = try await TVFinder.addresses(of: device)
		
		job?.step = .working(.localized("Getting a profile…"))
		let (identity, end) = try await _identity(for: identifier, on: device)
		
		job?.step = .working(.localized("Signing…"))
		let ipa = try await Task.detached(priority: .userInitiated) {
			try TVSigner.sign(bundle, with: identity)
		}.value
		// the .ipa is in a folder inside the one everything was done in
		defer { try? FileManager.default.removeItem(at: ipa.deletingLastPathComponent().deletingLastPathComponent()) }
		
		job?.step = .working(.localized("Connecting…"))
		// signing a big app takes a while, and the TV may have moved to another port since
		let addresses = try await TVFinder.addresses(of: device)
		let pairing = device.pairingFile
		try await Task.detached(priority: .userInitiated) {
			try AppleTVConnection.install(ipa, addresses: addresses, pairing: pairing) { phase in
				Task { @MainActor in
					TVManager.shared._show(phase)
				}
			}
		}.value
		return end
	}
	
	private func _show(_ phase: AppleTVConnection.Phase) {
		// these can arrive late
		guard isWorking else { return }
		switch phase {
		case .connecting:
			job?.step = .working(.localized("Connecting…"))
		case .sending(let progress):
			if case .installing = job?.step { return }
			job?.step = .sending(progress)
		case .installing(let progress):
			job?.step = .installing(progress)
		}
	}
	
	// MARK: Profiles
	
	/// A profile Kwill already has, or a new one from the developer account
	private func _identity(for identifier: String, on device: TVDevice) async throws -> (TVSigner.Identity, Date) {
		if let saved = _savedIdentity(for: identifier, on: device) {
			return saved
		}
		let account = DeveloperAccount.shared
		guard account.isLinked else { throw TVError.needsAccount }
		guard let wildcard = DeveloperAccount.wildcard(for: identifier) else {
			throw DeveloperAccount.Failure.badIdentifier(identifier)
		}
		
		try await _register(device, on: account)
		let content = try await account.appleTVProfile(for: wildcard, including: device.udid)
		try FileManager.default.createDirectory(at: Self._profiles, withIntermediateDirectories: true)
		try content.write(to: Self._profiles.appendingPathComponent("\(UUID().uuidString).mobileprovision"), options: .atomic)
		
		guard let made = _savedIdentity(for: identifier, on: device) else {
			throw TVError.processing(device.name)
		}
		return made
	}
	
	private func _savedIdentity(for identifier: String, on device: TVDevice) -> (TVSigner.Identity, Date)? {
		let made = (try? FileManager.default.contentsOfDirectory(at: Self._profiles, includingPropertiesForKeys: nil)) ?? []
		// someone may have added one by hand
		let added = Storage.shared.getAllCertificates().compactMap { Storage.shared.getFile(.provision, from: $0) }
		let p12s = SavedP12.all()
		var best: (TVSigner.Identity, Date)?
		for file in made + added {
			guard
				let profile = CertificateReader(file).decoded,
				profile.isForTV,
				profile.ExpirationDate > Date().addingTimeInterval(86400),
				profile.covers(identifier) == true,
				profile.ProvisionedDevices?.contains(where: { $0.caseInsensitiveCompare(device.udid) == .orderedSame }) == true,
				let p12 = p12s.first(where: { SavedP12.matches(p12: $0.url, password: $0.password, profile: profile) == true }),
				profile.ExpirationDate > (best?.1 ?? .distantPast)
			else {
				continue
			}
			best = (TVSigner.Identity(profile: file, p12: p12.url, password: p12.password), profile.ExpirationDate)
		}
		return best
	}
	
	/// Registering can't be undone until the membership renews, so this asks first.
	private func _register(_ device: TVDevice, on account: DeveloperAccount) async throws {
		if let known = try await account.appleTV(device.udid) {
			switch known.status {
			case .ready: return
			case .disabled: throw DeveloperAccount.Failure.deviceDisabled(known.name)
			case .processing: throw TVError.processing(known.name)
			}
		}
		guard await _confirmRegistering(device) else { throw CancellationError() }
		let added = try await account.addAppleTV(named: device.name, udid: device.udid)
		guard added.status == .ready else { throw TVError.processing(device.name) }
	}
	
	private func _confirmRegistering(_ device: TVDevice) async -> Bool {
		guard let presenter = UIApplication.topViewController() else { return false }
		return await withCheckedContinuation { continuation in
			let alert = UIAlertController(
				title: .localized("Add %@ to Your Developer Account?", arguments: device.name),
				message: .localized("Apple only lets registered devices install your apps. It uses one of your 100 Apple TV spots until your membership renews."),
				preferredStyle: .alert
			)
			alert.addAction(UIAlertAction(title: .localized("Cancel"), style: .cancel) { _ in continuation.resume(returning: false) })
			let add = UIAlertAction(title: .localized("Add"), style: .default) { _ in continuation.resume(returning: true) }
			alert.addAction(add)
			alert.preferredAction = add
			presenter.present(alert, animated: true)
		}
	}
}

// MARK: - Pairing

/// One try at pairing with an Apple TV
@MainActor
final class TVPairing: ObservableObject {
	enum Stage: Equatable {
		case choosing
		case connecting(String)
		/// The TV is showing its code
		case code(String)
		case checking(String)
		case failed(String)
	}
	
	@Published private(set) var stage: Stage = .choosing
	private var _entry: AppleTVConnection.CodeEntry?
	
	/// - Returns: The TV once it's paired, or nil if that didn't work out
	func pair(with service: TVFinder.Service) async -> TVDevice? {
		guard _entry == nil else { return nil }
		stage = .connecting(service.name)
		let entry = AppleTVConnection.CodeEntry {
			Task { @MainActor in
				self._showCodeField()
			}
		}
		_entry = entry
		let addresses = service.addresses
		let folder = TVDevice.folder
		
		do {
			// it waits for the code, so it gets a thread of its own
			let identity: AppleTVConnection.Identity = try await withCheckedThrowingContinuation { continuation in
				let thread = Thread {
					continuation.resume(with: Result {
						try AppleTVConnection.pair(addresses: addresses, hostName: "Kwill", code: entry, folder: folder)
					})
				}
				thread.name = "Kwill TV Pairing"
				thread.qualityOfService = .userInitiated
				thread.start()
			}
			let device = TVDevice(
				udid: identity.udid,
				name: identity.name,
				model: identity.model,
				altIRK: identity.altIRK,
				hostName: service.hostName
			)
			try TVManager.shared.add(device)
			// closed in the meantime, but it's paired all the same
			if _entry === entry { _entry = nil }
			return device
		} catch {
			guard _entry === entry else { return nil }
			_entry = nil
			if case AppleTVConnection.Failure.cancelled = error {
				stage = .choosing
			} else {
				Logger.misc.error("Apple TV pairing: \(error.localizedDescription)")
				stage = .failed(error.localizedDescription)
			}
			return nil
		}
	}
	
	private func _showCodeField() {
		if case .connecting(let name) = stage {
			stage = .code(name)
		}
	}
	
	func enter(_ code: String) {
		guard case .code(let name) = stage, AppleTVConnection.CodeEntry.isValid(code) else { return }
		stage = .checking(name)
		_entry?.enter(code)
	}
	
	func cancel() {
		_entry?.cancel()
		_entry = nil
		stage = .choosing
	}
}
