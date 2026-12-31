//
//  SavedP12.swift
//  Kwill
//

import CryptoKit
import Foundation
import NIOSSL
import Security

/// A .p12 that was already imported with another certificate.
struct SavedP12: Identifiable {
	let id: String
	let url: URL
	let password: String
	let name: String
	
	/// Every different .p12 Kwill has, newest first, then any added for the developer account.
	@MainActor
	static func all() -> [SavedP12] {
		var seen: Set<String> = []
		var result: [SavedP12] = []
		
		var files = Storage.shared.getAllCertificates().compactMap { pair -> (url: URL, password: String, name: String?)? in
			Storage.shared.getFile(.certificate, from: pair).map { (url: $0, password: pair.password ?? "", name: pair.nickname) }
		}
		files += DeveloperAccount.shared.p12Files.map { (url: $0.url, password: $0.password, name: nil as String?) }
		
		for file in files {
			guard
				let data = try? Data(contentsOf: file.url)
			else {
				continue
			}
			
			let id = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
			guard seen.insert(id).inserted else { continue }
			
			let summary = certificate(at: file.url, password: file.password)
				.flatMap { SecCertificateCopySubjectSummary($0) as String? }
			
			result.append(SavedP12(
				id: id,
				url: file.url,
				password: file.password,
				name: summary ?? file.name ?? file.url.lastPathComponent
			))
		}
		
		return result
	}
	
	/// The certificate inside a .p12, or nil if it can't be read.
	static func certificate(at url: URL, password: String) -> SecCertificate? {
		guard let data = try? Data(contentsOf: url) else { return nil }
		
		var items: CFArray?
		let options = [kSecImportExportPassphrase as String: password] as CFDictionary
		guard
			SecPKCS12Import(data as CFData, options, &items) == errSecSuccess,
			let first = (items as? [[String: Any]])?.first,
			let value = first[kSecImportItemIdentity as String]
		else {
			return nil
		}
		
		var certificate: SecCertificate?
		SecIdentityCopyCertificate(value as! SecIdentity, &certificate)
		return certificate
	}
	
	static func expiration(at url: URL, password: String) -> Date? {
		guard
			let certificate = certificate(at: url, password: password),
			let parsed = try? NIOSSLCertificate(
				bytes: [UInt8](SecCertificateCopyData(certificate) as Data),
				format: .der
			)
		else {
			return nil
		}
		return Date(timeIntervalSince1970: Double(parsed.notValidAfter))
	}
	
	/// Whether a profile was made with this .p12, or nil if that can't be worked out.
	static func matches(p12 url: URL, password: String, profile: Certificate) -> Bool? {
		guard
			let accepted = profile.DeveloperCertificates, !accepted.isEmpty,
			let leaf = certificate(at: url, password: password)
		else {
			return nil
		}
		return accepted.contains(SecCertificateCopyData(leaf) as Data)
	}
}
