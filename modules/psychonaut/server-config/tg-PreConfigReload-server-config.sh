#!/usr/bin/env bash
# Updates this instance's config before an admin reloads it, which waits for it (the codebase's TgsTriggerEvent).
# update-server-config is on TGS's PATH, from modules/psychonaut/server-config.
exec update-server-config
