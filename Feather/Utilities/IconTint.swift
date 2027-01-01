//
//  IconTint.swift
//  Kwill
//

import Nuke
import SwiftUI
import UIKit

/// The color an app's icon is mostly made of, toned so text stays readable on it
struct IconTint: Equatable, Sendable {
	let hue: Double
	let saturation: Double
	
	/// Behind a whole card
	func card(_ scheme: ColorScheme) -> Color {
		scheme == .dark
			? Color(hue: hue, saturation: saturation * 0.6, brightness: 0.27)
			: Color(hue: hue, saturation: saturation * 0.16, brightness: 0.97)
	}
	
	/// At the top of a page, where it fades out
	func glow(_ scheme: ColorScheme) -> Color {
		scheme == .dark
			? Color(hue: hue, saturation: saturation * 0.75, brightness: saturation > 0 ? 0.55 : 0.3)
			: Color(hue: hue, saturation: saturation * 0.4, brightness: saturation > 0 ? 0.95 : 0.85)
	}
	
	/// Black and white icons
	static let gray = IconTint(hue: 0, saturation: 0)
	
	@MainActor private static var _known: [String: IconTint] = [:]
	
	@MainActor
	static func of(_ app: AppInfoPresentable) async -> IconTint? {
		guard let url = Storage.shared.getAppDirectory(for: app) else { return nil }
		if let known = _known[url.path] { return known }
		let tint = await Task.detached(priority: .userInitiated) { () -> IconTint? in
			guard let icon = iconTest(url) else { return nil }
			return read(icon)
		}.value
		_known[url.path] = tint
		return tint
	}
	
	@MainActor
	static func of(_ url: URL) async -> IconTint? {
		if let known = _known[url.absoluteString] { return known }
		guard let icon = try? await ImagePipeline.shared.image(for: url) else { return nil }
		let tint = await Task.detached(priority: .userInitiated) { read(icon) }.value
		_known[url.absoluteString] = tint
		return tint
	}
	
	/// Sorts the colorful pixels by hue and averages the largest group. Averaging all of
	/// them would turn most icons brown.
	private static func read(_ image: UIImage) -> IconTint? {
		let side = 24
		guard let source = image.cgImage else { return nil }
		var pixels = [UInt8](repeating: 0, count: side * side * 4)
		let isDrawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
			guard let context = CGContext(
				data: buffer.baseAddress,
				width: side,
				height: side,
				bitsPerComponent: 8,
				bytesPerRow: side * 4,
				space: CGColorSpaceCreateDeviceRGB(),
				bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
			) else {
				return false
			}
			context.draw(source, in: CGRect(x: 0, y: 0, width: side, height: side))
			return true
		}
		guard isDrawn else { return nil }
		
		struct Group {
			var weight = 0.0
			var hue = 0.0
			var saturation = 0.0
		}
		var groups = [Group](repeating: Group(), count: 12)
		for index in stride(from: 0, to: pixels.count, by: 4) where pixels[index + 3] > 128 {
			var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0
			UIColor(
				red: CGFloat(pixels[index]) / 255,
				green: CGFloat(pixels[index + 1]) / 255,
				blue: CGFloat(pixels[index + 2]) / 255,
				alpha: 1
			).getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: nil)
			guard saturation > 0.2, brightness > 0.2 else { continue }
			let weight = Double(saturation * brightness)
			let group = min(11, Int(hue * 12))
			groups[group].weight += weight
			groups[group].hue += Double(hue) * weight
			groups[group].saturation += Double(saturation) * weight
		}
		// a few colorful specks don't make a colorful icon
		guard let best = groups.max(by: { $0.weight < $1.weight }), best.weight > 8 else { return .gray }
		return IconTint(hue: best.hue / best.weight, saturation: min(1, best.saturation / best.weight))
	}
}
