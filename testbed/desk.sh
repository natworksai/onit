#!/bin/bash
# A throwaway Linux desktop for trying the core: X server, accessibility bus, window manager, Chrome with the page.
export DISPLAY=:99 GTK_MODULES=gail:atk-bridge NO_AT_BRIDGE=0
Xvfb :99 -screen 0 1400x1000x24 >/dev/null 2>&1 &
sleep 1
eval "$(dbus-launch --sh-syntax)"
echo "export DISPLAY=:99 DBUS_SESSION_BUS_ADDRESS='$DBUS_SESSION_BUS_ADDRESS'" > /tmp/desk.env
gdbus call --session --dest org.a11y.Bus --object-path /org/a11y/bus --method org.freedesktop.DBus.Properties.Set org.a11y.Status IsEnabled '<true>' >/dev/null 2>&1
openbox >/dev/null 2>&1 &
python3 "$(dirname "$0")/server.py" &
sleep 1
google-chrome --no-sandbox --no-first-run --no-default-browser-check --force-renderer-accessibility --disable-gpu \
  --user-data-dir=/tmp/desk-chrome --window-size=1300,950 http://127.0.0.1:8123/ >/tmp/chrome.log 2>&1 &
wait
