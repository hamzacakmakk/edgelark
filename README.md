<p align="center">
  <img src="docs/media/icon.png" width="96" alt="Edgelark icon">
</p>
<h1 align="center">Edgelark</h1>
<p align="center">
  The edge of your screen, turned into a workspace. A native menu bar app for macOS.<br>
  <a href="https://github.com/hamzacakmakk/edgelark/releases/latest">Download</a> · <a href="https://hamzacakmakk.github.io/edgelark-site/">Website</a> · <a href="README.tr.md">Türkçe</a>
</p>

![Edgelark demo: the pointer reaches each screen edge and a panel opens there](docs/media/demo.gif)

<p align="center"><sub>Interactive version of this demo on the <a href="https://hamzacakmakk.github.io/edgelark-site/">website</a>.</sub></p>

Push the pointer to an edge and a panel opens. Move away and it closes. Edgelark
reads the front window's title and its git repository, so notes, clipboard and shelf
switch to the project you're working on.

## Modules

| Module | Default edge | What it does |
|---|---|---|
| **Agents** | Top, notch | Claude Code, Codex, Copilot and Cursor quota, running sessions, and the ones waiting for you. Can approve Claude Code permission prompts from the notch. |
| **Notes** | Left | Plain Markdown notes per project, stored in a folder you choose. |
| **Shelf** | Right | Drop files, links, text or images. New screenshots land here with their text read by OCR. |
| **Calendar** | Top right | Next meeting, countdown, one-click join for Zoom, Meet, Teams, Webex and FaceTime. |
| **Session** | Top left | Focus timer that logs your commits and finished agents. |
| **Now Playing** | Bottom left | Spotify and Music controls. |
| **Clipboard** | Bottom right | Searchable copy history per project. |

`⌥ Space` opens the command palette, and every module has its own shortcut. You can
move modules to other edges, turn them off and change the shortcuts in Settings.

## Install

[**Download the latest DMG**](https://github.com/hamzacakmakk/edgelark/releases/latest), open it and drag Edgelark to
Applications. It needs macOS 15 or later, on Apple Silicon or Intel. The app is notarized by
Apple and updates itself after asking you.

On first launch Edgelark asks for Accessibility access; panels can't open without it.

## Build it

You need Xcode 26 or later and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```sh
brew install xcodegen
git clone https://github.com/hamzacakmakk/edgelark.git
cd edgelark
make run     # builds, copies to ~/Applications/Edgelark Dev.app and launches it
```

`make test` runs the tests. `project.yml` is the source of truth; the `.xcodeproj` is
generated and not checked in.

**Keep the Accessibility permission between builds.** The default build is ad-hoc signed
and needs no certificate, but macOS ties the permission to the signature, so it can drop
after a rebuild. If you have an Apple Development certificate:

```sh
cp Config/Signing.local.xcconfig.example Config/Signing.local.xcconfig
# then put your Team ID in that file
```

## Permissions and privacy

| Permission | Why |
|---|---|
| Accessibility | To follow the pointer to the edges and read the front window's title. Keystrokes aren't recorded. |
| Calendar | To show your next meeting. |
| Automation | To talk to Spotify and Music. |
| Keychain | To read the token Claude Code already stored, for the quota display. |

There is no analytics and no Edgelark server. Notes, clipboard history and the shelf stay
on your Mac, and copies marked confidential by password managers aren't saved.

The app makes these network requests:

- **Quota:** `api.anthropic.com` and `chatgpt.com`, using the tokens Claude Code and Codex
  already keep on your Mac, and GitHub through the `gh` CLI for Copilot.
- **Artwork:** the cover image URL reported by Spotify.
- **Updates:** [Sparkle](https://sparkle-project.org) checks an appcast in signed release builds. Builds you make
  yourself never check.

The code also contains an unused license check against Polar. It's switched off, and every
module is free.

The Anthropic and OpenAI quota endpoints are the ones their own CLIs use. They aren't
documented and can change without notice.

## Language

The interface is in English, and in Turkish when macOS is set to Turkish. Translations live
in [`Localizable.xcstrings`](Sources/Resources/Localizable.xcstrings). Code comments and
the design documents are in Turkish.

## Contributing

Issues and pull requests are welcome, in English or Turkish. Run `make test` before opening
one. The test scheme runs in Turkish on purpose: the assertions check the translated strings.

- [Design system](docs/design/design-system-api.md)
- [Roadmap and decisions](PLAN.md)
- [Release process](docs/RELEASE.md)

## Thanks

[Codenotch](https://github.com/vinzdg/codenotch) was a reference for reading agent quotas.
Updates use Sparkle.

## License

[MIT](LICENSE)
