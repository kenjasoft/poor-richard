#!/bin/bash
# Removes the app, the daemon, and all of their files.
# Usage: make uninstall, or: sudo "/Library/Application Support/PoorRichard/uninstall.sh"
#
# The rules also apply here: request the uninstall in Settings › Protection in one morning, and complete it in a later morning.
# The daemon runs this script with --approved after it checked the rules.
# For the test copy, add --test. The script in the folder of the test copy does this itself.
set -uo pipefail
main() {
  [ "$(id -u)" = 0 ] || { echo "Run: make uninstall"; exit 1; }
  local approved=no id=com.kenjasoft.poorrichard folder="/Library/Application Support/PoorRichard" data=PoorRichard revert=()
  case "$0" in */PoorRichardTest/uninstall.sh) set -- "$@" --test ;; esac
  while [ $# -gt 0 ]; do
    case "$1" in
      --approved) approved=yes ;;
      --test) id=com.kenjasoft.poorrichard.test; folder="/Library/Application Support/PoorRichardTest"; data=PoorRichardTest ;;
      *) echo "Unknown option: $1"; exit 1 ;;
    esac
    shift
  done
  local daemon="/Library/LaunchDaemons/$id.daemon.plist" user name home

  local arguments=() i=1 value
  while value=$(/usr/libexec/PlistBuddy -c "Print :ProgramArguments:$i" "$daemon" 2>/dev/null); do arguments+=("$value"); i=$((i + 1)); done
  if [ $approved = no ] && [ -x "$folder/poorrichardd" ] && ! "$folder/poorrichardd" --check-uninstall ${arguments[@]+"${arguments[@]}"}; then
    echo "The rules do not allow an uninstall now."
    echo "Open Settings › Protection in the morning window and request it. You can uninstall in a later morning."
    exit 1
  fi

  user=$(/usr/libexec/PlistBuddy -c "Print :ProgramArguments:2" "$daemon" 2>/dev/null || true)
  if ! [[ "$user" =~ ^[0-9]+$ ]]; then user=${SUDO_UID:-}; fi
  # If the daemon started this script, it must run until the last step.
  [ $approved = yes ] || launchctl bootout "system/$id.daemon" 2>/dev/null

  # The daemon does this when it ends. It also helps if the daemon crashed.
  "$folder/poorrichardd" --revert-network ${arguments[@]+"${arguments[@]}"} >/dev/null 2>&1

  if [ -n "$user" ] && [ "$user" != 0 ]; then
    [ "$data" = PoorRichard ] || revert=(--folder "/private/tmp/$data-$user") # The folder of the test copy.
    launchctl bootout "gui/$user/$id.agent" 2>/dev/null
    launchctl enable "gui/$user/$id.agent" 2>/dev/null
    name=$(id -un "$user")
    home=$(dscl . -read "/Users/$name" NFSHomeDirectory 2>/dev/null | sed 's/^NFSHomeDirectory: //')
    if [ -d "$home/Library" ]; then # As the user, so a link in the home folder cannot mislead root.
      # The app reverts the wind-down when it ends. This also helps if the app crashed or did not answer.
      launchctl asuser "$user" sudo -u "$name" "$folder/Poor Richard.app/Contents/MacOS/PoorRichard" --revert ${revert[@]+"${revert[@]}"} >/dev/null 2>&1
      launchctl asuser "$user" sudo -u "$name" tccutil reset Accessibility "$id" >/dev/null 2>&1
      sudo -u "$name" rm -rf "$home/Library/Application Support/$data" "$home/Library/Caches/$id" \
        "$home/Library/Preferences/$id.plist" "$home/Library/Saved Application State/$id.savedState"
    fi
  fi

  rm -f "$daemon"
  rm -rf "$folder"
  echo "Poor Richard is not on this Mac anymore."
  [ $approved = no ] || launchctl bootout "system/$id.daemon"
  exit 0
}
main "$@"
