//
//  LiteSignIn.swift
//  Kwill
//

import NimbleViews
import SwiftUI

/// Keeps signing in to a free Apple Account working.
///
/// SideStore signs in as a made-up Mac, and Apple now and then stops taking one of its
/// details. What to send instead is a small file in Kwill's repository, so that can be
/// fixed for everyone without a new version.
@MainActor
final class LiteSignIn: ObservableObject {
	static let shared = LiteSignIn()
	
	/// Since 1 January 2027 Apple refuses C02000000000 with -20970. A real serial number has a
	/// letter in the fourth place, so this one is nobody's.
	private static let _builtIn = "C02000010000"
	private static let _source = URL(string: "https://raw.githubusercontent.com/pawlojr-source/kwill/main/Lite/signin.json")
	private static let _serialKey = "Kwill.liteSignInSerial"
	private static let _noticeKey = "Kwill.liteSignInNotice"
	
	/// Something worth knowing about signing in today
	@Published private(set) var notice = UserDefaults.standard.string(forKey: LiteSignIn._noticeKey) ?? ""
	
	private struct Settings: Decodable {
		/// Empty leaves it to SideStore
		let serialNumber: String
		let notice: String?
	}
	
	/// What SideStore should send. It only gets one when it has none of its own.
	static var serialNumber: String {
		UserDefaults.standard.string(forKey: _serialKey) ?? _builtIn
	}
	
	func refresh() async {
		guard let source = Self._source else { return }
		let request = URLRequest(url: source, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
		guard
			let (data, response) = try? await URLSession.shared.data(for: request),
			(response as? HTTPURLResponse)?.statusCode == 200,
			let settings = try? JSONDecoder().decode(Settings.self, from: data),
			settings.serialNumber.isEmpty
				|| settings.serialNumber.range(of: "^[A-Z0-9]{10,12}$", options: .regularExpression) != nil
		else {
			return
		}
		UserDefaults.standard.set(settings.serialNumber, forKey: Self._serialKey)
		notice = String((settings.notice ?? "").prefix(300))
		UserDefaults.standard.set(notice, forKey: Self._noticeKey)
		LiteHost.shareSignIn()
	}
}

/// What SideStore's error numbers mean, in plain words
struct LiteSignInHelpView: View {
	@ObservedObject private var _signIn = LiteSignIn.shared
	
	private struct Problem: Identifiable {
		let code: String
		let meaning: String
		let fix: String
		var id: String { code }
	}
	
	private var _problems: [Problem] {
		[
			Problem(
				code: "-20970",
				meaning: .localized("Apple turned the sign-in away before checking your password."),
				fix: .localized("Check your email address for typos. If it's right, close Kwill Lite, open it again and retry.")
			),
			Problem(
				code: "-29004, -80045, 503",
				meaning: .localized("Apple didn't accept the sign-in server. Your account is fine."),
				fix: .localized("Try again, and give it a few minutes. SideStore tries other servers by itself.")
			),
			Problem(
				code: "-22410",
				meaning: .localized("The sign-in was interrupted or took too long."),
				fix: .localized("Sign in again, and enter the 6-digit code right away.")
			),
			Problem(
				code: "0xe8008024",
				meaning: .localized("Apple blocked this account's profiles, so your iPhone won't install its apps. Kwill can't undo that."),
				fix: .localized("If you're signed in to more than one Apple Account, check that you used the right one. Otherwise, ask Apple about your account.")
			)
		]
	}
	
	var body: some View {
		Form {
			if !_signIn.notice.isEmpty {
				Section {
					Label {
						Text(verbatim: _signIn.notice)
					} icon: {
						Image(systemName: "info.circle.fill")
							.foregroundColor(.accentColor)
					}
				}
			}
			ForEach(_problems) { problem in
				Section {
					VStack(alignment: .leading, spacing: 6) {
						Text(verbatim: problem.meaning)
							.font(.subheadline.weight(.semibold))
						Text(verbatim: problem.fix)
							.font(.subheadline)
							.foregroundColor(.secondary)
					}
					.padding(.vertical, 4)
				} header: {
					Text(verbatim: problem.code)
				}
			}
		}
		.navigationTitle(String.localized("Sign-In Help"))
		.navigationBarTitleDisplayMode(.inline)
		.task { await _signIn.refresh() }
	}
}
