//
//  DevicesView.swift
//  Kwill
//

import NimbleExtensions
import NimbleViews
import SwiftUI

// MARK: - View
/// The iPhones and iPads registered on the linked developer account.
struct DevicesView: View {
	@State private var _devices: [DeveloperAccount.Device] = []
	@State private var _failure: String?
	@State private var _isLoading = true
	@State private var _isAdding = false
	
	// MARK: Body
	var body: some View {
		NBList(.localized("Devices")) {
			Section {
				Button(.localized("Add Device"), systemImage: "plus") {
					_isAdding = true
				}
			} footer: {
				Text(.localized("Apps only install on devices that are in their profile. Profiles made after you add a device include it."))
			}
			
			Section {
				if let _failure {
					Text(verbatim: _failure)
						.foregroundColor(.secondary)
				} else if _isLoading, _devices.isEmpty {
					ProgressView()
						.frame(maxWidth: .infinity)
				} else if _devices.isEmpty {
					Text(.localized("No devices yet."))
						.foregroundColor(.secondary)
				}
				ForEach(_devices) { device in
					_row(device)
				}
			} header: {
				Text(.localized("On Your Account"))
			}
		}
		.refreshable { await _load() }
		.task { await _load() }
		.sheet(isPresented: $_isAdding) {
			AddDeviceView {
				Task { await _load() }
			}
		}
	}
	
	private func _row(_ device: DeveloperAccount.Device) -> some View {
		HStack {
			VStack(alignment: .leading, spacing: 2) {
				Text(verbatim: device.name)
				if let model = device.model {
					Text(verbatim: model)
						.font(.footnote)
						.foregroundColor(.secondary)
				}
			}
			Spacer()
			switch device.status {
			case .ready:
				EmptyView()
			case .disabled:
				Text(.localized("Off"))
					.foregroundColor(.secondary)
			case .processing:
				Text(.localized("Processing"))
					.foregroundColor(.orange)
			}
		}
		.contextMenu {
			Button(.localized("Copy UDID"), systemImage: "doc.on.doc") {
				UIPasteboard.general.string = device.udid
			}
		}
	}
	
	@MainActor
	private func _load() async {
		_isLoading = true
		defer { _isLoading = false }
		do {
			_devices = try await DeveloperAccount.shared.devices()
			_failure = nil
		} catch {
			// the page was closed
			guard !Task.isCancelled else { return }
			_failure = error.localizedDescription
		}
	}
}

// MARK: - Adding
private struct AddDeviceView: View {
	@Environment(\.dismiss) private var dismiss
	let onAdded: () -> Void
	
	@State private var _name = ""
	@State private var _udid = ""
	@State private var _isWorking = false
	@State private var _isConfirming = false
	
	private var _cleanName: String {
		_name.trimmingCharacters(in: .whitespacesAndNewlines)
	}
	
	private var _cleanUDID: String? {
		DeveloperAccount.udid(from: _udid)
	}
	
	// MARK: Body
	var body: some View {
		NBNavigationView(.localized("Add Device"), displayMode: .inline) {
			Form {
				Section {
					TextField(.localized("Name, such as Sam's iPad"), text: $_name)
					TextField(.localized("UDID"), text: $_udid)
						.textInputAutocapitalization(.never)
						.autocorrectionDisabled()
						.font(.system(.body, design: .monospaced))
				} footer: {
					if !_udid.isEmpty, _cleanUDID == nil {
						Text(.localized("That isn't a complete UDID."))
							.foregroundColor(.red)
					}
				}
				
				Section {
					Text(.localized("1. Connect the device to a computer.\n2. Open Finder on a Mac, or Apple Devices on Windows, and select the device.\n3. Click the details under its name until you see the UDID.\n4. Copy it and send it to this device."))
						.font(.footnote)
						.foregroundColor(.secondary)
				} header: {
					Text(.localized("Finding the UDID"))
				}
			}
			.disabled(_isWorking)
			.overlay {
				if _isWorking {
					ProgressView()
				}
			}
			.interactiveDismissDisabled(_isWorking)
			.toolbar {
				NBToolbarButton(role: .cancel)
				NBToolbarButton(
					.localized("Add"),
					style: .text,
					placement: .confirmationAction,
					isDisabled: _cleanName.isEmpty || _cleanUDID == nil || _isWorking
				) {
					_isConfirming = true
				}
			}
			.alert(.localized("Add This Device?"), isPresented: $_isConfirming) {
				Button(.localized("Add")) {
					_add()
				}
				Button(.localized("Cancel"), role: .cancel) {}
			} message: {
				Text(.localized("Apple allows 100 iPhones and 100 iPads a year. This uses one of those places until your membership renews, even if you turn the device off later."))
			}
		}
	}
	
	private func _add() {
		guard let udid = _cleanUDID else { return }
		let name = _cleanName
		_isWorking = true
		Task { @MainActor in
			defer { _isWorking = false }
			do {
				let device = try await DeveloperAccount.shared.addDevice(named: name, udid: udid)
				onAdded()
				UIAlertController.showAlertWithOk(
					title: .localized("Device Added"),
					message: device.status == .processing
						? .localized("Apple is still checking it, which can take a few days. Once it's ready, go to Certificates, touch and hold a profile, and tap Renew Profile.")
						: .localized("To include it in a profile you already have, go to Certificates, touch and hold the profile, and tap Renew Profile.")
				) {
					dismiss()
				}
			} catch {
				UIAlertController.showAlertWithOk(
					title: .localized("Couldn't Add the Device"),
					message: error.localizedDescription,
					copyable: true
				)
			}
		}
	}
}
