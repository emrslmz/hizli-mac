#!/bin/sh
# Installs or removes the helper. The app runs "install" with administrator permission.
#   helper.sh install <user id>
#   helper.sh uninstall
set -eu
PATH=/usr/bin:/bin:/usr/sbin:/sbin
L=local.hizlimac.fan
BIN="/Library/PrivilegedHelperTools/$L"
PLIST="/Library/LaunchDaemons/$L.plist"
DIR="/Library/Application Support/HizliMac"
SRC="$(cd "$(dirname "$0")" && pwd)/$L"
[ "$(id -u)" = 0 ] || { echo "Run with sudo" >&2; exit 1; }
case "${1:-} ${2:-}" in
  "install "[0-9]*) case "$2" in *[!0-9]*) echo "Bad user id" >&2; exit 1;; esac ;;
  "uninstall ") ;;
  *) echo "usage: helper.sh install <uid> | uninstall" >&2; exit 1 ;;
esac

# When stopped, the helper hands the fans back to Apple; wait until it is gone
launchctl bootout "system/$L" 2>/dev/null || true
i=0; while launchctl print "system/$L" >/dev/null 2>&1 && [ $i -lt 20 ]; do sleep 0.5; i=$((i+1)); done

if [ "$1" = install ]; then
  [ -d /Library/PrivilegedHelperTools ] || install -d -o root -g wheel -m 755 /Library/PrivilegedHelperTools
  install -d -o root -g wheel -m 755 "$DIR"
  rm -f "$BIN"; install -o root -g wheel -m 755 "$SRC" "$BIN"
  # Keep earlier choices. ekran-modu starts empty: graphics are left alone until the user picks
  [ -f "$DIR/fan-modu" ] || printf 'oto\n' > "$DIR/fan-modu"
  [ -f "$DIR/ekran-modu" ] || : > "$DIR/ekran-modu"
  for f in fan-modu ekran-modu; do chown "$2" "$DIR/$f"; chmod 644 "$DIR/$f"; done
  cat > "$PLIST" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>Label</key><string>$L</string>
<key>ProgramArguments</key><array><string>$BIN</string></array>
<key>RunAtLoad</key><true/>
<key>KeepAlive</key><true/>
</dict></plist>
P
  chown root:wheel "$PLIST"; chmod 644 "$PLIST"
  launchctl bootstrap system "$PLIST"
else
  if grep -qx entegre "$DIR/ekran-modu" 2>/dev/null; then pmset -a gpuswitch 2; fi
  rm -f "$BIN" "$PLIST" "$DIR/fan-modu" "$DIR/ekran-modu"
  rmdir "$DIR" 2>/dev/null || true
fi
