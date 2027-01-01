//
//  SetupView.swift
//  Kwill
//

import IDeviceSwift
import NimbleExtensions
import NimbleViews
import SwiftUI

/// Whether setup is on screen. It opens by itself on a new install, and from Settings.
@MainActor
final class SetupState: ObservableObject {
	static let shared = SetupState()
	nonisolated static let stepKey = "Kwill.setupStep"
	
	@Published var isPresented = false
	private static let _closedKey = "Kwill.setupClosed"
	private static let _unfinishedKey = "Kwill.setupUnfinished"
	private var _didCheck = false
	
	private init() {}
	
	/// Someone who has been using Kwill already found their way.
	func startIfNew() {
		guard !_didCheck else { return }
		_didCheck = true
		guard !UserDefaults.standard.bool(forKey: Self._closedKey) else { return }
		let storage = Storage.shared
		// a certificate added during setup shouldn't end it early
		let isUnderway = UserDefaults.standard.integer(forKey: Self.stepKey) > 0
		guard isUnderway || (
			storage.getAllCertificates().isEmpty
				&& storage.getAllSigned().isEmpty
				&& storage.getAllImported().isEmpty
		) else {
			close()
			return
		}
		isPresented = true
	}
	
	/// Goes on where it was left, or starts over if it was finished.
	func start() {
		if !UserDefaults.standard.bool(forKey: Self._unfinishedKey) {
			UserDefaults.standard.removeObject(forKey: Self.stepKey)
		}
		isPresented = true
	}
	
	func close(isFinished: Bool = true) {
		UserDefaults.standard.set(true, forKey: Self._closedKey)
		UserDefaults.standard.set(!isFinished, forKey: Self._unfinishedKey)
		isPresented = false
	}
}

struct SetupPresenter: ViewModifier {
	@ObservedObject private var _state = SetupState.shared
	
	func body(content: Content) -> some View {
		content
			.onAppear { _state.startIfNew() }
			.fullScreenCover(isPresented: $_state.isPresented) {
				SetupView()
					.environment(\.managedObjectContext, Storage.shared.context)
			}
	}
}

// MARK: - View

/// Gets a new user from nothing to ready, one step at a time. The steps open the same
/// screens Settings has, and go green when Kwill's own checks say so.
struct SetupView: View {
	private enum Step: Int, CaseIterable {
		case welcome
		case signing
		case installing
		case reminders
		case done
	}
	
	private enum Page: String, Identifiable {
		case account
		case certificates
		case installation
		
		var id: String { rawValue }
	}
	
	// kept, so setup goes on where it was if Kwill gets closed
	@AppStorage(SetupState.stepKey) private var _step: Step = .welcome
	@AppStorage("Feather.installationMethod") private var _method = 0
	@ObservedObject private var _readiness = KwillReadiness.shared
	@ObservedObject private var _account = DeveloperAccount.shared
	
	@State private var _page: Page?
	@State private var _isRestoring = false
	
	private var _signingIssue: KwillReadinessIssue? {
		_readiness.issues.first { $0.kind == .signing }
	}
	
	private var _installIssue: KwillReadinessIssue? {
		_readiness.issues.first { $0.kind == .installation }
	}
	
	var body: some View {
		VStack(spacing: 0) {
			_header
			Group {
				switch _step {
				case .welcome: _welcome
				case .signing: _signing
				case .installing: _installing
				case .reminders: _reminders
				case .done: _done
				}
			}
			.id(_step)
			.transition(.opacity)
		}
		.background(Color(uiColor: .systemBackground).ignoresSafeArea())
		.onAppear { _readiness.refresh() }
		.sheet(item: $_page, onDismiss: { _readiness.refresh() }) { page in
			_pageView(page)
		}
		.fullScreenCover(isPresented: $_isRestoring, onDismiss: { _readiness.refresh() }) {
			BackupRestorePickerView()
		}
		.onReceive(NotificationCenter.default.publisher(for: .kwillDidRestoreBackup)) { _ in
			// the steps after this show what the backup already took care of
			if _step == .welcome { _go(to: .signing) }
		}
	}
	
	private var _header: some View {
		HStack {
			Button {
				if let previous = Step(rawValue: _step.rawValue - 1) { _go(to: previous) }
			} label: {
				Image(systemName: "chevron.left")
					.font(.body.weight(.semibold))
					.frame(width: 44, height: 44)
			}
			.opacity(_step == .welcome ? 0 : 1)
			.disabled(_step == .welcome)
			.accessibilityLabel(Text(.localized("Back")))
			
			Spacer()
			HStack(spacing: 6) {
				ForEach(Step.allCases, id: \.rawValue) { step in
					Capsule()
						.fill(step.rawValue <= _step.rawValue ? Color.accentColor : Color.secondary.opacity(0.25))
						.frame(width: step == _step ? 20 : 8, height: 8)
				}
			}
			.accessibilityElement(children: .ignore)
			.accessibilityLabel(Text(verbatim: .localized("Step %@ of %@", arguments: "\(_step.rawValue + 1)", "\(Step.allCases.count)")))
			Spacer()
			
			Button {
				SetupState.shared.close(isFinished: _step == .done)
			} label: {
				Image(systemName: "xmark")
					.font(.body.weight(.semibold))
					.frame(width: 44, height: 44)
			}
			.accessibilityLabel(Text(.localized("Close")))
		}
		.padding(.horizontal, 8)
	}
	
	private func _go(to step: Step) {
		withAnimation(.easeInOut(duration: 0.25)) { _step = step }
	}
	
	// MARK: Steps
	
	private var _welcome: some View {
		SetupPage(
			systemImage: "sparkles",
			title: .localized("Welcome to Kwill"),
			message: .localized("Sign and install apps right on your device. Setup takes a few minutes, and you can finish it later."),
			next: .localized("Get Started"),
			onNext: { _go(to: .signing) }
		) {
			SetupButton(
				title: .localized("Restore from Backup"),
				detail: .localized("Bring back your certificates, sources and settings."),
				systemImage: "clock.arrow.circlepath"
			) {
				_isRestoring = true
			}
		}
	}
	
	private var _signing: some View {
		SetupPage(
			systemImage: "checkmark.seal",
			title: .localized("Signing"),
			message: .localized("iOS only opens apps that are signed. Kwill needs a certificate from a paid Apple Developer account."),
			next: .localized("Next"),
			skip: .localized("Skip for Now"),
			isFinished: _signingIssue == nil,
			onNext: { _go(to: .installing) }
		) {
			SetupButton(
				title: _account.isLinked ? .localized("Developer Account Linked") : .localized("Link Developer Account"),
				detail: .localized("Recommended. Kwill makes certificates and profiles for you."),
				systemImage: "person.badge.key"
			) {
				_page = .account
			}
			SetupButton(
				title: .localized("Use a Certificate"),
				detail: .localized("Import a .p12 and profile you already have."),
				systemImage: "doc.badge.plus"
			) {
				_page = .certificates
			}
			SetupStatus(
				isDone: _signingIssue == nil,
				text: _signingIssue?.message ?? .localized("Ready to sign apps.")
			)
		}
	}
	
	private var _installing: some View {
		SetupPage(
			systemImage: "arrow.down.app",
			title: .localized("Installing"),
			message: .localized("Choose how apps get onto your device. You can change this later in Settings."),
			next: .localized("Next"),
			skip: .localized("Skip for Now"),
			isFinished: _installIssue == nil,
			onNext: { _go(to: .reminders) }
		) {
			SetupButton(
				title: .localized("Server"),
				detail: .localized("Recommended. iOS asks before each install. No VPN needed."),
				systemImage: "iphone",
				isSelected: _method == 0
			) {
				_choose(0)
			}
			SetupButton(
				title: _directTitle,
				detail: _directDetail,
				systemImage: "bolt",
				isSelected: _method == _directMethod
			) {
				_choose(_directMethod)
			}
			SetupButton(
				title: _installIssue == nil ? .localized("Installation Settings") : .localized("Set It Up"),
				detail: _installIssue == nil ? .localized("Check or change the details.") : .localized("Kwill walks you through it."),
				systemImage: "wrench.and.screwdriver"
			) {
				_page = .installation
			}
			if _method != 0 {
				HStack {
					SetupStatus(
						isDone: KwillVPN.isAvailable,
						text: KwillVPN.isAvailable
							? .localized("Kwill's own VPN is ready. It turns on only while installing.")
							: .localized("This copy of Kwill has no VPN of its own, so it needs a local VPN app.")
					)
					if !KwillVPN.isAvailable {
						VPNHelpButton(onUseServer: { _choose(0) })
					}
				}
			}
			SetupStatus(
				isDone: _installIssue == nil,
				text: _installIssue?.message ?? .localized("Ready to install apps.")
			)
		}
	}
	
	/// Pairing without a computer needs a newer iOS, so older ones get the other method.
	private var _directMethod: Int {
		OnDevicePairing.isSupported ? HeartbeatManager.onDeviceMethod : 1
	}
	
	private var _directTitle: String {
		OnDevicePairing.isSupported ? .localized("On-Device") : .localized("iDevice")
	}
	
	private var _directDetail: String {
		OnDevicePairing.isSupported
			? .localized("No pop-ups. Needs Wi-Fi and a local VPN.")
			: .localized("No pop-ups. Needs Wi-Fi, a local VPN and a pairing file from a computer.")
	}
	
	private func _choose(_ method: Int) {
		guard method != _method else { return }
		WorkGuard.whenIdle {
			_method = method
			_readiness.refresh()
		}
	}
	
	private var _reminders: some View {
		SetupPage(
			systemImage: "bell.badge",
			title: .localized("Reminders"),
			message: .localized("Kwill can tell you before something stops working, or when an app has an update. Both are optional."),
			next: .localized("Next"),
			onNext: { _go(to: .done) }
		) {
			ExpiryReminderToggle()
				.setupCard()
			UpdateNotificationToggle()
				.setupCard()
		}
	}
	
	private var _done: some View {
		let isReady = _readiness.isReady
		return SetupPage(
			systemImage: isReady ? "checkmark.circle" : "flag.checkered",
			title: isReady ? .localized("You're All Set") : .localized("Almost There"),
			message: isReady
				? .localized("Tap + in the Library to import your first app, or find one in Sources.")
				: .localized("You can look around now. Finish the rest here or in Settings when you're ready."),
			next: .localized("Open Kwill"),
			onNext: { SetupState.shared.close() }
		) {
			_summary(.signing, isDone: _signingIssue == nil, text: .localized("Signing"))
			_summary(.installing, isDone: _installIssue == nil, text: .localized("Installing"))
		}
	}
	
	private func _summary(_ step: Step, isDone: Bool, text: String) -> some View {
		Button {
			_go(to: step)
		} label: {
			SetupStatus(isDone: isDone, text: isDone ? text : .localized("%@ isn't finished", arguments: text))
		}
		.buttonStyle(.plain)
	}
	
	// MARK: Pages
	
	@ViewBuilder
	private func _pageView(_ page: Page) -> some View {
		Group {
			if page == .certificates, Storage.shared.getAllCertificates().isEmpty {
				// straight to picking the files, without asking how again
				CertificatesAddView()
			} else {
				NBNavigationView(.localized("Setup"), displayMode: .inline) {
					Group {
						switch page {
						case .account: DeveloperAccountView()
						case .certificates: CertificatesView()
						case .installation: InstallationView()
						}
					}
					.toolbar {
						NBToolbarButton(role: .close)
					}
				}
			}
		}
		.environment(\.managedObjectContext, Storage.shared.context)
	}
}
