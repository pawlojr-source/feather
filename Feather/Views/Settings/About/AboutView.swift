//
//  AboutView.swift
//  Feather
//
//  Created by samara on 30.04.2025.
//

import SwiftUI
import NimbleViews
import NimbleJSON
import IDeviceSwift

// MARK: - Extension: Model
extension AboutView {
	struct CreditsModel: Codable, Hashable {
		let name: String?
		let desc: String?
		let github: String
	}
}

// MARK: - View
struct AboutView: View {
	private let _githubUrl = "https://github.com/pawlojr-source/feather"
	
	@State private var _credits: [CreditsModel] = [
		.init(name: "C", desc: "Developer", github: "claration"),
		.init(name: "Asami", desc: "Developer", github: "Nyasami"),
		.init(name: "Lakhan Lothiyi", desc: "AltStore Repositories", github: "llsc12"),
	]
	
	let pngURL = URL(string: "https://sponsors.claration.dev/sponsors.png")!
	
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
				Text(.localized("Quill is provided as is, with no warranty. Only sign and install apps you made or have permission to use. You're responsible for the apps you install, your certificates, and following Apple's terms and your local laws. Quill doesn't host or provide any apps, and isn't affiliated with or endorsed by Apple."))
					.font(.footnote)
					.foregroundStyle(.secondary)
			}
			
			NBSection(.localized("Credits")) {
				ForEach(_credits, id: \.github) { credit in
					_credit(name: credit.name, desc: credit.desc, github: credit.github)
				}
				.transition(.slide)
			}
			
			NBSection(.localized("Sponsors")) {
				Text(.localized("💜 This couldn't of been done without my sponsors!"))
					.foregroundStyle(.secondary)
					.padding(.vertical, 2)
				AsyncImage(url: pngURL) { phase in
					switch phase {
					case .empty:
						ProgressView()
							.frame(maxWidth: .infinity)
							.frame(height: 120)
					case .success(let image):
						image
							.resizable()
							.scaledToFit()
							.frame(maxWidth: .infinity)
							.listRowInsets(EdgeInsets())
					case .failure:
						Image(systemName: "photo")
							.resizable()
							.scaledToFit()
							.frame(maxWidth: .infinity)
							.foregroundColor(.gray)
							.frame(height: 120)
						
					@unknown default:
						EmptyView()
					}
				}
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
			UIApplication.open(URL(string: "\(_githubUrl)/issues/new/choose")!)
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
			let ipFix = UserDefaults.standard.bool(forKey: "Feather.ipFix")
			let serverType = (serverMethod == 0) ? "Fully Local" : "Semi Local"
			configurationSection += "- Install method: `Server`\n"
			configurationSection += "  - Server type: `\(serverType)`\n"
			configurationSection += "  - IP Fix: `\(ipFix)`\n"
		case 1, 2: // idevice, on-device
			let pairingPath = HeartbeatManager.pairingFile()
			let pairingExists = FileManager.default.fileExists(atPath: pairingPath)
			let pairingStatus = pairingExists ? "`Present`" : "`Not Present`"
			configurationSection += "- Install method: `\(UserDefaults.standard.integer(forKey: "Feather.installationMethod") == 2 ? "On-Device" : "idevice")`\n"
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
	private func _credit(
		name: String?,
		desc: String?,
		github: String
	) -> some View {
		Button {
			UIApplication.open("https://github.com/\(github)")
		} label: {
			HStack {
				FRIconCellView(
					title: name ?? github,
					subtitle: desc ?? "",
					iconUrl: URL(string: "https://github.com/\(github).png")!,
					size: 45,
					isCircle: true
				)
				
				Image(systemName: "arrow.up.right")
					.foregroundColor(.secondary.opacity(0.65))
			}
		}
	}
}
