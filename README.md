<div align="center">

# 💣 Boom Brick

**Drop bombs. Blast crates. Be the last monkey standing.**

A party game for friends in the same room. Everyone joins from their own phone or laptop over the local Wi-Fi, with no accounts and no setup.

[![Download](https://img.shields.io/github/v/release/leo-gonnet/boom-brick?label=download&style=for-the-badge&color=f59e0b)](https://github.com/leo-gonnet/boom-brick/releases)
[![CI](https://img.shields.io/github/actions/workflow/status/leo-gonnet/boom-brick/ci.yml?branch=main&label=tests&style=for-the-badge)](https://github.com/leo-gonnet/boom-brick/actions/workflows/ci.yml)
![Android | Linux | Windows](https://img.shields.io/badge/Android%20%7C%20Linux%20%7C%20Windows-Godot%204-478cbf?style=for-the-badge)

![A cannon shot sweeps the pirate deck and takes out the green monkey](docs/screenshot.jpg)

| ![Zoo: the keeper rises from the wall, his landing cells glowing](docs/screenshot-zoo.jpg) | ![Christmas: gift boxes, snowmen and frozen ponds](docs/screenshot-christmas.jpg) |
|---|---|

</div>

## Why you'll love it
- **One button.** Move, drop a bomb. Anyone gets it at once.
- **Short rounds.** Then stone blocks spiral in and close the arena.
- **A new map every round.** Each brings its own twist: river currents, ice, cannons, a moody zoo keeper, a reef where you swim from vent to vent for air, a space station with teleport pads, a satellite and meteors.
- **Items with attitude.** Blowguns, hidden mines, hammers, throwable pineapples and more.
- **Bots that play fair.** Several levels. They fill empty seats and see only what you see.
- **Made for phones.** Lost Wi-Fi, a call, a killed app: you rejoin and keep your seat.
- **All home-made.** Every sprite, sound and song comes from scripts in `tools/`.

## Play
1. Grab the APK, Linux or Windows file from [Releases](https://github.com/leo-gonnet/boom-brick/releases). Everyone needs the same version.
2. One player taps **Multiplayer → Host**. The others tap **Join** and pick the game.
3. Or play **Single player** against bots.

On Windows, the game is not signed: at "Windows protected your PC", click **More info → Run anyway**. When the firewall asks, allow access on private networks, or nobody can find your game. Your Wi-Fi must be a private network too: **Settings → Network & internet → Wi-Fi → your network → Network profile type → Private**.

Keys: arrows or WASD to move, Space to drop. Gamepads and touch work too.

## Develop
Needs Godot (exact version in [`AGENTS.md`](AGENTS.md)). Android builds also need a JDK and the Android SDK.
```sh
godot --headless --path game --import    # once per fresh clone
tools/test.sh                            # all tests (what CI runs)
tools/build.sh Linux                     # or Windows, or: tools/build.sh Android debug
```
Release: push a tag like `v0.3.0`. CI builds and publishes it. Versions come from git only.

Contributors and agents: read [`AGENTS.md`](AGENTS.md) and [`docs/design.md`](docs/design.md).

<details>
<summary>Android signing key (once)</summary>

Android updates an app only with the same key. Back it up outside the repo: if it is lost, every phone must reinstall.
```sh
keytool -genkeypair -v -keystore ~/boom-brick-release.keystore -alias boom-brick \
  -keyalg RSA -keysize 4096 -validity 10000 -dname "CN=Boom Brick"
gh secret set ANDROID_KEYSTORE_BASE64 < <(base64 -w0 ~/boom-brick-release.keystore)
gh secret set ANDROID_KEYSTORE_ALIAS --body boom-brick
gh secret set ANDROID_KEYSTORE_PASSWORD
```
</details>

## License
[MIT](LICENSE). Fonts in `game/assets/fonts/` keep their own licenses (Apache 2.0, OFL).
Born in 2021 as *Squib*; that Godot 3 prototype lives at tag `v0-legacy` and is **not** MIT.
