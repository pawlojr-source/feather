<p align="center"><img src="Images/Kwill.png" alt="Kwill app icon" width="128"></p>

<h1 align="center">Kwill Pro</h1>

<p align="center">Sign, install and update iPhone and iPad apps, right on your device.</p>

<p align="center">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-GPL--3.0-orange" alt="License: GPL-3.0"></a>
  <img src="https://img.shields.io/badge/iOS%20%7C%20iPadOS-16%2B-orange" alt="iOS and iPadOS 16 or later">
  <img src="https://img.shields.io/badge/version-0.0%20in%20testing-orange" alt="Version 0.0, in testing">
</p>

Kwill Pro installs apps from `.ipa` files, signed with **your own** Apple developer certificate. Once it's set up, you don't need a computer.

**Kwill Pro is free.** It's for people with a paid Apple Developer account. [Kwill Lite](Lite/README.md), for free Apple Accounts, is in early testing. This page calls both of them Kwill, and it's about Kwill Pro.

It's an independent, modified version of [Feather](https://github.com/claration/Feather), developed by Kewp.

> [!NOTE]
> Kwill is still being tested on the way to 1.0, and there's no public download yet.

**New here?** Read [What you need](#what-you-need), then follow [Getting started](#getting-started). If a word is new to you, check [What the words mean](#what-the-words-mean).

## Contents

- [What Kwill does](#what-kwill-does)
- [What you need](#what-you-need)
- [Getting started](#getting-started)
- [Choosing how to install](#choosing-how-to-install)
- [On-Device and VPNs](#on-device-and-vpns)
- [How to sign Kwill](#how-to-sign-kwill)
- [Adding another device](#adding-another-device)
- [Apple TV](#apple-tv)
- [Backups](#backups)
- [Your privacy](#your-privacy)
- [Fixing problems](#fixing-problems)
- [What the words mean](#what-the-words-mean)

## What Kwill does

- **Signs and installs apps** with your certificate. Autopilot can sign an app as soon as you import it, the same way you signed it last time.
- **Updates apps with one tap.** Kwill downloads, signs and installs the new version the same way as the one you have. A ring on the app shows how far along it is. It can also notify you about new versions.
- **Updates itself.** Kwill is listed in its own Library, where you can update, renew or back it up.
- **Finds apps** from AltStore sources and GitHub projects that offer an `.ipa`. You can also type a developer's GitHub name and pick from their projects.
- **Handles certificates.** Link your Apple developer account and Kwill can make certificates and profiles for you, pick the right one for each app, and warn you before one runs out.
- **Lets you change apps** before signing: the name, icon, identifier and more. You can also add tweaks (`.deb` and `.dylib`) using [ElleKit](https://github.com/tealbathingsuit/ellekit).
- **Installs apps on Apple TV** over Wi-Fi, right from your iPhone. This part is new and still being tested.
- **Backs everything up** in one encrypted file.

## What you need

1. **An iPhone or iPad** with iOS or iPadOS 16 or later. The iPad version is less tested.
2. **A paid Apple Developer Program membership.** It gives you the two files every signed app needs, a certificate and a profile. With a free Apple Account, you'll want Kwill Lite instead, which is in early testing.
3. **Your device registered** on that developer account.

## Getting started

Kwill walks you through this the first time you open it. To do it later, go to **Settings > Run Setup**. Here are the same steps in more detail.

### 1. Give Kwill a certificate

Pick one of these.

**Link your developer account (easiest).** Kwill can then make what it needs by itself.

1. In Kwill, go to **Settings > Developer Account** and tap **Open App Store Connect**.
2. Go to **Users and Access > Integrations > App Store Connect API**.
3. Under **Team Keys**, add a key with **Admin** access and download it. Apple only lets you download it once.
4. Import the key file in Kwill, and copy in the Key ID and Issuer ID from the same page.
5. Import the `.p12` you already have, or let Kwill create one.

**Or add your own files.** Go to **Settings > Certificates**, tap **+**, and choose your `.p12`, its password and your `.mobileprovision`.

### 2. Set up installing

Go to **Settings > Installation**. Kwill starts on **Server** with **Fully Local**, which is the best choice for most people. Follow the steps on that page, and Kwill ticks each one off. You only do this once.

In a hurry? Change **Server Type** to **Semi Local**. It has no setup, but [a website helps with each install](#your-privacy).

### 3. Install an app

1. In the **Library**, tap **+** and choose an `.ipa` from Files or paste a link. You can also get apps from **Sources**.
2. Tap **Sign**, check the details, then tap **Start Signing**.
3. Tap **Install**. With Server, iOS asks first, so tap **Install** again.

**Tip:** In the Library and in app lists, swipe right on an app to do what its button does, such as Get, Sign or Install. In the Library, swipe left to delete an app that isn't installed. On the Sources page, swipe right to pin a source to the top.

**To update an app with a file you have,** press and hold it in the Library and choose **Update from File**. Importing the file works too: Kwill notices that you already have the app and asks before replacing it.

**To remove an app,** delete it from your Home Screen first. It then moves to **Signed**, where you can delete it from Kwill. If you'd rather delete installed apps from Kwill directly, turn off **Settings > Protect Installed Apps**.

If Settings shows a red **!**, something isn't set up yet. Tap it to see what's missing.

## Choosing how to install

| | Server | On-Device | iDevice |
|---|---|---|---|
| **Best for** | Almost everyone | No pop-ups, no computer | No pop-ups before iOS 27 |
| **iOS asks before each install** | Yes | No | No |
| **Needs a VPN** | No | Yes | Yes |
| **Needs Wi-Fi** | No. On cellular, use Semi Local. | Yes | Yes |
| **Needs a computer** | No | No | Once, to make a pairing file |
| **Needs** | iOS 16 | iOS 27 | iOS 16 |

Server comes in two types:

- **Fully Local:** everything stays on your device. It takes a few minutes to set up once.
- **Semi Local:** no setup, and it works on cellular. A website sees the name, ID and version of each app you install, but not the app itself.

**Not sure? Use Server.**

## On-Device and VPNs

On-Device and iDevice install apps without any pop-ups, but they need a **local VPN**.

### Why does it need a VPN?

iOS only takes this kind of install over a network connection, as if it came from a computer. A local VPN lets your device connect to *itself*, so Kwill can play the part of that computer.

### Is it like a normal VPN?

No, and it's the opposite in the way that matters. A normal VPN sends your traffic to a company's server. A local VPN goes nowhere: it leads from your device straight back to your device. It doesn't hide your location, and it doesn't touch your other internet traffic.

That's also why VPNs made for privacy or streaming **don't work** with Kwill. They lead somewhere else.

### Which VPN can I use?

**Kwill's own VPN.** This is the best option, because Kwill turns it on for an install and off again afterwards. Apple only allows it if your copy of Kwill was signed with VPN permission, which takes a paid developer account and two profiles. See [How to sign Kwill](#how-to-sign-kwill).

**LocalDevVPN.** Apple removed [LocalDevVPN](https://github.com/jkcoxson/LocalDevVPN) from the App Store in December 2026. If you downloaded it before then, you can still get it back:

1. Open the App Store and tap your picture.
2. Tap **Apps & Purchase History**, then **Your Apps**.
3. Find LocalDevVPN under **Not on this iPhone** and download it.

If you never downloaded it, you can sign it yourself, but that needs the same VPN permission as Kwill's own.

**Neither?** Use **Server** instead. It doesn't need a VPN, and the apps you install are exactly the same.

### Setting up On-Device

1. Connect to Wi-Fi.
2. In Kwill, go to **Settings > Installation** and choose **On-Device**.
3. Tap step 1 to connect the VPN. The first time, iOS asks you to allow it.
4. Tap **Pair This iPhone**. Kwill shows you a code.
5. Open the Settings app and go to **Privacy & Security > Developer Mode**. Tap the option to pair with Kwill, then type in the code.

Pairing only happens once on each device.

### If the VPN doesn't work

| What you see | What to do |
|---|---|
| "Connect to Wi-Fi to Install" | Join a Wi-Fi network. This kind of install doesn't work on cellular. |
| "The VPN that's on isn't a local VPN" | Turn that VPN off, then use LocalDevVPN or Kwill's own. |
| "...but this iPhone didn't answer" | Turn Wi-Fi off and on, then tap **Continue**. |
| The VPN won't connect | Turn off any other VPN. iOS only runs one at a time. |
| Nothing helps | Switch to **Server**. |

To test it, tap the **ⓘ** beside the VPN step, then **Check Connection**.

## How to sign Kwill

Kwill is an app like any other, so it needs to be signed before it can be installed. If someone gave you a copy that's already signed for your device, skip this part.

### Choose an identifier

Kwill's own identifier, `com.kewp.kwill`, belongs to its developer's account, so you can't make a profile for it on yours. You have two choices:

- **Change it while signing (recommended)**, to something like `com.yourname.kwill`.
- **Keep it, and use a wildcard profile** such as `com.*`. Kwill's own VPN won't work this way.

Kwill works out its own identifier, so updating it from inside Kwill still works after you change it. Use the same one every time. If it changes, iOS installs a second copy instead of updating the first.

### With Kwill's own VPN

The VPN is a small second app inside Kwill, so it needs a profile of its own. On your developer account, make:

1. An App ID for Kwill, such as `com.yourname.kwill`, with **Network Extensions** turned on.
2. An App ID for the VPN with `.tunnel` on the end, such as `com.yourname.kwill.tunnel`, also with **Network Extensions** turned on.
3. A profile for each one, both with the **same certificate** and both including your device.

Sign Kwill with a tool that can use a separate profile for each part.

If you already have Kwill with your developer account linked, it does all of this for you. In the **Library**, press and hold **Kwill**, choose **Update from File** or **Renew**, then choose **Set Up** when it asks about the VPN.

### Without the VPN

One profile is enough. Remove `KwillTunnel.appex` from the `PlugIns` folder while signing, because iOS won't install an app with a part that has no profile. Everything works except the built-in VPN.

## Adding another device

Apps only install on devices that are in their profile.

1. Go to **Settings > Developer Account > Devices** and tap **Add Device**.
2. Enter a name and the device's UDID. Kwill shows you how to find it.
3. Go to **Settings > Certificates**, touch and hold a profile, and tap **Renew Profile**.
4. Sign the app again with the new profile.

Apple allows 100 iPhones and 100 iPads on an account. A device keeps its place until your membership renews, even if you turn it off.

## Apple TV

Kwill can install apps on an Apple TV that's on the same Wi-Fi. You don't need a VPN or a computer, but you do need your developer account linked in **Settings > Developer Account**.

1. On the TV, open **Settings > Remotes and Devices > Remote App and Devices**, and leave that page open.
2. In Kwill, go to the **TV** tab, tap **Pair an Apple TV** and choose yours. Then enter the code the TV shows.
3. Tap **+** and import an `.ipa` made for Apple TV. iPhone apps don't work on it, so look for **tvOS** in the file name.
4. Tap **Install** and keep Kwill open until it's done.

**Kwill is also a remote.** Tap the remote button at the top of the **TV** tab. It pairs separately, so your TV shows one more code the first time.

The first time you install something, Kwill asks to add the TV to your developer account. Apple sometimes takes up to 3 days to approve a new device.

## Backups

Go to **Settings > Backup & Restore**. A backup holds your certificates, sources, settings and signing choices in one file, locked with a password you choose. You can include your apps too.

- **Keep the password safe.** Nobody can open the backup without it, including Kwill's developer.
- **Keep the file somewhere other than your device**, such as iCloud Drive.
- **On-Device pairing isn't included**, because it only works on the device that made it.

## Your privacy

Kwill has no account, no ads and no tracking. Your certificates and keys stay on your device, unless you choose to share or back them up.

Kwill only connects to:

- **Apple**, to check certificates and, if you link an account, to make certificates and profiles.
- **The sources, links and GitHub projects you add**, and the suggested ones on the Add Source page, to find and download apps.
- **The App Store's public search**, when you use Store. It hears what you search for. To tell you about newer versions, it also gets the IDs of apps that have no source, which you can turn off in Settings.
- **GitHub**, for pictures and for notices about problems with new iOS versions.
- **api.palera.in**, only if you choose Semi Local. It sees the name, ID and version of each app you install.

Fully Local uses a web address, `kwill.backloop.dev`, that leads back to your own device. Looking up the address is the only part that leaves it.

Be careful with your `.p12`, its password and your App Store Connect key. Anyone who has them can sign apps as you.

## Fixing problems

**An app won't open and says it isn't verified, or its integrity couldn't be checked.**
Go to **Settings > Certificates**, touch and hold the certificate, and tap **Check If Revoked**. If it's fine, check that your device is in the profile.

**"Unable to Install" when installing an update.**
An older copy is probably signed by a different certificate. Delete that app first, but remember that this also deletes its data.

**Fully Local doesn't show the install question.**
Go to **Settings > Installation** and check that every step has a green tick. If you've just changed networks, try again in a moment.

**A source won't load.**
Check your internet connection, then pull down to refresh. If it's still empty, the source itself may be down.

**GitHub says to try again later.**
GitHub allows about 60 checks an hour. Wait a little while.

**Something else?**
When an install fails, tap **Share Log** in the message that comes up. In Kwill, go to **Settings > About > Submit Feedback** and include that log. Logs contain the names of your apps, so read one before you share it.

## What the words mean

| Word | Meaning |
|---|---|
| **Sideloading** | Installing an app without the App Store. |
| **`.ipa`** | The file an iPhone or iPad app comes in. |
| **Signing** | Stamping an app with your certificate. iOS won't open an app without it. |
| **Certificate (`.p12`)** | Your stamp. It proves who signed the app, and it has a password. |
| **Profile (`.mobileprovision`)** | Apple's permission slip. It says which apps, devices and features your certificate covers. |
| **Identifier** | An app's unique name, such as `com.example.app`. |
| **Wildcard** | A profile that covers many apps at once, such as `com.*`. It can't be used for some features, including VPNs. |
| **UDID** | A device's unique number. Apple uses it to list devices on your account. |
| **Source** | A list of apps on the web that Kwill can read. |
| **Tweak** | Extra code that changes how an app works. |

## Credits

Thank you to the developers and contributors whose open-source work made Kwill possible. Kwill is developed independently, so please don't contact them for support.

- [Feather](https://github.com/claration/Feather) by claration, Asami and contributors: the app Kwill is based on
- [idevice](https://github.com/jkcoxson/idevice) by jkcoxson: pairing and installing
- [pyatv](https://github.com/postlund/pyatv) by postlund: how the Apple TV remote works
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
