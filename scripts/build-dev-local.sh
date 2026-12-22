#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
derived_data_path="$repo_root/.build/DerivedData-Dev"
# macOS 27 hides the menu bar icon of an app outside /Applications whenever a tool such as
# Hidden Bar hides icons, whatever that tool is set to. ~/Applications does not count.
install_dir="/Applications"
if [[ ! -w "$install_dir" ]]; then
  install_dir="$HOME/Applications"
  printf '[typewhisper-dev-build] /Applications is not writable, installing to %s; menu bar organizers may hide the icon\n' "$install_dir"
fi
installed_app="$install_dir/Hearsay.app"
# The Debug configuration builds "Hearsay.app" (PRODUCT_NAME "Hearsay").
dev_app_name="Hearsay.app"
dev_executable_name="Hearsay"
# Before the rename. The bundle ID is still the same, so only one of the two may stay installed.
former_installed_app="$HOME/Applications/TypeWhisper-Dev.app"
home_installed_app="$HOME/Applications/Hearsay.app"
former_app_name="TypeWhisper Dev.app"
former_executable_name="TypeWhisper Dev"
lsregister="/System/Library/Frameworks/CoreServices.framework/Versions/Current/Frameworks/LaunchServices.framework/Versions/Current/Support/lsregister"

log() {
  printf '[typewhisper-dev-build] %s\n' "$*"
}

quit_running_typewhisper() {
  local pids
  pids="$(running_dev_typewhisper_pids)"
  if [[ -z "$pids" ]]; then
    return
  fi

  log "quitting running Hearsay before rebuilding"
  osascript -e 'tell application id "com.typewhisper.mac.dev" to quit' >/dev/null 2>&1 || true

  for _ in {1..20}; do
    if [[ -z "$(running_dev_typewhisper_pids)" ]]; then
      return
    fi
    sleep 0.25
  done

  while IFS= read -r pid; do
    [[ -n "$pid" ]] || continue
    kill -TERM "$pid" >/dev/null 2>&1 || true
  done <<< "$(running_dev_typewhisper_pids)"
  for _ in {1..20}; do
    if [[ -z "$(running_dev_typewhisper_pids)" ]]; then
      return
    fi
    sleep 0.25
  done

  while IFS= read -r pid; do
    [[ -n "$pid" ]] || continue
    kill -KILL "$pid" >/dev/null 2>&1 || true
  done <<< "$(running_dev_typewhisper_pids)"
}

running_dev_typewhisper_pids() {
  local pid args
  # Debug builds are named "Hearsay". Also match the former "TypeWhisper Dev" and
  # "TypeWhisper" executables so dev builds from before the renames still quit.
  while IFS= read -r pid; do
    [[ -n "$pid" ]] || continue
    args="$(ps -p "$pid" -o args= 2>/dev/null || true)"
    case "$args" in
      "$installed_app/Contents/MacOS/$dev_executable_name"*|\
      "$home_installed_app/Contents/MacOS/$dev_executable_name"*|\
      "$former_installed_app/Contents/MacOS/TypeWhisper"*)
        printf '%s\n' "$pid"
        ;;
      "$repo_root/.build/"*"/Build/Products/Debug/$dev_app_name/Contents/MacOS/$dev_executable_name"*|\
      "$repo_root/.build/"*"/Build/Products/Debug/$former_app_name/Contents/MacOS/$former_executable_name"*|\
      "$repo_root/.build/"*"/Build/Products/Debug/TypeWhisper.app/Contents/MacOS/TypeWhisper"*)
        printf '%s\n' "$pid"
        ;;
      "$HOME/Library/Developer/Xcode/DerivedData/"*"/Build/Products/Debug/$dev_app_name/Contents/MacOS/$dev_executable_name"*|\
      "$HOME/Library/Developer/Xcode/DerivedData/"*"/Build/Products/Debug/$former_app_name/Contents/MacOS/$former_executable_name"*|\
      "$HOME/Library/Developer/Xcode/DerivedData/"*"/Build/Products/Debug/TypeWhisper.app/Contents/MacOS/TypeWhisper"*)
        printf '%s\n' "$pid"
        ;;
    esac
  done < <(
    pgrep -x "$dev_executable_name" 2>/dev/null || true
    pgrep -x "$former_executable_name" 2>/dev/null || true
    pgrep -x TypeWhisper 2>/dev/null || true
  )
}

trash_if_present() {
  local path="$1"
  if [[ -e "$path" ]]; then
    if ! command -v trash >/dev/null 2>&1; then
      log "error: trash command not found; install trash or remove stale dev apps manually"
      return 1
    fi
    if [[ -x "$lsregister" ]] && [[ "$path" == *.app ]]; then
      "$lsregister" -u "$path" >/dev/null 2>&1 || true
    fi
    trash "$path"
  fi
}

write_build_marker() {
  local app="$1"
  local marker="$app/Contents/Resources/DevBuildSource.txt"
  local branch commit built_at

  branch="$(git -C "$repo_root" branch --show-current 2>/dev/null || true)"
  commit="$(git -C "$repo_root" rev-parse --short HEAD 2>/dev/null || true)"
  built_at="$(date -u '+%Y-%m-%dT%H:%M:%SZ')"

  {
    printf 'app=Hearsay\n'
    printf 'repo=%s\n' "$repo_root"
    printf 'branch=%s\n' "${branch:-unknown}"
    printf 'commit=%s\n' "${commit:-unknown}"
    printf 'built_at_utc=%s\n' "$built_at"
  } > "$marker"
}

trash_stale_dev_apps() {
  local keep_app="$1"
  local search_roots=(
    "$HOME/Library/Developer/Xcode/DerivedData"
    "$repo_root/.build"
  )

  for root in "${search_roots[@]}"; do
    [[ -d "$root" ]] || continue
    while IFS= read -r -d '' app_path; do
      [[ "$app_path" != "$keep_app" ]] || continue
      trash_if_present "$app_path"
      log "trashed stale app: $app_path"
    done < <(find "$root" \( -path "*/Build/Products/Debug/$dev_app_name" -o -path "*/Build/Products/Debug/$former_app_name" -o -path '*/Build/Products/Debug/TypeWhisper.app' \) -type d -prune -print0 2>/dev/null)
  done
}

# The certificate to sign with: $HEARSAY_SIGNING_IDENTITY, the first Apple Development
# certificate, or "-" for an ad-hoc signature without one.
signing_identity() {
  local identity="${HEARSAY_SIGNING_IDENTITY:-}"
  if [[ -z "$identity" ]]; then
    identity="$(security find-identity -v -p codesigning 2>/dev/null \
      | sed -n 's/^ *[0-9]*) \([0-9A-F]\{40\}\) "Apple Development.*/\1/p' | head -1 || true)"
  fi
  printf '%s' "${identity:--}"
}

# Xcode builds without signing, which leaves an incomplete signature that is not tied to the
# bundle ID. macOS then does not start the app at login. With a certificate, macOS also takes
# the next build for the same app, so its permissions stay.
#
# No entitlements and no hardened runtime, like the unsigned build: the entitlements for iCloud
# and shared data need a provisioning profile, and macOS would not start the app without one.
sign_app() {
  local app="$1" identity
  identity="$(signing_identity)"
  if [[ "$identity" == "-" ]]; then
    log "no Apple Development certificate found, signing ad hoc; macOS may ask for permissions again after each build"
  else
    log "signing with the Apple Development certificate"
  fi
  # Joined with &&, because Bash ignores `set -e` in a function called from an `if`.
  codesign --force --deep --timestamp=none --sign "$identity" "$app" \
    && codesign --verify --deep --strict "$app"
}

quit_running_typewhisper

xcodebuild build \
  -project "$repo_root/TypeWhisper.xcodeproj" \
  -scheme TypeWhisper \
  -destination 'platform=macOS,arch=arm64' \
  -derivedDataPath "$derived_data_path" \
  CODE_SIGN_IDENTITY='-' \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGNING_ALLOWED=NO

"$repo_root/scripts/sync-dev-data-local.sh"

app_path="$derived_data_path/Build/Products/Debug/$dev_app_name"
if [[ ! -d "$app_path" ]]; then
  app_path="$(find "$derived_data_path" -path "*/Build/Products/Debug/$dev_app_name" -type d -print -quit 2>/dev/null || true)"
fi
if [[ -z "${app_path:-}" ]] || [[ ! -d "$app_path" ]]; then
  log "error: built $dev_app_name was not found"
  exit 1
fi

# Signed and checked before the installed app is touched, so a failure leaves that one in place.
staging_dir="$(mktemp -d "$repo_root/.build/install.XXXXXX")"
trap 'rm -rf "$staging_dir"' EXIT
staged_app="$staging_dir/$dev_app_name"
ditto "$app_path" "$staged_app"
write_build_marker "$staged_app"
xattr -cr "$staged_app" >/dev/null 2>&1 || true
if ! sign_app "$staged_app"; then
  log "error: signing failed, the installed app was not replaced"
  exit 1
fi

mkdir -p "$install_dir"
trash_if_present "$installed_app"
trash_if_present "$former_installed_app"
trash_if_present "$home_installed_app"
ditto "$staged_app" "$installed_app"

trash_stale_dev_apps "$installed_app"

if [[ -x "$lsregister" ]]; then
  "$lsregister" -f "$installed_app" >/dev/null 2>&1 || true
fi

log "installed app: $installed_app"
log "launch: open '$installed_app'"
