# Entries for every Mac, the MacBook Air too. The development Macs add
# apps/devhost.Brewfile, and a role adds its own entries in
# apps/<role>.Brewfile, for example apps/mainhost.Brewfile. Setup installs all
# of these files. See dotfiles_profile_app_lists in bin/lib/dotfiles-profile.sh.
# Homebrew owns GUI apps, App Store apps, system packages, and CLIs that are not
# already managed by mise or standalone installer exceptions. Runtimes and
# overlapping developer tools stay in mise instead.

# Every third-party tap here has been reviewed as part of this machine setup.
# Persist that approval so later Homebrew commands use the same trust policy.
tap "xykong/tap", trusted: true

# Bash 5 comes first on PATH. The bin/ scripts stay Bash 3.2 compatible,
# because a new Mac runs setup with /bin/bash before Homebrew exists.
brew "bash"
brew "btop"
brew "curl"
# Other apps look for ffmpeg and yt-dlp in /opt/homebrew/bin, so these two
# stay in Homebrew.
brew "ffmpeg"
brew "git"
brew "glyph"
# mise compiles Ruby when it finds no precompiled build, and psych then needs libyaml.
brew "libyaml"
brew "mole"
brew "openssl@3"
brew "smartmontools"
brew "telnet"
brew "webp"
brew "yt-dlp"
brew "zlib"

# Mac App Store
mas "The Unarchiver", id: 425424353

cask "font-hack-nerd-font"
cask "ghostty"
cask "google-chrome"
cask "grok-build-app"
cask "raycast"
# The Rex client and its rex CLI. mise.macos.toml holds its preferences.
cask "rex-app"
cask "tailscale-app"
cask "xykong/tap/flux-markdown"

vscode "anysphere.remote-containers"
vscode "anysphere.remote-ssh"
vscode "typescriptteam.native-preview"
