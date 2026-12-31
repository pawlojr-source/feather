//
//  AppParts.swift
//  Kwill
//

import Foundation

/// What an executable says about itself. Files come from anywhere, so every read is
/// checked and anything that doesn't add up counts as unknown.
struct BinaryInfo {
	var isEncrypted = false
	var isForSimulator = false
	var entitlements: [String: Any] = [:]
	
	init?(_ url: URL) {
		guard
			let data = try? Data(contentsOf: url, options: .mappedIfSafe),
			let start = Self._sliceStart(in: data),
			Self._little(data, start) == 0xfeedfacf,
			let count = Self._little(data, start + 16),
			count < 10_000
		else {
			return nil
		}
		
		var offset = start + 32
		for _ in 0..<count {
			guard
				let command = Self._little(data, offset),
				let size = Self._little(data, offset + 4),
				size >= 8
			else {
				return
			}
			switch command {
			case 0x21, 0x2c: // LC_ENCRYPTION_INFO
				isEncrypted = (Self._little(data, offset + 16) ?? 0) != 0
			case 0x32: // LC_BUILD_VERSION
				isForSimulator = Self._little(data, offset + 8) == 7
			case 0x1d: // LC_CODE_SIGNATURE
				if let position = Self._little(data, offset + 8) {
					entitlements = Self._entitlements(in: data, at: start + Int(position))
				}
			default:
				break
			}
			offset += Int(size)
		}
	}
	
	/// Where the 64-bit ARM code begins
	private static func _sliceStart(in data: Data) -> Int? {
		guard let magic = _big(data, 0) else { return nil }
		guard magic == 0xcafebabe else { return 0 }
		guard let count = _big(data, 4), count < 32 else { return nil }
		for index in 0..<Int(count) where _big(data, 8 + index * 20) == 0x0100000c {
			return _big(data, 8 + index * 20 + 8).map(Int.init)
		}
		return nil
	}
	
	private static func _entitlements(in data: Data, at start: Int) -> [String: Any] {
		guard
			_big(data, start) == 0xfade0cc0,
			let count = _big(data, start + 8),
			count < 100
		else {
			return [:]
		}
		for index in 0..<Int(count) where _big(data, start + 12 + index * 8) == 5 {
			guard
				let position = _big(data, start + 16 + index * 8).map({ start + Int($0) }),
				let length = _big(data, position + 4).map(Int.init),
				length > 8,
				position + length <= data.count
			else {
				return [:]
			}
			let plist = Data(data[(data.startIndex + position + 8)..<(data.startIndex + position + length)])
			return (try? PropertyListSerialization.propertyList(from: plist, format: nil)) as? [String: Any] ?? [:]
		}
		return [:]
	}
	
	private static func _bytes(_ data: Data, _ offset: Int) -> [UInt32]? {
		guard offset >= 0, offset <= data.count - 4 else { return nil }
		let start = data.startIndex + offset
		return data[start..<(start + 4)].map(UInt32.init)
	}
	
	private static func _little(_ data: Data, _ offset: Int) -> UInt32? {
		_bytes(data, offset).map { $0[0] | $0[1] << 8 | $0[2] << 16 | $0[3] << 24 }
	}
	
	private static func _big(_ data: Data, _ offset: Int) -> UInt32? {
		_bytes(data, offset).map { $0[0] << 24 | $0[1] << 16 | $0[2] << 8 | $0[3] }
	}
}

/// The app itself, or an extension inside it, such as a widget or a VPN.
struct AppPart: Identifiable {
	/// Where it is in the app, such as "PlugIns/Widget.appex". Empty for the app itself.
	let path: String
	let name: String
	let bundleID: String
	let info: BinaryInfo?
	
	var id: String { path }
	var isMain: Bool { path.isEmpty }
	
	/// The app and its extensions. Reads files, so don't call this on the main thread.
	static func all(in app: URL) -> [AppPart] {
		let manager = FileManager.default
		var paths = [""]
		for folder in ["PlugIns", "Extensions"] {
			let contents = (try? manager.contentsOfDirectory(atPath: app.appendingPathComponent(folder).path)) ?? []
			paths += contents.filter { $0.hasSuffix(".appex") }.sorted().map { "\(folder)/\($0)" }
		}
		
		return paths.compactMap { path in
			let bundle = path.isEmpty ? app : app.appendingPathComponent(path)
			guard
				let plist = NSDictionary(contentsOf: bundle.appendingPathComponent("Info.plist")),
				let bundleID = plist["CFBundleIdentifier"] as? String
			else {
				return nil
			}
			return AppPart(
				path: path,
				name: plist["CFBundleDisplayName"] as? String
					?? plist["CFBundleName"] as? String
					?? bundle.deletingPathExtension().lastPathComponent,
				bundleID: bundleID,
				info: (plist["CFBundleExecutable"] as? String).flatMap {
					BinaryInfo(bundle.appendingPathComponent($0))
				}
			)
		}
	}
	
	/// The same part once the app's identifier is changed, the way signing changes it
	func renamed(from old: String, to new: String) -> AppPart {
		AppPart(
			path: path,
			name: name,
			bundleID: isMain ? new : bundleID.replacingOccurrences(of: old, with: new),
			info: info
		)
	}
}

/// Something an app may only do if its profile says so.
struct AppPermission {
	/// The entitlement that grants it
	let key: String
	let title: String
	/// What Apple calls it when it's turned on for an App ID, if Kwill can do that
	let capability: String?
	/// Without it the app or extension is pointless
	var isEssential = false
	
	static let all: [AppPermission] = [
		.init(key: "com.apple.developer.networking.networkextension", title: .localized("VPN and network extensions"), capability: "NETWORK_EXTENSIONS", isEssential: true),
		.init(key: "com.apple.developer.networking.vpn.api", title: .localized("VPN settings"), capability: "PERSONAL_VPN", isEssential: true),
		.init(key: "com.apple.security.application-groups", title: .localized("sharing data between the app and its widgets"), capability: nil),
		.init(key: "aps-environment", title: .localized("push notifications"), capability: nil),
		.init(key: "com.apple.developer.icloud-services", title: .localized("iCloud"), capability: nil),
		.init(key: "com.apple.developer.healthkit", title: .localized("Health"), capability: "HEALTHKIT"),
		.init(key: "com.apple.developer.homekit", title: .localized("Home"), capability: "HOMEKIT"),
		.init(key: "com.apple.developer.siri", title: .localized("Siri"), capability: "SIRIKIT"),
		.init(key: "com.apple.developer.networking.wifi-info", title: .localized("Wi-Fi details"), capability: "ACCESS_WIFI_INFORMATION"),
		.init(key: "com.apple.developer.networking.HotspotConfiguration", title: .localized("joining Wi-Fi networks"), capability: "HOT_SPOT"),
		.init(key: "com.apple.developer.authentication-services.autofill-credential-provider", title: .localized("password AutoFill"), capability: "AUTOFILL_CREDENTIAL_PROVIDER")
	]
	
	/// What an executable was built to use
	static func used(by part: AppPart) -> [AppPermission] {
		let entitlements = part.info?.entitlements ?? [:]
		return all.filter { permission in
			switch entitlements[permission.key] {
			case nil: false
			case let flag as Bool: flag
			case let list as [Any]: !list.isEmpty
			default: true
			}
		}
	}
	
	/// Whether a profile allows it for this part
	func isGranted(by profile: Certificate, to part: AppPart) -> Bool {
		guard let granted = profile.Entitlements?[key]?.value else { return false }
		guard
			isEssential,
			let wanted = part.info?.entitlements[key] as? [String],
			let list = granted as? [Any]
		else {
			return true
		}
		let names = Set(list.compactMap { $0 as? String })
		return names.contains("*") || wanted.allSatisfy(names.contains)
	}
}
