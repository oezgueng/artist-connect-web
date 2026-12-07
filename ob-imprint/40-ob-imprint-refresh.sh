#!/bin/sh
# Wird vom Einstiegsskript des nginx-Images vor dem Start von nginx ausgefuehrt
# (/docker-entrypoint.d). Startet die Erneuerung des Master-Impressums im
# Hintergrund: nginx liefert sofort die Fassung aus dem Build aus, und kein
# Seitenaufruf wartet auf onlinebuilders.biz.
/opt/ob-imprint/ob-imprint.sh loop &
