//
//  BackupAppPickerView.swift
//  Kwill
//

import NimbleViews
import SwiftUI

/// What the Library has while a backup is being looked at
struct BackupLibrarySnapshot {
	var uuids: Set<String> = []
	private var _signed: Set<String> = []
	private var _imported: Set<String> = []
	
	init() {}
	
	@MainActor
	static func current() -> BackupLibrarySnapshot {
		let signed: [AppInfoPresentable] = Storage.shared.getAllSigned()
		let imported: [AppInfoPresentable] = Storage.shared.getAllImported()
		// Kwill's own copy is never replaced, so there's nothing to ask about it
		func identifiers(_ apps: [AppInfoPresentable]) -> Set<String> {
			Set(apps.compactMap { $0.identifier }.filter { !$0.isEmpty && $0 != KwillUpdate.ownID })
		}
		var snapshot = BackupLibrarySnapshot()
		snapshot.uuids = Set((signed + imported).compactMap { $0.uuid })
		snapshot._signed = identifiers(signed)
		snapshot._imported = identifiers(imported)
		return snapshot
	}
	
	/// Whether the Library has another copy of the app
	func hasOther(_ app: BackupAppRecord) -> Bool {
		guard !uuids.contains(app.uuid), let identifier = app.identifier else { return false }
		return (app.kind == .signed ? _signed : _imported).contains(identifier)
	}
	
	func conflicts(in manifest: BackupManifest, choices: BackupRestoreChoices) -> Int {
		manifest.apps.filter { !choices.skippedApps.contains($0.uuid) && hasOther($0) }.count
	}
}

/// Picks which apps come back from a backup.
struct BackupAppPickerView: View {
	let apps: [BackupAppRecord]
	let library: BackupLibrarySnapshot
	@Binding var skipped: Set<String>
	
	private var _new: [BackupAppRecord] {
		apps.filter { !library.uuids.contains($0.uuid) }
	}
	
	var body: some View {
		List {
			_section(.localized("Signed"), .signed)
			_section(.localized("Imported"), .imported)
		}
		.navigationTitle(.localized("Apps"))
		.navigationBarTitleDisplayMode(.inline)
		.toolbar {
			NBToolbarButton(
				skipped.isEmpty ? .localized("Select None") : .localized("Select All"),
				style: .text,
				placement: .topBarTrailing,
				isDisabled: _new.isEmpty
			) {
				skipped = skipped.isEmpty ? Set(_new.map(\.uuid)) : []
			}
		}
	}
	
	@ViewBuilder
	private func _section(_ title: String, _ kind: BackupAppKind) -> some View {
		let shown = apps
			.filter { $0.kind == kind }
			.sorted { ($0.name ?? "").localizedCaseInsensitiveCompare($1.name ?? "") == .orderedAscending }
		if !shown.isEmpty {
			Section {
				ForEach(shown, id: \.uuid) { app in
					_row(app)
				}
			} header: {
				Text(verbatim: title)
			}
		}
	}
	
	private func _row(_ app: BackupAppRecord) -> some View {
		let isHere = library.uuids.contains(app.uuid)
		let isPicked = !isHere && !skipped.contains(app.uuid)
		return Button {
			if isPicked {
				skipped.insert(app.uuid)
			} else {
				skipped.remove(app.uuid)
			}
		} label: {
			HStack {
				VStack(alignment: .leading, spacing: 2) {
					Text(verbatim: app.name ?? app.identifier ?? .localized("Unknown"))
						.foregroundColor(.primary)
					Text(verbatim: _detail(app, isHere: isHere))
						.font(.footnote)
						.foregroundColor(.secondary)
				}
				Spacer()
				if !isHere {
					Image(systemName: isPicked ? "checkmark.circle.fill" : "circle")
						.foregroundColor(isPicked ? .accentColor : .secondary)
				}
			}
			.contentShape(Rectangle())
		}
		.disabled(isHere)
		.accessibilityAddTraits(isPicked ? .isSelected : [])
	}
	
	private func _detail(_ app: BackupAppRecord, isHere: Bool) -> String {
		var parts = [app.version ?? ""].filter { !$0.isEmpty }
		if isHere {
			parts.append(.localized("Already in Library"))
		} else if library.hasOther(app) {
			parts.append(.localized("You have another copy"))
		}
		return parts.joined(separator: " · ")
	}
}
