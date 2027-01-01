//
//  AboutView.swift
//  Feather
//
//  Created by samara on 30.04.2025.
//

import SwiftUI
import NimbleViews
import IDeviceSwift

// MARK: - Extension: Model
extension AboutView {
	struct CreditsModel: Hashable {
		let name: String
		let desc: String
		/// "owner" or "owner/repository"
		let github: String
	}
}

// MARK: - View
struct AboutView: View {
	private let _githubUrl = "https://github.com/pawlojr-source/kwill"
	
	private let _developer = CreditsModel(
		name: "Kewp",
		desc: .localized("Developer of Kwill"),
		github: "pawlojr-source"
	)
	
	// other people's work that Kwill is made from; they don't work on Kwill itself
	private let _credits: [CreditsModel] = [
		.init(name: "Feather", desc: .localized("Original app · claration, Asami"), github: "claration/Feather"),
		.init(name: "idevice", desc: .localized("Installing · jkcoxson"), github: "jkcoxson/idevice"),
		.init(name: "pyatv", desc: .localized("Apple TV remote · postlund"), github: "postlund/pyatv"),
		.init(name: "zsign", desc: .localized("Signing · zhlynn"), github: "zhlynn/zsign"),
		.init(name: "LocalDevVPN", desc: .localized("Built-in VPN · SideStore Team"), github: "jkcoxson/LocalDevVPN"),
		.init(name: "Lakhan Lothiyi", desc: .localized("AltStore Repositories"), github: "llsc12"),
	]
	
	// MARK: Body
	var body: some View {
		NBList(.localized("About")) {
			Section {
				VStack {
					FRAppIconView(size: 72)
					
					Text(Bundle.main.name)
						.font(.largeTitle)
						.bold()
						.foregroundStyle(Color.accentColor)
					
					HStack(spacing: 4) {
						Text(.localized("Version"))
						Text(Bundle.main.version)
						// the build's commit, to tell test versions apart
						if let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String {
							Text(verbatim: "(\(build.prefix(7)))")
						}
					}
					.font(.footnote)
					.foregroundStyle(.secondary)
					
					if let date = KwillUpdate.lastUpdated {
						Text(verbatim: .localized("Updated %@", arguments: date.formatted(date: .abbreviated, time: .omitted)))
							.font(.footnote)
							.foregroundStyle(.secondary)
					}
				}
			}
			.frame(maxWidth: .infinity)
			.listRowBackground(EmptyView())
			
			Section {
				Button(.localized("GitHub Repository"), systemImage: "safari") {
					UIApplication.open(_githubUrl)
				}
				Button(.localized("Submit Feedback"), systemImage: "exclamationmark.bubble") {
					_submitFeedback()
				}
			}
			
			NBSection(.localized("Disclaimer")) {
				Text(.localized("Kwill is provided as is, with no warranty. Only sign and install apps you made or have permission to use. You're responsible for the apps you install, your certificates, and following Apple's terms and your local laws. Kwill doesn't host or provide any apps, and isn't affiliated with or endorsed by Apple."))
					.font(.footnote)
					.foregroundStyle(.secondary)
			}
			
			NBSection(.localized("Developer")) {
				_credit(_developer)
			}
			
			NBSection(.localized("Credits")) {
				ForEach(_credits, id: \.github) { credit in
					_credit(credit)
				}
			} footer: {
				Text(.localized("Thank you to the developers and contributors whose open-source work made Kwill possible. Kwill is developed independently, so please don't contact them for support."))
			}
		}
	}
}

// MARK: - Extension: view
extension AboutView {
	private func _submitFeedback() {
		let bugAction: UIAlertAction = .init(title: .localized("Bug Report"), style: .default) { _ in
			UIApplication.open(_makeGitHubIssueURL(url: _githubUrl))
		}
		
		let chooseAction: UIAlertAction = .init(title: .localized("Other"), style: .default) { _ in
			UIApplication.open("\(_githubUrl)/issues/new/choose")
		}
		
		UIAlertController.showAlertWithCancel(
			title: .localized("Submit Feedback"),
			message: nil,
			actions: [bugAction, chooseAction]
		)
	}
	
	private func _makeGitHubIssueURL(url: String) -> String {
		var configurationSection = "### App Configuration:\n"
		
		switch UserDefaults.standard.integer(forKey: "Feather.installationMethod") {
		case 0: // Server
			let serverMethod = UserDefaults.standard.integer(forKey: "Feather.serverMethod")
			let serverType = (serverMethod == 0) ? "Fully Local" : "Semi Local"
			configurationSection += "- Install method: `Server`\n"
			configurationSection += "  - Server type: `\(serverType)`\n"
		case 1, 2: // idevice, on-device
			let pairingPath = HeartbeatManager.pairingFile()
			let pairingExists = FileManager.default.fileExists(atPath: pairingPath)
			let pairingStatus = pairingExists ? "`Present`" : "`Not Present`"
			configurationSection += "- Install method: `\(UserDefaults.standard.integer(forKey: "Feather.installationMethod") == 2 ? "On-Device" : "iDevice")`\n"
			configurationSection += "  - Pairing file: \(pairingStatus)\n"
		default:
			configurationSection += "- Install method: `Unknown`\n"
		}
        
		let body = """
		### Device Information
		- Device: `\(MobileGestalt().getStringForName("PhysicalHardwareNameString") ?? "Unknown")`
		- iOS Version: `\(UIDevice.current.systemVersion)`
		- App Version: `\(Bundle.main.version)`
		
		\(configurationSection)
		
		### Issue Description
		<!-- Describe your issue here -->
		
		### Steps to Reproduce
		1. 
		2. 
		3. 
		
		### Expected Behavior
		
		### Actual Behavior
		"""
		let encodedTitle = "[Bug] replace this with a descriptive title "
			.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
		let encodedBody = body
			.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
		return "\(url)/issues/new?template=bug.yml&title=\(encodedTitle)&text=\(encodedBody)"
	}
	
	@ViewBuilder
	private func _credit(_ credit: CreditsModel) -> some View {
		let owner = credit.github.split(separator: "/").first.map(String.init) ?? credit.github
		Button {
			UIApplication.open("https://github.com/\(credit.github)")
		} label: {
			HStack {
				FRIconCellView(
					title: credit.name,
					subtitle: credit.desc,
					iconUrl: URL(string: "https://github.com/\(owner).png"),
					size: 45,
					isCircle: true
				)
				
				Image(systemName: "arrow.up.right")
					.foregroundColor(.secondary.opacity(0.65))
			}
		}
	}
}
