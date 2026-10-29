#!/bin/zsh
# Builds, self-tests and installs the input method.
#   scripts/install.sh [--reinstall | --clean | --uninstall [--delete-data]]
# If Araso is already installed it asks what to do (as get.sh does); without a terminal to ask
# in, or with --reinstall, it replaces the copy in ~/Library/Input Methods; it stops instead when the
# installer package's copy is in /Library and there is no terminal to ask for the password.
set -euo pipefail
cd "${0:A:h}/.."

action="" deletedata=()
for arg in "$@"; do
  case $arg in
    --reinstall) action=reinstall ;;
    --clean) action=clean ;;
    --uninstall) action=uninstall ;;
    --delete-data) deletedata=(--delete-data) ;;
    *) echo "usage: scripts/install.sh [--reinstall | --clean | --uninstall [--delete-data]]" >&2; exit 2 ;;
  esac
done

dest="$HOME/Library/Input Methods"
system="/Library/Input Methods/Araso.app"
lsregister=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
tty=false
(exec </dev/tty) 2>/dev/null && tty=true

if [[ -z $action ]] && [[ -d "$dest/Araso.app" || -d $system ]]; then
  action=reinstall
  if $tty; then
    echo "Araso is already installed:"
    [[ -d "$dest/Araso.app" ]] && echo "  $dest/Araso.app"
    [[ -d $system ]] && echo "  $system (the installer package)"
    cat <<'EOF'
  1) Reinstall: replace it, keep settings and learned words
  2) Clean reinstall: remove it with its settings and learned words, then install
  3) Uninstall (keep settings and learned words)
  4) Uninstall and delete settings and learned words
  5) Cancel
EOF
    read -r "answer?Choose [1]: " </dev/tty || answer=""
    case ${answer:-1} in
      1) ;;
      2) action=clean ;;
      3) action=uninstall ;;
      4) action=uninstall deletedata=(--delete-data) ;;
      *) echo "Nothing changed."; exit 0 ;;
    esac
  fi
fi

# The pkg's copy in /Library has to go before this one goes into ~/Library: two copies are the
# same input method twice, and macOS may launch either. Removing it needs an administrator, asked
# for now (sudo keeps it for the rest of the install); without a terminal, or without the password,
# nothing is installed.
if [[ $action == reinstall && -d $system ]]; then
  if ! $tty; then
    echo "Araso from the installer package is in /Library/Input Methods; nothing was installed." >&2
    echo "Run scripts/install.sh in a terminal to replace it, or update with the package." >&2
    exit 1
  fi
  echo "Replacing $system (the installer package's copy) needs your password."
  sudo -v </dev/tty || { echo "Nothing was installed." >&2; exit 1; }
fi

scripts/build-app.sh

# Uninstalling goes through the new build (what About → Uninstall… does): both copies, the pkg's
# receipt (macOS asks for the password), the input source and the processes.
if [[ $action == (uninstall|clean) ]]; then
  [[ $action == clean ]] && deletedata=(--delete-data)
  build/app.noindex/Araso.app/Contents/MacOS/Araso --uninstall $deletedata
  # Running it registered the build with LaunchServices again (build-app.sh had taken it off).
  $lsregister -u build/app.noindex/Araso.app 2>/dev/null || true
  [[ $action == uninstall ]] && exit 0
fi

mkdir -p "$dest"
rm -rf "$dest/.Araso.app.new" "$dest/.Araso.app.old"   # leftovers of earlier versions of this script
replaced=false
if [[ -d "$dest/Araso.app" ]]; then
  replaced=true
  # Synced into the bundle folder that is there (as the pkg's postinstall does), never swapped for
  # a new folder: macOS tracks the input source by that folder, and with a new one the source
  # drops out of the user's enabled input sources (gone from the input menu until added again in
  # System Settings), which TISEnableInputSource can't undo. The old Araso keeps running meanwhile.
  # --checksum: a file of the same size and time must still be compared.
  if ! rsync -a --delete --checksum build/app.noindex/Araso.app/ "$dest/Araso.app/"; then
    # Part synced is a mix of old and new files under a broken seal: put the build in place whole.
    echo "syncing into $dest/Araso.app failed; replacing it" >&2
    rm -rf "$dest/Araso.app" && ditto build/app.noindex/Araso.app "$dest/Araso.app"
  fi
else
  ditto build/app.noindex/Araso.app "$dest/Araso.app"
fi
# Stopped only after the new copy is in place: macOS launches an input method from whatever is on
# disk when an app asks, so stopping it earlier only starts the old code again under a new pid.
# SIGTERM, then SIGKILL whatever is left, and wait until it is gone (as vChewing's installer does):
# a Araso still running would keep the old code, and registering may start one.
pkill -x Araso 2>/dev/null || true
i=0; while pgrep -x Araso >/dev/null && [ $i -lt 30 ]; do sleep 0.1; i=$((i+1)); done
pkill -9 -x Araso 2>/dev/null || true
i=0; while pgrep -x Araso >/dev/null && [ $i -lt 30 ]; do sleep 0.1; i=$((i+1)); done
echo "installed $dest/Araso.app"

id=com.nyttastudio.inputmethod.Araso
enabled=false
# Registering also forgets other copies LaunchServices knows.
"$dest/Araso.app/Contents/MacOS/Araso" --register
# Two copies make two input methods, and macOS may launch the wrong one: a reinstall the user
# chose in the terminal takes the pkg's copy out (with its receipt). Only after this copy is
# registered: removed first, it takes the input source (and the user's choice to use it) along.
if [[ $action == reinstall && -d $system ]] && $tty; then
  sudo rm -rf $system </dev/tty && sudo pkgutil --forget com.nyttastudio.inputmethod.Araso.pkg >/dev/null 2>&1 || true
fi
[[ -d $system ]] &&
  echo "warning: a release copy is also in /Library/Input Methods; remove one of them"
# Araso was Legato in 0.2.0 and Seamtype before it, each under its own bundle identifier: to macOS
# other input methods. Their copies go once this one is registered (the settings folder moves on
# Araso's first read).
for old in "$dest/Legato.app" "/Library/Input Methods/Legato.app" "$dest/Seamtype.app" "/Library/Input Methods/Seamtype.app"; do
  [[ -d $old ]] || continue
  $lsregister -u "$old" 2>/dev/null || true
  if [[ -w ${old:h} ]]; then
    rm -rf "$old"
  elif $tty && sudo rm -rf "$old" </dev/tty; then
    sudo pkgutil --forget com.nyttastudio.inputmethod.Legato.pkg >/dev/null 2>&1 || true
    sudo pkgutil --forget com.aimdevlee.inputmethod.Seamtype.pkg >/dev/null 2>&1 || true
  else
    echo "warning: ${old:t:r} (Araso's earlier name) is still in ${old:h}; remove it"
  fi
done
pkill -x Legato 2>/dev/null || true
pkill -x Seamtype 2>/dev/null || true
if swift scripts/enable-input-source.swift --check $id; then enabled=true; else
  for _ in {1..10}; do  # an input source the user already added comes back within ~30 s
    sleep 3
    swift scripts/enable-input-source.swift --check $id && { enabled=true; break; }
  done
fi
# The input menu keeps the list from before the reinstall (without Araso) until it restarts,
# and the switch indicator by the caret its icon (they ignore SIGTERM; launchd brings them back).
$enabled && killall TextInputMenuAgent 2>/dev/null || true
$enabled && killall -KILL CursorUIViewService TextInputSwitcher 2>/dev/null || true
$enabled && echo "input source $id is enabled" ||
  echo "input source $id isn't enabled: add it in System Settings → Keyboard → Input Sources"

# An ad hoc copy that replaced one macOS had running isn't started again (build-app.sh says why)
# until the source is re-added; the settings pane is opened for it.
if $replaced && codesign -dv "$dest/Araso.app" 2>&1 | grep -q '^Signature=adhoc'; then
  cat <<'EOF'

This build is signed ad hoc (no Apple Development or Developer ID identity in the keychain), so
macOS won't start the new copy: in System Settings → Keyboard → Input Sources → Edit…, remove
Araso (−) and add it again (+), or log out and back in. An Apple ID signed in to Xcode gives
an Apple Development identity, and then a reinstall needs none of this.
EOF
  open "x-apple.systempreferences:com.apple.Keyboard-Settings.extension" 2>/dev/null || true
fi

cat <<'EOF'

Next: pick "Araso" from the input menu. If it isn't there, add it in
System Settings → Keyboard → Input Sources → Edit… → + → Korean, or log out and back in once.
EOF
