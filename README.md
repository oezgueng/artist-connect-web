# artist-connect-web

Landingpage für **Artist-Connect** (ehemals MusicConnect), plus die beiden
Dateien, die iOS und Android brauchen, damit Links in der App landen.

    .well-known/apple-app-site-association   Universal Links (iOS)
    .well-known/assetlinks.json              App Links (Android)

Öffentlich, weil beide Dateien und die Seite ohnehin öffentlich ausgeliefert
werden. Es liegen keine Zugangsdaten darin.

## Deployment

Coolify baut das Dockerfile (nginx:alpine) bei jedem Push auf `main`.
Domains: artist-connect.de und artist-connect.app.

## Impressum

Das Impressum wird nicht in diesem Repo gepflegt. `/impressum` zeigt das
Master-Impressum der OnlineBuilders LLC, das als HTML-Stück von
`onlinebuilders.biz/imprint/fragment` kommt, im Layout dieser Seite.

    ob-imprint/impressum.template.html   Seite mit der Einsetzstelle und den eigenen Angaben (App, Marken, Recht)
    ob-imprint/ob-imprint.sh             abrufen, prüfen, einsetzen
    ob-imprint/40-ob-imprint-refresh.sh  startet im Container die Erneuerung im Hintergrund
    ob-imprint/test/run.sh               Tests mit eigenen Testfassungen, ohne Netz nach außen

- **Beim Build** holt das Dockerfile das Fragment und schreibt `impressum.html`
  ins Image. Ist onlinebuilders.biz dabei nicht erreichbar oder die Antwort
  unbrauchbar, bricht der Build ab. Der Build braucht also Zugriff auf
  `https://onlinebuilders.biz`.
- **Im laufenden Container** wird das Fragment beim Start und danach alle
  24 Stunden neu geholt. Scheitert ein Abruf, bleibt die letzte gute Fassung
  stehen, und nach einer Stunde folgt der nächste Versuch. Kein Seitenaufruf
  wartet darauf: nginx liefert immer die fertige Datei aus.
- Angenommen wird nur eine Antwort mit Status 200, die mit
  `<div class="ob-imprint"` beginnt und kein ausführbares Markup enthält.
- **Sofort erneuern:** Container neu starten oder neu deployen. Im Protokoll
  des Containers steht dann `[ob-imprint] … Impressum erneuert`.
- `impressum.html` im Hauptverzeichnis ist erzeugt und steht in `.gitignore`.

Testschalter (in Produktion nicht gesetzt):

    OB_IMPRINT_SOURCE_URL        andere Adresse für das Fragment (Build-Argument und Laufzeit)
    OB_IMPRINT_REFRESH_SECONDS   Abstand zwischen zwei Abrufen, Standard 86400 (nur Laufzeit)

Lokal:

    sh ob-imprint/test/run.sh
    docker build -t artist-connect-web .
    docker run --rm -p 127.0.0.1:4667:80 artist-connect-web
    # http://127.0.0.1:4667/impressum

## Offen

`assetlinks.json` enthält aktuell den Fingerprint des **Upload-Keys**. Wird die
App über Play App Signing ausgeliefert, signiert Google mit einem anderen
Schlüssel und der Eintrag muss ergänzt werden:
Play Console → App-Integrität → App-Signaturschlüssel → SHA-256 kopieren und
als zweiten Eintrag in `sha256_cert_fingerprints` hinzufügen.
