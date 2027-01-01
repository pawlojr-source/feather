# Kwill Lite

Kwill for people with a free Apple Account. It's [LiveContainer](https://github.com/LiveContainer/LiveContainer) and its built-in [SideStore](https://github.com/LiveContainer/SideStore), with Kwill added as the first screen. **This is an early test version.**

- `build.sh` gets LiveContainer at a fixed commit, applies `livecontainer.patch`, and packs all three together.
- Kwill's side is in `Feather/Lite`.
- `signin.json` holds the serial number SideStore signs in with, because Apple sometimes stops taking one. Kwill Lite downloads it from `main` when it opens, so a change there reaches everyone without a new version. Nothing about you is sent.
- What Apple changed and how to get past it was worked out by [SideInstaller](https://github.com/FrizzleM/SideInstaller), [isideload](https://github.com/nab138/isideload) and [SideSign](https://github.com/LiveContainer/SideSign).
- LiveContainer and the patch are licensed under AGPL-3.0 (see `LICENSE`). Kwill itself is GPL-3.0.

Kwill Lite isn't affiliated with or endorsed by LiveContainer or SideStore.
