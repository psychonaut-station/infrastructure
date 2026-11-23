#!/usr/bin/env bash
# Public round logs: parses this instance's logs into /var/lib/game-logs.
# parse-game-logs is on TGS's PATH, from modules/psychonaut/game-logs.
exec parse-game-logs "$TGS_INSTANCE_ROOT/Configuration/GameStaticFiles/data/logs"
