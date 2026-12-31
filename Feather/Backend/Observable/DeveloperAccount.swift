//
//  DeveloperAccount.swift
//  Quill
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
		case notOnAccount
		case noDevices
		case badIdentifier(String)
		case certificateEnding(Date)
		
		var errorDescription: String? {
			switch self {
			case .notLinked:
				.localized("Link your developer account in Settings first.")
			case .noCertificate:
				.localized("None of your .p12 files belong to this account. Create a certificate first.")
			case .notOnAccount:
				.localized("This .p12 isn't on the linked account, or its certificate has expired or been revoked.")
			case .noDevices:
				.localized("There are no iPhones or iPads on this account. Register this one on Apple's developer site first.")
			case .badIdentifier(let identifier):
				.localized("Quill can't make a wildcard for %@.", arguments: identifier)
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
	
	/// The .p12 Quill made, if it has made one
	private static var _p12URL: URL {
		folder.appendingPathComponent("Quill.p12")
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
	
	/// The Keychain survives deleting Quill, so a copy there brings the .p12 back afterwards.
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
		QuillReadiness.shared.refresh()
	}
	
	/// Forgets the key. The .p12 stays, as its key can't be made again.
	func unlink() {
		SecretStore.remove(Self._keyName)
		isLinked = false
		QuillReadiness.shared.refresh()
	}
	
	/// Updates the linked state after a backup restore changes the secret store.
	func refreshLinkState() {
		isLinked = SecretStore.read(Self._keyName) != nil
		QuillReadiness.shared.refresh()
	}

	// MARK: Certificates
	
	/// The .p12 to make profiles with: any in Quill that's on the account, lasting longest first.
	func certificate() async throws -> Certificate {
		let matches = _matches(
			SavedP12.all().map { (url: $0.url, password: $0.password) },
			on: try await _api().list("certificates")
		)
		guard let best = matches.max(by: { $0.expiration < $1.expiration }) else {
			throw Failure.noCertificate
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
		QuillReadiness.shared.refresh()
	}
	
	/// Makes a new certificate on the account and keeps it as a .p12 with this password.
	func createCertificate(_ kind: Kind, password: String) async throws {
		let api = try _api()
		let request = try await Task.detached { try CertificateRequest(commonName: "Quill") }.value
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
			try manager.moveItem(at: old, to: Self.folder.appendingPathComponent("Quill \(stamp).p12"))
		}
		try p12.write(to: Self._p12URL, options: [.atomic, .completeFileProtection])
		try SecretStore.save(Data(password.utf8), as: Self._passwordName)
		_syncBackup(Self._p12URL, as: Self._p12Name)
		QuillReadiness.shared.refresh()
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
	
	/// Looks for a profile on the account that covers an app and works with a .p12 in Quill,
	/// and adds it to Quill's certificates. Changes nothing on the account.
	/// - Parameter pattern: Only accept a profile for exactly this App ID
	/// - Returns: Whether there was one
	func addExistingProfile(for bundleID: String, pattern: String? = nil) async throws -> Bool {
		let api = try _api()
		let certificates = _matches(
			SavedP12.all().map { (url: $0.url, password: $0.password) },
			on: try await api.list("certificates")
		)
		guard !certificates.isEmpty else { throw Failure.noCertificate }
		
		// Quill runs here, so this device is one of these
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
				closeness: appID.hasSuffix("*") ? appID.count : Int.max,
				sharedDevices: shared,
				expiration: profile.ExpirationDate,
				certificate: certificate
			)
		}
		
		// most likely to include this device, then the closest App ID, then the longest lasting
		guard let best = candidates.max(by: {
			($0.sharedDevices, $0.closeness, $0.expiration) < ($1.sharedDevices, $1.closeness, $1.expiration)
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
		let closeness: Int
		let sharedDevices: Int
		let expiration: Date
		let certificate: Certificate
	}
	
	/// Makes a profile for a wildcard such as "abc.*" and adds it to Quill's certificates.
	func createProfile(for wildcard: String) async throws {
		let api = try _api()
		let certificate = try await self.certificate()
		
		let devices = try await api.list("devices", ["filter[platform]": "IOS", "filter[status]": "ENABLED"])
			.filter { ["IPHONE", "IPAD", "IPOD"].contains($0.string("deviceClass") ?? "IPHONE") }
		guard !devices.isEmpty else { throw Failure.noDevices }
		
		// the account may have it already
		let letters = wildcard.filter { $0.isLetter || $0.isNumber }
		let label = letters.isEmpty ? "All" : letters
		let existing = try await api.list("bundleIds", ["filter[identifier]": wildcard])
			.first { $0.string("identifier") == wildcard && $0.string("platform") != "MAC_OS" }
		let bundleID: DeveloperAPI.Resource
		if let existing {
			bundleID = existing
		} else {
			bundleID = try await api.create(
				"bundleIds",
				attributes: ["identifier": wildcard, "name": "Quill \(label)", "platform": "IOS"]
			)
		}
		
		let formatter = DateFormatter()
		formatter.locale = Locale(identifier: "en_US_POSIX")
		formatter.dateFormat = "yyyyMMdd HHmmss"
		let name = "Quill \(label) \(formatter.string(from: Date()))"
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
		
		try await _add(content, name: name, with: certificate)
	}
	
	/// Makes a fresh profile for the same apps an existing one covers.
	func renew(_ pair: CertificatePair) async throws {
		guard
			let pattern = Storage.shared.getProvisionFileDecoded(for: pair)?.appIDPattern,
			pattern.hasSuffix("*")
		else {
			throw Failure.badIdentifier(pair.nickname ?? "")
		}
		let certificate = try await self.certificate()
		if let end = pair.expiration, certificate.expiration < end.addingTimeInterval(86400) {
			throw Failure.certificateEnding(certificate.expiration)
		}
		try await createProfile(for: pattern)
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
