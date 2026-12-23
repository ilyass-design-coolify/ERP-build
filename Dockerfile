# syntax=docker/dockerfile:1.7
# Automiq ERP — édition Web, image pour Coolify (ou tout hôte Docker).
#
# L'image télécharge la version publiée sur GitHub (ilyass-design-coolify/ERP-build),
# vérifie son empreinte SHA-256 et n'en garde que le programme (binaire statique musl,
# interface intégrée). Aucun code source.
#
# Coolify : ressource « Dockerfile » depuis ce dépôt, port exposé 8740, domaine
# https://erp.votre-domaine.ma ; Traefik fournit le HTTPS.
# Variables :
#   AUTOMIQ_PUBLIC_URL   obligatoire, ex. https://erp.votre-domaine.ma (domaine de la licence)
#   AUTOMIQ_TRUSTED_PROXIES  facultatif, plages des proxys, séparées par des virgules
#                        (ex. 10.0.1.0/24 : réseau Docker de Coolify ; par défaut, adresses privées)
#   AUTOMIQ_REAL_IP_HEADER   facultatif : CF-Connecting-IP si Cloudflare (nuage orange) est devant
#   AUTOMIQ_SETUP_CODE   facultatif, 12 lettres/chiffres ou plus : code du premier administrateur
#                        (sinon un code aléatoire est écrit dans le journal du conteneur)
#   AUTOMIQ_AI_API_KEY   facultatif : clé de l'API IA compatible OpenAI (OpenRouter, OpenAI…)
#   AUTOMIQ_AI_PROVIDER / AUTOMIQ_AI_BASE_URL / AUTOMIQ_AI_CHAT_MODEL / AUTOMIQ_AI_VISION_MODEL /
#   AUTOMIQ_AI_EMBEDDING_MODEL   facultatifs (sinon : réglages de l'application, OpenRouter par défaut)
# Volume persistant : /var/lib/automiq (base, clé de sauvegarde, sauvegardes, journaux).

ARG AUTOMIQ_VERSION=2.0.7

FROM alpine:3.20 AS download
ARG AUTOMIQ_VERSION
ARG AUTOMIQ_REPO=ilyass-design-coolify/ERP-build
RUN apk add --no-cache curl ca-certificates tar
WORKDIR /dl
RUN set -eu; \
    name="automiq-web-${AUTOMIQ_VERSION}-linux-x64"; \
    base="https://github.com/${AUTOMIQ_REPO}/releases/download/v${AUTOMIQ_VERSION}"; \
    curl -fsSL --retry 3 -o "${name}.tar.gz" "${base}/${name}.tar.gz"; \
    curl -fsSL --retry 3 -o SHA256SUMS.txt "${base}/SHA256SUMS.txt"; \
    grep " ${name}.tar.gz\$" SHA256SUMS.txt | sha256sum -c -; \
    tar -xzf "${name}.tar.gz"; \
    install -m 0755 "${name}/automiq-central" /dl/automiq-central; \
    /dl/automiq-central --version

FROM alpine:3.20
ARG AUTOMIQ_VERSION
LABEL org.opencontainers.image.title="Automiq ERP Web" \
      org.opencontainers.image.version="${AUTOMIQ_VERSION}" \
      org.opencontainers.image.vendor="Automiq Media" \
      org.opencontainers.image.url="https://automiqmedia.com"

RUN apk add --no-cache ca-certificates tzdata \
 && addgroup -S -g 10001 automiq \
 && adduser -S -D -H -u 10001 -G automiq -h /var/lib/automiq -s /sbin/nologin automiq \
 && install -d -m 0700 -o automiq -g automiq /var/lib/automiq /etc/automiq

COPY --from=download /dl/automiq-central /usr/local/bin/automiq-central

# Configuration écrite à chaque démarrage à partir des variables d'environnement.
COPY --chmod=0755 <<'EOF' /usr/local/bin/automiq-entrypoint
#!/bin/sh
set -eu
umask 077
URL="${AUTOMIQ_PUBLIC_URL:-}"
URL="${URL%/}"
case "$URL" in
  https://?*) ;;
  *) echo "AUTOMIQ_PUBLIC_URL manquant ou invalide (ex. https://erp.votre-domaine.ma)." >&2; exit 1 ;;
esac
install -d -m 0700 /var/lib/automiq/backups /var/lib/automiq/logs
cat > /etc/automiq/central.toml <<CONF
mode = "web"
container = true
bind_address = "0.0.0.0:8740"
public_url = "${URL}"
data_dir = "/var/lib/automiq"
backup_dir = "/var/lib/automiq/backups"
log_dir = "/var/lib/automiq/logs"
log_level = "${AUTOMIQ_LOG_LEVEL:-info}"
session_idle_minutes = 240
session_max_hours = 12
license_server = "https://automiqmedia.com"
CONF
if [ -n "${AUTOMIQ_TRUSTED_PROXIES:-}" ]; then
  printf 'trusted_proxies = [%s]\n' "$(echo "$AUTOMIQ_TRUSTED_PROXIES" | sed 's/[^0-9a-fA-F.:\/,]//g; s/[^,][^,]*/"&"/g')" >> /etc/automiq/central.toml
fi
if [ -n "${AUTOMIQ_REAL_IP_HEADER:-}" ]; then
  printf 'real_ip_header = "%s"\n' "$(echo "$AUTOMIQ_REAL_IP_HEADER" | tr -cd 'A-Za-z0-9-')" >> /etc/automiq/central.toml
fi
exec /usr/local/bin/automiq-central --config /etc/automiq/central.toml "$@"
EOF

USER automiq
VOLUME ["/var/lib/automiq"]
EXPOSE 8740
ENV TZ=Africa/Casablanca
HEALTHCHECK --interval=30s --timeout=5s --start-period=20s --retries=3 \
  CMD wget -qO- http://127.0.0.1:8740/api/v1/health >/dev/null || exit 1
ENTRYPOINT ["/usr/local/bin/automiq-entrypoint"]
CMD ["serve"]
