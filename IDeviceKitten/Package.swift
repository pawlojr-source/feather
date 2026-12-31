// swift-tools-version: 5.9
import PackageDescription

let package = Package(
	name: "IDeviceKit",
	platforms: [
		.iOS(.v15),
		.macOS(.v12),
	],
	products: [
		.library(
			name: "IDevice",
			targets: ["IDevice"]
		),
		.library(
			name: "IDeviceSwift",
			targets: ["IDeviceSwift"]
		),
	],
	targets: [
		.binaryTarget(
			name: "IDevice",
			// built by .github/workflows/device-library.yml
			url: "https://github.com/pawlojr-source/quill/releases/download/device-library-0.1.69-2/IDevice.xcframework.zip",
			checksum: "5a4b9773da66e93d1e71d2c1ea82dab126f87b4693e01171fdf44306e1377451"
		),
		.target(
			name: "IDeviceSwift",
			dependencies: ["IDevice"]
		),
	]
)
