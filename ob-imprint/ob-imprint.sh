#!/bin/sh
# Master-Impressum der OnlineBuilders LLC in die Impressum-Seite einsetzen.
#
# Der Text des Impressums wird nicht in diesem Repo gepflegt. Er kommt als
# HTML-Stueck ("Fragment") von onlinebuilders.biz und wird in
# impressum.template.html an der Stelle <!-- OB_IMPRINT_FRAGMENT --> eingesetzt.
#
#   ob-imprint.sh build   einmal abrufen, pruefen, Seite schreiben. Scheitert
#                         etwas, bleibt eine vorhandene Seite unberuehrt und der
#                         Befehl endet mit Fehler (im Dockerfile: Build bricht ab).
#   ob-imprint.sh loop    Dauerlauf im Container: sofort erneuern, danach alle
#                         24 Stunden. Scheitert ein Abruf, bleibt die letzte gute
#                         Fassung stehen und es wird nach einer Stunde erneut
#                         versucht.
#   ob-imprint.sh check DATEI   nur pruefen, ob DATEI als Fragment angenommen wuerde.
#
# Testschalter (in Produktion nicht gesetzt, dann aendert sich nichts):
#   OB_IMPRINT_SOURCE_URL        andere Adresse fuer das Fragment
#   OB_IMPRINT_REFRESH_SECONDS   Abstand zwischen zwei Abrufen (Standard 86400)
#
# Laeuft mit der busybox-Shell im nginx:alpine-Image und mit /bin/sh auf macOS.

set -u

# Feste Adresse: Domain, Kontaktadresse und Sprache dieses Projekts. Hier wird
# nichts aus einer Besucher-Anfrage uebernommen.
DEFAULT_SOURCE_URL='https://onlinebuilders.biz/imprint/fragment?site=artist-connect.de&email=info%40artist-connect.de&lang=de'
DEFAULT_REFRESH_SECONDS=86400
RETRY_SECONDS=3600
MIN_REFRESH_SECONDS=5
MAX_BYTES=200000
PLACEHOLDER='<!-- OB_IMPRINT_FRAGMENT -->'

SELF_DIR=$(cd "$(dirname "$0")" && pwd)

SOURCE_URL=${OB_IMPRINT_SOURCE_URL:-$DEFAULT_SOURCE_URL}
TEMPLATE=${OB_IMPRINT_TEMPLATE:-$SELF_DIR/impressum.template.html}
OUTPUT=${OB_IMPRINT_OUTPUT:-$SELF_DIR/../impressum.html}

log() {
  echo "[ob-imprint] $(date -u +%Y-%m-%dT%H:%M:%SZ) $*"
}

# Zaehlt Treffer eines Musters (ohne Gross-/Kleinschreibung) in einer Datei.
count() {
  grep -o -i -E -e "$1" "$2" | wc -l | tr -d ' '
}

# Prueft Form und Sicherheit des Fragments, nicht seinen Wortlaut.
# $1 = Datei mit dem Fragment. Gibt bei Ablehnung den Grund aus.
validate_fragment() {
  vf_file=$1

  if [ ! -s "$vf_file" ]; then
    log "abgelehnt: Antwort ist leer"; return 1
  fi
  vf_size=$(wc -c < "$vf_file" | tr -d ' ')
  if [ "$vf_size" -gt "$MAX_BYTES" ]; then
    log "abgelehnt: Antwort ist mit $vf_size Bytes zu gross"; return 1
  fi
  if [ "$(head -c 23 "$vf_file")" != '<div class="ob-imprint"' ]; then
    log 'abgelehnt: Antwort beginnt nicht mit <div class="ob-imprint"'; return 1
  fi

  # Alles auf eine Zeile, damit ein Zeilenumbruch mitten in einem Tag oder
  # Attribut keine Pruefung umgeht.
  vf_flat=$(mktemp "${TMPDIR:-/tmp}/ob-imprint-flat.XXXXXX") || return 1
  tr '\n\r\t' '   ' < "$vf_file" > "$vf_flat"
  vf_ok=0

  case "$(tail -c 40 "$vf_file" | tr -d ' \n\r\t')" in
    *'</div>') ;;
    *) log 'abgelehnt: Antwort endet nicht mit </div>'; vf_ok=1 ;;
  esac

  # Ein offenes oder ueberzaehliges <div> wuerde den Seitenaufbau zerlegen.
  if [ "$(count '<div[ />]' "$vf_flat")" != "$(count '</div[ ]*>' "$vf_flat")" ]; then
    log 'abgelehnt: <div> und </div> gehen nicht auf'; vf_ok=1
  fi

  # Elemente, die Code ausfuehren, fremde Inhalte nachladen, die Seite
  # umleiten oder Eingaben abgreifen koennten.
  if grep -q -i -E '<[ ]*/?[ ]*(script|iframe|frame|frameset|object|embed|applet|base|meta|link|style|form)([ />]|$)' "$vf_flat"; then
    log 'abgelehnt: unerlaubtes Element (script, iframe, style, form ...)'; vf_ok=1
  fi

  # Ereignis-Attribute wie onclick= oder onerror=, nur innerhalb von Tags.
  if grep -o -E '<[^>]*>' "$vf_flat" | grep -q -i -E "[ \"'/]on[a-z]+[ ]*="; then
    log 'abgelehnt: Ereignis-Attribut (on...=) in einem Tag'; vf_ok=1
  fi

  if grep -q -i -E '(javascript|vbscript|livescript)[ ]*:' "$vf_flat"; then
    log 'abgelehnt: javascript:-Adresse'; vf_ok=1
  fi

  # Link- und Quell-Adressen: nur in doppelten Anfuehrungszeichen und nur mit
  # einem erlaubten Anfang. Das faengt auch verschleierte Schemata ab
  # (&#106;avascript:, data:, fuehrende Leerzeichen).
  if [ "$(count '(href|src|srcset|action)[ ]*=' "$vf_flat")" != "$(count '(href|src)="[^"]*"' "$vf_flat")" ]; then
    log 'abgelehnt: Adresse ohne doppelte Anfuehrungszeichen oder unerlaubtes Attribut'; vf_ok=1
  fi
  if grep -o -i -E '(href|src)="[^"]*"' "$vf_flat" \
      | grep -v -i -E '^(href|src)="(https?://|mailto:|tel:|/|#)' | grep -q .; then
    log 'abgelehnt: Adresse mit unerlaubtem Anfang'; vf_ok=1
  fi

  rm -f "$vf_flat"
  return "$vf_ok"
}

# Holt das Fragment nach $1. Nur Status 200 zaehlt, Weiterleitungen nicht.
fetch_fragment() {
  ff_target=$1
  if ! command -v curl >/dev/null 2>&1; then
    log "Fehler: curl fehlt"; return 1
  fi
  ff_status=$(curl -sS --max-time 30 --connect-timeout 10 \
      -A 'artist-connect-web imprint include' \
      -o "$ff_target" -w '%{http_code}' "$SOURCE_URL") || {
    log "Abruf gescheitert (keine Verbindung oder Zeitueberschreitung)"; return 1
  }
  if [ "$ff_status" != "200" ]; then
    log "Abruf gescheitert: Status $ff_status statt 200"; return 1
  fi
  return 0
}

# Setzt das Fragment $1 in die Vorlage ein und schreibt nach $2.
render_page() {
  rp_fragment=$1
  rp_target=$2
  if [ "$(grep -c -F -e "$PLACEHOLDER" "$TEMPLATE")" != "1" ]; then
    log "Fehler: $PLACEHOLDER muss genau einmal in $TEMPLATE stehen"; return 1
  fi
  rp_stamp="<!-- Master-Impressum von onlinebuilders.biz, abgerufen $(date -u +%Y-%m-%dT%H:%M:%SZ) -->"
  awk -v fragment="$rp_fragment" -v marker="$PLACEHOLDER" -v stamp="$rp_stamp" '
    index($0, marker) {
      print stamp
      while ((getline line < fragment) > 0) print line
      close(fragment)
      next
    }
    { print }
  ' "$TEMPLATE" > "$rp_target" || return 1
  if ! grep -q -F 'class="ob-imprint"' "$rp_target" || ! grep -q -i -F '</html>' "$rp_target"; then
    log "Fehler: erzeugte Seite ist unvollstaendig"; return 1
  fi
  return 0
}

# Ein Durchgang: abrufen, pruefen, Seite schreiben, an ihre Stelle schieben.
# Bei jedem Fehler bleibt die bisherige Seite unveraendert.
refresh_once() {
  ro_dir=$(dirname "$OUTPUT")
  # Reste eines abgebrochenen Durchgangs wegraeumen.
  rm -f "$ro_dir"/.impressum.html.??????
  ro_fragment=$(mktemp "${TMPDIR:-/tmp}/ob-imprint-fragment.XXXXXX") || return 1
  if ! fetch_fragment "$ro_fragment" || ! validate_fragment "$ro_fragment"; then
    rm -f "$ro_fragment"
    return 1
  fi
  # Die neue Seite entsteht im selben Verzeichnis wie die alte, damit das
  # Umbenennen in einem Schritt geschieht und nginx nie eine halbe Datei sieht.
  ro_page=$(mktemp "$ro_dir/.impressum.html.XXXXXX") || { rm -f "$ro_fragment"; return 1; }
  if render_page "$ro_fragment" "$ro_page" \
      && chmod 644 "$ro_page" \
      && mv -f "$ro_page" "$OUTPUT"; then
    rm -f "$ro_fragment"
    log "Impressum erneuert ($(wc -c < "$OUTPUT" | tr -d ' ') Bytes)"
    return 0
  fi
  rm -f "$ro_fragment" "$ro_page"
  return 1
}

refresh_seconds() {
  rs_value=${OB_IMPRINT_REFRESH_SECONDS:-$DEFAULT_REFRESH_SECONDS}
  case "$rs_value" in
    ''|*[!0-9]*)
      log "OB_IMPRINT_REFRESH_SECONDS='$rs_value' ist keine Zahl, nehme $DEFAULT_REFRESH_SECONDS" >&2
      rs_value=$DEFAULT_REFRESH_SECONDS ;;
  esac
  if [ "$rs_value" -lt "$MIN_REFRESH_SECONDS" ]; then
    rs_value=$MIN_REFRESH_SECONDS
  fi
  echo "$rs_value"
}

run_loop() {
  rl_every=$(refresh_seconds)
  rl_retry=$RETRY_SECONDS
  if [ "$rl_every" -lt "$rl_retry" ]; then
    rl_retry=$rl_every
  fi
  # Nur fuer die Tests: nach so vielen Durchgaengen aufhoeren.
  rl_rounds=${OB_IMPRINT_LOOP_ROUNDS:-0}
  rl_done=0
  if [ "$SOURCE_URL" != "$DEFAULT_SOURCE_URL" ] || [ "$rl_every" != "$DEFAULT_REFRESH_SECONDS" ]; then
    log "Testschalter aktiv: Quelle $SOURCE_URL, Abstand ${rl_every}s"
  fi
  while :; do
    if refresh_once; then
      rl_wait=$rl_every
    else
      rl_wait=$rl_retry
      if [ -s "$OUTPUT" ]; then
        log "letzte gute Fassung bleibt stehen, naechster Versuch in ${rl_wait}s"
      else
        log "WARNUNG: es gibt keine Impressum-Seite, naechster Versuch in ${rl_wait}s"
      fi
    fi
    rl_done=$((rl_done + 1))
    if [ "$rl_rounds" -gt 0 ] && [ "$rl_done" -ge "$rl_rounds" ]; then
      return 0
    fi
    sleep "$rl_wait"
  done
}

case "${1:-}" in
  build)
    if refresh_once; then
      exit 0
    fi
    log "Abbruch: ohne Master-Impressum wird nichts gebaut"
    exit 1
    ;;
  loop)
    run_loop
    ;;
  check)
    validate_fragment "${2:?Datei fehlt}"
    ;;
  *)
    echo "Aufruf: $0 build | loop | check DATEI" >&2
    exit 2
    ;;
esac
