//
//  LiteSetupView.swift
//  Kwill
//

import NimbleExtensions
import NimbleViews
import SwiftUI

/// The same steps as Kwill's setup, for a free Apple Account
struct LiteSetupView: View {
	private enum Step: Int, CaseIterable {
		case welcome
		case account
		case renewing
		case done
	}
	
	@AppStorage(SetupState.stepKey) private var _step: Step = .welcome
	@State private var _hasCertificate = LiteHost.hasCertificate
	@State private var _wantsRenewing = false
	@State private var _isShowingHelp = false
	
	var body: some View {
		VStack(spacing: 0) {
			SetupHeader(
				step: _step.rawValue,
				count: Step.allCases.count,
				onBack: { _go(to: Step(rawValue: _step.rawValue - 1)) },
				onClose: { SetupState.shared.close(isFinished: _step == .done) }
			)
			Group {
				switch _step {
				case .welcome: _welcome
				case .account: _account
				case .renewing: _renewing
				case .done: _done
				}
			}
			.id(_step)
			.transition(.opacity)
		}
		.background(Color(uiColor: .systemBackground).ignoresSafeArea())
		.onAppear { _hasCertificate = LiteHost.importCertificate() }
		.sheet(isPresented: $_isShowingHelp) {
			NavigationStack {
				LiteSignInHelpView()
					.toolbar { NBToolbarButton(role: .close) }
			}
		}
	}
	
	private func _go(to step: Step?) {
		guard let step else { return }
		withAnimation(.easeInOut(duration: 0.25)) { _step = step }
	}
	
	private var _welcome: some View {
		SetupPage(
			systemImage: "sparkles",
			title: .localized("Welcome to Kwill Lite"),
			message: .localized("Run apps with a free Apple Account. They all live inside Kwill Lite, so Apple's 3-app limit doesn't apply to them."),
			next: .localized("Get Started"),
			onNext: { _go(to: .account) }
		) {
			EmptyView()
		}
	}
	
	private var _account: some View {
		SetupPage(
			systemImage: "person.crop.circle.badge.checkmark",
			title: .localized("Your Apple Account"),
			message: .localized("SideStore is built in and does the signing in. Kwill never sees your password."),
			next: .localized("Next"),
			skip: .localized("Skip for Now"),
			isFinished: _hasCertificate,
			onNext: { _go(to: .renewing) }
		) {
			_steps([
				.localized("Tap Open SideStore below."),
				.localized("Go to its Settings and sign in with the account you installed Kwill Lite with."),
				.localized("Close Kwill Lite from the app switcher, then open it again.")
			])
			SetupButton(
				title: .localized("Open SideStore"),
				detail: .localized("Kwill Lite restarts into it."),
				systemImage: "arrow.up.forward.app"
			) {
				LiteHost.open(.sideStore)
			}
			SetupStatus(
				isDone: _hasCertificate,
				text: _hasCertificate ? .localized("Signed in and ready.") : .localized("Not signed in yet.")
			)
			if !_hasCertificate {
				SetupButton(
					title: .localized("Sign-In Help"),
					detail: .localized("What SideStore's error numbers mean."),
					systemImage: "questionmark.circle"
				) {
					_isShowingHelp = true
				}
			}
		}
	}
	
	private var _renewing: some View {
		SetupPage(
			systemImage: "arrow.clockwise.circle",
			title: .localized("Renew on Your Device?"),
			message: .localized("Kwill Lite stops opening after 7 days unless it's renewed. WireGuard lets you do that without a computer."),
			next: .localized("Next"),
			skip: .localized("Not Now"),
			isFinished: _wantsRenewing,
			onNext: { _go(to: .done) }
		) {
			if _wantsRenewing {
				LiteRenewSteps()
			} else {
				SetupButton(
					title: .localized("Set It Up"),
					detail: .localized("Takes a few minutes, and you only do it once."),
					systemImage: "checkmark.shield"
				) {
					withAnimation { _wantsRenewing = true }
				}
			}
		}
	}
	
	private var _done: some View {
		SetupPage(
			systemImage: _hasCertificate ? "checkmark.circle" : "flag.checkered",
			title: _hasCertificate ? .localized("You're All Set") : .localized("Almost There"),
			message: _hasCertificate
				? .localized("Tap + in the Library to import your first app. To leave an app, close Kwill Lite and open it again.")
				: .localized("You can look around now. Sign in when you're ready to install apps."),
			next: .localized("Open Kwill Lite"),
			onNext: { SetupState.shared.close() }
		) {
			EmptyView()
		}
	}
	
	private func _steps(_ steps: [String]) -> some View {
		LiteSteps(steps: steps)
	}
}

/// How to renew without a computer, in setup and in Settings
struct LiteRenewSteps: View {
	private static let _wireGuard = URL(string: "https://apps.apple.com/app/wireguard/id1441195209")
	
	var body: some View {
		VStack(spacing: 12) {
			SetupButton(
				title: .localized("Get WireGuard"),
				detail: .localized("Free on the App Store. If you already have LocalDevVPN, use that and skip the steps below."),
				systemImage: "arrow.down.app"
			) {
				if let url = Self._wireGuard { UIApplication.shared.open(url) }
			}
			LiteSteps(steps: [
				.localized("Open SideStore and go to Settings, then User Customizations."),
				.localized("Turn on EMProxy (WireGuard) Server."),
				.localized("Tap Export WireGuard Config and send it to WireGuard."),
				.localized("Turn the tunnel on in WireGuard whenever you renew.")
			])
			SetupButton(
				title: .localized("Open SideStore"),
				detail: .localized("Kwill Lite restarts into it."),
				systemImage: "arrow.up.forward.app"
			) {
				LiteHost.open(.sideStore)
			}
		}
	}
}

/// Numbered steps on a card
struct LiteSteps: View {
	let steps: [String]
	
	var body: some View {
		VStack(alignment: .leading, spacing: 12) {
			ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
				HStack(alignment: .firstTextBaseline, spacing: 12) {
					Text(verbatim: "\(index + 1)")
						.font(.headline)
						.foregroundColor(.accentColor)
						.frame(width: 20)
					Text(verbatim: step)
						.font(.subheadline)
						.frame(maxWidth: .infinity, alignment: .leading)
				}
			}
		}
		.setupCard()
	}
}
