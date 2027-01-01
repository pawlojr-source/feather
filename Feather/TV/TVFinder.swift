//
//  TVFinder.swift
//  Kwill
//

import Foundation
import IDeviceSwift

/// Looks for Apple TVs on the local network.
@MainActor
final class TVFinder: NSObject, ObservableObject {
	struct Service: Identifiable, Equatable {
		let id: String
		let name: String
		let model: String?
		let hostName: String?
		/// IPv4 first, because it works on every network
		let addresses: [Data]
		let txt: [String: String]
	}
	
	@Published private(set) var found: [Service] = []
	/// Why nothing can be found
	@Published private(set) var problem: String?
	
	private let _type: String
	private var _browser: NetServiceBrowser?
	/// Kept while their details are looked up
	private var _services: [NetService] = []
	
	init(type: String) {
		_type = type
		super.init()
	}
	
	func start() {
		guard _browser == nil else { return }
		problem = nil
		let browser = NetServiceBrowser()
		browser.delegate = self
		_browser = browser
		browser.searchForServices(ofType: _type, inDomain: "local.")
	}
	
	func stop() {
		_browser?.delegate = nil
		_browser?.stop()
		_browser = nil
		for service in _services {
			service.delegate = nil
			service.stop()
		}
		_services = []
		found = []
	}
	
	/// Where a paired TV takes apps
	static func addresses(of device: TVDevice) async throws -> [Data] {
		try await _service(of: device, type: AppleTVConnection.serviceType) { device.matches($0) }.addresses
	}
	
	/// Where a TV listens for remotes. It goes by its name there, but so can a HomePod.
	static func remoteService(of device: TVDevice) async throws -> Service {
		try await _service(of: device, type: CompanionLink.serviceType) { service in
			let model = service.txt.first { $0.key.lowercased() == "rpmd" }?.value
			guard model?.hasPrefix("AppleTV") != false else { return false }
			return device.matches(service) || service.id == device.name
		}
	}
	
	private static func _service(
		of device: TVDevice,
		type: String,
		where isMatch: (Service) -> Bool
	) async throws -> Service {
		let finder = TVFinder(type: type)
		finder.start()
		defer { finder.stop() }
		for _ in 0..<50 {
			if let service = finder.found.first(where: isMatch) {
				return service
			}
			if let problem = finder.problem {
				throw TVError.message(problem)
			}
			try await Task.sleep(nanoseconds: 300_000_000)
		}
		throw TVError.notFound(device.name)
	}
	
	// MARK: Answers
	
	private func _resolved(_ service: NetService) {
		guard _services.contains(service) else { return }
		let all = service.addresses ?? []
		let addresses = all.filter { _family(of: $0) == AF_INET } + all.filter { _family(of: $0) == AF_INET6 }
		guard !addresses.isEmpty else { return }
		let txt = Self._records(in: service.txtRecordData())
		let result = Service(
			id: service.name,
			name: txt["name"] ?? _title(of: service),
			model: txt["model"],
			hostName: service.hostName,
			addresses: addresses,
			txt: txt
		)
		found.removeAll { $0.id == result.id }
		found.append(result)
	}
	
	/// "Living-Room.local." is friendlier than the code some services have as their name.
	private func _title(of service: NetService) -> String {
		guard let host = service.hostName?.split(separator: ".").first else { return service.name }
		return host.replacingOccurrences(of: "-", with: " ")
	}
	
	private func _family(of address: Data) -> Int32? {
		// the first byte is the length
		address.count < 2 ? nil : Int32(address[address.startIndex + 1])
	}
	
	/// Apple's own reader crashes on records that have no value.
	private static func _records(in data: Data?) -> [String: String] {
		guard let data else { return [:] }
		var records: [String: String] = [:]
		let bytes = [UInt8](data)
		var index = 0
		while index < bytes.count {
			let end = index + 1 + Int(bytes[index])
			guard end <= bytes.count else { break }
			let parts = String(decoding: bytes[(index + 1)..<end], as: UTF8.self)
				.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
			if parts.count == 2 {
				records[String(parts[0])] = String(parts[1])
			}
			index = end
		}
		return records
	}
}

// MARK: - Bonjour
// these all arrive on the main thread, because that's where the search was started

extension TVFinder: NetServiceBrowserDelegate, NetServiceDelegate {
	nonisolated func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
		MainActor.assumeIsolated {
			self._services.append(service)
			service.delegate = self
			service.resolve(withTimeout: 10)
		}
	}
	
	nonisolated func netServiceBrowser(_ browser: NetServiceBrowser, didRemove service: NetService, moreComing: Bool) {
		MainActor.assumeIsolated {
			self._services.removeAll { $0 == service }
			self.found.removeAll { $0.id == service.name }
		}
	}
	
	nonisolated func netServiceBrowser(_ browser: NetServiceBrowser, didNotSearch errorDict: [String: NSNumber]) {
		let code = errorDict[NetService.errorCode]?.intValue ?? 0
		MainActor.assumeIsolated {
			self.problem = .localized("Kwill can't look for your Apple TV. Join Wi-Fi, and allow Local Network for Kwill in the Settings app. (%@)", arguments: "\(code)")
		}
	}
	
	nonisolated func netService(_ sender: NetService, didNotResolve errorDict: [String: NSNumber]) {
		MainActor.assumeIsolated {
			// it's still being announced, so it's worth another try
			guard self._services.contains(sender) else { return }
			Task { @MainActor in
				try? await Task.sleep(nanoseconds: 1_000_000_000)
				guard self._services.contains(sender) else { return }
				sender.resolve(withTimeout: 10)
			}
		}
	}
	
	nonisolated func netServiceDidResolveAddress(_ sender: NetService) {
		MainActor.assumeIsolated {
			self._resolved(sender)
		}
	}
}

enum TVError: LocalizedError {
	case notFound(String)
	case message(String)
	case needsAccount
	case processing(String)
	case badFile
	
	var errorDescription: String? {
		switch self {
		case .notFound(let name):
			.localized("%@ wasn't found. Make sure it's on and on the same Wi-Fi as this device, then try again.", arguments: name)
		case .message(let message):
			message
		case .needsAccount:
			.localized("Kwill needs your developer account to sign apps for Apple TV. Link it in Settings, Developer Account, or add a tvOS profile under Certificates.")
		case .processing(let name):
			.localized("Apple is still setting up %@ on your developer account. That can take up to 3 days, so try again later.", arguments: name)
		case .badFile:
			.localized("This app was made for the simulator, so it can't run on an Apple TV.")
		}
	}
}
