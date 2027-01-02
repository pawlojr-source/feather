//
//  enum.swift
//  Feather
//
//  Created by samara on 3.05.2025.
//

import Foundation
import Combine
import UIKit.UIImpactFeedbackGenerator
import BackgroundTasks
import OSLog

class Download: Identifiable, @unchecked Sendable {
	@Published var progress: Double = 0.0
	@Published var bytesDownloaded: Int64 = 0
	@Published var totalBytes: Int64 = 0
	@Published var unpackageProgress: Double = 0.0
	
	var overallProgress: Double {
		onlyArchiving
		? unpackageProgress
		: (0.3 * unpackageProgress) + (0.7 * progress)
	}
	
	var task: URLSessionDownloadTask?
	var resumeData: Data?
	
	let id: String
	let url: URL
	let fileName: String
	let onlyArchiving: Bool
	var sourceProvenance: SourceAppProvenance?
	/// The app this became in the Library
	var importedUUID: String?
	/// A file outside Kwill that iOS lets it read until this is over
	var borrowedFile: URL?
	
	init(
		id: String,
		url: URL,
		onlyArchiving: Bool = false,
		sourceProvenance: SourceAppProvenance? = nil
	) {
		self.id = id
		self.url = url
		self.onlyArchiving = onlyArchiving
		self.sourceProvenance = sourceProvenance
		self.fileName = url.lastPathComponent
	}
	
	deinit {
		borrowedFile?.stopAccessingSecurityScopedResource()
	}
}

private struct DownloadResponseError: LocalizedError {
	let status: Int
	
	var errorDescription: String? {
		switch status {
		case 404, 410:
			.localized("The file isn't at this link anymore.")
		case 401, 403:
			.localized("The website didn't allow this download. The link may have expired or need a sign-in.")
		default:
			.localized("The website couldn't send the file (error %@).", arguments: "\(status)")
		}
	}
}

class DownloadManager: NSObject, ObservableObject {
	static let shared = DownloadManager()
	
	@Published var downloads: [Download] = []
	@Published private(set) var waitingImportCount = 0
	private var _waitingImports: [(url: URL, download: Download)] = []
	private var _resumingImportIDs: Set<String> = []
	
	private struct PendingImport: Codable {
		let id: String
		let fileName: String
		let path: String
		/// Missing in files kept by earlier versions
		var sourceProvenance: SourceAppProvenance?
	}
	
	private static var _pendingFolder: URL {
		URL.applicationSupportDirectory.appendingPathComponent("PendingImports", isDirectory: true)
	}
	
	private static var _pendingIndex: URL {
		_pendingFolder.appendingPathComponent("pending.json")
	}
	
	/// Answers on the main thread, which is the only one that touches `downloads`
	private var _session: URLSession!
	
	private static var _downloadsFolder: URL {
		FileManager.default.temporaryDirectory.appendingPathComponent("FeatherDownloads", isDirectory: true)
	}
	
	#if !targetEnvironment(macCatalyst)
	private func _updateBackgroundAudioState() {
		if #unavailable(iOS 26.0){
			if !downloads.isEmpty {
				BackgroundAudioManager.shared.start()
			} else {
				Task { @MainActor in
					// an install may still need it
					guard self.downloads.isEmpty, !InstallCoordinator.shared.isInstalling else { return }
					BackgroundAudioManager.shared.stop()
				}
			}
		}
	}
	#endif
	
	override init() {
		super.init()
		let configuration = URLSessionConfiguration.default
		_session = URLSession(configuration: configuration, delegate: self, delegateQueue: .main)
		_loadPendingImports()
	}
	
	private func _loadPendingImports() {
		guard
			let data = try? Data(contentsOf: Self._pendingIndex),
			let records = try? JSONDecoder().decode([PendingImport].self, from: data)
		else { return }
		var seen: Set<String> = []
		for record in records where seen.insert(record.id).inserted {
			let url = Self._pendingFolder.appendingPathComponent(record.fileName)
			guard FileManager.default.fileExists(atPath: url.path) else { continue }
			let download = Download(id: record.id, url: url, onlyArchiving: true, sourceProvenance: record.sourceProvenance)
			_waitingImports.append((url, download))
		}
		waitingImportCount = _waitingImports.count
		if _waitingImports.count != records.count {
			_savePendingIndex()
		}
	}
	
	private func _savePendingIndex() {
		let records = _waitingImports.map {
			PendingImport(
				id: $0.download.id,
				fileName: $0.url.lastPathComponent,
				path: $0.url.path,
				sourceProvenance: $0.download.sourceProvenance
			)
		}
		guard let data = try? JSONEncoder().encode(records) else { return }
		try? FileManager.default.createDirectory(at: Self._pendingFolder, withIntermediateDirectories: true)
		try? data.write(to: Self._pendingIndex, options: [.atomic, .completeFileProtection])
	}
	
	private func _keepPendingFile(url: URL, id: String) -> URL? {
		let manager = FileManager.default
		let folder = Self._pendingFolder
		guard (try? manager.createDirectory(at: folder, withIntermediateDirectories: true)) != nil else { return nil }
		let name = "\(id)-\(url.lastPathComponent)"
		let destination = folder.appendingPathComponent(name)
		if url.path != destination.path {
			try? manager.removeItem(at: destination)
			do {
				try manager.copyItem(at: url, to: destination)
			} catch {
				return nil
			}
		}
		return destination
	}
	
	private func _removePending(id: String) {
		_resumingImportIDs.remove(id)
		if let index = _waitingImports.firstIndex(where: { $0.download.id == id }) {
			let item = _waitingImports.remove(at: index)
			waitingImportCount = _waitingImports.count
			try? FileManager.default.removeItem(at: item.url)
		} else if
			let files = try? FileManager.default.contentsOfDirectory(
				at: Self._pendingFolder,
				includingPropertiesForKeys: nil
			)
		{
			for file in files where file.lastPathComponent.hasPrefix("\(id)-") {
				try? FileManager.default.removeItem(at: file)
			}
		}
		_savePendingIndex()
	}
	
	func startDownload(
		from url: URL,
		id: String = UUID().uuidString,
		sourceProvenance: SourceAppProvenance? = nil
	) -> Download? {
		guard KwillReadiness.snapshotReady else {
			Task { @MainActor in KwillReadiness.shared.presentBlocked() }
			return nil
		}
		let requestHasSourceProvenance = sourceProvenance != nil
		if let existingDownload = downloads.first(where: {
			$0.url == url && ($0.sourceProvenance != nil) == requestHasSourceProvenance
		}) {
			resumeDownload(existingDownload)
			Task { @MainActor in
				AppActivityCenter.shared.registerDownload(existingDownload)
			}
			return existingDownload
		}
		
		let download = Download(id: id, url: url, sourceProvenance: sourceProvenance)
		
		let task = _session.downloadTask(with: url)
		download.task = task
		task.resume()
		
		downloads.append(download)
		
		Task { @MainActor in
			AppActivityCenter.shared.registerDownload(download)
		}
		
		#if !targetEnvironment(macCatalyst)
		if #available(iOS 26.0, *) {
			BackgroundTaskManager.shared.startTask(for: id, filename: url.lastPathComponent)
		} else {
			_updateBackgroundAudioState()
		}
		#endif
		
		return download
	}
	
	func startArchive(
		from url: URL,
		id: String = UUID().uuidString
	) -> Download? {
		guard KwillReadiness.snapshotReady else {
			Task { @MainActor in KwillReadiness.shared.presentBlocked() }
			return nil
		}
		let download = Download(id: id, url: url, onlyArchiving: true)
		downloads.append(download)
		
		Task { @MainActor in
			AppActivityCenter.shared.registerDownload(download)
		}
		
		#if !targetEnvironment(macCatalyst)
		_updateBackgroundAudioState()
		#endif
		
		return download
	}
	
	func resumeDownload(_ download: Download) {
		if let resumeData = download.resumeData {
			let task = _session.downloadTask(withResumeData: resumeData)
			download.task = task
			task.resume()
			
			#if !targetEnvironment(macCatalyst)
			_updateBackgroundAudioState()
			#endif
		} else if let url = download.task?.originalRequest?.url {
			let task = _session.downloadTask(with: url)
			download.task = task
			task.resume()
			
			#if !targetEnvironment(macCatalyst)
			_updateBackgroundAudioState()
			#endif
		}
	}
		
	@MainActor
	func resumeWaitingImports() {
		guard KwillReadiness.snapshotReady, !_waitingImports.isEmpty else { return }
		for item in _waitingImports {
			let id = item.download.id
			guard !_resumingImportIDs.contains(id) else { continue }
			_resumingImportIDs.insert(id)
			AppActivityCenter.shared.registerDownload(item.download)
			try? importPackage(url: item.url, dl: item.download)
		}
	}
	
	@MainActor
	private func _retryKeptImports() {
		guard KwillReadiness.snapshotReady else {
			// the file is still kept, and the Library says so
			KwillReadiness.shared.presentBlocked()
			return
		}
		resumeWaitingImports()
	}
	
	/// Says on the card that a download went wrong. Try Again starts it over,
	/// unless whoever started it already has a better way.
	private func _failDownload(_ download: Download, message: String) {
		Task { @MainActor in
			let center = AppActivityCenter.shared
			let startOver: () -> Void = {
				_ = DownloadManager.shared.startDownload(
					from: download.url,
					id: download.id,
					sourceProvenance: download.sourceProvenance
				)
			}
			let retry = center.activity(for: download.id)?.retry ?? startOver
			center.failed(download.id, message: message, retry: retry)
		}
	}

	/// Lets go of what keeps a download running in the background
	private func _downloadStopped(_ id: String) {
		#if !targetEnvironment(macCatalyst)
		_updateBackgroundAudioState()
		if #available(iOS 26.0, *) {
			BackgroundTaskManager.shared.stopTask(for: id, success: false)
		}
		#endif
	}
	
	func cancelDownload(_ download: Download) {
		download.task?.cancel()
		_tellUpdater(download, message: nil)
		
		Task { @MainActor in
			AppActivityCenter.shared.remove(download.id)
		}
		
		if let index = downloads.firstIndex(where: { $0.id == download.id }) {
			downloads.remove(at: index)
			
			#if !targetEnvironment(macCatalyst)
			_updateBackgroundAudioState()

			if #available(iOS 26.0, *) {
				BackgroundTaskManager.shared.stopTask(for: download.id, success: false)
			}
			#endif
		}
	}
	
	private func _tellUpdater(_ download: Download, message: String?) {
		let id = download.id
		let importedUUID = download.importedUUID
		Task { @MainActor in
			AppUpdater.shared.downloadEnded(id: id, importedUUID: importedUUID, message: message)
		}
	}
	
	func getDownload(by id: String) -> Download? {
		return downloads.first(where: { $0.id == id })
	}
	
	func getDownloadIndex(by id: String) -> Int? {
		return downloads.firstIndex(where: { $0.id == id })
	}
	
	func getDownloadTask(by task: URLSessionDownloadTask) -> Download? {
		return downloads.first(where: { $0.task == task })
	}
}

extension DownloadManager: URLSessionDownloadDelegate {
	/// Its contents are in the Library now, so keeping it would only use up storage.
	private static func _removeDownloadedFile(_ url: URL) {
		let folder = url.deletingLastPathComponent()
		guard folder.deletingLastPathComponent().lastPathComponent == _downloadsFolder.lastPathComponent else { return }
		try? FileManager.default.removeItem(at: folder)
	}
	
	func importPackage(url: URL, dl: Download) throws {
		guard KwillReadiness.snapshotReady else {
			let keptURL = _keepPendingFile(url: url, id: dl.id) ?? url
			DispatchQueue.main.async {
				self._resumingImportIDs.remove(dl.id)
				if !self._waitingImports.contains(where: { $0.download.id == dl.id }) {
					self._waitingImports.append((keptURL, dl))
					self.waitingImportCount = self._waitingImports.count
					self._savePendingIndex()
				}
				// the kept-download banner in the Library tells this story instead
				Task { @MainActor in
					AppActivityCenter.shared.remove(dl.id)
				}
				UIAlertController.showAlertWithOk(
					title: .localized("Import Kept"),
					message: .localized("Kwill isn't ready yet, so the download was kept. Finish setup and it will continue, even after reopening Kwill.")
				)
			}
			return
		}
		let id = dl.id
		Task.detached(priority: .userInitiated) {
			guard let preview = IPAPreview.read(url) else { return }
			await AppActivityCenter.shared.describe(id: id, as: preview)
		}
		FR.handlePackageFile(url, download: dl) { err in
			if let err {
				if err is KwillNotReadyError {
					self._resumingImportIDs.remove(dl.id)
					self._savePendingIndex()
					Task { @MainActor in
						AppActivityCenter.shared.remove(dl.id)
					}
				} else {
					// a kept file stays until it's imported or its card is cleared
					let isKept = self._waitingImports.contains(where: { $0.download.id == dl.id })
					if isKept {
						self._resumingImportIDs.remove(dl.id)
					} else {
						self._removePending(id: dl.id)
					}
					let generator = UINotificationFeedbackGenerator()
					generator.notificationOccurred(.error)
					let message = err.localizedDescription
					Task { @MainActor in
						let center = AppActivityCenter.shared
						let importAgain: () -> Void = {
							if isKept {
								self._retryKeptImports()
								return
							}
							// one from the Store still has to be installed as it is
							let isFromStore = dl.id.hasPrefix(AppActivityCenter.storePrefix)
							let prefix = isFromStore ? AppActivityCenter.storePrefix : "FeatherManualDownload_"
							guard let fresh = self.startArchive(from: url, id: prefix + UUID().uuidString) else { return }
							fresh.sourceProvenance = dl.sourceProvenance
							try? self.importPackage(url: url, dl: fresh)
						}
						let activity = center.activity(for: dl.id)
						center.failed(dl.id, message: message, retry: activity?.retry ?? importAgain)
						if isKept {
							activity?.onClear = {
								self._removePending(id: dl.id)
							}
						}
					}
				}
			} else if dl.importedUUID == nil {
				// it unpacked, but there was no app inside
				self._removePending(id: dl.id)
				Task { @MainActor in
					let center = AppActivityCenter.shared
					center.failed(
						dl.id,
						message: .localized("The download isn't an app Kwill can read."),
						retry: center.activity(for: dl.id)?.retry
					)
				}
			} else {
				self._removePending(id: dl.id)
				Self._removeDownloadedFile(url)
				NotificationCenter.default.post(name: Notification.Name("Kwill.didImportApp"), object: dl.importedUUID)
				let importedUUID = dl.importedUUID
				Task { @MainActor in
					if let importedUUID {
						AppActivityCenter.shared.imported(id: dl.id, importedUUID: importedUUID)
					}
				}
			}
			
			self._tellUpdater(dl, message: err?.localizedDescription ?? String.localized("The download isn't an app Kwill can read."))
			
			DispatchQueue.main.async {
				if let index = DownloadManager.shared.getDownloadIndex(by: dl.id) {
					DownloadManager.shared.downloads.remove(at: index)
					
					#if !targetEnvironment(macCatalyst)
					if #available(iOS 26.0, *) {
						BackgroundTaskManager.shared.updateProgress(for: dl.id, progress: 1.0)
					}
					
					self._updateBackgroundAudioState()
					#endif
				}
			}
		}
	}
	
	func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
		guard let download = getDownloadTask(by: downloadTask) else { return }
		
		// a folder each, because two apps can come with the same file name
		let folder = Self._downloadsFolder.appendingPathComponent(UUID().uuidString, isDirectory: true)
		
		do {
			// an error page isn't an app
			if
				let response = downloadTask.response as? HTTPURLResponse,
				!(200...299).contains(response.statusCode)
			{
				throw DownloadResponseError(status: response.statusCode)
			}
			
			// Use the server-suggested filename if available, otherwise fallback
			let suggestedFileName = downloadTask.response?.suggestedFilename ?? download.fileName
			let destinationURL = folder.appendingPathComponent((suggestedFileName as NSString).lastPathComponent)
			
			try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
			try FileManager.default.moveItem(at: location, to: destinationURL)
			
			Task { @MainActor in
				AppActivityCenter.shared.preparing(id: download.id)
			}
			
			try importPackage(url: destinationURL, dl: download)
		} catch {
			Logger.misc.error("Couldn't use a downloaded file: \(error.localizedDescription)")
			_tellUpdater(download, message: error.localizedDescription)
			_failDownload(download, message: error.localizedDescription)
			DispatchQueue.main.async {
				self.downloads.removeAll { $0.id == download.id }
				self._downloadStopped(download.id)
			}
		}
	}
	
	func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
		guard let download = getDownloadTask(by: downloadTask) else { return }
		
		DispatchQueue.main.async {
			download.progress = totalBytesExpectedToWrite > 0
			? Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)
			: 0
			download.bytesDownloaded = totalBytesWritten
			download.totalBytes = totalBytesExpectedToWrite
			
			Task { @MainActor in
				AppActivityCenter.shared.updateDownload(
					id: download.id,
					progress: download.progress,
					bytes: totalBytesWritten,
					total: totalBytesExpectedToWrite
				)
			}
			
			#if !targetEnvironment(macCatalyst)
			if #available(iOS 26.0, *) {
				BackgroundTaskManager.shared.updateProgress(for: download.id, progress: download.overallProgress)
			}
			#endif
		}
	}
	
	func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
		guard
			let error,
			let downloadTask = task as? URLSessionDownloadTask,
			let download = getDownloadTask(by: downloadTask)
		else {
			return
		}
		
		let isCancelled = (error as NSError).code == NSURLErrorCancelled
		_tellUpdater(download, message: isCancelled ? nil : error.localizedDescription)
		
		if !isCancelled {
			_failDownload(download, message: error.localizedDescription)
		} else {
			Task { @MainActor in
				AppActivityCenter.shared.remove(download.id)
			}
		}
		
		DispatchQueue.main.async {
			if let index = self.getDownloadIndex(by: download.id) {
				self.downloads.remove(at: index)
			}
			self._downloadStopped(download.id)
		}
	}
}
