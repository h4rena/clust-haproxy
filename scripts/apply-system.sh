#!/usr/bin/env bash

set -euo pipefail

if [ "${EUID}" -ne 0 ]; then
    echo "Ce script doit etre execute avec sudo : sudo bash scripts/apply-system.sh"
    exit 1
fi

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DEST="/srv/tp1/CI4"
STAMP="$(date +%Y%m%d%H%M%S)"

echo "==> Sauvegarde des configurations Apache"
cp -a /etc/apache2/ports.conf "/etc/apache2/ports.conf.bak.${STAMP}"
cp -a /etc/apache2/sites-available/servers.conf "/etc/apache2/sites-available/servers.conf.bak.${STAMP}"

echo "==> Deploiement du projet vers ${DEST}"
mkdir -p "${DEST}"
if command -v rsync >/dev/null 2>&1; then
    rsync -a --delete \
        --exclude '.git' \
        --exclude 'writable/logs/*' \
        --exclude 'writable/cache/*' \
        --exclude 'writable/session/*' \
        --exclude 'writable/debugbar/*' \
        --exclude 'writable/uploads/*' \
        "${ROOT_DIR}/" "${DEST}/"
else
    cp -a "${ROOT_DIR}/." "${DEST}/"
fi

mkdir -p "${DEST}/writable/logs" "${DEST}/writable/cache" "${DEST}/writable/session" \
    "${DEST}/writable/debugbar" "${DEST}/writable/uploads"
chown -R www-data:www-data "${DEST}/writable"
chmod -R u+rwX "${DEST}/writable"
if [ -f "${DEST}/.env" ]; then
    chown www-data:www-data "${DEST}/.env"
    chmod 640 "${DEST}/.env"
fi

echo "==> Configuration des ports Apache (sans le port 80, reserve a HAProxy)"
cat > /etc/apache2/ports.conf <<'EOF'
Listen 8081
Listen 8082

<IfModule ssl_module>
    Listen 443
</IfModule>

<IfModule mod_gnutls.c>
    Listen 443
</IfModule>
EOF

echo "==> Desactivation du vhost par defaut sur le port 80"
a2dissite 000-default >/dev/null 2>&1 || true

echo "==> Configuration des VirtualHosts vers ${DEST}/public"
cat > /etc/apache2/sites-available/servers.conf <<'EOF'
<VirtualHost *:8081>
    ServerName serveur1.local
    SetEnv BACKEND_NAME serveur1
    DocumentRoot /srv/tp1/CI4/public

    <Directory /srv/tp1/CI4/public>
        Options -Indexes +FollowSymLinks
        AllowOverride All
        Require all granted
    </Directory>

    ErrorLog ${APACHE_LOG_DIR}/serveur1-error.log
    CustomLog ${APACHE_LOG_DIR}/serveur1-access.log combined
</VirtualHost>

<VirtualHost *:8082>
    ServerName serveur2.local
    SetEnv BACKEND_NAME serveur2
    DocumentRoot /srv/tp1/CI4/public

    <Directory /srv/tp1/CI4/public>
        Options -Indexes +FollowSymLinks
        AllowOverride All
        Require all granted
    </Directory>

    ErrorLog ${APACHE_LOG_DIR}/serveur2-error.log
    CustomLog ${APACHE_LOG_DIR}/serveur2-access.log combined
</VirtualHost>
EOF

echo "==> Activation du module rewrite, du vhost et de ServerName"
a2enmod rewrite >/dev/null
a2ensite servers >/dev/null
echo "ServerName localhost" > /etc/apache2/conf-available/servername.conf
a2enconf servername >/dev/null

echo "==> Verification de la configuration Apache"
apache2ctl configtest

echo "==> Redemarrage d'Apache et rechargement de HAProxy"
systemctl restart apache2
systemctl reload haproxy 2>/dev/null || systemctl restart haproxy
sleep 2

echo "==> Ports en ecoute"
ss -tulpn | grep -E ':(80|8081|8082)\b' || true

echo "==> Tests HTTP"
curl -fsS http://127.0.0.1:8081/health || true
echo
curl -fsS http://127.0.0.1:8082/health || true
echo
curl -fsS http://127.0.0.1/health || true
echo

echo "==> Termine. Verifie aussi : sudo systemctl status apache2 haproxy"
