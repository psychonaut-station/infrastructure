#!/usr/bin/env bash
# Updates this instance's config at the end of a round, which waits for it (the codebase's TgsTriggerEvent).
# update-server-config is on TGS's PATH, from modules/psychonaut/server-config.
exec update-server-config
