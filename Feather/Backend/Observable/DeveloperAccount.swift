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
	}
	
	enum Failure: LocalizedError {
		case notLinked
		case noCertificate
		case noDevices
		case badIdentifier(String)
		case certificateEnding(Date)
		
		var errorDescription: String? {
			switch self {
			case .notLinked:
				.localized("Link your developer account in Settings first.")
			case .noCertificate:
				.localized("None of your .p12 files belong to this account. Create a certificate first.")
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
	
	nonisolated static var folder: URL {
		URL.applicationSupportDirectory.appendingPathComponent("DeveloperAccount", isDirectory: true)
	}
	
	/// The .p12 Quill made, if it has made one
	private static var _p12URL: URL {
		folder.appendingPathComponent("Quill.p12")
	}
	
	var createdP12: URL? {
		FileManager.default.fileExists(atPath: Self._p12URL.path) ? Self._p12URL : nil
	}
	
	private init() {
		isLinked = SecretStore.read(Self._keyName) != nil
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
	}
	
	/// Forgets the key. The .p12 stays, as its key can't be made again.
	func unlink() {
		SecretStore.remove(Self._keyName)
		isLinked = false
	}
	
	// MARK: Certificates
	
	/// The .p12 to make profiles with: any on this device that's on the account, lasting longest first.
	func certificate() async throws -> Certificate {
		let accountCertificates = try await _api().list("certificates")
		
		var files = SavedP12.all().map { (url: $0.url, password: $0.password, name: $0.name) }
		if
			let url = createdP12,
			let password = SecretStore.read(Self._passwordName).flatMap({ String(data: $0, encoding: .utf8) })
		{
			files.append((url, password, .localized("Made by Quill")))
		}
		
		let matches = files.compactMap { file -> Certificate? in
			guard
				let certificate = SavedP12.certificate(at: file.url, password: file.password)
			else {
				return nil
			}
			let data = SecCertificateCopyData(certificate) as Data
			guard
				let match = accountCertificates.first(where: { resource in
					resource.string("certificateContent").flatMap { Data(base64Encoded: $0, options: .ignoreUnknownCharacters) } == data
				}),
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
				name: SecCertificateCopySubjectSummary(certificate) as String? ?? file.name,
				isDistribution: type.hasSuffix("DISTRIBUTION"),
				expiration: expiration,
				p12URL: file.url,
				password: file.password
			)
		}
		
		guard let best = matches.max(by: { $0.expiration < $1.expiration }) else {
			throw Failure.noCertificate
		}
		return best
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
			let data = made.string("certificateContent")
				.flatMap({ Data(base64Encoded: $0, options: .ignoreUnknownCharacters) })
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
			let content = profile.string("profileContent")
				.flatMap({ Data(base64Encoded: $0, options: .ignoreUnknownCharacters) })
		else {
			throw DeveloperAPI.Failure.unreadable
		}
		
		let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(name).mobileprovision")
		try content.write(to: url)
		defer { try? FileManager.default.removeItem(at: url) }
		try await _add(p12: certificate.p12URL, password: certificate.password, profile: url)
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
	
	private func _add(p12: URL, password: String, profile: URL) async throws {
		let hadCertificates = !Storage.shared.getAllCertificates().isEmpty
		
		try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
			FR.handleCertificateFiles(p12URL: p12, provisionURL: profile, p12Password: password) { error in
				if let error {
					continuation.resume(throwing: error)
				} else {
					continuation.resume()
				}
			}
		}
		
		// certificates are chosen by position and new ones go first, so keep the same one chosen
		if hadCertificates {
			let key = "feather.selectedCert"
			UserDefaults.standard.set(UserDefaults.standard.integer(forKey: key) + 1, forKey: key)
		}
	}
}
