#!/bin/sh
# Run in a-Shell mini. Existing siboot installations keep their version.
launcher="$HOME/Documents/bin/siboot"
if [ "$TERM_PROGRAM" != "a-Shell" ]; then
  echo "Open a-Shell mini on your iPhone and paste the install command there."
else
  if [ ! -f "$launcher" ]; then
    SIBOOT_BASE=https://raw.githubusercontent.com/FrizzleM/siboot/ab05266b37d5551d46a9788cd7eeb5709e04f45b
    SIBOOT_NO_START=1
    export SIBOOT_BASE SIBOOT_NO_START
    curl -fsSL "$SIBOOT_BASE/ashell/install.sh" | sh
  fi
  if [ -f "$launcher" ]; then
    python3 "$launcher" install https://github.com/adam-nabi/Waypoint/releases/latest/download/Waypoint.ipa
  else
    echo "Could not set up siboot. Check Wi-Fi and try again."
  fi
fi
