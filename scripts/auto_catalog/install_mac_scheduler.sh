#!/usr/bin/env bash
set -euo pipefail

# Optional OS-level macOS LaunchAgent installer so PromoMAPS updates even when Antigravity is closed.
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
PLIST_NAME="ro.promoro.catalog-sync.plist"
TARGET_DIR="${HOME}/Library/LaunchAgents"
TARGET_PLIST="${TARGET_DIR}/${PLIST_NAME}"

mkdir -p "${TARGET_DIR}" "${REPO_ROOT}/logs"

cat > "${TARGET_PLIST}" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>ro.promoro.catalog-sync</string>
  <key>ProgramArguments</key>
  <array>
    <string>/bin/bash</string>
    <string>${SCRIPT_DIR}/run_auto_update.sh</string>
  </array>
  <key>WorkingDirectory</key>
  <string>${REPO_ROOT}</string>
  <key>StartCalendarInterval</key>
  <dict>
    <key>Hour</key>
    <integer>9</integer>
    <key>Minute</key>
    <integer>0</integer>
  </dict>
  <key>RunAtLoad</key>
  <false/>
  <key>StandardOutPath</key>
  <string>${REPO_ROOT}/logs/launchd.out.log</string>
  <key>StandardErrorPath</key>
  <string>${REPO_ROOT}/logs/launchd.err.log</string>
</dict>
</plist>
EOF

launchctl unload "${TARGET_PLIST}" 2>/dev/null || true
launchctl load -w "${TARGET_PLIST}"
echo "Installed & started macOS LaunchAgent: ${TARGET_PLIST} (runs daily at 09:00, catches up on wake)"
