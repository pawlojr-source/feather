# Telling every Quill about a problem

Quill reads `compatibility.json` from the `quill` branch a few times a day. Edit it on
GitHub to explain a problem without making a new build. An empty list shows nothing.

```json
{
  "notices": [
    {
      "id": "ios-27-4-on-device",
      "title": "On-Device Isn't Working on iOS 27.4",
      "message": "Apple changed something. Use Fully Local until Quill is updated.",
      "minimumIOS": "27.4",
      "maximumIOS": "27.4.1",
      "maximumQuill": "2.9.0",
      "method": "onDevice"
    }
  ]
}
```

- Only `id`, `title` and `message` are needed. Use a new `id` to show it again.
- `method` can be `fullyLocal`, `semiLocal`, `iDevice` or `onDevice`. Quill then stops
  suggesting that method, and only alerts people who use it.
- Remove the notice once it's fixed.
