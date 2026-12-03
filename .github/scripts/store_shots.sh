#!/usr/bin/env bash
# Runs both Maestro flows on the booted emulator/simulator and gathers the PNGs.
#   store_shots.sh android|ios
# Needs DEMO_ECO_USER/PASS and DEMO_COLLECTOR_USER/PASS in the environment.
set -u
PLATFORM="$1"
export PATH="$HOME/.maestro/bin:$PATH"
OUT="shots/$PLATFORM"
mkdir -p "$OUT" debug
status=0

run() {
  local flow="$1" user="$2" pass="$3"
  echo "::group::maestro $flow"
  maestro test ".maestro/$flow.yaml" -e EMAIL="$user" -e PASS="$pass" \
    --debug-output "debug/$flow" || { echo "::warning::$flow flow did not finish"; status=1; }
  echo "::endgroup::"
  find . "$HOME/.maestro" -type f \( -name "eco_*.png" -o -name "col_*.png" \) -not -path "./shots/*" -exec mv {} "$OUT/" \; 2>/dev/null || true
}

run household "$DEMO_ECO_USER" "$DEMO_ECO_PASS"
run collector "$DEMO_COLLECTOR_USER" "$DEMO_COLLECTOR_PASS"

ls -la "$OUT"
exit 0
