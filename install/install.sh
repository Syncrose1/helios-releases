#!/bin/bash
# HELIOS's installer, for Linux (Hyprland). Pulls the latest release itself: nothing to download first.
# Run it and choose with the arrow keys:
#   curl -fsSL https://raw.githubusercontent.com/Syncrose1/helios-releases/main/install/install.sh | bash
# Or say what to do (also how it runs with no terminal to ask in):
#   ... | bash -s -- install        install or update
#   ... | bash -s -- uninstall      remove HELIOS, keep your settings and models
#   ... | bash -s -- purge          remove HELIOS and everything it kept
# HELIOS_NO_HYPR=1 skips reloading Hyprland (tests); HELIOS_TARBALL=<file> installs a local build;
# HELIOS_NO_SERVICE=1 skips systemd (tests in a throwaway HOME); HELIOS_NO_PACKAGES=1 only lists
# missing system packages (never runs pacman).
set -euo pipefail

REPO="Syncrose1/helios-releases"
REL="https://github.com/$REPO/releases/latest/download"
ASSET="helios-linux-x64.tar.gz"
# Ember (HELIOS's theme): the accent #FF6A2B, ink #F2EFEA, its quieter tiers
B=$'\033[1m'; R=$'\033[0m'
A=$'\033[38;2;255;106;43m'; I=$'\033[38;2;242;239;234m'; D=$'\033[38;2;150;148;144m'; Q=$'\033[38;2;95;94;92m'
G="$A"; Y="$A"
# a step: a diamond and its name; what happened sits under it, quieter (note)
say() { printf '\n  %s◆%s %s%s%s%s\n' "$A" "$R" "$B" "$I" "$*" "$R"; }
note() { printf '    %s%s%s\n' "$D" "$*" "$R"; }
tmp="$(mktemp -d)"
cleanup() { { printf '\033[?25h' >/dev/tty; } 2>/dev/null || true; rm -rf "$tmp"; }
trap cleanup EXIT
trap 'exit 130' INT

OPT="$HOME/.local/opt/helios"
BIN="$HOME/.local/bin/helios"
CONF="${XDG_CONFIG_HOME:-$HOME/.config}"
HYPR="$CONF/hypr"
UNIT="$CONF/systemd/user/helios.service"
GUARD_UNIT="$CONF/systemd/user/helios-guard.service"
MARK_BEGIN="-- >>> HELIOS (added by its installer; removed by its uninstaller)"
MARK_END="-- <<< HELIOS"
APPS_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/applications"
ICONS_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/icons/hicolor"
# HELIOS in your launcher (an entry, its icon; its own windows get the icon too), if this build ships them
install_entries() {
  [ -d "$OPT/data/applications" ] || return 0
  mkdir -p "$APPS_DIR"
  local f; for f in "$OPT"/data/applications/*.desktop; do sed "s|@BIN@|$BIN|g" "$f" > "$APPS_DIR/$(basename "$f")"; done
  if [ -d "$OPT/data/icons" ]; then
    local d; for d in "$OPT"/data/icons/*/; do mkdir -p "$ICONS_DIR/$(basename "$d")/apps" && cp "$d"sh.raahat.helios.* "$ICONS_DIR/$(basename "$d")/apps/"; done
    command -v gtk-update-icon-cache >/dev/null 2>&1 && gtk-update-icon-cache -q -t "$ICONS_DIR" >/dev/null 2>&1 || true
  fi
  command -v update-desktop-database >/dev/null 2>&1 && update-desktop-database -q "$APPS_DIR" >/dev/null 2>&1 || true
  note "HELIOS is in your app launcher, with its icon."
}
remove_entries() {
  rm -f "$APPS_DIR"/sh.raahat.helios*.desktop 2>/dev/null || true
  rm -f "$ICONS_DIR"/*/apps/sh.raahat.helios.* 2>/dev/null || true
  command -v update-desktop-database >/dev/null 2>&1 && update-desktop-database -q "$APPS_DIR" >/dev/null 2>&1 || true
}
data_dirs() { printf '%s\n' "$CONF/helios" "${XDG_DATA_HOME:-$HOME/.local/share}/helios"; }
has_tty() { { : </dev/tty; } 2>/dev/null; }
systemd_ok() { [ -z "${HELIOS_NO_SERVICE:-}" ] && command -v systemctl >/dev/null 2>&1 && systemctl --user show-environment >/dev/null 2>&1; }

installed_version() { [ -x "$OPT/helios" ] && { cat "$OPT/VERSION" 2>/dev/null || echo "?"; }; return 0; }
latest_version() { curl -fsSL --max-time 5 "https://api.github.com/repos/$REPO/releases/latest" 2>/dev/null | sed -n 's/.*"tag_name": *"v\{0,1\}\([^"]*\)".*/\1/p' | head -n 1; }

# Hyprland loads ~/.config/hypr/user/helios.lua. Syn's Noctalia's shared.lua already looks for it;
# anywhere else, a marked block at the end of hyprland.lua does (and only that block is ever touched).
hook_hypr() {
  local main="$HYPR/hyprland.lua" shared="$HYPR/user/shared.lua"
  if [ -f "$shared" ] && [ "$(grep -cF -- 'user/helios.lua' "$shared" || true)" != 0 ]; then return 0; fi
  if [ ! -f "$main" ]; then
    note "No ~/.config/hypr/hyprland.lua (HELIOS needs Hyprland's Lua config, 0.55+): load $HYPR/user/helios.lua yourself."
    return 0
  fi
  [ "$(grep -cF -- "$MARK_BEGIN" "$main" || true)" != 0 ] && return 0
  printf '\n%s\ndo local f = os.getenv("HOME") .. "/.config/hypr/user/helios.lua"; local h = io.open(f, "r"); if h then h:close(); dofile(f) end end\n%s\n' \
    "$MARK_BEGIN" "$MARK_END" >> "$main"
  note "Added a HELIOS block to the end of hyprland.lua."
}
unhook_hypr() {
  local main="$HYPR/hyprland.lua"
  [ -f "$main" ] && [ "$(grep -cF -- "$MARK_BEGIN" "$main" || true)" != 0 ] || return 0
  sed -i "\|^$MARK_BEGIN\$|,\|^$MARK_END\$|d" "$main"
  note "Removed the HELIOS block from hyprland.lua."
}
reload_hypr() {
  [ -z "${HELIOS_NO_HYPR:-}" ] && [ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ] && command -v hyprctl >/dev/null 2>&1 || return 0
  hyprctl reload >/dev/null 2>&1 && note "Reloaded Hyprland." || true
}

# What HELIOS runs, by the command it calls: command, package (Arch / CachyOS), what it's for.
PACKAGES="
grim grim screenshots (Ask, Point)
tesseract tesseract reading text on screen (Point)
- tesseract-data-eng English for tesseract
magick imagemagick preparing screenshots for Point
wtype wtype typing dictation into windows
wl-copy wl-clipboard copying
cliphist cliphist clipboard history
bsdtar libarchive unpacking the speech models
xdg-open xdg-utils opening files and links
chromium chromium HELIOS's browser
pw-cat pipewire playing sound (the voice)
uv uv the voice engine's Python
mpv mpv Video's player (POLARIS's Video, from the catalogue)
yt-dlp yt-dlp Video playing web addresses (YouTube and the rest)
"

# Anything missing is listed with what it's for; with your go-ahead (and your sudo password), the
# system is updated first and the packages installed in the same step: pacman -Syu --needed.
# (Never a bare -S on an old package database: on Arch that's a partial upgrade.)
ensure_packages() {
  command -v pacman >/dev/null 2>&1 || return 0
  local missing=() why=() manual=() cmd pkg about
  while read -r cmd pkg about; do
    [ -n "${cmd:-}" ] || continue
    if [ "$cmd" = - ]; then pacman -Qq "$pkg" >/dev/null 2>&1 && continue
    else command -v "$cmd" >/dev/null 2>&1 && continue; fi
    if pacman -Si "$pkg" >/dev/null 2>&1; then missing+=("$pkg"); why+=("$about")
    else manual+=("$pkg ($about)"); fi
  done <<< "$PACKAGES"
  if [ ${#missing[@]} = 0 ] && [ ${#manual[@]} = 0 ]; then
    note "Everything HELIOS needs is installed."; return 0
  fi
  local i
  for i in "${!missing[@]}"; do printf '  %-20s %s%s%s\n' "${missing[$i]}" "$D" "${why[$i]}" "$R"; done
  for i in "${manual[@]}"; do printf '  %s%s: not in your repositories, install it yourself (AUR)%s\n' "$Y" "$i" "$R"; done
  [ ${#missing[@]} = 0 ] && return 0
  local run="sudo pacman -Syu --needed ${missing[*]}"
  if [ -n "${HELIOS_NO_PACKAGES:-}" ] || ! has_tty; then
    note "To install them (updating the system first):  $run"; return 0
  fi
  note "${D}Installing needs your password (sudo), and updates the whole system first, so nothing is"
  note "left half-updated. HELIOS works without these, but the parts listed won't.${R}"
  menu "Update the system and install them now?" "Update and install" "Skip"
  [ "$CHOICE" = 0 ] || { note "Skipped: later, run  $run"; return 0; }
  if sudo pacman -Syu --needed "${missing[@]}" </dev/tty; then
    note "Installed."
  else
    note "${Y}That didn't finish.${R} HELIOS installs anyway; run  $run  when you can."
  fi
}

# Speech models for dictation (Parakeet + MedASR, about 600 MB), fetched by HELIOS itself.
ensure_speech() {

  if [ -d "${XDG_DATA_HOME:-$HOME/.local/share}/helios/models/sherpa-onnx-nemo-parakeet-tdt-0.6b-v2-int8" ]; then
    note "The speech models are here."; return 0
  fi
  if ! has_tty; then
    note "Dictation needs its speech models (about 600 MB): run  helios dictate download"; return 0
  fi
  menu "Download the speech models for dictation now (about 600 MB)?" "Download" "Later"
  [ "$CHOICE" = 0 ] || { note "Later: run  helios dictate download"; return 0; }
  "$BIN" dictate download </dev/tty || note "It didn't finish: run  helios dictate download  to resume."
}

# The voice that reads aloud (LuxTTS on the CPU, about 2 GB), set up by HELIOS's own script.
ensure_voice() {
  local setup="$OPT/data/voice/setup.sh"
  [ -x "$setup" ] || return 0
  if "$setup" --check; then
    "$setup" >/dev/null 2>&1 || true   # (copies in any new voices)
    note "The voice engine is here."; return 0
  fi
  if ! has_tty; then
    note "Reading aloud needs its voice engine (about 2 GB): run  $setup"; return 0
  fi
  menu "Set up the voice for reading aloud now (about 2 GB)?" "Set up" "Later"
  [ "$CHOICE" = 0 ] || { note "Later: run  $setup"; return 0; }
  "$setup" </dev/tty || note "It didn't finish: run  $setup  to resume."
}

# The agent stack (HELIOS Chat, HELIOS Code, Agent Teams, Ask): goose (the agent loop, a pinned, checked
# release in ~/.local/opt/goose/<version>) and, if Claude Code is signed in here, the adapter that lets goose
# drive it (npm, in HELIOS's own folder). Nothing system-wide.
GOOSE_VERSION=1.61.1
GOOSE_SHA256=f578c76447adf07f561201f1984318accc8f907f53e8bc07c350fe31b9c4264b
CLAUDE_ACP_VERSION=0.113.0
ensure_agents() {
  local gdir="$HOME/.local/opt/goose/$GOOSE_VERSION" ndir="$HOME/.local/share/helios-agent-goose/npm"   # where the adapter looks
  if [ -x "$gdir/goose" ] || command -v goose >/dev/null 2>&1; then
    note "goose is here (HELIOS Chat, Code and Agent Teams run on it)."
  else
    local ok=1
    if has_tty; then menu "Get goose, the agent loop HELIOS Chat, Code and Agent Teams run on (about 70 MB)?" "Get it" "Later"; ok=$CHOICE; else ok=0; fi
    if [ "$ok" = 0 ]; then
      curl -fsSL -o "$tmp/goose.tar.gz" "https://github.com/aaif-goose/goose/releases/download/v$GOOSE_VERSION/goose-x86_64-unknown-linux-gnu.tar.gz" \
        && [ "$(sha256sum "$tmp/goose.tar.gz" | cut -d' ' -f1)" = "$GOOSE_SHA256" ] \
        && mkdir -p "$tmp/goose" && tar -xzf "$tmp/goose.tar.gz" -C "$tmp/goose" && [ -x "$tmp/goose/goose" ] \
        && mkdir -p "$gdir" && mv "$tmp/goose/goose" "$gdir/goose" \
        && note "goose $GOOSE_VERSION: $gdir" \
        || note "${Y}goose didn't download (or didn't match its checksum): run the installer again later.${R}"
    else note "Later: run the installer again to get goose."; fi
  fi
  # Claude through goose: only where Claude Code is signed in (its own login; HELIOS never holds it)
  if command -v claude >/dev/null 2>&1; then
    if [ -x "$ndir/node_modules/.bin/claude-agent-acp" ]; then note "Claude for HELIOS Chat and Code is here."
    elif command -v npm >/dev/null 2>&1; then
      mkdir -p "$ndir" && (cd "$ndir" && npm install --no-audit --no-fund --silent "@agentclientprotocol/claude-agent-acp@$CLAUDE_ACP_VERSION" >/dev/null 2>&1) \
        && note "Claude for HELIOS Chat and Code (through your Claude Code login)." \
        || note "${Y}Claude for HELIOS Chat and Code didn't install (npm): the local model still works.${R}"
    else note "Claude for HELIOS Chat and Code needs npm (nodejs and npm): the local model works without it."; fi
  fi
}

# Priority: HELIOS (its hub and helios-ui, which draws the radial and the launcher) should come
# before your other work when the machine is busy. Process-priority managers match by name and
# can file an unknown process under a background class, where the radial ends up starved; this
# gives HELIOS's processes their own rule.
PRIORITY_RULE='# HELIOS: its hub and its overlays answer first. Written by its installer.
{ "name": "helios", "nice": -6, "ioclass": "best-effort", "ionice": 2 }
{ "name": "helios-ui", "nice": -6, "ioclass": "best-effort", "ionice": 2 }
{ "name": "helios-radial", "nice": -6, "ioclass": "best-effort", "ionice": 2 }
{ "name": "helios-guard", "nice": -6, "ioclass": "best-effort", "ionice": 2 }'
PRIORITY_FILE=/etc/ananicy.d/helios.rules
ananicy_unit() { local u; for u in ananicy-cpp ananicy; do systemctl list-unit-files "$u.service" >/dev/null 2>&1 && systemctl is-enabled "$u.service" >/dev/null 2>&1 && { echo "$u"; return 0; }; done; return 1; }
ensure_priority() {
  local unit
  if unit="$(ananicy_unit)" && [ -d /etc/ananicy.d ]; then
    if [ -f "$PRIORITY_FILE" ] && [ "$(cat "$PRIORITY_FILE")" = "$PRIORITY_RULE" ]; then
      note "HELIOS's priority rule is in place ($unit)."; return 0
    fi
    note "$unit manages process priority here, and by default it would run HELIOS's overlay"
    note "in the background. A rule for HELIOS (its hub and overlays only) fixes that."
    if [ -n "${HELIOS_NO_PACKAGES:-}" ] || ! has_tty; then
      note "To add it, run this installer again in a terminal (it asks for your password)."; return 0
    fi
    menu "Add HELIOS's priority rule (needs your password)?" "Add it" "Skip"
    [ "$CHOICE" = 0 ] || { note "Skipped: the radial may lag when the machine is busy."; return 0; }
    # The password first, from the terminal (sudo -v); then the rule goes in through the pipe.
    # (Giving `sudo tee` the terminal as its input made tee read the keyboard instead of the rule.)
    if sudo -v </dev/tty && printf '%s\n' "$PRIORITY_RULE" | sudo tee "$PRIORITY_FILE" >/dev/null && sudo systemctl restart "$unit" </dev/tty; then
      note "Added."
    else
      note "${Y}That didn't finish.${R} HELIOS works anyway; it may lag when the machine is busy."
    fi
    return 0
  fi
  if systemctl is-active com.system76.Scheduler.service >/dev/null 2>&1; then
    note "${Y}system76-scheduler manages process priority here.${R} HELIOS doesn't change its config itself:"
    note "to keep the radial responsive, give the processes  helios  and  helios-ui  a high priority there."
    return 0
  fi
  note "No priority manager to configure: HELIOS's service asks for its share itself."
}

# Fabric (HELIOS across your devices) talks only over the tailnet: QUIC on 47485/udp and the
# "who are you?" answer on 47486/tcp, on the tailscale interface alone (never the LAN). A firewall
# that drops them there gets two rules, with your go-ahead and your password.
FABRIC_RULES=("47485 proto udp" "47486 proto tcp")
ufw_lets_fabric_in() {
  local rules=/etc/ufw/user.rules
  [ -r "$rules" ] || return 1
  # the whole tailnet already allowed, or Fabric's two ports on it
  grep -qE -- '-A ufw-user-input -i tailscale0 -j ACCEPT' "$rules" && return 0
  grep -cF -- '--dport 47485 -j ACCEPT' "$rules" >/dev/null && grep -cF -- '--dport 47486 -j ACCEPT' "$rules" >/dev/null
}
ensure_firewall() {
  if systemctl is-active ufw >/dev/null 2>&1; then
    if ufw_lets_fabric_in; then note "The firewall lets Fabric in on your tailnet."; return 0; fi
    note "ufw is on and would stop your other devices reaching this one over the tailnet."
    note "Two rules fix that: Fabric's ports, on the tailscale interface only (not your LAN)."
    if [ -n "${HELIOS_NO_PACKAGES:-}" ] || ! has_tty; then
      note "To add them, run this installer again in a terminal, or:"
      local r; for r in "${FABRIC_RULES[@]}"; do note "  sudo ufw allow in on tailscale0 to any port $r comment HELIOS-Fabric"; done
      return 0
    fi
    menu "Let Fabric in on your tailnet (needs your password)?" "Add the rules" "Skip"
    [ "$CHOICE" = 0 ] || { note "Skipped: your devices won't reach this one (it can still reach them)."; return 0; }
    local ok=1 r
    sudo -v </dev/tty || ok=0
    if [ "$ok" = 1 ]; then for r in "${FABRIC_RULES[@]}"; do sudo ufw allow in on tailscale0 to any port $r comment HELIOS-Fabric </dev/tty >/dev/null || ok=0; done; fi
    if [ "$ok" = 1 ]; then note "Added."; else note "${Y}That didn't finish.${R} Fabric will only reach out from here."; fi
    return 0
  fi
  if systemctl is-active firewalld >/dev/null 2>&1; then
    note "${Y}firewalld is on.${R} For your devices to reach this one, allow 47485/udp and 47486/tcp"
    note "on the tailscale0 interface's zone (HELIOS doesn't change firewalld itself)."
    return 0
  fi
  note "No firewall in the way of Fabric."
}

# Cameras from other devices (Superposition): shown here through v4l2loopback, one device labelled
# "HELIOS camera" (crates/helios-platform/src/camera.rs looks for that label)
camera_ready() { grep -lqF "HELIOS camera" /sys/class/video4linux/*/name 2>/dev/null; }
ensure_camera() {
  if camera_ready; then note "Cameras from your other devices can be shown here."; return 0; fi
  if ! modinfo v4l2loopback >/dev/null 2>&1; then
    note "To use your other devices' cameras here, install v4l2loopback (on Arch: v4l2loopback-dkms),"
    note "then run this installer again. Lending this device's own camera works without it."
    return 0
  fi
  if lsmod | grep -q '^v4l2loopback'; then
    note "v4l2loopback is already loaded for something else; after the next restart HELIOS's camera"
    note "settings apply (if you allow them below)."
  fi
  if [ -n "${HELIOS_NO_PACKAGES:-}" ] || ! has_tty; then
    note "To show your other devices' cameras here, run this installer again in a terminal."
    return 0
  fi
  menu "Let this device show your other devices' cameras to its apps (needs your password)?" "Set it up" "Skip"
  [ "$CHOICE" = 0 ] || { note "Skipped: other devices' cameras won't show here (this one's can still be lent)."; return 0; }
  local ok=1
  sudo -v </dev/tty || ok=0
  if [ "$ok" = 1 ]; then
    printf 'options v4l2loopback devices=1 video_nr=42 card_label="HELIOS camera" exclusive_caps=1\n' | sudo tee /etc/modprobe.d/helios-camera.conf >/dev/null || ok=0
    printf 'v4l2loopback\n' | sudo tee /etc/modules-load.d/helios-camera.conf >/dev/null || ok=0
    lsmod | grep -q '^v4l2loopback' || sudo modprobe v4l2loopback </dev/tty >/dev/null 2>&1 || ok=0
  fi
  if [ "$ok" = 1 ] && camera_ready; then note "Done: borrowed cameras appear in every app's camera list as \"HELIOS camera\".";
  elif [ "$ok" = 1 ]; then note "Set up: it takes effect after a restart.";
  else note "${Y}That didn't finish.${R} Other devices' cameras won't show here yet."; fi
}
remove_camera() {
  [ -f /etc/modprobe.d/helios-camera.conf ] || [ -f /etc/modules-load.d/helios-camera.conf ] || return 0
  if has_tty; then
    menu "Remove HELIOS's camera settings (needs your password)?" "Remove them" "Leave them"
    if [ "$CHOICE" = 0 ]; then sudo rm -f /etc/modprobe.d/helios-camera.conf /etc/modules-load.d/helios-camera.conf </dev/tty; note "Removed (v4l2loopback stays until the next restart)."; return 0; fi
  fi
  note "HELIOS's camera settings stay: /etc/modprobe.d/helios-camera.conf, /etc/modules-load.d/helios-camera.conf"
}

remove_firewall() {
  systemctl is-active ufw >/dev/null 2>&1 || return 0
  grep -qF 'HELIOS-Fabric' /etc/ufw/user.rules 2>/dev/null || return 0
  if has_tty; then
    menu "Remove Fabric's firewall rules (needs your password)?" "Remove them" "Leave them"
    if [ "$CHOICE" = 0 ]; then
      local r; for r in "${FABRIC_RULES[@]}"; do sudo ufw delete allow in on tailscale0 to any port $r </dev/tty >/dev/null 2>&1 || true; done
      note "Removed Fabric's firewall rules."; return 0
    fi
  fi
  note "Fabric's firewall rules stay: sudo ufw delete allow in on tailscale0 to any port 47485 proto udp (and 47486 proto tcp)"
}

remove_priority() {
  [ -f "$PRIORITY_FILE" ] || return 0
  local unit; unit="$(ananicy_unit || echo ananicy-cpp)"
  if has_tty; then
    menu "Remove HELIOS's priority rule from $PRIORITY_FILE (needs your password)?" "Remove it" "Leave it"
    if [ "$CHOICE" = 0 ] && sudo rm -f "$PRIORITY_FILE" </dev/tty; then
      sudo systemctl restart "$unit" </dev/tty 2>/dev/null || true
      note "Removed its priority rule."; return 0
    fi
  fi
  note "Its priority rule stays: remove it with  sudo rm $PRIORITY_FILE && sudo systemctl restart $unit"
}

do_uninstall() {   # $1 = purge to remove settings and models too
  local found=""
  if systemd_ok; then systemctl --user disable --now helios.service helios-guard.service >/dev/null 2>&1 || true; fi
  [ -f "$UNIT" ] && rm -f "$UNIT"
  [ -f "$GUARD_UNIT" ] && rm -f "$GUARD_UNIT"
  systemd_ok && systemctl --user daemon-reload || true
  [ -e "$OPT" ] && { rm -rf "$OPT"; say "Removed $OPT"; found=1; }
  # (older versions put themes in Kando's folders: tidy those away)
  rm -rf "$CONF/kando/menu-themes/helios" "$CONF/kando/sound-themes/helios" 2>/dev/null || true
  [ -L "$BIN" ] && rm -f "$BIN"
  remove_entries
  [ -f "$HYPR/user/helios.lua" ] && { rm -f "$HYPR/user/helios.lua"; note "Removed its Hyprland bindings."; }
  remove_priority
  remove_firewall
  remove_camera
  unhook_hypr
  reload_hypr
  [ -n "$found" ] || say "HELIOS wasn't installed here, so there was nothing to remove."
  if [ "${1:-}" = purge ]; then
    while IFS= read -r p; do [ -e "$p" ] && { rm -rf "$p"; say "Removed $p"; }; done < <(data_dirs)
    say "HELIOS and everything it kept are gone."
  else
    echo "Your settings and models are kept, ready if you install again."
  fi
}

do_install() {
  [ "$(uname -s)" = Linux ] || { echo "HELIOS is for Linux (Hyprland)." >&2; exit 1; }
  [ "$(uname -m)" = x86_64 ] || { echo "HELIOS is built for x86_64 only, for now." >&2; exit 1; }
  say "System packages"
  ensure_packages

  say "Priority"
  ensure_priority
  ensure_firewall
  ensure_camera

  if [ -n "${HELIOS_TARBALL:-}" ]; then
    say "Getting HELIOS"
    cp "$HELIOS_TARBALL" "$tmp/$ASSET"
    note "A local build: $HELIOS_TARBALL"
  else
    say "Getting HELIOS"
    curl -fsSL -o "$tmp/$ASSET" "$REL/$ASSET"
    note "Downloaded ($(( $(stat -c %s "$tmp/$ASSET") / 1048576 )) MB)."
  fi
  mkdir -p "$tmp/x" && tar -xzf "$tmp/$ASSET" -C "$tmp/x"
  [ -x "$tmp/x/helios/helios" ] || { echo "The download didn't contain HELIOS." >&2; exit 1; }

  say "Installing"
  note "Into $OPT"
  mkdir -p "$(dirname "$OPT")" && rm -rf "$OPT.new" && mv "$tmp/x/helios" "$OPT.new"
  rm -rf "$OPT" && mv "$OPT.new" "$OPT"      # the running hub keeps its old file until it restarts
  mkdir -p "$(dirname "$BIN")" && ln -sfn "$OPT/helios" "$BIN"

  # settings: written once, never overwritten
  mkdir -p "$CONF/helios"
  if [ -f "$CONF/helios/config.toml" ]; then note "Your settings are kept: $CONF/helios/config.toml"
  else cp "$OPT/data/config.toml" "$CONF/helios/config.toml"; note "Settings: $CONF/helios/config.toml"; fi

  say "Your app launcher"
  install_entries

  say "Hooking into Hyprland"
  mkdir -p "$HYPR/user" && cp "$OPT/data/hypr/helios.lua" "$HYPR/user/helios.lua"
  hook_hypr
  reload_hypr

  say "Dictation"
  ensure_speech

  say "Voice"
  ensure_voice

  say "Agents"
  ensure_agents

  if systemd_ok; then
    say "Starting the hub"
    mkdir -p "$(dirname "$UNIT")" && cp "$OPT/data/systemd/helios.service" "$UNIT"
    # the guard (the machine's health), in its own unit, if this build has one
    if [ -f "$OPT/data/systemd/helios-guard.service" ] && [ -x "$OPT/helios-guard" ]; then
      cp "$OPT/data/systemd/helios-guard.service" "$GUARD_UNIT"
      systemctl --user daemon-reload
      systemctl --user enable helios-guard.service >/dev/null 2>&1 || true
      systemctl --user restart helios-guard.service || true
      note "The guard keeps watch on the machine's health."
    fi
    systemctl --user daemon-reload
    systemctl --user enable helios.service >/dev/null 2>&1 || true
    # the Shell runs in its own unit the hub starts: stop it, so the new hub starts the new Shell
    systemctl --user stop helios-shell >/dev/null 2>&1 || true
    systemctl --user restart helios.service
    # wait for the new hub to answer (asking at once could reach the old one, on its way out)
    local want i; want="$(cat "$OPT/VERSION" 2>/dev/null || true)"
    for i in $(seq 1 40); do [ "$("$BIN" status 2>/dev/null | grep -cF -- "$want")" -gt 0 ] && break; sleep 0.25; done
    "$BIN" status 2>/dev/null | while IFS= read -r l; do note "$l"; done || true
  fi

  # the end: what you've got, and the one key
  local rule; rule="$(printf '━%.0s' $(seq 1 46))"
  printf '\n  %s%s%s\n' "$A" "$rule" "$R"
  printf '  %sHELIOS %s is ready%s  %s%s%s\n' "$B$I" "$(cat "$OPT/VERSION" 2>/dev/null)" "$R" "$Q" "$BIN" "$R"
  printf '  %sSuper+H%s  %sthe radial, at your pointer: move through an item to choose it%s\n' "$A$B" "$R" "$D" "$R"
  printf '  %s       %s  %stype, or Enter, for the launcher · Esc dismisses%s\n' "$A" "$R" "$D" "$R"
  printf '  %sAgain  %s  %srun the same line to update or uninstall%s\n' "$I" "$R" "$D" "$R"
  if ! command -v claude >/dev/null 2>&1 && ! command -v codex >/dev/null 2>&1 && ! [ -x "$HOME/.grok/bin/grok" ]; then
    printf '  %sAI     %s  %ssign in to Claude Code, Codex or Grok Build, or run a local model on 8081%s\n' "$I" "$R" "$D" "$R"
  fi
  echo
}

# ── the menu: up/down (or j/k, or a number) to move, Enter to choose, Esc or q to leave ──
CHOICE=0
menu() {   # menu <question> <option>...: sets CHOICE to the chosen index (the last option on Esc)
  local q="$1"; shift; local opts=("$@") n=$# i key rest w=0 o
  for o in "${opts[@]}"; do [ ${#o} -gt $w ] && w=${#o}; done
  CHOICE=0
  printf '\033[?25l' >/dev/tty
  draw() {
    printf '  %s%s%s\n' "$B" "$q" "$R" >/dev/tty
    for i in "${!opts[@]}"; do
      if [ "$i" = "$CHOICE" ]; then printf '    %s%-*s  [•]  ←%s\n' "$G$B" "$w" "${opts[$i]}" "$R" >/dev/tty
      else printf '    %-*s  %s[ ]%s\n' "$w" "${opts[$i]}" "$D" "$R" >/dev/tty; fi
    done
    printf '%s    ↑ ↓ to move · Enter to choose · Esc to leave%s\n' "$D" "$R" >/dev/tty
  }
  draw
  while :; do
    IFS= read -rsn1 key </dev/tty || key=q
    case "$key" in
      $'\x1b') rest=""; IFS= read -rsn2 -t 0.05 rest </dev/tty || true
               case "$rest" in '[A') CHOICE=$(( (CHOICE + n - 1) % n ));; '[B') CHOICE=$(( (CHOICE + 1) % n ));; '') CHOICE=$((n - 1)); break;; esac ;;
      k) CHOICE=$(( (CHOICE + n - 1) % n ));;
      j) CHOICE=$(( (CHOICE + 1) % n ));;
      [1-9]) [ "$key" -le "$n" ] && CHOICE=$((key - 1));;
      q) CHOICE=$((n - 1)); break;;
      '') break;;
    esac
    printf '\033[%dA\033[J' $((n + 2)) >/dev/tty
    draw
  done
  printf '\033[?25h' >/dev/tty
  echo >/dev/tty
}

# the name, big: H in the accent, ELIOS grey, the letters' edges (the box-drawing lines) near black
# (plain on a terminal too narrow for it). Coloured by byte runs, so the locale doesn't matter.
ART_H='██╗  ██╗
██║  ██║
███████║
██╔══██║
██║  ██║
╚═╝  ╚═╝'
ART_E='███████╗██╗     ██╗ ██████╗ ███████╗
██╔════╝██║     ██║██╔═══██╗██╔════╝
█████╗  ██║     ██║██║   ██║███████╗
██╔══╝  ██║     ██║██║   ██║╚════██║
███████╗███████╗██║╚██████╔╝███████║
╚══════╝╚══════╝╚═╝ ╚═════╝ ╚══════╝'
paint() {   # paint <body colour> <edge colour>: the blocks in one, everything else in the other
  sed "s/^/$2/; s/\(█\)\{1,\}/$1&$2/g; s/\$/$R/"
}
banner() {
  local cols h e edge_h edge_e grey
  cols="$( { tput cols </dev/tty; } 2>/dev/null || echo 80)"
  edge_h=$'\033[38;2;110;42;14m'; grey=$'\033[38;2;160;158;154m'; edge_e=$'\033[38;2;38;38;42m'
  echo >/dev/tty
  if [ "$cols" -ge 50 ]; then
    paste -d '' <(printf '%s\n' "$ART_H" | paint "$A" "$edge_h") <(printf '%s\n' "$ART_E" | paint "$grey" "$edge_e") | sed 's/^/  /' >/dev/tty
    printf '  %*s%s%s%s\n' 12 '' "$D" "By Syncra (Raahat Shah)" "$R" >/dev/tty
  else
    printf '  %sH%s %sE L I O S%s\n  %sBy Syncra (Raahat Shah)%s\n' "$A$B" "$R" "$I$B" "$R" "$D" "$R" >/dev/tty
  fi
}

interactive() {
  local have latest state
  have="$(installed_version)"; latest="$(latest_version || true)"
  if [ -z "$have" ]; then state="Not installed on this computer${latest:+ · latest is v$latest}"
  elif [ -n "$latest" ] && [ "$have" = "$latest" ]; then state="Installed: v$have, up to date"
  else state="Installed: v$have${latest:+ · v$latest is out}"; fi
  banner
  printf '\n  %sHELIOS%s · %s%s%s\n\n' "$B" "$R" "$D" "$state" "$R" >/dev/tty
  while :; do
    menu "What would you like to do?" \
      "Install or update HELIOS" \
      "Uninstall HELIOS but keep my settings and models" \
      "Uninstall HELIOS completely" \
      "Exit"
    case "$CHOICE" in
      0) do_install; return;;
      1) do_uninstall; return;;
      2) printf '  %sThis also deletes your HELIOS settings, models, history and browser profile.%s\n\n' "$Y" "$R" >/dev/tty
         menu "Remove everything?" "Yes, remove HELIOS and everything it kept" "No, go back"
         if [ "$CHOICE" = 0 ]; then do_uninstall purge; return; fi ;;
      *) echo "Nothing changed."; return;;
    esac
  done
}

case "${1:-}" in
  install|update) do_install ;;
  uninstall) if [ "${2:-}" = --purge ]; then do_uninstall purge; else do_uninstall; fi ;;
  purge) do_uninstall purge ;;
  "") if has_tty; then interactive; else do_install; fi ;;   # no terminal to ask in: install
  *) echo "Use: install, uninstall or purge (or nothing, to choose from a menu)" >&2; exit 2 ;;
esac
