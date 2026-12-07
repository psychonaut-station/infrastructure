#!/usr/bin/env bash
# Updates this instance's config before TGS starts DreamDaemon.
# update-server-config is on TGS's PATH, from modules/psychonaut/server-config.
exec update-server-config
