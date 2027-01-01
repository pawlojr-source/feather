//
//  LiteHost.swift
//  Kwill
//

import Foundation
import Security
import UIKit

/// Kwill Lite is LiveContainer with Kwill and SideStore built in. This is Kwill's side of it:
/// it runs inside LiveContainer, shares its files, and restarts into the other parts.
@MainActor
enum LiteHost {
	/// Whether this is Kwill Lite. The same code runs as the regular Kwill everywhere else.
	nonisolated static let isActive = Bundle.main.bundleURL.lastPathComponent == "KwillApp.framework"
	
	enum Part: String {
		case liveContainer = "ui"
		case sideStore = "builtinSideStore"
	}
	
	// MARK: What LiveContainer offers
	
	private static func _host(_ name: String) -> AnyObject? {
		let selector = NSSelectorFromString(name)
		let defaults: NSObject.Type = UserDefaults.self
		guard defaults.responds(to: selector) else { return nil }
		return defaults.perform(selector)?.takeUnretainedValue()
	}
	
	/// LiveContainer's own settings; `standard` belongs to Kwill here.
	private static var _defaults: UserDefaults? { _host("lcUserDefaults") as? UserDefaults }
	/// Where LiveContainer keeps what its parts share, such as the certificate
	private static var _shared: UserDefaults? { _host("lcSharedDefaults") as? UserDefaults ?? _defaults }
	private static var _bundle: Bundle? { _host("lcMainBundle") as? Bundle }
	
	static var version: String {
		_bundle?.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
	}
	
	/// LiveContainer's Documents folder
	nonisolated static var documents: URL? {
		ProcessInfo.processInfo.environment["LC_HOME_PATH"].map {
			URL(fileURLWithPath: $0, isDirectory: true).appendingPathComponent("Documents", isDirectory: true)
		}
	}
	
	/// When this copy stops opening unless it's renewed
	static var expiration: Date? {
		_bundle?.url(forResource: "embedded", withExtension: "mobileprovision")
			.flatMap { CertificateReader($0).decoded }?
			.ExpirationDate
	}
	
	// MARK: Starting
	
	/// Tells LiveContainer that Kwill opened fine. After a few failures it opens its own screen instead.
	static func didStart() {
		_defaults?.removeObject(forKey: "KwillFailedStarts")
		shareSignIn()
		Task { await LiteSignIn.shared.refresh() }
	}
	
	/// LiveContainer hands this to SideStore when it opens.
	static func shareSignIn() {
		_defaults?.set(LiteSignIn.serialNumber, forKey: "KwillSideStoreSerial")
	}
	
	/// Restarts into another part. Opening the app again comes back to Kwill.
	static func open(_ part: Part) {
		_relaunch(part.rawValue, request: nil)
	}
	
	/// Runs an installed app, signing it again first if its signature ran out.
	static func run(_ app: LiteApp) {
		_relaunch(Part.liveContainer.rawValue, request: _request("livecontainer-launch", name: "bundle-name", value: app.folder))
	}
	
	private static func _request(_ host: String, name: String, value: String) -> String? {
		var components = URLComponents()
		components.scheme = "livecontainer"
		components.host = host
		components.queryItems = [URLQueryItem(name: name, value: value)]
		return components.string
	}
	
	private static func _relaunch(_ app: String?, request: String?) {
		let selector = NSSelectorFromString("kwillRelaunchWithApp:request:")
		guard let host = NSClassFromString("LCSharedUtils") as? NSObject.Type, host.responds(to: selector) else { return }
		Storage.shared.saveContext()
		UserDefaults.standard.synchronize()
		_ = host.perform(selector, with: app, with: request)
	}
	
	// MARK: The certificate
	
	/// Whether LiveContainer has what it needs to sign apps
	static var hasCertificate: Bool {
		_shared?.data(forKey: "LCCertificateData") != nil
	}
	
	/// Gives LiveContainer the certificate SideStore made when the user signed in. It's the
	/// same thing its own settings do.
	@discardableResult
	static func importCertificate() -> Bool {
		guard let shared = _shared, let certificate = _sideStoreItem("signingCertificate") else { return hasCertificate }
		let password = _sideStoreItem("signingCertificatePassword").flatMap { String(data: $0, encoding: .utf8) } ?? ""
		if shared.data(forKey: "LCCertificateData") != certificate {
			shared.set(certificate, forKey: "LCCertificateData")
			shared.set(password, forKey: "LCCertificatePassword")
			shared.set(Date(), forKey: "LCCertificateUpdateDate")
		}
		return true
	}
	
	private static func _sideStoreItem(_ account: String) -> Data? {
		let query: [String: Any] = [
			kSecClass as String: kSecClassGenericPassword,
			kSecAttrService as String: "com.kdt.livecontainer",
			kSecAttrAccount as String: account,
			kSecAttrSynchronizable as String: kSecAttrSynchronizableAny,
			kSecReturnData as String: true,
			kSecMatchLimit as String: kSecMatchLimitOne
		]
		var item: CFTypeRef?
		guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess else { return nil }
		return item as? Data
	}
	
	// MARK: Installing
	
	private nonisolated static var _inbox: URL? {
		documents?.appendingPathComponent("KwillInbox", isDirectory: true)
	}
	private static let _pendingKey = "Kwill.litePending"
	
	/// Hands an imported app to LiveContainer, which signs it and then comes back here.
	static func install(_ app: Imported) async throws {
		guard
			let uuid = app.uuid,
			let bundle = Storage.shared.getAppDirectory(for: app),
			let inbox = _inbox
		else {
			throw LiteError.missingApp
		}
		let file = try await Task.detached(priority: .userInitiated) {
			try? FileManager.default.removeItem(at: inbox)
			return try AppPackager.pack(bundle, into: inbox, named: uuid)
		}.value
		UserDefaults.standard.set(uuid, forKey: _pendingKey)
		_relaunch(Part.liveContainer.rawValue, request: _request("install", name: "url", value: file.absoluteString))
	}
	
	/// How the last install went, once. `error` is nil when it worked.
	static func takeResult() -> (name: String, error: String?)? {
		if let inbox = _inbox {
			try? FileManager.default.removeItem(at: inbox)
		}
		guard let uuid = UserDefaults.standard.string(forKey: _pendingKey) else { return nil }
		UserDefaults.standard.removeObject(forKey: _pendingKey)
		guard let result = _defaults?.string(forKey: "KwillResult") else { return nil }
		_defaults?.removeObject(forKey: "KwillResult")
		
		let imported = Storage.shared.getImported(uuid)
		let name = imported?.name ?? .localized("The app")
		guard result.isEmpty else { return (name, result) }
		if let imported {
			// LiveContainer has it now
			Storage.shared.deleteApp(for: imported)
		}
		return (name, nil)
	}
	
	enum LiteError: LocalizedError {
		case missingApp
		
		var errorDescription: String? {
			.localized("Kwill couldn't find this app's files. Import it again.")
		}
	}
}
