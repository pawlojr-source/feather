//
//  WiFiBannerView.swift
//  Kwill
//

import NimbleViews
import SwiftUI

/// Pins the Wi-Fi banner to the top while installs need Wi-Fi and there is none.
struct WiFiBanner: ViewModifier {
	/// Missing setup has a notice of its own, and comes first
	let isReady: Bool
	
	@ObservedObject private var _wifi = WiFiStatus.shared
	// kept here, because the banner goes away as soon as another method is chosen
	@State private var _isChoosingMethod = false
	
	func body(content: Content) -> some View {
		content
			.safeAreaInset(edge: .top, spacing: 0) {
				if isReady, _wifi.blocksInstalls {
					WiFiBannerView {
						_isChoosingMethod = true
					}
					.transition(.move(edge: .top).combined(with: .opacity))
				}
			}
			.animation(.default, value: _wifi.blocksInstalls)
			.sheet(isPresented: $_isChoosingMethod) {
				NBNavigationView(.localized("Installation"), displayMode: .inline) {
					InstallationView()
						.toolbar {
							NBToolbarButton(role: .close)
						}
				}
			}
	}
}

/// Says why the install buttons are off, and leads to the other install methods.
private struct WiFiBannerView: View {
	let onTap: () -> Void
	
	var body: some View {
		Button(action: onTap) {
			HStack(spacing: 10) {
				Image(systemName: "wifi.slash")
					.foregroundColor(.orange)
				VStack(alignment: .leading, spacing: 2) {
					Text(.localized("Connect to Wi-Fi to Install"))
						.font(.subheadline.weight(.semibold))
					Text(verbatim: .localized("%@ installs need Wi-Fi. You can still sign apps. To install on cellular, tap here and pick Server with Semi Local.", arguments: WiFiStatus.shared.methodName))
						.font(.footnote)
						.foregroundColor(.secondary)
						.fixedSize(horizontal: false, vertical: true)
				}
				Spacer(minLength: 0)
				Image(systemName: "chevron.right")
					.font(.footnote.weight(.semibold))
					.foregroundColor(.secondary)
			}
			.padding(12)
			.background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
			.padding(.horizontal)
			.padding(.vertical, 6)
		}
		.buttonStyle(.plain)
	}
}
