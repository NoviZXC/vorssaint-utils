#!/bin/zsh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 NoviZXC
#
# Personal build updater (not part of upstream Vorssaint).
#
# Keeps /Applications/Vorssaint.app on the latest stable Vorssaint release with
# the personal patches of this branch on top: fetches upstream tags, rebases the
# branch onto the newest vX.Y.Z, builds, runs the selftest, installs and
# relaunches. If the patches no longer apply, or the build or selftest fails, it
# leaves the installed app untouched and says so in a notification.
#
#   Tools/personal-update.sh                  update if needed
#   Tools/personal-update.sh --force          rebuild and reinstall anyway
#   Tools/personal-update.sh --install-agent  run weekly (Mondays 10:00) via launchd
#   Tools/personal-update.sh --remove-agent   stop the weekly run
#
# "Check for Updates" in the personal build starts the launchd job, so the same
# script runs on demand.

set -uo pipefail
export PATH="/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin"

REPO="${0:A:h:h}"
BRANCH="personal/pulse-icon"
APP="/Applications/Vorssaint.app"
LABEL="io.github.novizxc.vorssaint-update"
AGENT="$HOME/Library/LaunchAgents/$LABEL.plist"
LOG="$HOME/Library/Logs/vorssaint-personal-update.log"
OFFICIAL_TEAM="3D485NHW29"

notify() {
    /usr/bin/osascript -e "display notification \"${2//\"/\\\"}\" with title \"${1//\"/\\\"}\"" >/dev/null 2>&1 || true
    print -r -- "$(date '+%F %T') $1: $2"
}

case "${1:-}" in
    --install-agent)
        mkdir -p "${AGENT:h}" "${LOG:h}"
        cat > "$AGENT" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key><string>$LABEL</string>
    <key>ProgramArguments</key>
    <array><string>/bin/zsh</string><string>$REPO/Tools/personal-update.sh</string></array>
    <key>StartCalendarInterval</key>
    <dict><key>Weekday</key><integer>1</integer><key>Hour</key><integer>10</integer><key>Minute</key><integer>0</integer></dict>
    <key>StandardOutPath</key><string>$LOG</string>
    <key>StandardErrorPath</key><string>$LOG</string>
    <key>ProcessType</key><string>Background</string>
</dict>
</plist>
PLIST
        launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
        launchctl bootstrap "gui/$(id -u)" "$AGENT" && print "✓ Weekly update job installed: $AGENT"
        exit $?
        ;;
    --remove-agent)
        launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
        rm -f "$AGENT" && print "✓ Weekly update job removed"
        exit 0
        ;;
esac

# The rebase below rewrites this very file; run from a copy so the shell never
# reads a half-replaced script.
if [[ "${VORSSAINT_PERSONAL_UPDATE_COPY:-}" != "1" ]]; then
    copy="$(mktemp -t vorssaint-personal-update)"
    cp "$0" "$copy"
    VORSSAINT_PERSONAL_UPDATE_COPY=1 VORSSAINT_PERSONAL_REPO="$REPO" exec /bin/zsh "$copy" "$@"
fi
REPO="${VORSSAINT_PERSONAL_REPO:-$REPO}"
FORCE=0; [[ "${1:-}" == "--force" ]] && FORCE=1
STATE="$HOME/Library/Caches/vorssaint-personal-update"
mkdir -p "$STATE"

# One run at a time (the weekly job and the button can overlap). The lock
# holds the owner's PID, so one left by a killed run doesn't block forever.
LOCK="$STATE/lock"
if ! mkdir "$LOCK" 2>/dev/null; then
    owner="$(cat "$LOCK/pid" 2>/dev/null)"
    # Just created by another run that hasn't written its PID yet.
    [[ -z "$owner" ]] && { sleep 2; owner="$(cat "$LOCK/pid" 2>/dev/null)"; }
    if [[ -n "$owner" ]] && kill -0 "$owner" 2>/dev/null; then
        print "Another update is already running (pid $owner)."
        rm -f "$0"
        exit 0
    fi
    rm -rf "$LOCK"
    mkdir "$LOCK" || { rm -f "$0"; exit 1; }
fi
print $$ > "$LOCK/pid"
BACKUP="$STATE/Vorssaint.app.previous"
INSTALLING=0
restore_backup() {
    if [[ -d "$BACKUP" ]] && codesign --verify --deep --strict "$BACKUP" 2>/dev/null; then
        rm -rf "$APP"
        ditto "$BACKUP" "$APP"
    fi
    open "$APP" 2>/dev/null
}
cleanup() {
    # Interrupted between quitting the app and a verified install: put it back.
    if (( INSTALLING )); then
        restore_backup
        notify "Vorssaint personal" "La actualización se interrumpió; restauré la versión anterior."
    fi
    rm -rf "$LOCK"; rm -f "$0"
}
trap cleanup EXIT
# zsh skips the EXIT trap on signals; turn them into an exit.
trap 'exit 1' INT TERM HUP

# The in-app button leaves this marker; the weekly run keeps "up to date" quiet.
MANUAL=0
[[ -n "$(find "$STATE/manual" -mmin -15 2>/dev/null)" ]] && MANUAL=1
rm -f "$STATE/manual"

cd "$REPO" || { notify "Vorssaint personal" "No encuentro el repositorio en $REPO"; exit 1; }
print "=== $(date '+%F %T') update started (manual=$MANUAL force=$FORCE)"

if [[ "$(git branch --show-current)" != "$BRANCH" ]]; then
    notify "Vorssaint personal" "El repositorio no está en la rama $BRANCH; no actualizo."
    exit 1
fi
if [[ -n "$(git status --porcelain --untracked-files=no)" ]]; then
    notify "Vorssaint personal" "Hay cambios sin guardar en el repositorio; no actualizo."
    exit 1
fi

if ! fetch_error="$(git fetch -q --force upstream --tags 2>&1)"; then
    print -r -- "$fetch_error"
    notify "Vorssaint personal" "No pude consultar las versiones de Vorssaint. Detalles en $LOG"
    exit 1
fi

latest="$(git tag -l 'v*' | grep -E '^v[0-9]+\.[0-9]+\.[0-9]+$' | sort -V | tail -1)"
base="$(git describe --tags --abbrev=0 --match 'v[0-9]*' --exclude '*-*' HEAD 2>/dev/null)"
installed="$(defaults read "$APP/Contents/Info" CFBundleShortVersionString 2>/dev/null || print none)"
# Read the whole output first: grep -q closing the pipe early would make
# codesign die of SIGPIPE, and pipefail would then report no match.
signature="$(codesign -dv "$APP" 2>&1)"
official=0
[[ "$signature" == *"TeamIdentifier=$OFFICIAL_TEAM"* ]] && official=1
print "latest=$latest base=$base installed=$installed official=$official"

if [[ -z "$latest" || -z "$base" ]]; then
    notify "Vorssaint personal" "No pude determinar la versión base."
    exit 1
fi

if [[ "$base" != "$latest" ]]; then
    before="$(git rev-parse HEAD)"
    print "▸ Rebasing $BRANCH from $base onto $latest"
    if ! git rebase --onto "$latest" "$base" "$BRANCH"; then
        git rebase --abort 2>/dev/null
        notify "Vorssaint personal" "Vorssaint ${latest#v} salió, pero el parche del icono choca con los cambios. Sigues con ${installed}."
        exit 1
    fi
    # Upstream could add another way to install official releases; never build
    # without the guard that keeps them from replacing this build.
    if (( $(grep -c "PersonalUpdate.isActive" Sources/Vorssaint/Services/Update/UpdateService.swift) < 3 )); then
        git reset -q --hard "$before"
        notify "Vorssaint personal" "Vorssaint ${latest#v} cambió el actualizador; revisa el parche a mano. Sigues con ${installed}."
        exit 1
    fi
elif (( !FORCE && !official )) && [[ "$installed" == "${latest#v}" ]]; then
    (( MANUAL )) && notify "Vorssaint personal" "Ya tienes la última versión (${latest#v}) con el icono de Pulse."
    print "Up to date."
    exit 0
fi

print "▸ Building"
if ! ./build.sh || ! ./build/Vorssaint --selftest; then
    notify "Vorssaint personal" "La compilación de ${latest#v} falló; sigues con ${installed}. Detalles en $LOG"
    exit 1
fi

print "▸ Installing"
# Keep the current app to put back if the install fails half way.
rm -rf "$BACKUP"
if [[ -d "$APP" ]] && ! { ditto "$APP" "$BACKUP" && codesign --verify --deep --strict "$BACKUP" 2>/dev/null; }; then
    rm -rf "$BACKUP"
    notify "Vorssaint personal" "No pude guardar una copia de la versión actual; no instalo. Detalles en $LOG"
    exit 1
fi
INSTALLING=1
# Quit properly so Vorssaint restores what it changes (build.sh would kill it).
osascript -e 'tell application id "com.vorssaint.utils" to quit' >/dev/null 2>&1
for _ in {1..50}; do pgrep -xq Vorssaint || break; sleep 0.2; done
if ! ./build.sh --install || ! codesign --verify --deep --strict "$APP" 2>/dev/null; then
    INSTALLING=0
    restore_backup
    notify "Vorssaint personal" "La instalación falló; restauré la versión anterior. Detalles en $LOG"
    exit 1
fi
INSTALLING=0
rm -rf "$BACKUP"
open "$APP"

# Keep the fork's copy of the branch current; best effort.
git push -q --force-with-lease origin "$BRANCH" 2>/dev/null || true

notify "Vorssaint personal" "Actualizada a ${latest#v} con el icono de Pulse."
print "=== $(date '+%F %T') done"
