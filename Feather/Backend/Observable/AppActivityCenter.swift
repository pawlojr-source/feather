//
//  AppActivityCenter.swift
//  Kwill
//

import CoreData
import Combine
import NimbleExtensions
import UIKit

/// One app Kwill is working on, from the moment it starts downloading or importing
/// until it is signed and installed, or gives up. Its row shows a ring for this, and the
/// card only comes up when it needs the person.
@MainActor
final class AppActivity: ObservableObject, Identifiable {
	/// Where the app is right now, in words that can be shown as they are.
	enum Stage: Equatable {
		/// Waiting for another app to finish signing or installing
		case waiting(position: Int)
		case downloading
		case preparing
		case signing
		/// Kwill can't continue without the person using it
		case needsYou(String)
		case installing
		/// The story ended well; the text says what happened
		case done(String)
		/// The story ended badly; the text says what happened
		case failed(String)
	}
	
	/// Steps the ring counts, in the order they happen
	static let downloadStep = "downloaded"
	static let prepareStep = "prepared"
	static let signStep = "signed"
	
	let id: String
	let log = ActivityLog()
	let startedAt = Date()
	/// Extra logs worth sharing beside the activity's own, such as the install log
	var logExtras: [URL] = []
	
	@Published var stage: Stage {
		didSet { stageStartedAt = Date() }
	}
	/// When the current step began, so long steps can show they're still going
	private(set) var stageStartedAt = Date()
	@Published var name: String
	/// The Library app this activity belongs to, once there is one
	@Published var appUUID: String?
	/// A remote icon for apps that came from a source
	@Published var iconURL: URL?
	/// The icon from inside the file, until the app is unpacked
	@Published var fileIcon: UIImage?
	/// The Library app itself, for icons read from disk
	@Published var linkedApp: AppInfoPresentable?
	@Published var progress: Double?
	@Published var progressNote: String?
	/// The last time anything about this app moved forward
	@Published var lastMovement = Date()
	/// Steps this app has already finished, in the order they happened
	@Published private(set) var stepsDone: [String] = []
	/// What Try Again does, when there is a way out
	var retry: (() -> Void)?
	/// What Continue does while the app needs the person
	var onContinue: (() -> Void)?
	/// Cancel was tapped, but the current step has to finish first
	@Published var isCancelling = false
	/// This is Kwill replacing itself, so nothing else can be used meanwhile
	fileprivate(set) var updatesKwill = false
	/// Tidies up what was only kept for Try Again, once the card is cleared
	var onClear: (() -> Void)?
	/// A second way out, offered beside Try Again when it makes sense
	@Published var secondary: (title: String, action: () -> Void)?
	/// It's waiting for a VPN, so the card offers help with that
	@Published var needsVPN = false
	/// A newer version of an app that's already here
	@Published var isUpdate = false
	/// Kwill itself, from picking the file on
	var isKwill = false
	/// The furthest the ring has been, because it should never move backwards
	private var _peak = 0.0
	
	init(
		id: String,
		name: String,
		stage: Stage,
		appUUID: String? = nil,
		iconURL: URL? = nil,
		linkedApp: AppInfoPresentable? = nil
	) {
		self.id = id
		self.name = name
		self.stage = stage
		self.appUUID = appUUID
		self.iconURL = iconURL
		self.linkedApp = linkedApp
		self.stageStartedAt = Date()
	}
	
	/// True once the app reached the end of its story, good or bad
	var isSettled: Bool {
		switch stage {
		case .done, .failed: true
		default: false
		}
	}
	
	/// Kwill is busy with it right now, rather than waiting for the person
	var isWorking: Bool {
		if case .needsYou = stage { return false }
		return !isSettled
	}
	
	/// It has something to say that a row can't: a problem, a question, or a longer ending
	var needsCard: Bool {
		switch stage {
		case .needsYou, .failed: true
		case .done(let note): note.count > Self.shortNote
		default: false
		}
	}
	
	/// It just ended well, and a checkmark says enough
	var showsCheck: Bool {
		if case .done = stage { return !needsCard }
		return false
	}
	
	/// What fits under an app's name as it is
	fileprivate static let shortNote = 20
	
	/// The step, as it reads under the app's name
	var statusText: String {
		switch stage {
		case .waiting(let position):
			return position <= 1
				? .localized("Waiting its turn")
				: .localized("Waiting — %lld in line", arguments: position + 1)
		case .downloading:
			return progressNote.map { "\(stepWord) · \($0)" } ?? stepWord
		case .installing:
			return progressNote ?? stepWord
		case .done(let note):
			return needsCard ? stepWord : note
		default:
			return stepWord
		}
	}
	
	/// The step of an app that's on its way into the Library
	var arrivalText: String {
		guard case .preparing = stage else { return statusText }
		guard let progress else { return .localized("Adding…") }
		return String.localized("Adding…") + " \(Int(min(1, max(0, progress)) * 100))%"
	}
	
	/// The step in one word, for badges and lists
	var stepWord: String {
		switch stage {
		case .waiting: .localized("Waiting")
		case .downloading: .localized("Downloading")
		case .preparing: .localized("Preparing")
		case .signing: .localized("Signing")
		case .needsYou: .localized("Needs You")
		case .installing: .localized("Installing")
		case .done: .localized("Done")
		case .failed: .localized("Failed")
		}
	}
	
	/// True while this app is in line for, or busy with, signing
	var isSigning: Bool {
		switch stage {
		case .waiting, .signing: true
		default: false
		}
	}
	
	/// An SF Symbol for the step, for small badges
	var symbolName: String {
		switch stage {
		case .waiting: "clock"
		case .downloading: "arrow.down.circle"
		case .preparing: "archivebox"
		case .signing: "signature"
		case .needsYou: "hand.raised"
		case .installing: "square.and.arrow.down"
		case .done: "checkmark.circle"
		case .failed: "exclamationmark.circle"
		}
	}
	
	/// How far along all of it is, from the first step to the last. Steps that don't report
	/// anything move by time, slower and slower, so the ring never looks stuck.
	func overallProgress(at date: Date) -> Double {
		if case .done = stage { return 1 }
		let isDownloaded = stepsDone.contains(Self.downloadStep)
		let isPrepared = isDownloaded || stepsDone.contains(Self.prepareStep)
		// it starts at zero, whichever step comes first
		let signingStart = isDownloaded ? 0.6 : (isPrepared ? 0.3 : 0)
		let installingStart = isDownloaded ? 0.75 : (stepsDone.contains(Self.signStep) ? 0.55 : signingStart)
		let range: (from: Double, to: Double)
		switch stage {
		case .downloading: range = (0, 0.5)
		case .preparing: range = isDownloaded ? (0.5, 0.6) : (0, 0.3)
		case .signing: range = (signingStart, installingStart)
		case .installing: range = (installingStart, 0.98)
		default: return _peak
		}
		let elapsed = max(0, date.timeIntervalSince(stageStartedAt))
		let fraction = progress ?? 0.9 * (1 - exp(-elapsed / 12))
		_peak = max(_peak, range.from + (range.to - range.from) * min(1, max(0, fraction)))
		return _peak
	}
	
	/// Ends it, when that's possible. Signing can't be interrupted, and neither can Kwill
	/// replacing itself.
	var stop: (() -> Void)? {
		switch stage {
		case .downloading:
			return { [id] in
				if let download = DownloadManager.shared.getDownload(by: id) {
					DownloadManager.shared.cancelDownload(download)
				} else {
					AppActivityCenter.shared.remove(id)
				}
			}
		case .waiting, .installing:
			guard !isCancelling, !updatesKwill else { return nil }
			return { [weak self] in
				if let self { InstallCoordinator.shared.cancel(self) }
			}
		default:
			return nil
		}
	}
	
	/// Marks a step as finished so the ring knows how far along it is.
	func complete(_ step: String) {
		guard !stepsDone.contains(step) else { return }
		stepsDone.append(step)
	}
	
	/// Notes that the step moved forward, which tells working from stuck.
	func moved() {
		lastMovement = Date()
	}
}

/// The single place that knows what Kwill is doing to which app.
/// Rows show their own work; the card shows the front activity that needs the person.
@MainActor
final class AppActivityCenter: ObservableObject {
	static let shared = AppActivityCenter()
	
	@Published private(set) var activities: [AppActivity] = []
	@Published var isCardHidden = false
	/// The activity the user chose to look at, if any
	@Published private(set) var pinnedID: String?
	
	/// The one app allowed to sign and install right now, by activity id
	private var _turnID: String?
	private var _turnWaiters: [(id: String, resume: CheckedContinuation<Bool, Never>)] = []
	
	private init() {}
	
	// MARK: Lookup
	
	/// Everything that has something to say, in the order it started
	var needingCard: [AppActivity] {
		activities.filter(\.needsCard)
	}
	
	/// Apps on their way in that don't have a row in the Library yet
	/// - Parameter forTV: Whether they were brought in from the TV tab
	func incoming(forTV: Bool) -> [AppActivity] {
		activities.filter { activity in
			guard
				activity.isWorking,
				!activity.isKwill,
				activity.id.hasPrefix(Self.tvPrefix) == forTV
			else {
				return false
			}
			guard let uuid = activity.appUUID else { return true }
			return Storage.shared.getLibraryApp(uuid) == nil
		}
	}
	
	/// How the TV tab's imports are told apart
	static let tvPrefix = "FeatherManualDownload_TV_"
	/// And the ones from an app's page in the Store
	nonisolated static let storePrefix = "FeatherManualDownload_Store_"
	
	/// What the card should show: the activity the user picked, else the first
	/// one that needs them.
	var frontActivity: AppActivity? {
		let waiting = needingCard
		if
			let pinnedID,
			let pinned = waiting.first(where: { $0.id == pinnedID })
		{
			return pinned
		}
		return waiting.first
	}
	
	func activity(for id: String) -> AppActivity? {
		activities.first(where: { $0.id == id })
	}
	
	func activity(forAppUUID uuid: String) -> AppActivity? {
		let matches = activities.filter { $0.appUUID == uuid }
		return matches.first(where: { !$0.isSettled }) ?? matches.first
	}
	
	/// The activity still working on this app. One that already ended makes way,
	/// so new work always starts on a fresh card.
	private func _working(id: String, appUUID: String? = nil) -> AppActivity? {
		let matches = activities.filter {
			$0.id == id || (appUUID != nil && $0.appUUID == appUUID)
		}
		let working = matches.filter { !$0.isSettled }
		if let found = working.first(where: { $0.id == id }) ?? working.first {
			return found
		}
		matches.forEach { _remove($0) }
		return nil
	}
	
	// MARK: Registration
	
	/// A download or import has begun. Uses the download's id, so every later
	/// step of the same app updates the same card.
	@discardableResult
	func registerDownload(_ download: Download) -> AppActivity {
		if let existing = _working(id: download.id) {
			return existing
		}
		
		let name = download.sourceProvenance?.sourceAppName
			// a kept file has its id in front
			?? (download.fileName.replacingOccurrences(of: "\(download.id)-", with: "") as NSString).deletingPathExtension
		let activity = AppActivity(
			id: download.id,
			name: name,
			stage: download.onlyArchiving ? .preparing : .downloading,
			iconURL: download.sourceProvenance?.sourceAppIconURL
		)
		activity.log.note(download.onlyArchiving
			? "Started importing \(name)"
			: "Started downloading \(name)")
		activities.append(activity)
		return activity
	}
	
	/// A sign that begins on its own, such as Autopilot picking up a fresh import.
	@discardableResult
	func registerSign(
		id: String,
		name: String,
		appUUID: String,
		linkedApp: AppInfoPresentable?
	) -> AppActivity {
		if let existing = _working(id: id, appUUID: appUUID) {
			_keepIdentity(existing, appUUID: appUUID, name: name, linkedApp: linkedApp)
			return existing
		}
		
		let activity = AppActivity(
			id: id,
			name: name,
			stage: .signing,
			appUUID: appUUID,
			linkedApp: linkedApp
		)
		activity.log.note("Started signing \(name)")
		activities.append(activity)
		return activity
	}
	
	/// Notes which Library app an activity belongs to, so its cell can show the work.
	func attach(id: String, appUUID: String, name: String?, linkedApp: AppInfoPresentable?) {
		guard let activity = activity(for: id) else { return }
		_keepIdentity(activity, appUUID: appUUID, name: name, linkedApp: linkedApp)
	}
	
	private func _keepIdentity(
		_ activity: AppActivity,
		appUUID: String,
		name: String?,
		linkedApp: AppInfoPresentable?
	) {
		// Library cells look activities up by app, so they have to look again
		objectWillChange.send()
		activity.appUUID = appUUID
		if let linkedApp {
			activity.linkedApp = linkedApp
		}
		if let name, !name.isEmpty {
			activity.name = name
		}
	}
	
	/// What the file turned out to be. An app that's replacing another keeps that one's name.
	func describe(id: String, as preview: IPAPreview) {
		guard let activity = activity(for: id), activity.appUUID == nil, !activity.isKwill else { return }
		if let name = preview.name { activity.name = name }
		activity.fileIcon = preview.icon
	}
	
	// MARK: Download and import progress
	
	func updateDownload(id: String, progress: Double, bytes: Int64, total: Int64) {
		guard let activity = activity(for: id), case .downloading = activity.stage else { return }
		activity.progress = total > 0 ? progress : nil
		activity.progressNote = total > 0
			? "\(bytes.formattedByteCount) / \(total.formattedByteCount)"
			: bytes.formattedByteCount
		activity.moved()
	}
	
	/// The file has landed; the app is being unpacked into the Library.
	func preparing(id: String) {
		guard let activity = activity(for: id), case .downloading = activity.stage else { return }
		activity.complete(AppActivity.downloadStep)
		activity.stage = .preparing
		activity.progress = nil
		activity.progressNote = nil
		activity.log.note("Download finished; unpacking the app")
	}
	
	func updatePreparing(id: String, progress: Double) {
		guard let activity = activity(for: id), case .preparing = activity.stage else { return }
		activity.progress = progress
		activity.moved()
	}
	
	/// The app reached the Library. Whoever owns the next step decides what the
	/// card shows; until then it stays on Preparing.
	func imported(id: String, importedUUID: String) {
		guard let activity = activity(for: id), !activity.isSettled else { return }
		// it has a row of its own from here
		objectWillChange.send()
		activity.complete(AppActivity.prepareStep)
		activity.appUUID = importedUUID
		if let imported = Storage.shared.getImported(importedUUID) {
			activity.linkedApp = imported
			if let name = imported.name, !name.isEmpty {
				activity.name = name
			}
		}
		activity.log.note("Added to the Library")
	}
	
	// MARK: Signing
	
	/// The app's turn to sign came.
	func signing(_ id: String) {
		guard let activity = activity(for: id) else { return }
		activity.stage = .signing
		activity.progress = nil
		activity.progressNote = nil
		activity.moved()
		activity.log.note("Signing")
	}
	
	func signFinished(_ id: String) {
		guard let activity = activity(for: id) else { return }
		activity.complete(AppActivity.signStep)
		activity.log.note("Signed")
	}
	
	// MARK: Installing
	
	/// The install part of the story began.
	func installing(_ id: String) {
		guard let activity = activity(for: id) else { return }
		if activity.needsVPN {
			// its way out was about the VPN too
			activity.needsVPN = false
			activity.secondary = nil
		}
		activity.stage = .installing
		activity.progress = nil
		activity.progressNote = .localized("Packaging the app")
		activity.moved()
		activity.log.note("Installing")
	}
	
	/// From here on, Kwill is replacing itself.
	func lockForUpdate(_ activity: AppActivity) {
		guard !activity.updatesKwill else { return }
		objectWillChange.send()
		activity.updatesKwill = true
	}
	
	/// Word-by-word detail of where in the install the app is.
	func installDetail(_ id: String, note: String) {
		guard let activity = activity(for: id) else { return }
		guard case .installing = activity.stage else { return }
		activity.progressNote = note
		activity.moved()
	}
	
	/// An install that begins on its own, from a tap in the Library.
	@discardableResult
	func registerInstall(appUUID: String, name: String, linkedApp: AppInfoPresentable?) -> AppActivity {
		let id = "KwillInstall_\(appUUID)"
		if let existing = _working(id: id, appUUID: appUUID) {
			_keepIdentity(existing, appUUID: appUUID, name: name, linkedApp: linkedApp)
			return existing
		}
		
		let activity = AppActivity(
			id: id,
			name: name,
			stage: .installing,
			appUUID: appUUID,
			linkedApp: linkedApp
		)
		activity.log.note("Started installing \(name)")
		activities.append(activity)
		return activity
	}
	
	// MARK: Endings
	
	/// The app reached the end of its story in good shape. It clears itself a
	/// moment later. A longer note stays up long enough to read.
	func done(_ id: String, note: String) {
		guard let activity = activity(for: id) else { return }
		guard !activity.isSettled else { return }
		// Library rows and the card's choice of app depend on what's still working
		objectWillChange.send()
		activity.stage = .done(note)
		activity.progress = nil
		activity.progressNote = nil
		activity.log.note(note)
		
		let isShort = note.count <= AppActivity.shortNote
		Task { @MainActor in
			try? await Task.sleep(nanoseconds: isShort ? 1_800_000_000 : 5_000_000_000)
			guard case .done = activity.stage else { return }
			self._remove(activity)
		}
	}
	
	/// Something went wrong. The card says what happened and offers Try Again
	/// and the log.
	func failed(_ id: String, message: String, retry: (() -> Void)? = nil) {
		guard let activity = activity(for: id), !activity.isSettled else { return }
		// Library rows depend on what's still working
		objectWillChange.send()
		activity.stage = .failed(message)
		activity.progress = nil
		activity.progressNote = nil
		activity.retry = retry
		activity.log.failed(message)
		_reveal(activity)
	}
	
	/// Kwill can't continue without the person using it; the text says what's needed
	/// and `onContinue` picks the work up again afterwards.
	func needsYou(_ id: String, message: String, onContinue: @escaping () -> Void) {
		guard let activity = activity(for: id), !activity.isSettled else { return }
		activity.onContinue = onContinue
		activity.needsVPN = false
		objectWillChange.send()
		activity.stage = .needsYou(message)
		activity.progress = nil
		activity.progressNote = nil
		activity.log.note(message)
		_reveal(activity)
	}
	
	/// Hiding was for the work going well; a problem has to be seen.
	private func _reveal(_ activity: AppActivity) {
		pinnedID = activity.id
		isCardHidden = false
	}
	
	/// The work stopped without a story to tell, like a cancelled download.
	func remove(_ id: String) {
		guard let activity = activity(for: id) else { return }
		_remove(activity)
	}
	
	/// The user is finished with a card that failed or needs them.
	func clear(_ activity: AppActivity) {
		let tidyUp = activity.onClear
		activity.onClear = nil
		_remove(activity)
		tidyUp?()
	}
	
	/// Runs the activity's Continue, after the user did what was needed.
	func resume(_ activity: AppActivity) {
		guard case .needsYou = activity.stage, let onContinue = activity.onContinue else { return }
		activity.onContinue = nil
		activity.secondary = nil
		objectWillChange.send()
		activity.stage = .preparing
		onContinue()
	}
	
	/// Runs the activity's Try Again, if there is one.
	func retry(_ activity: AppActivity) {
		guard case .failed = activity.stage, let retry = activity.retry else { return }
		activity.retry = nil
		_remove(activity)
		retry()
	}
	
	// MARK: The card
	
	/// Hides the card. Never cancels anything; the pill brings it back.
	func hideCard() {
		isCardHidden = true
	}
	
	func showCard() {
		isCardHidden = false
	}
	
	/// Moves to the next one, so every question and problem can be seen.
	func showNext(after activity: AppActivity) {
		let waiting = needingCard
		if let index = waiting.firstIndex(where: { $0 === activity }) {
			pinnedID = waiting[(index + 1) % waiting.count].id
		} else {
			pinnedID = waiting.first?.id
		}
	}
	
	private func _remove(_ activity: AppActivity) {
		// an old card going away must not touch a newer one for the same app
		guard let index = activities.firstIndex(where: { $0 === activity }) else { return }
		activities.remove(at: index)
		activity.onContinue = nil
		if pinnedID == activity.id {
			pinnedID = nil
		}
		if needingCard.isEmpty {
			// hiding lasts as long as the problem it was meant for
			isCardHidden = false
		}
		if let waiting = _turnWaiters.firstIndex(where: { $0.id == activity.id }) {
			_turnWaiters.remove(at: waiting).resume.resume(returning: false)
			_refreshWaitingStages()
		}
		releaseSignTurn(activity.id)
	}
	
	// MARK: One at a time
	
	/// Takes the single sign-and-install turn. While this waits, the card
	/// shows that the app is waiting its turn.
	/// - Returns: False if there is nothing to do: the app was removed while
	/// waiting, or it already has the turn or a place in line
	func acquireSignTurn(_ id: String) async -> Bool {
		guard
			activity(for: id) != nil,
			_turnID != id,
			!_turnWaiters.contains(where: { $0.id == id })
		else {
			return false
		}
		
		return await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
			if _turnID == nil {
				_turnID = id
				continuation.resume(returning: true)
			} else {
				_turnWaiters.append((id: id, resume: continuation))
				_refreshWaitingStages()
			}
		}
	}
	
	/// Gives the sign-and-install turn to the next app waiting for it.
	func releaseSignTurn(_ id: String) {
		guard _turnID == id else { return }
		if let next = _turnWaiters.first {
			_turnWaiters.removeFirst()
			_turnID = next.id
			next.resume.resume(returning: true)
		} else {
			_turnID = nil
		}
		_refreshWaitingStages()
	}
	
	private func _refreshWaitingStages() {
		for (index, waiter) in _turnWaiters.enumerated() {
			guard let activity = activity(for: waiter.id) else { continue }
			let stage = AppActivity.Stage.waiting(position: index + 1)
			if activity.stage != stage {
				activity.stage = stage
				activity.progress = nil
				activity.progressNote = nil
			}
		}
	}
}
