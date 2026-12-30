//
//  SavedP12.swift
//  Quill
//

import CryptoKit
import Foundation
import Security

/// A .p12 that was already imported with another certificate.
struct SavedP12: Identifiable {
	let id: String
	let url: URL
	let password: String
	let name: String
	
	/// Every different .p12 in storage, newest first.
	static func all() -> [SavedP12] {
		var seen: Set<String> = []
		var result: [SavedP12] = []
		
		for pair in Storage.shared.getAllCertificates() {
			guard
				let url = Storage.shared.getFile(.certificate, from: pair),
				let data = try? Data(contentsOf: url)
			else {
				continue
			}
			
			let id = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
			guard seen.insert(id).inserted else { continue }
			
			let password = pair.password ?? ""
			let summary = certificate(at: url, password: password)
				.flatMap { SecCertificateCopySubjectSummary($0) as String? }
			
			result.append(SavedP12(
				id: id,
				url: url,
				password: password,
				name: summary ?? pair.nickname ?? url.lastPathComponent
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
