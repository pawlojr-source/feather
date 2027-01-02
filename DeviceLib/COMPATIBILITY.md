# Telling every Kwill about a problem

Kwill reads `compatibility.json` from the `main` branch a few times a day. Edit it on
GitHub to explain a problem without making a new build. An empty list shows nothing.

```json
{
  "notices": [
    {
      "id": "ios-27-4-on-device",
      "title": "On-Device Isn't Working on iOS 27.4",
      "message": "Apple changed something. Use Fully Local until Kwill is updated.",
      "minimumIOS": "27.4",
      "maximumIOS": "27.4.1",
      "maximumKwill": "1.0.0",
      "method": "onDevice"
    }
  ]
}
```

- Only `id`, `title` and `message` are needed. Use a new `id` to show it again.
- `method` can be `fullyLocal`, `semiLocal`, `iDevice` or `onDevice`. Kwill then stops
  suggesting that method, and only alerts people who use it.
- Remove the notice once it's fixed.

# When Apple breaks something

Most sideloading apps break in the same few places. This is where each one is in Kwill,
with the quickest fix first.

| What people see | What usually changed | Without a new build | In the code |
| --- | --- | --- | --- |
| On-Device and iDevice fail after an iOS update | How a device is paired or connected to | `compatibility.json`, with `method` set, so Kwill suggests Fully Local | `DeviceLib` for a newer idevice, then `IDeviceKitten` |
| Kwill Lite can't sign in to Apple | What Apple expects from the "Mac" that signs in | `serialNumber` and `notice` in `Lite/signin.json` | `Lite/livecontainer.patch`, or a newer SideStore |
| "Integrity could not be verified" for every app | What iOS checks in a signature | A notice | The `Zsign` submodule |
| Apps install but don't open | New rules for entitlements or profiles | A notice | `Feather/Utilities/Handlers`, `ExtensionSigning.swift` |
| The VPN doesn't turn on | Network extensions | A notice about using another VPN | `KwillTunnel`, `LocalVPN.swift` |
| Creating certificates or profiles fails | App Store Connect's API | A notice | `DeveloperAccount` |

## Test a new iOS

Do this on the first beta, on a device that isn't needed every day.

1. Install an app with On-Device, iDevice, Fully Local and Semi Local.
2. Pair again from the start with On-Device.
3. Sign an app that has extensions, and open it.
4. Update Kwill from inside Kwill.
5. In Kwill Lite, sign out of SideStore, sign in again and refresh an app.

If one fails, add a notice with `minimumIOS` set to that version before it's out for
everyone. Kwill looks right away after an iOS update, and again when an install fails.
