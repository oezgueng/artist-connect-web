FROM nginx:alpine

# Frueher stand hier eine Liste einzelner Dateien. Das ging so lange gut, bis
# die Seite eine Datei dazubekam: live.js, die Store-Abzeichen und die Symbole
# fehlten im Image, und nginx lieferte fuer /live.js die index.html aus — mit
# Status 200, also sah von aussen alles richtig aus. Jetzt wandert das ganze
# Verzeichnis hinein, und .dockerignore haelt heraus, was nicht ausgeliefert
# werden darf.
COPY nginx.conf /etc/nginx/conf.d/default.conf
COPY . /usr/share/nginx/html/
RUN rm -f /usr/share/nginx/html/Dockerfile \
          /usr/share/nginx/html/.dockerignore \
          /usr/share/nginx/html/nginx.conf \
          /usr/share/nginx/html/README.md \
 && rm -rf /usr/share/nginx/html/ob-imprint

# Impressum: Der Text kommt vom Master-Impressum auf onlinebuilders.biz und wird
# hier nicht gepflegt. Beim Build entsteht die Startfassung von /impressum; ist
# onlinebuilders.biz dabei nicht erreichbar oder die Antwort unbrauchbar, bricht
# der Build ab, damit nie ein Image ohne Impressum entsteht. Im laufenden
# Container holt 40-ob-imprint-refresh.sh den Text alle 24 Stunden neu.
# OB_IMPRINT_SOURCE_URL ist ein Testschalter und in Produktion nicht gesetzt.
COPY ob-imprint/ob-imprint.sh ob-imprint/impressum.template.html /opt/ob-imprint/
COPY ob-imprint/40-ob-imprint-refresh.sh /docker-entrypoint.d/
ENV OB_IMPRINT_OUTPUT=/usr/share/nginx/html/impressum.html
ARG OB_IMPRINT_SOURCE_URL
RUN chmod 755 /opt/ob-imprint/ob-imprint.sh /docker-entrypoint.d/40-ob-imprint-refresh.sh \
 && /opt/ob-imprint/ob-imprint.sh build

EXPOSE 80
