//
//  SigningOptionsSharedView.swift
//  Feather
//
//  Created by samara on 15.04.2025.
//

import SwiftUI
import NimbleViews

// MARK: - View
struct SigningOptionsView: View {
	@Binding var options: Options
	var temporaryOptions: Options?
	
	// MARK: Body
	var body: some View {
		if temporaryOptions == nil {
			NBSection(.localized("Autopilot")) {
				_toggle(
					.localized("Sign Imported Apps"),
					systemImage: "signature",
					isOn: $options.autopilot_signImported
				)
				_toggle(
					.localized("Install After Signing"),
					systemImage: "arrow.down.circle",
					isOn: $options.post_installAppAfterSigned
				)
				_toggle(
					.localized("Archive Originals"),
					systemImage: "archivebox",
					isOn: $options.autopilot_archiveOriginals
				)
			} footer: {
				Text(verbatim: .localized("Originals are deleted once signed. Archiving keeps a copy you can import again from the Library."))
			}
		}
		
		NBSection(.localized("App Features")) {
			_toggle(
				.localized("File Sharing"),
				systemImage: "folder.badge.person.crop",
				isOn: Binding(
					get: { options.fileSharing || options.itunesFileSharing },
					set: {
						options.fileSharing = $0
						options.itunesFileSharing = $0
					}
				),
				temporaryValue: temporaryOptions.map { $0.fileSharing || $0.itunesFileSharing }
			)
			_toggle(
				.localized("Pro Motion"),
				systemImage: "speedometer",
				isOn: $options.proMotion,
				temporaryValue: temporaryOptions?.proMotion
			)
			_toggle(
				.localized("Enable Liquid Glass"),
				systemImage: "drop",
				isOn: $options.experiment_supportLiquidGlass,
				temporaryValue: temporaryOptions?.experiment_supportLiquidGlass
			)
			Self.picker(
				.localized("Appearance"),
				systemImage: "paintpalette",
				selection: $options.appAppearance,
				values: Options.AppAppearance.allCases
			)
		}
	}
	
	@ViewBuilder
	static func picker<SelectionValue: Hashable, T: Hashable & LocalizedDescribable>(
		_ title: String,
		systemImage: String,
		selection: Binding<SelectionValue>,
		values: [T]
	) -> some View {
		Picker(selection: selection) {
			ForEach(values, id: \.self) { value in
				Text(value.localizedDescription)
			}
		} label: {
			Label(title, systemImage: systemImage)
		}
	}
	
	@ViewBuilder
	private func _toggle(
		_ title: String,
		systemImage: String,
		isOn: Binding<Bool>,
		temporaryValue: Bool? = nil
	) -> some View {
		Toggle(isOn: isOn) {
			Label {
				if let tempValue = temporaryValue, tempValue != isOn.wrappedValue {
					Text(title).bold()
				} else {
					Text(title)
				}
			} icon: {
				Image(systemName: systemImage)
			}
		}
	}
}
