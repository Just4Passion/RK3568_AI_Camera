
#!/bin/sh
set -e

TARGET_DIR="$1"

mkdir -p "$TARGET_DIR/dev"
mkdir -p "$TARGET_DIR/dev/pts"
mkdir -p "$TARGET_DIR/dev/shm"
mkdir -p "$TARGET_DIR/proc"
mkdir -p "$TARGET_DIR/sys"
mkdir -p "$TARGET_DIR/tmp"
mkdir -p "$TARGET_DIR/run"
mkdir -p "$TARGET_DIR/root"
mkdir -p "$TARGET_DIR/oem"
mkdir -p "$TARGET_DIR/userdata"

chmod 1777 "$TARGET_DIR/tmp"

chmod +x "$TARGET_DIR/etc/init.d/S00trimdev"
chmod +x "$TARGET_DIR/etc/init.d/S60resize2fs"

