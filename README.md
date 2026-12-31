# Unciv 4X — core (MPL-2.0)

This repository holds the parts of **Unciv 4X** (iOS) that are derived from
[Unciv](https://github.com/yairm210/Unciv), which is licensed under the Mozilla Public License 2.0.

**Current state:** Unciv 4X 1.0.22, following Unciv 5.0.11. The repository is updated when a release of Unciv 4X moves to
a newer Unciv version or changes the derived parts.

What is here:

- `Sources/` — the Swift translation of Unciv's Kotlin game logic and screens (`logic/`, `models/`, `UI/`, `Scene/`, `App/`),
  including the mod checker, the multiplayer client and the turn checker.
- `GameData/` — Unciv's rulesets, tutorials and translations, and the fill-ins for Unciv keys a language leaves empty
  (`UncivFillIns.json`), with Unciv's license (`UNCIV_LICENSE.txt`) and credits (`UNCIV_CREDITS.md`).

Unciv 4X's original artwork, sounds, logo and mascot, its analytics, advertising, App Store and launch code, its own strings, its
test and measurement tooling, and its project configuration are **not** included. The sources here refer to some of
those parts, so this repository may not build on its own.

## License

Mozilla Public License 2.0 — see [LICENSE](LICENSE) and [NOTICE.md](NOTICE.md).
Unciv is by Yair Morgenstern and the Unciv contributors.
