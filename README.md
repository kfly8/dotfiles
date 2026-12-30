# dotfiles

For macOS.

## Getting Started

1. Install the developer tools of Apple

   ```sh
   xcode-select --install
   ```

2. Install [Homebrew](https://brew.sh/)
3. Install Perl 5.44 with mise. `setup.sh` installs the modules of the [agent tools](agents/README.md) for it

   ```sh
   brew install mise
   mise use -g perl@5.44
   eval "$(mise activate zsh)"
   ```

4. Setup, in the folder of this repository

   ```sh
   ./setup.sh
   ```

   It installs what is in the `Brewfile` and links the files of this repository into the home folder (`create-links.sh`). **A file which is already there, like `~/.zshrc`, is deleted**, so keep a copy of what you need.

5. Start `nvim` once, which installs its plugins

## Herdr app

`config/herdr-app/mods` adds panels to the [Herdr](https://herdr.dev/) app, about the Claude Code thread of the shown tab:

| Panel | Shows |
| --- | --- |
| Explorer | the files it has edited, with a preview and what is not committed yet |
| Pull requests | its pull requests, with their diffs |
| Artifacts | the artifacts it has published, and what they ask to confirm |
| サマリー | what each running thread is up to, and the pages on local servers it wants to be looked at, at the bottom of the sidebar |
| 自分の発言 | what you have said in the thread, the last message first, below the summary |

After the steps above:

1. Install the app and start it once, which also puts the command `herdr-app` into `~/.local/bin`

   ```sh
   brew install --cask herdr-app
   ```

2. Sign in to GitHub, for the pull requests

   ```sh
   gh auth login
   ```

3. Add the panels, while the app is running

   ```sh
   config/herdr-app/add-artifacts-panel.py
   ```

   This switches to a copy of the main layout. `herdr-app do layout.switch --name main` goes back.

The panels also work when some of this is missing:

| Needs | For | Without it |
| --- | --- | --- |
| Developer tools of Apple | opening an artifact, or the preview of a page on a local server, in a window in front of the app: they build it (`lib/viewer.swift`) | a picture of the artifact, drawn by Google Chrome, and the browser for the page |
| `gh`, signed in | the titles, states and diffs of pull requests | only their numbers |
| Neovim with its plugins | the file icons, and the colors of previews | those of the app |

After changing a mod, check it, load it again and run the tests:

```sh
agents/bin/herdr-mod edited
prove config/herdr-app/t
```
