# Automiq ERP — édition Web

Automiq ERP est un ERP / CRM pour les PME marocaines : ventes (devis, bons de livraison,
factures), achats, stock, clients et fournisseurs, caisse et banque, comptabilité, RH,
affaires et marchés. L'édition Web s'installe sur **votre propre serveur** (VPS) et
s'utilise depuis n'importe quel navigateur, au bureau comme en déplacement.

Ce dépôt contient uniquement les **versions publiées** (releases) et le script
d'installation. Le code source n'est pas public.

Éditeur : **Automiq Media** — [automiqmedia.com](https://automiqmedia.com)

---

## Prérequis

- Un serveur (VPS) **Ubuntu 22.04, Ubuntu 24.04 ou Debian 12**, processeur x86_64.
  Minimum conseillé : 2 vCPU, 2 Go de RAM, 20 Go de disque SSD.
- Un **nom de domaine** (ou sous-domaine), par exemple `erp.votre-societe.ma`, dont
  l'enregistrement DNS **A** pointe vers l'adresse IP du serveur.
- Les ports **80** et **443** ouverts chez l'hébergeur (pare-feu du fournisseur).
- Un accès SSH avec un compte administrateur (`sudo`).

## Installation (une commande)

Connectez-vous au serveur en SSH, puis :

```bash
curl -fsSL https://github.com/ilyass-design-coolify/ERP-build/releases/latest/download/install.sh -o install.sh
sudo bash install.sh
```

Le script pose deux questions seulement :

1. le **domaine** du logiciel (`erp.votre-societe.ma`) ;
2. l'**e-mail** pour Let's Encrypt (alertes d'expiration du certificat).

Il fait ensuite tout le reste :

- télécharge la dernière version et **vérifie son empreinte SHA-256** ;
- crée le compte système `automiq` (sans connexion possible) ;
- installe le service dans `/opt/automiq`, la configuration dans `/etc/automiq/central.toml`
  et les données dans `/var/lib/automiq` (droits limités au service) ;
- configure **systemd** (démarrage automatique, redémarrage en cas d'arrêt) ;
- installe **Nginx** et un certificat **HTTPS Let's Encrypt** (renouvellement automatique) ;
- active le pare-feu **UFW** : seuls SSH, HTTP (80) et HTTPS (443) sont ouverts ;
- affiche l'adresse du logiciel et le **code d'installation**.

## Déploiement avec Coolify (sans SSH)

1. Dans Coolify : **+ New → Public Repository** →
   `https://github.com/ilyass-design-coolify/ERP-build`, branche `main`,
   **Build Pack : Dockerfile**.
2. **Ports Exposes** : `8740`. **Domains** : `https://erp.votre-societe.ma`
   (Coolify obtient le certificat HTTPS). Ne publiez pas le port 8740 sur l'hôte.
3. **Environment Variables** :
   - `AUTOMIQ_PUBLIC_URL` = `https://erp.votre-societe.ma` (obligatoire, domaine de la licence) ;
   - `AUTOMIQ_SETUP_CODE` = un code de 12 caractères ou plus, lettres et chiffres
     (facultatif ; sinon le code s'affiche dans les **Logs** du conteneur).
   - `AUTOMIQ_REAL_IP_HEADER` = `CF-Connecting-IP` **seulement** si Cloudflare est en mode
     proxy (nuage orange) devant Coolify : sinon tous les visiteurs partagent les adresses de
     Cloudflare et la protection contre les essais de mots de passe bloque tout le monde ;
   - `AUTOMIQ_TRUSTED_PROXIES` (facultatif) = plage du réseau Docker de Traefik
     (ex. `10.0.1.0/24`) ; par défaut, toutes les adresses privées.
   - **IA (facultatif)** — l'édition Web utilise par défaut une API Cloud compatible OpenAI
     (OpenRouter) ; tout se règle aussi dans **IA → Paramètres** :
     `AUTOMIQ_AI_API_KEY` (clé API, prioritaire sur celle saisie dans l'application),
     `AUTOMIQ_AI_PROVIDER` (`openai` ou `ollama`), `AUTOMIQ_AI_BASE_URL`
     (ex. `https://openrouter.ai/api/v1`, `https://api.openai.com/v1`),
     `AUTOMIQ_AI_CHAT_MODEL`, `AUTOMIQ_AI_VISION_MODEL`, `AUTOMIQ_AI_EMBEDDING_MODEL`.
4. **Persistent Storage** : volume monté sur `/var/lib/automiq` (base de données,
   sauvegardes, clé de sauvegarde). Sans volume, les données sont perdues au redéploiement.
5. **Deploy**, puis ouvrez `https://erp.votre-societe.ma` et créez l'administrateur avec
   le code d'installation.

Clé de sauvegarde : dans Coolify, **Terminal** du conteneur →
`automiq-entrypoint show-backup-key`. Mise à jour : changez `AUTOMIQ_VERSION` dans le
Dockerfile (ou l'argument de build) puis **Redeploy** ; les données du volume sont conservées.

## Premier démarrage (installation par install.sh)

1. Ouvrez `https://erp.votre-societe.ma`.
2. Saisissez le **code d'installation** affiché à la fin du script, puis créez le compte
   administrateur. (Code perdu : `sudo cat /var/lib/automiq/setup-code`.)
3. À la première connexion, activez la **double authentification** : scannez le QR code
   avec Google Authenticator, Microsoft Authenticator, Aegis ou 2FAS. Elle est obligatoire
   pour les administrateurs.
4. Notez la **clé de sauvegarde** et gardez-la hors du serveur :
   ```bash
   sudo -u automiq /opt/automiq/automiq-central --config /etc/automiq/central.toml show-backup-key
   ```

## Licence et essai

- **30 jours d'essai** gratuits, avec tous les modules (Pack Conformité DGI, Pack Paie & RH).
- À la fin de l'essai, le logiciel passe en **lecture seule** : vos données restent
  consultables et exportables.
- Activez votre licence dans **Paramètres → Licence** avec la clé reçue d'Automiq Media.
  La licence Web est liée à **votre domaine** et au **nombre d'utilisateurs connectés en
  même temps**. Si vous reconstruisez le serveur sur le même domaine, réactivez simplement
  la même clé.

## Mise à jour

```bash
sudo bash install.sh --update
```

Le script télécharge la nouvelle version, vérifie son empreinte, fait une **sauvegarde
chiffrée** de la base, remplace le programme et redémarre le service. Vos données, votre
configuration et votre certificat sont conservés. Si la nouvelle version ne démarre pas,
l'ancienne est rétablie automatiquement.

## Sécurité

- HTTPS obligatoire (HSTS), certificats Let's Encrypt.
- Session dans un cookie protégé (`HttpOnly`, `Secure`, `SameSite=Strict`) et jeton
  anti-CSRF ; nouvelle session à chaque connexion.
- Verrouillage du compte après 5 échecs, limitation des tentatives par adresse IP.
- Double authentification (TOTP) obligatoire pour les administrateurs.
- En-têtes de sécurité stricts (CSP, X-Frame-Options, Referrer-Policy).
- Le service n'écoute qu'en local (127.0.0.1), derrière Nginx ; base de données et
  configuration lisibles par le seul compte `automiq`.
- Sauvegardes quotidiennes chiffrées (AES-256-GCM) dans `/var/lib/automiq/backups`.

## Commandes utiles

| Besoin | Commande |
|---|---|
| État du service | `sudo systemctl status automiq` |
| Journal en direct | `sudo journalctl -u automiq -f` |
| Redémarrer | `sudo systemctl restart automiq` |
| Sauvegarde immédiate | `sudo -u automiq /opt/automiq/automiq-central --config /etc/automiq/central.toml backup` |
| Double authentification perdue (téléphone) | `sudo -u automiq /opt/automiq/automiq-central --config /etc/automiq/central.toml reset-2fa --username admin` |

Après `reset-2fa`, l'administrateur active de nouveau la double authentification à sa
prochaine connexion.

## Fichiers d'une version

| Fichier | Rôle |
|---|---|
| `automiq-web-<version>-linux-x64.tar.gz` | programme (interface intégrée), modèles de configuration |
| `install.sh` | installation et mise à jour |
| `SHA256SUMS.txt` | empreintes SHA-256 des fichiers |

## Assistance

[automiqmedia.com](https://automiqmedia.com) — Automiq Media.
