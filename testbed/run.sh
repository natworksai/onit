#!/bin/sh
# Runs one request against the test desktop with the stand-in model. Words on standard input reach the program.
. /tmp/desk.env
export ONIT_API_KEY=stand-in NO_PROXY=127.0.0.1
exec "$(dirname "$0")/../core/target/release/onit-core" --provider stand-in --base http://127.0.0.1:8124 --model stand-in --own-driver "${OWN:-no}" \
  --driver "${DRIVER:-cua-driver}" "$@"
