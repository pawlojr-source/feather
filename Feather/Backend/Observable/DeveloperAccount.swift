//
//  DeveloperAccount.swift
//  Kwill
//

import Foundation
import NIOSSL
import Security

/// The linked Apple Developer account, and making certificates and profiles with it.
@MainActor
final class DeveloperAccount: ObservableObject {
	static let shared = DeveloperAccount()
	
	enum Kind: String, CaseIterable, Identifiable {
		case adHoc = "DISTRIBUTION"
		case development = "DEVELOPMENT"
		
		var id: String { rawValue }
		
		var title: String {
			switch self {
			case .adHoc: .localized("Ad Hoc")
			case .development: .localized("Development")
			}
		}
	}
	
	/// A .p12 on this device whose certificate is on the account
	struct Certificate {
		let id: String
		let name: String
		let isDistribution: Bool
		let expiration: Date
		let p12URL: URL
		let password: String
		/// The certificate as it appears inside profiles
		let data: Data
	}
	
	enum Failure: LocalizedError {
		case notLinked
		case noCertificate
		case noneOfKind(Kind)
		case notOnAccount
		case noDevices
		case badIdentifier(String)
		case identifierTaken(String)
		case certificateEnding(Date)
		case deviceExists(String)
		case deviceDisabled(String)
		
		var errorDescription: String? {
			switch self {
			case .notLinked:
				.localized("Link your developer account in Settings first.")
			case .noCertificate:
				.localized("None of your .p12 files belong to this account. Create a certificate first.")
			case .noneOfKind(let kind):
				.localized("This needs a certificate of the type %@, and Kwill doesn't have one from this account. Tap Create New Certificate and choose that type.", arguments: kind.title)
			case .notOnAccount:
				.localized("This .p12 isn't on the linked account, or its certificate has expired or been revoked.")
			case .noDevices:
				.localized("There are no iPhones or iPads on this account. Add this one under Devices on the Developer Account page first.")
			case .badIdentifier(let identifier):
				.localized("Kwill can't make a wildcard for %@.", arguments: identifier)
			case .identifierTaken(let identifier):
				.localized("Apple says %@ already belongs to someone else. Change the app's identifier to one of your own, then try again.", arguments: identifier)
			case .deviceExists(let name):
				.localized("This device is already on your account as “%@”.", arguments: name)
			case .deviceDisabled(let name):
				.localized("This device is on your account as “%@”, but it's turned off. Turn it back on at developer.apple.com.", arguments: name)
			case .certificateEnding(let date):
				.localized(
					"The certificate itself runs out on %@, so a new profile wouldn't last any longer. Create a new certificate first.",
					arguments: date.formatted(date: .abbreviated, time: .omitted)
				)
			}
		}
	}
	
	@Published private(set) var isLinked: Bool
	
	private static let _keyName = "apiKey"
	private static let _passwordName = "p12Password"
	private static let _importedPasswordName = "importedP12Password"
	private static let _p12Name = "p12File"
	private static let _importedP12Name = "importedP12File"
	
	nonisolated static var folder: URL {
		URL.applicationSupportDirectory.appendingPathComponent("DeveloperAccount", isDirectory: true)
	}
	
	/// The .p12 Kwill made, if it has made one
	private static var _p12URL: URL {
		folder.appendingPathComponent("Kwill.p12")
	}
	
	/// A .p12 added on its own, without a profile
	private static var _importedP12URL: URL {
		folder.appendingPathComponent("Imported.p12")
	}
	
	/// The .p12 files kept for this account rather than with a profile
	var p12Files: [(url: URL, password: String)] {
		[
			(Self._importedP12URL, Self._importedPasswordName),
			(Self._p12URL, Self._passwordName)
		].compactMap { url, name -> (url: URL, password: String)? in
			guard
				FileManager.default.fileExists(atPath: url.path),
				let password = SecretStore.read(name).flatMap({ String(data: $0, encoding: .utf8) })
			else {
				return nil
			}
			return (url: url, password: password)
		}
	}
	
	var createdP12: URL? {
		FileManager.default.fileExists(atPath: Self._p12URL.path) ? Self._p12URL : nil
	}
	
	private init() {
		isLinked = SecretStore.read(Self._keyName) != nil
		_syncBackup(Self._importedP12URL, as: Self._importedP12Name)
		_syncBackup(Self._p12URL, as: Self._p12Name)
	}
	
	/// The Keychain survives deleting Kwill, so a copy there brings the .p12 back afterwards.
	private func _syncBackup(_ url: URL, as name: String) {
		let backup = SecretStore.read(name)
		if let data = try? Data(contentsOf: url) {
			if backup != data {
				try? SecretStore.save(data, as: name)
			}
		} else if let backup, !FileManager.default.fileExists(atPath: url.path) {
			try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
			try? backup.write(to: url, options: [.atomic, .completeFileProtection])
		}
	}
	
	private func _api() throws -> DeveloperAPI {
		guard
			let data = SecretStore.read(Self._keyName),
			let credentials = try? JSONDecoder().decode(DeveloperAPI.Credentials.self, from: data)
		else {
			throw Failure.notLinked
		}
		return DeveloperAPI(credentials: credentials)
	}
	
	// MARK: Linking
	
	func link(_ credentials: DeveloperAPI.Credentials) async throws {
		// asks for something only a key with the right access may see
		_ = try await DeveloperAPI(credentials: credentials).list("certificates")
		try SecretStore.save(try JSONEncoder().encode(credentials), as: Self._keyName)
		isLinked = true
		KwillReadiness.shared.refresh()
	}
	
	/// Forgets the key. The .p12 stays, as its key can't be made again.
	func unlink() {
		SecretStore.remove(Self._keyName)
		isLinked = false
		KwillReadiness.shared.refresh()
	}
	
	/// Updates the linked state after a backup restore changes the secret store.
	func refreshLinkState() {
		isLinked = SecretStore.read(Self._keyName) != nil
		KwillReadiness.shared.refresh()
	}

	// MARK: Certificates
	
	/// The .p12 to make profiles with: any in Kwill that's on the account, lasting longest first.
	func certificate(_ kind: Kind? = nil) async throws -> Certificate {
		let matches = _matches(
			SavedP12.all().map { (url: $0.url, password: $0.password) },
			on: try await _api().list("certificates")
		).filter { kind == nil || $0.isDistribution == (kind == .adHoc) }
		// most apps are better off with Ad Hoc, which doesn't need Developer Mode
		let usual = matches.contains(where: \.isDistribution) ? matches.filter(\.isDistribution) : matches
		guard let best = usual.max(by: { $0.expiration < $1.expiration }) else {
			throw kind.map { Failure.noneOfKind($0) } ?? Failure.noCertificate
		}
		return best
	}
	
	/// Pairs .p12 files with the certificates on the account. Expired ones are left out.
	private func _matches(
		_ files: [(url: URL, password: String)],
		on accountCertificates: [DeveloperAPI.Resource]
	) -> [Certificate] {
		files.compactMap { file -> Certificate? in
			guard let certificate = SavedP12.certificate(at: file.url, password: file.password) else { return nil }
			let data = SecCertificateCopyData(certificate) as Data
			
			guard
				let match = accountCertificates.first(where: { Self._decode($0.string("certificateContent")) == data }),
				let type = match.string("certificateType"),
				["IOS_DISTRIBUTION", "DISTRIBUTION", "IOS_DEVELOPMENT", "DEVELOPMENT"].contains(type),
				let parsed = try? NIOSSLCertificate(bytes: [UInt8](data), format: .der)
			else {
				return nil
			}
			let expiration = Date(timeIntervalSince1970: Double(parsed.notValidAfter))
			guard expiration > Date() else { return nil }
			
			return Certificate(
				id: match.id,
				name: SecCertificateCopySubjectSummary(certificate) as String? ?? file.url.lastPathComponent,
				isDistribution: type.hasSuffix("DISTRIBUTION"),
				expiration: expiration,
				p12URL: file.url,
				password: file.password,
				data: data
			)
		}
	}
	
	private static func _decode(_ text: String?) -> Data? {
		text.flatMap { Data(base64Encoded: $0, options: .ignoreUnknownCharacters) }
	}
	
	/// Keeps a .p12 for this account, without needing a profile to go with it.
	func importP12(_ url: URL, password: String) async throws {
		let matches = _matches([(url: url, password: password)], on: try await _api().list("certificates"))
		guard !matches.isEmpty else { throw Failure.notOnAccount }
		
		let data = try Data(contentsOf: url)
		try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
		try data.write(to: Self._importedP12URL, options: [.atomic, .completeFileProtection])
		try SecretStore.save(Data(password.utf8), as: Self._importedPasswordName)
		_syncBackup(Self._importedP12URL, as: Self._importedP12Name)
		KwillReadiness.shared.refresh()
	}
	
	/// Makes a new certificate on the account and keeps it as a .p12 with this password.
	func createCertificate(_ kind: Kind, password: String) async throws {
		let api = try _api()
		let request = try await Task.detached { try CertificateRequest(commonName: "Kwill") }.value
		let made = try await api.create(
			"certificates",
			attributes: ["certificateType": kind.rawValue, "csrContent": request.pem]
		)
		guard
			let data = Self._decode(made.string("certificateContent"))
		else {
			throw DeveloperAPI.Failure.unreadable
		}
		let p12 = try request.p12(certificate: data, password: password)
		
		let manager = FileManager.default
		try manager.createDirectory(at: Self.folder, withIntermediateDirectories: true)
		if let old = createdP12 {
			// never lose a key, even an old one
			let stamp = Int(Date().timeIntervalSince1970)
			try manager.moveItem(at: old, to: Self.folder.appendingPathComponent("Kwill \(stamp).p12"))
		}
		try p12.write(to: Self._p12URL, options: [.atomic, .completeFileProtection])
		try SecretStore.save(Data(password.utf8), as: Self._passwordName)
		_syncBackup(Self._p12URL, as: Self._p12Name)
		KwillReadiness.shared.refresh()
	}
	
	// MARK: Devices
	
	/// An iPhone or iPad registered on the account
	struct Device: Identifiable {
		enum Status {
			case ready
			case disabled
			/// Apple can take a few days before a new one works
			case processing
		}
		
		let id: String
		let name: String
		let model: String?
		let udid: String
		let status: Status
		
		init(_ resource: DeveloperAPI.Resource) {
			id = resource.id
			name = resource.string("name") ?? .localized("Unknown")
			model = resource.string("model")
			udid = resource.string("udid") ?? ""
			status = switch resource.string("status") ?? "" {
			case "ENABLED": .ready
			case "DISABLED": .disabled
			default: .processing
			}
		}
	}
	
	func devices() async throws -> [Device] {
		try await _api().list("devices", ["filter[platform]": "IOS"])
			.filter { ["IPHONE", "IPAD", "IPOD"].contains($0.string("deviceClass") ?? "IPHONE") }
			.map(Device.init)
			.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
	}
	
	/// Registers a device. Apple counts it until the membership renews, even if it's turned off.
	func addDevice(named name: String, udid: String) async throws -> Device {
		if let known = try await devices().first(where: { $0.udid.lowercased() == udid.lowercased() }) {
			throw known.status == .disabled ? Failure.deviceDisabled(known.name) : Failure.deviceExists(known.name)
		}
		return Device(try await _api().create(
			"devices",
			attributes: ["name": name, "platform": "IOS", "udid": udid]
		))
	}
	
	/// The UDID in some text the way Apple writes it, or nil when there isn't one. Newer
	/// devices have 8 and 16 characters with a dash between, older ones have 40.
	nonisolated static func udid(from text: String) -> String? {
		let clean = text.filter { !$0.isWhitespace }
		func matches(_ pattern: String) -> Bool {
			clean.range(of: pattern, options: .regularExpression) != nil
		}
		if matches("^[0-9A-Fa-f]{40}$") { return clean.lowercased() }
		guard matches("^[0-9A-Fa-f]{8}-?[0-9A-Fa-f]{16}$") else { return nil }
		let digits = clean.replacingOccurrences(of: "-", with: "").uppercased()
		return "\(digits.prefix(8))-\(digits.suffix(16))"
	}
	
	// MARK: Profiles
	
	/// "abc.hahaha.wud" becomes "abc.*"
	nonisolated static func wildcard(for bundleID: String) -> String? {
		let parts = bundleID.split(separator: ".", omittingEmptySubsequences: false)
		guard
			parts.count > 1,
			let first = parts.first, !first.isEmpty,
			first.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") })
		else {
			return nil
		}
		return "\(first).*"
	}
	
	/// What to make a profile for, from what someone typed. A wildcard is kept as it is, such
	/// as "abc.def.*", and anything else becomes the widest one that covers it.
	nonisolated static func pattern(from text: String) -> String? {
		guard text.contains("*") else {
			return wildcard(for: text.contains(".") ? text : "\(text).*")
		}
		guard text.hasSuffix(".*") else { return nil }
		let parts = text.dropLast(2).split(separator: ".", omittingEmptySubsequences: false)
		let isValid = parts.allSatisfy { part in
			!part.isEmpty && part.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
		}
		return isValid ? text : nil
	}
	
	/// Looks for a profile on the account that covers an app and works with a .p12 in Kwill,
	/// and adds it to Kwill's certificates. Changes nothing on the account.
	/// - Parameter pattern: Only accept a profile for exactly this App ID
	/// - Parameter kind: Only accept this kind of profile
	/// - Returns: Whether there was one
	func addExistingProfile(for bundleID: String, pattern: String? = nil, kind: Kind? = nil) async throws -> Bool {
		let api = try _api()
		let certificates = _matches(
			SavedP12.all().map { (url: $0.url, password: $0.password) },
			on: try await api.list("certificates")
		).filter { kind == nil || $0.isDistribution == (kind == .adHoc) }
		guard !certificates.isEmpty else { throw kind.map { Failure.noneOfKind($0) } ?? Failure.noCertificate }
		
		// Kwill runs here, so this device is one of these
		let own = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision")
			.flatMap { CertificateReader($0).decoded?.ProvisionedDevices }
			.map { Set($0) } ?? []
		
		let resources = try await api.list("profiles", [
			"filter[profileState]": "ACTIVE",
			"filter[profileType]": "IOS_APP_ADHOC,IOS_APP_DEVELOPMENT"
		])
		let candidates = resources.compactMap { resource -> Candidate? in
			guard
				let content = Self._decode(resource.string("profileContent")),
				let profile = CertificateReader.decode(content),
				profile.ExpirationDate > Date(),
				profile.covers(bundleID) == true,
				let appID = profile.appIDPattern,
				pattern == nil || pattern == appID,
				let certificate = certificates.first(where: { profile.DeveloperCertificates?.contains($0.data) == true })
			else {
				return nil
			}
			
			let shared = own.intersection(profile.ProvisionedDevices ?? []).count
			guard own.isEmpty || shared > 0 else { return nil }
			return Candidate(
				content: content,
				uuid: profile.UUID,
				name: resource.string("name") ?? profile.Name,
				rank: (appID.hasSuffix("*") ? 0 : 2) + (profile.isDevelopment ? 0 : 1),
				closeness: appID.count,
				sharedDevices: shared,
				expiration: profile.ExpirationDate,
				certificate: certificate
			)
		}
		
		// most likely to include this device, then the closest App ID, then the longest lasting
		guard let best = candidates.max(by: {
			($0.sharedDevices, $0.rank, $0.closeness, $0.expiration) < ($1.sharedDevices, $1.rank, $1.closeness, $1.expiration)
		}) else {
			return false
		}
		
		let isAdded = Storage.shared.getAllCertificates().contains {
			Storage.shared.getProvisionFileDecoded(for: $0)?.UUID == best.uuid
		}
		if !isAdded {
			try await _add(best.content, name: best.name, with: best.certificate)
		}
		return true
	}
	
	private struct Candidate {
		let content: Data
		let uuid: String
		let name: String
		/// An exact App ID first, then Ad Hoc, the same way certificates are picked
		let rank: Int
		let closeness: Int
		let sharedDevices: Int
		let expiration: Date
		let certificate: Certificate
	}
	
	/// The certificate in a saved .p12, the way profiles list it
	static func certificateData(of pair: CertificatePair) -> Data? {
		guard let uuid = pair.uuid else { return nil }
		if let known = _certificateData[uuid] { return known }
		guard
			let url = Storage.shared.getFile(.certificate, from: pair),
			let certificate = SavedP12.certificate(at: url, password: pair.password ?? "")
		else {
			return nil
		}
		let data = SecCertificateCopyData(certificate) as Data
		_certificateData[uuid] = data
		return data
	}
	
	private static var _certificateData: [String: Data] = [:]
	
	/// Makes a profile for each part of an app that needs its own, with the permissions
	/// it uses, and adds them to Kwill's certificates.
	/// - Parameter pair: The certificate the app is signed with. All parts have to share it.
	func createProfiles(for parts: [AppPart], signedWith pair: CertificatePair?) async throws {
		let all = _matches(
			SavedP12.all().map { (url: $0.url, password: $0.password) },
			on: try await _api().list("certificates")
		)
		let certificate: Certificate
		if parts.contains(where: \.isMain) {
			// the app gets a new profile too, so any certificate will do
			let current = pair.flatMap { Self.certificateData(of: $0) }
			guard let best = all.first(where: { $0.data == current }) ?? all.max(by: { $0.expiration < $1.expiration }) else {
				throw Failure.noCertificate
			}
			certificate = best
		} else {
			guard let data = pair.flatMap({ Self.certificateData(of: $0) }), let same = all.first(where: { $0.data == data }) else {
				throw Failure.notOnAccount
			}
			certificate = same
		}
		
		for part in parts {
			// the account may already have the right one
			if !_hasProfile(for: part, with: certificate) {
				_ = try? await addExistingProfile(
					for: part.bundleID,
					pattern: part.bundleID,
					kind: certificate.isDistribution ? .adHoc : .development
				)
			}
			guard !_hasProfile(for: part, with: certificate) else { continue }
			
			let capabilities = AppPermission.used(by: part).compactMap(\.capability)
			do {
				try await _makeProfile(for: part.bundleID, capabilities: capabilities, with: certificate)
			} catch DeveloperAPI.Failure.refused(let reason) where reason.localizedCaseInsensitiveContains("not available") {
				throw Failure.identifierTaken(part.bundleID)
			}
		}
	}
	
	/// Whether Kwill has a profile made for exactly this part, with everything it can't do without
	private func _hasProfile(for part: AppPart, with certificate: Certificate) -> Bool {
		Storage.shared.getAllCertificates().contains { pair in
			guard
				!pair.revoked,
				let profile = Storage.shared.getProvisionFileDecoded(for: pair),
				profile.ExpirationDate > Date(),
				profile.appIDPattern == part.bundleID,
				profile.DeveloperCertificates?.contains(certificate.data) == true
			else {
				return false
			}
			return !ExtensionSigning.missingPermissions(for: part, in: profile).contains(where: \.isEssential)
		}
	}
	
	/// Makes a profile for a wildcard such as "abc.*" and adds it to Kwill's certificates.
	func createProfile(for wildcard: String, kind: Kind? = nil) async throws {
		try await _makeProfile(for: wildcard, with: try await self.certificate(kind))
	}
	
	private func _makeProfile(
		for wildcard: String,
		capabilities: [String] = [],
		with certificate: Certificate
	) async throws {
		let api = try _api()
		
		let devices = try await api.list("devices", ["filter[platform]": "IOS", "filter[status]": "ENABLED"])
			.filter { ["IPHONE", "IPAD", "IPOD"].contains($0.string("deviceClass") ?? "IPHONE") }
		guard !devices.isEmpty else { throw Failure.noDevices }
		
		let label = Self._label(for: wildcard)
		let bundleID = try await _appID(for: wildcard, on: api)
		
		// one that's on already is refused, which is fine; the profile shows what counts
		var refusal: Error?
		for capability in capabilities {
			do {
				_ = try await api.create(
					"bundleIdCapabilities",
					attributes: ["capabilityType": capability],
					relationships: ["bundleId": ["data": ["type": "bundleIds", "id": bundleID.id]]]
				)
			} catch {
				refusal = error
			}
		}
		
		let name = "Kwill \(label) \(Self._stamp())"
		let profile = try await api.create(
			"profiles",
			attributes: [
				"name": name,
				"profileType": certificate.isDistribution ? "IOS_APP_ADHOC" : "IOS_APP_DEVELOPMENT"
			],
			relationships: [
				"bundleId": ["data": ["type": "bundleIds", "id": bundleID.id]],
				"certificates": ["data": [["type": "certificates", "id": certificate.id]]],
				"devices": ["data": devices.map { ["type": "devices", "id": $0.id] }]
			]
		)
		guard
			let content = Self._decode(profile.string("profileContent"))
		else {
			throw DeveloperAPI.Failure.unreadable
		}
		
		if let refusal, let made = CertificateReader.decode(content) {
			let granted = Set((made.Entitlements ?? [:]).keys)
			let isComplete = AppPermission.all
				.filter { $0.isEssential && capabilities.contains($0.capability ?? "") }
				.allSatisfy { granted.contains($0.key) }
			guard isComplete else { throw refusal }
		}
		
		try await _add(content, name: name, with: certificate)
	}
	
	/// The App ID for a wildcard or an app, which is made if the account doesn't have it yet
	private func _appID(for identifier: String, on api: DeveloperAPI) async throws -> DeveloperAPI.Resource {
		let existing = try await api.list("bundleIds", ["filter[identifier]": identifier])
			.first { $0.string("identifier") == identifier && $0.string("platform") != "MAC_OS" }
		if let existing { return existing }
		return try await api.create(
			"bundleIds",
			attributes: ["identifier": identifier, "name": "Kwill \(Self._label(for: identifier))", "platform": "IOS"]
		)
	}
	
	/// Names on the account can only have letters and numbers.
	private static func _label(for identifier: String) -> String {
		let letters = identifier.filter { $0.isLetter || $0.isNumber }
		return letters.isEmpty ? "All" : letters
	}
	
	/// Keeps names on the account apart
	private static func _stamp() -> String {
		let formatter = DateFormatter()
		formatter.locale = Locale(identifier: "en_US_POSIX")
		formatter.dateFormat = "yyyyMMdd HHmmss"
		return formatter.string(from: Date())
	}
	
	// MARK: Apple TV
	
	/// The Apple TV as the account knows it, or nil if it isn't registered
	func appleTV(_ udid: String) async throws -> Device? {
		// Apple counts tvOS as part of iOS here
		try await _api().list("devices", ["filter[platform]": "IOS"])
			.map(Device.init)
			.first { $0.udid.lowercased() == udid.lowercased() }
	}
	
	func addAppleTV(named name: String, udid: String) async throws -> Device {
		Device(try await _api().create(
			"devices",
			attributes: ["name": name, "platform": "IOS", "udid": udid]
		))
	}
	
	/// Makes a tvOS profile for a wildcard, for every Apple TV on the account. It isn't added
	/// to Kwill's certificates, because it's no use for apps on this device.
	func appleTVProfile(for wildcard: String, including udid: String) async throws -> Data {
		let api = try _api()
		let certificate = try await self.certificate()
		let devices = try await api.list("devices", ["filter[platform]": "IOS", "filter[status]": "ENABLED"])
			.filter { $0.string("deviceClass") == "APPLE_TV" || $0.string("udid")?.lowercased() == udid.lowercased() }
		guard !devices.isEmpty else { throw Failure.noDevices }
		
		let bundleID = try await _appID(for: wildcard, on: api)
		let profile = try await api.create(
			"profiles",
			attributes: [
				"name": "Kwill TV \(Self._label(for: wildcard)) \(Self._stamp())",
				"profileType": certificate.isDistribution ? "TVOS_APP_ADHOC" : "TVOS_APP_DEVELOPMENT"
			],
			relationships: [
				"bundleId": ["data": ["type": "bundleIds", "id": bundleID.id]],
				"certificates": ["data": [["type": "certificates", "id": certificate.id]]],
				"devices": ["data": devices.map { ["type": "devices", "id": $0.id] }]
			]
		)
		guard let content = Self._decode(profile.string("profileContent")) else {
			throw DeveloperAPI.Failure.unreadable
		}
		return content
	}
	
	// MARK: Renewing
	
	/// Makes a fresh profile for the same apps an existing one covers.
	func renew(_ pair: CertificatePair) async throws {
		guard
			let profile = Storage.shared.getProvisionFileDecoded(for: pair),
			let pattern = profile.appIDPattern
		else {
			throw Failure.badIdentifier(pair.nickname ?? "")
		}
		let kind: Kind = profile.isDevelopment ? .development : .adHoc
		let certificate = try await self.certificate(kind)
		// a device added since then is a reason of its own
		let covered = Set((profile.ProvisionedDevices ?? []).map { $0.lowercased() })
		let isMissingDevice = try await devices().contains { $0.status == .ready && !covered.contains($0.udid.lowercased()) }
		if !isMissingDevice, let end = pair.expiration, certificate.expiration < end.addingTimeInterval(86400) {
			throw Failure.certificateEnding(certificate.expiration)
		}
		try await createProfile(for: pattern, kind: kind)
	}
	
	private func _add(_ content: Data, name: String, with certificate: Certificate) async throws {
		let fileName = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
		let profile = FileManager.default.temporaryDirectory.appendingPathComponent("\(fileName).mobileprovision")
		try content.write(to: profile)
		defer { try? FileManager.default.removeItem(at: profile) }
		
		try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
			FR.handleCertificateFiles(
				p12URL: certificate.p12URL,
				provisionURL: profile,
				p12Password: certificate.password
			) { error in
				if let error {
					continuation.resume(throwing: error)
				} else {
					continuation.resume()
				}
			}
		}
	}
}
