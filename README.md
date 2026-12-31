<p align="center"><img src="Images/Kwill.png" alt="Kwill app icon" width="128"></p>

<h1 align="center">Kwill</h1>

<p align="center">Sign, install and update iPhone and iPad apps, right on your device.</p>

<p align="center">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-GPL--3.0-orange" alt="License: GPL-3.0"></a>
  <img src="https://img.shields.io/badge/iOS%20%7C%20iPadOS-16%2B-orange" alt="iOS and iPadOS 16 or later">
  <img src="https://img.shields.io/badge/version-0.9%20in%20testing-orange" alt="Version 0.9, in testing">
</p>

Kwill signs `.ipa` files with your own Apple developer certificate and installs them without a computer. It's an independent, modified version of [Feather](https://github.com/claration/Feather), developed by Kewp.

> [!NOTE]
> Kwill is still being tested on the way to 1.0, and there's no public download yet.

## Features

**Signing**
- Sign and install apps with your own certificate and profile.
- Autopilot signs an app as soon as you import it, the same way you signed it last time.
- Change an app's name, icon, identifier and other options before signing.
- Add tweaks (`.deb` and `.dylib`) using [ElleKit](https://github.com/tealbathingsuit/ellekit).

**Certificates**
- Link your Apple developer account to create certificates and profiles inside Kwill.
- Kwill picks the profile that fits each app and warns you before one runs out.

**Apps and updates**
- Add AltStore sources, paste a link to a GitHub project that offers an `.ipa`, or type a developer's GitHub name and pick from their projects.
- Update an app with one tap. Kwill downloads, signs and installs it.
- Follow every download, signing and install on one progress card.

**Backups**
- Save your certificates, sources, settings and signing choices in one encrypted file. Apps are optional.
- Choose which apps come back, and whether they replace the copies you have.

**In testing for 1.0**
- On-Device installing, with no computer and no iOS pop-ups.
- Separate profiles for app extensions, such as widgets and VPNs.
- Renewing every app at once, going back to an older version, and updating Kwill from inside Kwill.

## What you need

- An iPhone or iPad with iOS or iPadOS 16 or later.
- A signing certificate (`.p12`) and a provisioning profile (`.mobileprovision`) that includes your device. A paid Apple Developer Program membership gives you both. Free Apple IDs aren't supported yet.

## Ways to install

| Method | What it needs |
|---|---|
| **Server** | Nothing extra. iOS asks before each install. |
| **iDevice** | A pairing file made once on a computer. |
| **On-Device** (in testing) | iOS 27. Pairs from the device's own Settings. |

iDevice and On-Device also need a local VPN, and Kwill has its own. It only leads back to your device, and Kwill turns it on and off by itself. It needs a developer account, because Apple wants a profile with VPN permission for it. Without one, use an app like [LocalDevVPN](https://github.com/jkcoxson/LocalDevVPN).

## Credits

Thank you to the developers and contributors whose open-source work made Kwill possible. Kwill is developed independently, so please don't contact them for support.

- [Feather](https://github.com/claration/Feather) by claration, Asami and contributors: the app Kwill is based on
- [idevice](https://github.com/jkcoxson/idevice) by jkcoxson: pairing and installing
- [Zsign](https://github.com/zhlynn/zsign) by zhlynn: app signing
- [LocalDevVPN](https://github.com/jkcoxson/LocalDevVPN) by the SideStore Team: the built-in VPN is based on it
- [AltSourceKit](https://github.com/llsc12) by Lakhan Lothiyi: AltStore source support
- [Vapor](https://github.com/vapor/vapor): the built-in install server
- [Nuke](https://github.com/kean/Nuke): image loading
- [LiveContainer](https://github.com/LiveContainer/LiveContainer): app compatibility fixes
- [Asspp](https://github.com/Lakr233/Asspp): parts of the install server setup
- [plistserver](https://github.com/nekohaxx/plistserver) and [backloop.dev](https://backloop.dev/): services used for Server installs

## Disclaimer

Kwill is provided as is, with no warranty. Only sign and install apps you made or have permission to use. You're responsible for the apps you install, your certificates, and following Apple's terms and your local laws. Kwill doesn't host or provide any apps, and isn't affiliated with or endorsed by Apple or the Feather project.

## License

Kwill is licensed under the [GNU General Public License v3.0](LICENSE), the same license as Feather. You can use, change and share it, as long as you share your changes under the same license.
