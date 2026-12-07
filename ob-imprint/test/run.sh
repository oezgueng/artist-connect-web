#!/bin/sh
# Tests fuer ob-imprint.sh. Aufruf:  sh ob-imprint/test/run.sh
#
# Die Tests fragen nie onlinebuilders.biz und haengen nicht am Wortlaut des
# echten Impressums: Sie arbeiten mit eigenen Testfassungen (fixtures/) und
# einem Testserver auf 127.0.0.1. Sie haengen auch nicht an Uhrzeit oder Datum:
# Statt zu warten, wird "sleep" fuer den Dauerlauf durch eine Attrappe ersetzt.
#
# Braucht sh, curl und python3 (nur fuer den Testserver).
# Mit --no-http laufen nur die Pruefungen ohne Server, z. B. in der busybox
# des nginx-Images.

set -u

TEST_DIR=$(cd "$(dirname "$0")" && pwd)
SCRIPT=$TEST_DIR/../ob-imprint.sh
REPO=$TEST_DIR/../..
FIX=$TEST_DIR/fixtures
MODE=${1:-all}
# Was in der Umgebung des Aufrufers gesetzt ist, darf die Tests nicht faerben.
unset OB_IMPRINT_SOURCE_URL OB_IMPRINT_REFRESH_SECONDS OB_IMPRINT_OUTPUT \
  OB_IMPRINT_TEMPLATE OB_IMPRINT_LOOP_ROUNDS

WORK=$(mktemp -d "${TMPDIR:-/tmp}/ob-imprint-test.XXXXXX")
SERVER_PID=
cleanup() {
  if [ -n "$SERVER_PID" ]; then kill "$SERVER_PID" 2>/dev/null; fi
  rm -rf "$WORK"
}
trap cleanup EXIT
trap 'exit 1' INT TERM

PASSED=0
FAILED=0
ok() { PASSED=$((PASSED + 1)); echo "  ok    $1"; }
bad() { FAILED=$((FAILED + 1)); echo "  FEHLER $1"; }
expect() { # expect "Name" Befehl...   (Befehl muss gelingen)
  name=$1; shift
  if "$@" >/dev/null 2>&1; then ok "$name"; else bad "$name"; fi
}
expect_fail() { # Befehl muss scheitern
  name=$1; shift
  if "$@" >/dev/null 2>&1; then bad "$name"; else ok "$name"; fi
}
contains() { grep -q -F -e "$2" "$1"; }
lacks() { ! grep -q -i -F -e "$2" "$1"; }
no_leftovers() { # keine halbfertigen Dateien neben der Seite
  [ -z "$(find "$1" -name '.impressum.html.*' 2>/dev/null)" ]
}

# --------------------------------------------------------------------------
echo "Fragment pruefen (nur Form und Sicherheit, nicht der Text)"

accept() { # accept "Name" DATEI
  expect "angenommen: $1" sh "$SCRIPT" check "$2"
}
reject() { # reject "Name" 'Inhalt'
  printf '%s' "$2" > "$WORK/case.html"
  expect_fail "abgelehnt: $1" sh "$SCRIPT" check "$WORK/case.html"
}
O='<div class="ob-imprint" lang="de">'
C='</div>'

accept "Testfassung eins" "$FIX/good.html"
accept "Testfassung zwei (verschachteltes div)" "$FIX/good-v2.html"

: > "$WORK/empty.html"
expect_fail "abgelehnt: leere Antwort" sh "$SCRIPT" check "$WORK/empty.html"
reject "ganzes HTML-Dokument statt Fragment" "<!doctype html><html><body>$O<p>x</p>$C</body></html>"
reject "Fehlerseite" '<html><head><title>502 Bad Gateway</title></head></html>'
reject "Leerzeile vor dem Fragment" "
$O<p>x</p>$C"
reject "andere Klasse" '<div class="imprint"><p>x</p></div>'
reject "abgeschnittene Antwort" "$O<p>x</p>"
reject "ueberzaehliges </div>" "$O<p>x</p>$C$C"
reject "<script>" "$O<script>alert(1)</script>$C"
reject "<SCRIPT> gross geschrieben" "$O<SCRIPT SRC=\"https://example.com/x.js\"></SCRIPT>$C"
reject "<script über einen Zeilenumbruch" "$O<script
>alert(1)</script>$C"
reject "<iframe>" "$O<iframe src=\"https://example.com/\"></iframe>$C"
reject "<style>" "$O<style>body{display:none}</style>$C"
reject "<meta refresh>" "$O<meta http-equiv=\"refresh\" content=\"0;url=https://example.com/\">$C"
reject "<base>" "$O<base href=\"https://example.com/\">$C"
reject "<form>" "$O<form action=\"https://example.com/\"><p>x</p></form>$C"
reject "onclick=" "$O<p onclick=\"alert(1)\">x</p>$C"
reject "ONERROR= gross, ohne Anfuehrungszeichen" "$O<img src=\"/x.png\" ONERROR=alert(1)>$C"
reject "onload= nach Zeilenumbruch" "$O<p
onload = \"x()\">x</p>$C"
reject "href mit javascript:" "$O<a href=\"javascript:alert(1)\">x</a>$C"
reject "href mit JaVaScRiPt:" "$O<a href=\"JaVaScRiPt:alert(1)\">x</a>$C"
reject "href mit verschleiertem Schema" "$O<a href=\"&#106;avascript&#58;alert(1)\">x</a>$C"
reject "href mit data:" "$O<a href=\"data:text/html;base64,PHNjcmlwdD4=\">x</a>$C"
reject "href in einfachen Anfuehrungszeichen" "$O<a href='https://example.com/'>x</a>$C"
reject "href ohne Anfuehrungszeichen" "$O<a href=https://example.com/>x</a>$C"
reject "zu grosse Antwort" "$O$(head -c 210000 /dev/zero | tr '\0' 'x')$C"

# --------------------------------------------------------------------------
echo "Vorlage und Auslieferung im Repo"

TEMPLATE=$TEST_DIR/../impressum.template.html
expect "Vorlage hat die Einsetzstelle genau einmal" \
  test "$(grep -c -F -e '<!-- OB_IMPRINT_FRAGMENT -->' "$TEMPLATE")" = 1
expect "Vorlage hat genau ein <h1>" test "$(grep -c -i '<h1' "$TEMPLATE")" = 1
expect "Vorlage ohne noindex" lacks "$TEMPLATE" noindex
expect "Vorlage ohne nofollow" lacks "$TEMPLATE" nofollow
expect "Vorlage ohne eigenen Link auf onlinebuilders.biz" lacks "$TEMPLATE" 'href="https://onlinebuilders.biz'
expect "Vorlage ohne eigene Firmenanschrift" lacks "$TEMPLATE" 'Continental'
not_tracked() { [ -z "$(cd "$REPO" && git ls-files impressum.html 2>/dev/null)" ]; }
expect "impressum.html ist nicht eingecheckt" not_tracked
expect "Sitemap nennt /impressum" contains "$REPO/sitemap.xml" '<loc>https://artist-connect.de/impressum</loc>'
expect "robots.txt verweist auf die Sitemap" contains "$REPO/nginx.conf" 'Sitemap: https://artist-connect.de/sitemap.xml'
expect "robots.txt sperrt /impressum nicht" lacks "$REPO/nginx.conf" 'Disallow: /impressum'
expect "feste Adresse mit Domain, Kontaktadresse und Sprache" contains "$SCRIPT" \
  "https://onlinebuilders.biz/imprint/fragment?site=artist-connect.de&email=info%40artist-connect.de&lang=de"

if [ "$MODE" = "--no-http" ]; then
  echo
  echo "$PASSED bestanden, $FAILED fehlgeschlagen (ohne Abruf-Tests)"
  [ "$FAILED" = 0 ]; exit $?
fi

# --------------------------------------------------------------------------
echo "Abrufen und Seite schreiben (Testserver auf 127.0.0.1)"

mkdir "$WORK/docroot" "$WORK/site" "$WORK/bin"
cp "$FIX/good.html" "$WORK/docroot/current.html"
python3 "$TEST_DIR/fixture-server.py" "$WORK/docroot" "$WORK/port" "$WORK/requests.log" &
SERVER_PID=$!
tries=0
while [ ! -s "$WORK/port" ]; do
  tries=$((tries + 1))
  if [ "$tries" -gt 100 ]; then echo "Testserver startet nicht"; exit 1; fi
  sleep 0.1
done
BASE="http://127.0.0.1:$(cat "$WORK/port")"
: > "$WORK/requests.log"
requests() { wc -l < "$WORK/requests.log" | tr -d ' '; }

OUT=$WORK/site/impressum.html
run() { # run URL-PFAD Befehl [Umgebung...]
  path=$1; cmd=$2; shift 2
  env OB_IMPRINT_SOURCE_URL="$BASE$path" OB_IMPRINT_OUTPUT="$OUT" "$@" sh "$SCRIPT" "$cmd"
}

expect_fail "Build ohne erreichbares Fragment scheitert (404)" run /status/404 build
expect "... und schreibt dann keine Seite" test ! -e "$OUT"
expect "... und laesst nichts Halbfertiges liegen" no_leftovers "$WORK/site"

expect "Build mit Status 200 gelingt" run /current.html build
expect "Seite enthaelt den Text des Fragments" contains "$OUT" 'TESTFASSUNG EINS'
expect "Fragment steht unveraendert in der Seite (Backlink ohne nofollow)" contains "$OUT" \
  '<p>Website: <a href="https://onlinebuilders.biz/?utm_source=artist-connect.de&amp;utm_medium=referral&amp;utm_campaign=impressum" target="_blank" rel="noopener">onlinebuilders.biz</a></p>'
expect "genau ein Link auf onlinebuilders.biz" test "$(grep -o -F 'href="https://onlinebuilders.biz' "$OUT" | wc -l | tr -d ' ')" = 1
expect "Kontaktadresse steht in der Seite" contains "$OUT" 'href="mailto:info@artist-connect.de"'
expect "Seite hat genau ein <h1>" test "$(grep -c -i '<h1' "$OUT")" = 1
expect "Seite ohne noindex" lacks "$OUT" noindex
expect "Seite ohne nofollow" lacks "$OUT" nofollow
expect "Einsetzstelle ist ersetzt" lacks "$OUT" 'OB_IMPRINT_FRAGMENT'
expect "Kopf und Fuss der Vorlage sind da" contains "$OUT" '<a href="/datenschutz">Datenschutz</a>'
expect "eigene Angaben des Projekts stehen unter dem Fragment" \
  test "$(grep -n -F 'legal-project' "$OUT" | head -1 | cut -d: -f1)" -gt "$(grep -n -F 'ob-imprint__small' "$OUT" | head -1 | cut -d: -f1)"
# shellcheck disable=SC2012  # ls reicht: ein fester Dateiname
expect "Seite ist fuer nginx lesbar (644)" test "$(ls -l "$OUT" | cut -c1-10)" = "-rw-r--r--"
expect "nichts Halbfertiges neben der Seite" no_leftovers "$WORK/site"

cp "$OUT" "$WORK/last-good.html"
unchanged() { cmp -s "$OUT" "$WORK/last-good.html"; }

expect_fail "Status 404 mit brauchbarem Inhalt wird abgelehnt" run /status/404 build
expect "... letzte gute Fassung bleibt" unchanged
expect_fail "Status 500 wird abgelehnt" run /status/500 build
expect "... letzte gute Fassung bleibt" unchanged
expect_fail "Weiterleitung (302) wird nicht verfolgt" run /redirect build
expect "... letzte gute Fassung bleibt" unchanged

printf '%s' "$O<script>alert(1)</script>$C" > "$WORK/docroot/current.html"
expect_fail "Status 200 mit <script> wird abgelehnt" run /current.html build
expect "... letzte gute Fassung bleibt" unchanged
printf '%s' '<html><body>Wartung</body></html>' > "$WORK/docroot/current.html"
expect_fail "Status 200 ohne Fragment wird abgelehnt" run /current.html build
expect "... letzte gute Fassung bleibt" unchanged
expect "nichts Halbfertiges neben der Seite" no_leftovers "$WORK/site"

# --------------------------------------------------------------------------
echo "Dauerlauf: erneuern, Abstand, letzte gute Fassung"

# Attrappe fuer sleep: merkt sich die verlangte Wartezeit und fuehrt, falls
# vorhanden, den naechsten Schritt des Tests aus ("die Zeit vergeht").
cat > "$WORK/bin/sleep" <<'EOF'
#!/bin/sh
echo "$1" >> "$SLEEP_LOG"
n=$(wc -l < "$SLEEP_LOG" | tr -d ' ')
if [ -f "$SLEEP_STEPS/$n" ]; then . "$SLEEP_STEPS/$n"; fi
exit 0
EOF
chmod +x "$WORK/bin/sleep"
export SLEEP_LOG="$WORK/sleep.log" SLEEP_STEPS="$WORK/steps" DOCROOT="$WORK/docroot" FIX
loop() { # loop URL-PFAD RUNDEN [Umgebung...]
  path=$1; rounds=$2; shift 2
  : > "$SLEEP_LOG"; : > "$WORK/requests.log"
  env PATH="$WORK/bin:$PATH" OB_IMPRINT_SOURCE_URL="$BASE$path" OB_IMPRINT_OUTPUT="$OUT" \
    OB_IMPRINT_LOOP_ROUNDS="$rounds" "$@" sh "$SCRIPT" loop
}
sleeps() { tr '\n' ' ' < "$SLEEP_LOG"; }

# 1. Runde: Fassung eins. Danach aendert sich das Master-Impressum.
# 2. Runde: Fassung zwei kommt an. Danach faellt die Quelle aus (kaputte Antwort).
# 3. Runde: Abruf scheitert, Fassung zwei bleibt stehen.
# 4. Runde: Quelle ist wieder da.
rm -rf "$WORK/steps"; mkdir "$WORK/steps"
cp "$FIX/good.html" "$WORK/docroot/current.html"
# Die Schritte werden erst in der sleep-Attrappe ausgewertet.
# shellcheck disable=SC2016
{
echo 'cp "$FIX/good-v2.html" "$DOCROOT/current.html"' > "$WORK/steps/1"
echo 'printf "%s" "<html>kaputt</html>" > "$DOCROOT/current.html"' > "$WORK/steps/2"
echo 'cp "$FIX/good.html" "$DOCROOT/current.html"' > "$WORK/steps/3"
}

expect "zwei Runden laufen durch" loop /current.html 2
expect "nach Ablauf der Cache-Zeit kommt die neue Fassung an" contains "$OUT" 'TESTFASSUNG ZWEI'
expect "alte Fassung ist ersetzt" lacks "$OUT" 'TESTFASSUNG EINS'
expect "ohne Testschalter: 24 Stunden Abstand" test "$(sleeps)" = "86400 "
expect "ein Abruf je Runde, keiner dazwischen" test "$(requests)" = 2

cp "$FIX/good.html" "$WORK/docroot/current.html"
expect "vier Runden mit Ausfall laufen durch" loop /current.html 4
expect "nach Erfolg 24 Stunden, nach Fehlschlag 1 Stunde" test "$(sleeps)" = "86400 86400 3600 "
expect "nach dem Ausfall kommt wieder eine frische Fassung an" contains "$OUT" 'TESTFASSUNG EINS'

cp "$FIX/good.html" "$WORK/docroot/current.html"
expect "drei Runden bis in den Ausfall" loop /current.html 3
expect "bei gescheitertem Abruf bleibt die letzte gute Fassung" contains "$OUT" 'TESTFASSUNG ZWEI'

rm -rf "$WORK/steps"; mkdir "$WORK/steps"
cp "$FIX/good.html" "$WORK/docroot/current.html"
expect "Testschalter: kurzer Abstand" loop /current.html 2 OB_IMPRINT_REFRESH_SECONDS=7
expect "... wird uebernommen" test "$(sleeps)" = "7 "
expect "Testschalter: Unsinn als Abstand" loop /current.html 2 OB_IMPRINT_REFRESH_SECONDS=bald
expect "... faellt auf 24 Stunden zurueck" test "$(sleeps)" = "86400 "
expect "Testschalter: 0 als Abstand" loop /current.html 2 OB_IMPRINT_REFRESH_SECONDS=0
expect "... wird auf 5 Sekunden angehoben" test "$(sleeps)" = "5 "
cp "$OUT" "$WORK/last-good.html"
expect "Dauerlauf gegen Status 500" loop /status/500 2 OB_IMPRINT_REFRESH_SECONDS=7
expect "... wartet hoechstens den eingestellten Abstand" test "$(sleeps)" = "7 "
expect "... letzte gute Fassung bleibt" unchanged

# --------------------------------------------------------------------------
echo "Quelle nicht erreichbar"

kill "$SERVER_PID" 2>/dev/null; wait "$SERVER_PID" 2>/dev/null; SERVER_PID=
expect_fail "Build scheitert, wenn niemand antwortet" run /current.html build
expect "... letzte gute Fassung bleibt" unchanged
expect "nichts Halbfertiges neben der Seite" no_leftovers "$WORK/site"

echo
echo "$PASSED bestanden, $FAILED fehlgeschlagen"
[ "$FAILED" = 0 ]
