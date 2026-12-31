//
//  AppActivityCenter.swift
//  Quill
//

import CoreData
import Combine
import NimbleExtensions

/// One app Quill is working on, from the moment it starts downloading or importing
/// until it is signed and installed, or gives up. The progress card draws from this.
@MainActor
final class AppActivity: ObservableObject, Identifiable {
	/// Where the app is right now, in words the card can show as they are.
	enum Stage: Equatable {
		/// Waiting for another app to finish signing or installing
		case waiting(position: Int)
		case downloading
		case preparing
		case signing
		/// Quill can't continue without the person using it
		case needsYou(String)
		case installing
		/// The story ended well; the text says what happened
		case done(String)
		/// The story ended badly; the text says what happened
		case failed(String)
	}
	
	/// Steps the card can tick off, in the order they happen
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
	/// The Library app itself, for icons read from disk
	@Published var linkedApp: AppInfoPresentable?
	@Published var progress: Double?
	@Published var progressNote: String?
	/// The last time anything about this app moved forward
	@Published var lastMovement = Date()
	/// Steps this app has already finished, in the order they happened
	@Published private(set) var stepsDone: [String] = []
	/// The user asked to stop seeing this activity; never cancels anything
	@Published private(set) var isCleared = false
	/// What Try Again does, when there is a way out
	var retry: (() -> Void)?
	/// A second way out, offered beside Try Again when it makes sense
	@Published var secondary: (title: String, action: () -> Void)?
	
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
	
	/// Marks a step as finished so the card can show what's done.
	func complete(_ step: String) {
		guard !stepsDone.contains(step) else { return }
		stepsDone.append(step)
	}
	
	/// Notes that the step moved forward, so the card can tell working from stuck.
	func moved() {
		lastMovement = Date()
	}
	
	/// The user asked to stop seeing this activity. Never cancels anything.
	func clear() {
		isCleared = true
	}
}

/// The single place that knows what Quill is doing to which app.
/// The card shows the front activity; anything else waits its turn.
@MainActor
final class AppActivityCenter: ObservableObject {
	static let shared = AppActivityCenter()
	
	@Published private(set) var activities: [AppActivity] = []
	@Published var isCardHidden = false
	/// The activity the user chose to look at, if any
	@Published private(set) var pinnedID: String?
	
	/// The one app allowed to sign and install right now, by activity id
	private var _turnID: String?
	private var _turnWaiters: [(id: String, resume: CheckedContinuation<Void, Never>?)] = []
	
	private init() {}
	
	// MARK: Lookup
	
	/// What the card should show: the activity the user picked, else the one
	/// still working, else the last one that stopped.
	var frontActivity: AppActivity? {
		if
			let pinnedID,
			let pinned = activities.first(where: { $0.id == pinnedID && !$0.isCleared })
		{
			return pinned
		}
		return activities.first(where: { !$0.isCleared && !$0.isSettled })
			?? activities.first(where: { !$0.isCleared })
	}
	
	func activity(for id: String) -> AppActivity? {
		activities.first(where: { $0.id == id })
	}
	
	func activity(forAppUUID uuid: String) -> AppActivity? {
		activities.first(where: { $0.appUUID == uuid && !$0.isCleared })
	}
	
	// MARK: Registration
	
	/// A download or import has begun. Uses the download's id, so every later
	/// step of the same app updates the same card.
	@discardableResult
	func registerDownload(_ download: Download) -> AppActivity {
		if let existing = activity(for: download.id) {
			return existing
		}
		
		let name = download.sourceProvenance?.sourceAppName ?? download.fileName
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
		if let existing = activity(for: id) ?? activity(forAppUUID: appUUID) {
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
		activity.appUUID = appUUID
		if let linkedApp {
			activity.linkedApp = linkedApp
		}
		if let name, !name.isEmpty {
			activity.name = name
		}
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
		activity.stage = .installing
		activity.progress = nil
		activity.progressNote = .localized("Packaging the app")
		activity.moved()
		activity.log.note("Installing")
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
	func registerInstall(appUUID: String, name: String, linkedApp: AppInfoPresentable) -> AppActivity {
		if let existing = activity(forAppUUID: appUUID) {
			_keepIdentity(existing, appUUID: appUUID, name: name, linkedApp: linkedApp)
			return existing
		}
		
		let activity = AppActivity(
			id: "QuillInstall_\(appUUID)",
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
	
	/// The app reached the end of its story in good shape. The card clears
	/// itself a moment later.
	func done(_ id: String, note: String) {
		guard let activity = activity(for: id) else { return }
		guard !activity.isSettled else { return }
		activity.stage = .done(note)
		activity.progress = nil
		activity.progressNote = nil
		activity.log.note(note)
		
		Task { @MainActor in
			try? await Task.sleep(nanoseconds: 4_000_000_000)
			self._remove(activity)
		}
	}
	
	/// Something went wrong. The card says what happened and offers Try Again
	/// and the log.
	func failed(_ id: String, message: String, retry: (() -> Void)? = nil) {
		guard let activity = activity(for: id), !activity.isSettled else { return }
		activity.stage = .failed(message)
		activity.progress = nil
		activity.progressNote = nil
		activity.retry = retry
		activity.log.failed(message)
	}
	
	/// Quill can't continue without the person using it; the text says what's needed.
	func needsYou(_ id: String, message: String) {
		guard let activity = activity(for: id), !activity.isSettled else { return }
		activity.stage = .needsYou(message)
		activity.progress = nil
		activity.progressNote = nil
		activity.log.note(message)
	}
	
	/// The work stopped without a story to tell, like a cancelled download.
	func remove(_ id: String) {
		guard let activity = activity(for: id) else { return }
		if _turnID == activity.id {
			releaseSignTurn(activity.id)
		}
		_turnWaiters.removeAll { $0.id == activity.id }
		_remove(activity)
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
	
	/// Moves to the next activity, so every waiting or failed card can be seen.
	func showNext(after activity: AppActivity) {
		let visible = activities.filter { !$0.isCleared }
		guard !visible.isEmpty else { return }
		
		if let index = visible.firstIndex(where: { $0.id == activity.id }) {
			pinnedID = visible[(index + 1) % visible.count].id
		} else {
			pinnedID = visible.first?.id
		}
	}
	
	private func _remove(_ activity: AppActivity) {
		activities.removeAll { $0.id == activity.id }
		if pinnedID == activity.id {
			pinnedID = nil
		}
		if _turnID == activity.id {
			releaseSignTurn(activity.id)
		}
		_turnWaiters.removeAll { $0.id == activity.id }
	}
	
	// MARK: One at a time
	
	/// Takes the single sign-and-install turn. While this waits, the card
	/// shows that the app is waiting its turn.
	func acquireSignTurn(_ id: String) async {
		if _turnID == nil || _turnID == id {
			_turnID = id
			return
		}
		
		if !_turnWaiters.contains(where: { $0.id == id }) {
			_turnWaiters.append((id: id, resume: nil))
		}
		_refreshWaitingStages()
		
		await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
			if let index = _turnWaiters.firstIndex(where: { $0.id == id }) {
				_turnWaiters[index].resume = continuation
			} else {
				// the turn was handed over while setting up
				continuation.resume()
			}
		}
	}
	
	/// Gives the sign-and-install turn to the next app waiting for it.
	func releaseSignTurn(_ id: String) {
		guard _turnID == id else { return }
		if let next = _turnWaiters.first {
			_turnWaiters.removeFirst()
			_turnID = next.id
			next.resume?.resume()
		} else {
			_turnID = nil
		}
		_refreshWaitingStages()
	}
	
	private func _refreshWaitingStages() {
		for (index, waiter) in _turnWaiters.enumerated() {
			guard let activity = activity(for: waiter.id) else { continue }
			switch activity.stage {
			case .waiting, .preparing, .signing:
				activity.stage = .waiting(position: index + 1)
			default:
				break
			}
		}
	}
}
