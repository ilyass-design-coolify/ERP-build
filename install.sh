#!/usr/bin/env bash
# Automiq ERP — édition Web : installation et mise à jour en une commande.
#
#   Installation :  curl -fsSL https://github.com/<dépôt>/releases/latest/download/install.sh -o install.sh
#                   sudo bash install.sh
#   Mise à jour  :  sudo bash install.sh --update
#
# Systèmes pris en charge : Ubuntu 22.04 / 24.04, Debian 12 (x86_64).
# Questions posées : le domaine et l'e-mail Let's Encrypt. Tout le reste est automatique.
set -Eeuo pipefail

REPO="${AUTOMIQ_REPO:-ilyass-design-coolify/ERP-build}"
PREFIX=/opt/automiq
CONF_DIR=/etc/automiq
CONF="$CONF_DIR/central.toml"
DATA=/var/lib/automiq
LOGS=/var/log/automiq
SVC=automiq
USER_NAME=automiq
PORT=8740

MODE=install
DOMAIN="${AUTOMIQ_DOMAIN:-}"
EMAIL="${AUTOMIQ_EMAIL:-}"
VERSION=""
LOCAL_TARBALL=""

c_ok=$'\e[32m'; c_warn=$'\e[33m'; c_err=$'\e[31m'; c_b=$'\e[1m'; c_0=$'\e[0m'
say()  { echo "${c_b}==>${c_0} $*"; }
ok()   { echo "${c_ok}✔${c_0} $*"; }
warn() { echo "${c_warn}!${c_0} $*"; }
die()  { echo "${c_err}✘ $*${c_0}" >&2; exit 1; }
trap 'die "échec à la ligne $LINENO (voir le message ci-dessus)."' ERR

usage() {
  cat <<EOF
Automiq ERP — édition Web
  sudo bash install.sh                      installation (questions : domaine, e-mail)
  sudo bash install.sh --update             mise à jour vers la dernière version (données conservées)
Options :
  --domain erp.exemple.ma   --email vous@exemple.ma   (installation sans question)
  --version 2.0.0           version précise au lieu de la dernière
  --file paquet.tar.gz      paquet déjà téléchargé (SHA256SUMS.txt à côté)
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --update) MODE=update ;;
    --domain) DOMAIN="${2:-}"; shift ;;
    --email) EMAIL="${2:-}"; shift ;;
    --version) VERSION="${2#v}"; shift ;;
    --file) LOCAL_TARBALL="${2:-}"; shift ;;
    -h|--help) usage; exit 0 ;;
    *) usage; die "option inconnue : $1" ;;
  esac
  shift
done

# --------------------------------------------------------------------------- Contrôles
[[ $EUID -eq 0 ]] || die "lancez le script avec sudo (droits administrateur)."
[[ "$(uname -m)" == "x86_64" ]] || die "processeur $(uname -m) non pris en charge (x86_64 requis)."
. /etc/os-release
case "${ID}:${VERSION_ID}" in
  ubuntu:22.04|ubuntu:24.04|debian:12) ok "Système : ${PRETTY_NAME}" ;;
  *) die "système non pris en charge : ${PRETTY_NAME} (Ubuntu 22.04/24.04 ou Debian 12)." ;;
esac
command -v systemctl >/dev/null || die "systemd est requis."

export DEBIAN_FRONTEND=noninteractive

# --------------------------------------------------------------------------- Téléchargement
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

fetch_release() {
  local tag base name
  if [[ -n "$LOCAL_TARBALL" ]]; then
    [[ -f "$LOCAL_TARBALL" ]] || die "paquet introuvable : $LOCAL_TARBALL"
    cp "$LOCAL_TARBALL" "$TMP/"
    [[ -f "$(dirname "$LOCAL_TARBALL")/SHA256SUMS.txt" ]] || die "SHA256SUMS.txt manquant à côté du paquet."
    cp "$(dirname "$LOCAL_TARBALL")/SHA256SUMS.txt" "$TMP/"
    name="$(basename "$LOCAL_TARBALL")"
  else
    if [[ -z "$VERSION" ]]; then
      say "Recherche de la dernière version (${REPO})"
      tag="$(curl -fsSL -H 'Accept: application/vnd.github+json' "https://api.github.com/repos/${REPO}/releases/latest" \
        | sed -n 's/.*"tag_name": *"\([^"]*\)".*/\1/p' | head -1)"
      [[ -n "$tag" ]] || die "impossible de lire la dernière version sur GitHub."
      VERSION="${tag#v}"
    else
      tag="v${VERSION}"
    fi
    name="automiq-web-${VERSION}-linux-x64.tar.gz"
    base="https://github.com/${REPO}/releases/download/${tag}"
    say "Téléchargement d'Automiq ERP Web ${VERSION}"
    curl -fL --retry 3 --proto '=https' --tlsv1.2 -o "$TMP/$name" "$base/$name"
    curl -fsSL --retry 3 --proto '=https' --tlsv1.2 -o "$TMP/SHA256SUMS.txt" "$base/SHA256SUMS.txt"
  fi
  say "Vérification de l'empreinte SHA-256"
  (cd "$TMP" && grep " ${name}\$" SHA256SUMS.txt | sha256sum -c --status) \
    || die "empreinte SHA-256 incorrecte : paquet corrompu ou modifié, installation annulée."
  ok "Paquet authentique (${name})"
  tar -xzf "$TMP/$name" -C "$TMP"
  PKG="$TMP/${name%.tar.gz}"
  [[ -x "$PKG/automiq-central" ]] || die "paquet incomplet."
  VERSION="$(cat "$PKG/VERSION")"
}

wait_health() {
  local i
  for i in $(seq 1 40); do
    if curl -fsS "http://127.0.0.1:${PORT}/api/v1/health" >/dev/null 2>&1; then return 0; fi
    sleep 1
  done
  return 1
}

secure_files() {
  chown root:"$USER_NAME" "$CONF_DIR" "$CONF"
  chmod 0750 "$CONF_DIR"
  chmod 0640 "$CONF"
  chown -R "$USER_NAME":"$USER_NAME" "$DATA" "$LOGS"
  chmod 0700 "$DATA"
  chmod 0750 "$LOGS"
  # Base de données, clé de sauvegarde, code d'installation : lisibles par le seul service.
  find "$DATA" -maxdepth 1 -type f -exec chmod 0600 {} +
}

install_binary() {
  install -d -m 0755 "$PREFIX"
  if [[ -f "$PREFIX/automiq-central" ]]; then
    cp -p "$PREFIX/automiq-central" "$PREFIX/automiq-central.prev"
  fi
  install -m 0755 -o root -g root "$PKG/automiq-central" "$PREFIX/automiq-central.new"
  mv -f "$PREFIX/automiq-central.new" "$PREFIX/automiq-central"
  install -m 0644 "$PKG/automiq.service" /etc/systemd/system/${SVC}.service
  systemctl daemon-reload
}

# --------------------------------------------------------------------------- Mise à jour
if [[ "$MODE" == update ]]; then
  [[ -f "$CONF" && -x "$PREFIX/automiq-central" ]] || die "Automiq ERP Web n'est pas installé ici (lancez sans --update)."
  OLD="$("$PREFIX/automiq-central" --version | awk '{print $NF}')"
  fetch_release
  if [[ "$OLD" == "$VERSION" ]]; then ok "Déjà à jour (version ${VERSION})."; exit 0; fi
  say "Mise à jour ${OLD} → ${VERSION}"
  systemctl stop "$SVC"
  say "Sauvegarde chiffrée avant mise à jour"
  runuser -u "$USER_NAME" -- "$PREFIX/automiq-central" --config "$CONF" backup \
    || { systemctl start "$SVC"; die "sauvegarde impossible : mise à jour annulée, service relancé."; }
  install_binary
  secure_files
  systemctl start "$SVC"
  if wait_health; then
    rm -f "$PREFIX/automiq-central.prev"
    ok "Automiq ERP Web ${VERSION} est en service (données conservées)."
    DOMAIN="$(sed -n 's/^public_url *= *"https:\/\/\([^"]*\)".*/\1/p' "$CONF")"
    echo; echo "  ${c_b}https://${DOMAIN}${c_0}"; echo
    exit 0
  fi
  warn "le service ne répond pas : retour à la version ${OLD}."
  systemctl stop "$SVC" || true
  mv -f "$PREFIX/automiq-central.prev" "$PREFIX/automiq-central"
  systemctl start "$SVC"
  wait_health && warn "version ${OLD} rétablie." || true
  die "mise à jour échouée (journal : journalctl -u ${SVC} -n 100)."
fi

# --------------------------------------------------------------------------- Installation
[[ ! -f "$CONF" ]] || die "déjà installé ($CONF). Pour mettre à jour : sudo bash install.sh --update"

echo
echo "${c_b}Automiq ERP — installation de l'édition Web${c_0}"
echo "Le domaine doit déjà pointer vers l'adresse IP de ce serveur (enregistrement DNS A)."
echo
while [[ ! "$DOMAIN" =~ ^([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,}$ ]]; do
  [[ -z "$DOMAIN" ]] || warn "domaine invalide : $DOMAIN"
  read -r -p "Domaine du logiciel (ex. erp.votre-societe.ma) : " DOMAIN
  DOMAIN="$(echo "$DOMAIN" | tr '[:upper:]' '[:lower:]' | sed 's#^https\?://##; s#/.*##')"
done
while [[ ! "$EMAIL" =~ ^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$ ]]; do
  [[ -z "$EMAIL" ]] || warn "e-mail invalide : $EMAIL"
  read -r -p "E-mail pour Let's Encrypt (alertes d'expiration du certificat) : " EMAIL
done

say "Paquets système (Nginx, Certbot, pare-feu)"
apt-get update -qq
apt-get install -y -qq curl ca-certificates tar nginx certbot ufw >/dev/null
ok "Paquets installés"

# Le DNS pointe-t-il ici ? (avertissement seulement : certains hébergeurs masquent l'IP publique)
PUBLIC_IP="$(curl -fsS4 --max-time 5 https://api.ipify.org 2>/dev/null || true)"
DNS_IP="$(getent ahostsv4 "$DOMAIN" 2>/dev/null | awk 'NR==1{print $1}')"
if [[ -n "$PUBLIC_IP" && "$DNS_IP" != "$PUBLIC_IP" ]]; then
  warn "${DOMAIN} pointe vers « ${DNS_IP:-aucune adresse} », ce serveur est ${PUBLIC_IP}. Le certificat échouera si le DNS n'est pas à jour."
fi

fetch_release

say "Compte de service « ${USER_NAME} »"
if ! id "$USER_NAME" >/dev/null 2>&1; then
  useradd --system --home-dir "$DATA" --no-create-home --shell /usr/sbin/nologin "$USER_NAME"
fi
install -d -m 0700 -o "$USER_NAME" -g "$USER_NAME" "$DATA" "$DATA/backups"
install -d -m 0750 -o "$USER_NAME" -g "$USER_NAME" "$LOGS"
install -d -m 0750 -o root -g "$USER_NAME" "$CONF_DIR"

say "Configuration (${CONF})"
sed "s#^public_url = .*#public_url = \"https://${DOMAIN}\"#" "$PKG/central.toml.example" > "$CONF"
install_binary
secure_files

say "Démarrage du service"
systemctl enable --now "$SVC" >/dev/null 2>&1
wait_health || die "le service ne démarre pas (journalctl -u ${SVC} -n 100)."
ok "Service en écoute sur 127.0.0.1:${PORT}"

say "Nginx et certificat HTTPS Let's Encrypt"
install -d -m 0755 /var/www/certbot
rm -f /etc/nginx/sites-enabled/default
# 1) HTTP seul, pour la validation Let's Encrypt.
cat > /etc/nginx/sites-available/automiq.conf <<NGINX
server {
    listen 80;
    listen [::]:80;
    server_name ${DOMAIN};
    location /.well-known/acme-challenge/ { root /var/www/certbot; }
    location / { return 503; }
}
NGINX
ln -sf /etc/nginx/sites-available/automiq.conf /etc/nginx/sites-enabled/automiq.conf
nginx -t >/dev/null 2>&1 && systemctl reload nginx

say "Pare-feu (SSH, 80, 443)"
SSH_PORT="$(sshd -T 2>/dev/null | awk '/^port /{print $2; exit}')"
SSH_PORT="${SSH_PORT:-22}"
ufw allow "${SSH_PORT}/tcp" >/dev/null
ufw allow 80/tcp >/dev/null
ufw allow 443/tcp >/dev/null
ufw --force enable >/dev/null
ok "Pare-feu actif : SSH (${SSH_PORT}), HTTP (80), HTTPS (443). Le port ${PORT} reste fermé."

certbot certonly --webroot -w /var/www/certbot -d "$DOMAIN" -m "$EMAIL" \
  --agree-tos --no-eff-email --non-interactive --keep-until-expiring \
  || die "certificat Let's Encrypt refusé : vérifiez que ${DOMAIN} pointe vers ce serveur (DNS A) et que le port 80 est ouvert chez l'hébergeur, puis relancez."
install -d -m 0755 /etc/letsencrypt/renewal-hooks/deploy
printf '#!/bin/sh\nsystemctl reload nginx\n' > /etc/letsencrypt/renewal-hooks/deploy/automiq-nginx.sh
chmod 0755 /etc/letsencrypt/renewal-hooks/deploy/automiq-nginx.sh

# 2) Configuration définitive (HTTPS, WebSocket, limites).
sed "s/__DOMAIN__/${DOMAIN}/g" "$PKG/nginx-automiq.conf" > /etc/nginx/sites-available/automiq.conf
nginx -t >/dev/null 2>&1 || { nginx -t; die "configuration Nginx invalide."; }
systemctl reload nginx
systemctl enable --quiet certbot.timer 2>/dev/null || true
ok "HTTPS actif (renouvellement automatique)"

curl -fsS "https://${DOMAIN}/api/v1/health" >/dev/null 2>&1 \
  && ok "https://${DOMAIN} répond" \
  || warn "https://${DOMAIN} ne répond pas encore depuis ce serveur (vérifiez le DNS)."

CODE="$(cat "$DATA/setup-code" 2>/dev/null || true)"
echo
echo "${c_ok}${c_b}Automiq ERP Web ${VERSION} est installé.${c_0}"
echo
echo "  Adresse du logiciel      : ${c_b}https://${DOMAIN}${c_0}"
[[ -n "$CODE" ]] && echo "  Code d'installation      : ${c_b}${CODE}${c_0}   (création du premier administrateur)"
echo "  Essai                    : 30 jours, tous les modules ; licence sur automiqmedia.com"
echo
echo "  Étapes suivantes :"
echo "   1. Ouvrez https://${DOMAIN}, saisissez le code d'installation et créez l'administrateur."
echo "   2. Activez la double authentification (QR code) demandée à la première connexion."
echo "   3. Notez la clé de sauvegarde : sudo -u ${USER_NAME} ${PREFIX}/automiq-central --config ${CONF} show-backup-key"
echo
echo "  Mise à jour : sudo bash install.sh --update      Journal : journalctl -u ${SVC} -f"
echo
