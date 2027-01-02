//
//  AppStoreCopy.swift
//  Kwill
//

import Foundation
import NimbleExtensions
import UIKit

/// An app that's still the way the App Store made it, locked to the Apple Account that
/// downloaded it. Signing would break it, so Kwill installs the file it came as, unchanged.
/// iOS decides whether this device may open it.
@MainActor
enum AppStoreCopy {
	nonisolated static let fileName = "Original.ipa"
	nonisolated static let detailsName = "iTunesMetadata.plist"
	
	/// By UUID. An app in the Library never changes, so each one is only read once.
	private static var _known: [String: Bool] = [:]
	
	static func isLocked(_ app: AppInfoPresentable) -> Bool {
		guard !app.isSigned, let uuid = app.uuid else { return false }
		if let known = _known[uuid] { return known }
		// still being imported, so look again later
		guard let bundle = Storage.shared.getAppDirectory(for: app) else { return false }
		let result = Self.isLocked(bundle)
		_known[uuid] = result
		return result
	}
	
	nonisolated static func isLocked(_ bundle: URL) -> Bool {
		guard
			let info = NSDictionary(contentsOf: bundle.appendingPathComponent("Info.plist")),
			let executable = info["CFBundleExecutable"] as? String
		else {
			return false
		}
		return BinaryInfo(bundle.appendingPathComponent(executable))?.isEncrypted == true
	}
	
	/// The file it was imported from
	static func original(of app: AppInfoPresentable) -> URL? {
		guard let file = Storage.shared.getUuidDirectory(for: app)?.appendingPathComponent(fileName) else { return nil }
		return FileManager.default.fileExists(atPath: file.path) ? file : nil
	}
	
	/// Whoever downloaded it, if the file says so
	static func account(of app: AppInfoPresentable) -> String? {
		guard
			let file = Storage.shared.getUuidDirectory(for: app)?.appendingPathComponent(detailsName),
			let details = NSDictionary(contentsOf: file)
		else {
			return nil
		}
		let download = details["com.apple.iTunesStore.downloadInfo"] as? [String: Any]
		let info = download?["accountInfo"] as? [String: Any]
		return [details["apple-id"], details["appleId"], details["userName"], info?["AppleID"]]
			.compactMap { $0 as? String }
			.first { !$0.isEmpty }
	}
	
	/// Without its license it can't be opened on any device.
	nonisolated static func hasLicense(_ bundle: URL) -> Bool {
		let folder = bundle.appendingPathComponent("SC_Info", isDirectory: true)
		let files = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
		return files.contains { $0.lowercased().hasSuffix(".sinf") }
	}
	
	// MARK: Installing
	
	static func install(_ app: AppInfoPresentable) {
		guard UserDefaults.standard.integer(forKey: "Feather.installationMethod") != 0 else {
			UIAlertController.showAlertWithOk(
				title: .localized("Use a Different Install Method"),
				message: .localized("App Store copies can only be installed with On-Device or iDevice. You can change it in Settings, under Installation.")
			)
			return
		}
		guard original(of: app) != nil else {
			UIAlertController.showAlertWithOk(
				title: .localized("Import It Again"),
				message: .localized("Kwill needs the original file to install an App Store copy, and it doesn't have this one's.")
			)
			return
		}
		// iOS doesn't let one replace a copy that was signed by someone else
		if InstalledAppTracker.shared.isInstalled(bundleID: app.identifier) {
			_explainSignedCopy(app)
			return
		}
		InstallCoordinator.shared.startInstall(app)
	}
	
	private static func _explainSignedCopy(_ app: AppInfoPresentable) {
		var actions: [UIAlertAction] = []
		if AppProtection.canDeleteFromDevice(app) {
			actions.append(UIAlertAction(title: AppProtection.deleteTitle, style: .destructive) { _ in
				Task { @MainActor in AppProtection.deleteFromDevice(app) }
			})
		}
		actions.append(UIAlertAction(title: .localized("Cancel"), style: .cancel))
		UIAlertController.showAlert(
			title: .localized("Delete the Copy You Have First"),
			message: .localized("The %@ on your device was signed by Kwill, and iOS won't replace it with an App Store copy. Deleting it erases its data, so make sure you can sign back in.", arguments: app.name ?? .localized("app")),
			style: .alert,
			actions: actions
		)
	}
}
