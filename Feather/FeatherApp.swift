//
//  FeatherApp.swift
//  Feather
//
//  Created by samara on 10.04.2025.
//

import SwiftUI
import Nuke
import IDeviceSwift
import OSLog

@main
struct FeatherApp: App {
	@UIApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
	
	let heartbeat = HeartbeatManager.shared
	
	let storage = Storage.shared
	
	var body: some Scene {
		WindowGroup {
			ZStack(alignment: .bottom) {
				VariedTabbarView()
					.environment(\.managedObjectContext, storage.context)
					.onOpenURL(perform: _handleURL)
				
				ProgressCardView()
					.padding(.horizontal, 16)
					.padding(.bottom, Self._cardBottomPadding)
				
				KwillUpdateLockView()
			}
			.installWebview()
			.onReceive(NotificationCenter.default.publisher(for: .heartbeatInvalidHost)) { _ in
				DispatchQueue.main.async {
					UIAlertController.showAlertWithOk(
						title: "InvalidHostID",
						message: .localized("Your pairing file is invalid and is incompatible with your device, please import a valid pairing file.")
					)
				}
			}
			.onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
				ExpiryReminders.refresh()
				Task { await CompatibilityNotices.shared.refresh() }
			}
			.onReceive(NotificationCenter.default.publisher(for: .secretHealthNeedsHelp)) { note in
				guard let message = note.object as? String else { return }
				DispatchQueue.main.async {
					UIAlertController.showAlertWithOk(
						title: .localized("Saved Keys and Reinstalling Kwill"),
						message: message
					)
				}
			}
			// dear god help me
			.onAppear {
				KeyboardDismissal.install()
				KwillTheme.applyAppearance()
				KwillReadiness.shared.refresh()
				InstalledAppTracker.shared.backfillFromLibrary()
				AppUpdater.shared.removeOldKwillCopies()
				_reportDamagedLibrary()
				KwillUpdate.reportResult()
				Task { await KwillVPN.shared.turnOffLeftover() }
				Task { await SecretHealth.shared.check() }
			}
		}
	}
	
	/// Kwill had to start a new Library, and an empty one with no reason given would be alarming.
	private func _reportDamagedLibrary() {
		guard UserDefaults.standard.bool(forKey: Storage.damagedKey) else { return }
		UserDefaults.standard.removeObject(forKey: Storage.damagedKey)
		DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
			UIAlertController.showAlertWithOk(
				title: .localized("Your Library Couldn't Be Opened"),
				message: .localized("Its database was damaged, so Kwill started a new one. Restore a backup to get your certificates and settings back. The old files were kept, not deleted.")
			)
		}
	}
	
	/// Keeps the card clear of the tab bar, which floats higher on iOS 26
	private static var _cardBottomPadding: CGFloat {
		if #available(iOS 26.0, *) {
			110
		} else {
			58
		}
	}
	
	private func _handleURL(_ url: URL) {
		if url.scheme == LocalSetup.shortcutReply.scheme {
			if url.host == LocalSetup.shortcutReply.host {
				LocalSetup.shared.shortcutReplied()
			}
			return
		}
		
		// it would be cut off when Kwill closes
		guard !WorkGuard.isUpdatingKwill else { return }
		
		if url.scheme == "feather" {
			/// feather://import-certificate?p12=<base64>&mobileprovision=<base64>&password=<base64>
			if url.host == "import-certificate" {
				guard
					let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
					let queryItems = components.queryItems
				else {
					return
				}
				
				func queryValue(_ name: String) -> String? {
					queryItems.first(where: { $0.name == name })?.value?.removingPercentEncoding
				}
				
				guard
					let p12Base64 = queryValue("p12"),
					let provisionBase64 = queryValue("mobileprovision"),
					let passwordBase64 = queryValue("password"),
					let passwordData = Data(base64Encoded: passwordBase64),
					let password = String(data: passwordData, encoding: .utf8)
				else {
					return
				}
				
				let generator = UINotificationFeedbackGenerator()
				generator.prepare()
				
				guard
					let p12URL = FileManager.default.decodeAndWrite(base64: p12Base64, pathComponent: ".p12"),
					let provisionURL = FileManager.default.decodeAndWrite(base64: provisionBase64, pathComponent: ".mobileprovision"),
					FR.checkPasswordForCertificate(for: p12URL, with: password, using: provisionURL)
				else {
					generator.notificationOccurred(.error)
					return
				}
				
				let name = CertificateReader(provisionURL).decoded?.Name ?? .localized("Unknown")
				let alert = UIAlertController(
					title: .localized("Add This Certificate?"),
					message: .localized("A link wants to add “%@” to Kwill. Only continue if you were expecting it, because Kwill could sign your apps with it.", arguments: name),
					preferredStyle: .alert
				)
				alert.addAction(UIAlertAction(title: .localized("Cancel"), style: .cancel) { _ in
					try? FileManager.default.removeItem(at: p12URL)
					try? FileManager.default.removeItem(at: provisionURL)
				})
				alert.addAction(UIAlertAction(title: .localized("Add"), style: .default) { _ in
					FR.handleCertificateFiles(
						p12URL: p12URL,
						provisionURL: provisionURL,
						p12Password: password
					) { error in
						if let error = error {
							UIAlertController.showAlertWithOk(title: .localized("Error"), message: error.localizedDescription, copyable: true)
						} else {
							generator.notificationOccurred(.success)
						}
					}
				})
				UIApplication.topViewController()?.present(alert, animated: true)
				
				return
			}
			/// feather://export-certificate?callback_template=<template>
			/// ?callback_template=: This is how we callback to the application requesting the certificate, this will be a url scheme
			/// 	example: livecontainer%3A%2F%2Fcertificate%3Fcert%3D%24%28BASE64_CERT%29%26password%3D%24%28PASSWORD%29
			/// 	decoded: livecontainer://certificate?cert=$(BASE64_CERT)&password=$(PASSWORD)
			/// $(BASE64_CERT) and $(PASSWORD) must be presenting in the callback template so we can replace them with the proper content
			if url.host == "export-certificate" {
				guard
					let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
				else {
					return
				}
				
				let queryItems = components.queryItems?.reduce(into: [String: String]()) { $0[$1.name.lowercased()] = $1.value } ?? [:]
				guard let callbackTemplate = queryItems["callback_template"]?.removingPercentEncoding else { return }
				
				FR.exportCertificateAndOpenUrl(using: callbackTemplate)
			}
			/// feather://source/<url>
			if let fullPath = url.validatedScheme(after: "/source/") {
				UIAlertController.showAlertWithCancel(
					title: .localized("Add This Source?"),
					message: .localized("A link wants to add this source. Only add sources you trust, because apps come from them:") + "\n\n\(fullPath)",
					actions: [
						UIAlertAction(title: .localized("Add"), style: .default) { _ in
							FR.handleSource(fullPath) { }
						}
					]
				)
			}
			/// feather://install/<url.ipa>
			if
				let fullPath = url.validatedScheme(after: "/install/"),
				let downloadURL = URL(string: fullPath)
			{
				guard KwillReadiness.snapshotReady else {
					KwillReadiness.shared.presentBlocked()
					return
				}
				UIAlertController.showAlertWithCancel(
					title: .localized("Download App?"),
					message: .localized("A link wants Kwill to download this file:") + "\n\n\(downloadURL.absoluteString)",
					actions: [
						UIAlertAction(title: .localized("Download"), style: .default) { _ in
							_ = DownloadManager.shared.startDownload(from: downloadURL)
						}
					]
				)
			}
		} else {
			if url.pathExtension == "ipa" || url.pathExtension == "tipa" {
				guard KwillReadiness.snapshotReady else {
					KwillReadiness.shared.presentBlocked()
					return
				}
				if FileManager.default.isFileFromFileProvider(at: url) {
					guard url.startAccessingSecurityScopedResource() else { return }
				}
				guard let download = DownloadManager.shared.startArchive(
					from: url,
					id: "FeatherManualDownload_\(UUID().uuidString)"
				) else { return }
				try? DownloadManager.shared.handlePachageFile(url: url, dl: download)
				
				return
			}
		}
	}
}

class AppDelegate: NSObject, UIApplicationDelegate {
	func application(
		_ application: UIApplication,
		didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
	) -> Bool {
		URLProtocol.registerClass(GitHubSourceProtocol.self)
		_createPipeline()
		_createDocumentsDirectories()
		LocalCertificate.syncBackup()
		BackupStaging.cleanupInterrupted()
		ResetView.clearWorkCache()
		_addDefaultCertificates()
		return true
	}
	
	private func _createPipeline() {
		DataLoader.sharedUrlCache.diskCapacity = 0
		
		let pipeline = ImagePipeline {
			let dataLoader: DataLoader = {
				let config = URLSessionConfiguration.default
				config.urlCache = nil
				return DataLoader(configuration: config)
			}()
			let dataCache = try? DataCache(name: "thewonderofyou.Feather.datacache") // disk cache
			let imageCache = Nuke.ImageCache() // memory cache
			dataCache?.sizeLimit = 500 * 1024 * 1024
			imageCache.costLimit = 100 * 1024 * 1024
			$0.dataCache = dataCache
			$0.imageCache = imageCache
			$0.dataLoader = dataLoader
			$0.dataCachePolicy = .automatic
			$0.isStoringPreviewsInMemoryCache = false
		}
		
		ImagePipeline.shared = pipeline
	}
	
	private func _createDocumentsDirectories() {
		let fileManager = FileManager.default

		let directories: [URL] = [
			fileManager.archives,
			fileManager.certificates,
			fileManager.signed,
			fileManager.unsigned
		]
		
		for url in directories {
			try? fileManager.createDirectoryIfNeeded(at: url)
		}
	}
	
	private func _addDefaultCertificates() {
		guard
			UserDefaults.standard.bool(forKey: "feather.didImportDefaultCertificates") == false,
			let signingAssetsURL = Bundle.main.url(forResource: "signing-assets", withExtension: nil)
		else {
			return
		}
		
		do {
			let folderContents = try FileManager.default.contentsOfDirectory(
				at: signingAssetsURL,
				includingPropertiesForKeys: nil,
				options: .skipsHiddenFiles
			)
			
			for folderURL in folderContents {
				guard folderURL.hasDirectoryPath else { continue }
				
				let certName = folderURL.lastPathComponent
				
				let p12Url = folderURL.appendingPathComponent("cert.p12")
				let provisionUrl = folderURL.appendingPathComponent("cert.mobileprovision")
				let passwordUrl = folderURL.appendingPathComponent("cert.txt")
				
				guard
					FileManager.default.fileExists(atPath: p12Url.path),
					FileManager.default.fileExists(atPath: provisionUrl.path),
					FileManager.default.fileExists(atPath: passwordUrl.path)
				else {
					Logger.misc.warning("Skipping \(certName): missing required files")
					continue
				}
				
				let password = try String(contentsOf: passwordUrl, encoding: .utf8)
				
				FR.handleCertificateFiles(
					p12URL: p12Url,
					provisionURL: provisionUrl,
					p12Password: password,
					certificateName: certName,
					isDefault: true
				) { _ in
					
				}
			}
			UserDefaults.standard.set(true, forKey: "feather.didImportDefaultCertificates")
		} catch {
			Logger.misc.error("Failed to list signing-assets: \(error)")
		}
	}

}
