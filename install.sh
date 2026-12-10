#!/bin/sh
# Sets up the GoAccess report on this host. Safe to run again after changing files here.
# Usage: sudo ./install.sh stats.heidy.tools
# Do README step 1 (nginx log format) first. Run certbot afterwards (README step 4).
set -eu

[ "$(id -u)" -eq 0 ] || { echo "Run with sudo: sudo ./install.sh <stats host name>" >&2; exit 1; }
STATS_HOST=${1:-}
case "$STATS_HOST" in
  *.*) ;;
  *) echo "Usage: sudo ./install.sh <stats host name, e.g. stats.heidy.tools>" >&2; exit 1 ;;
esac
HERE=$(cd "$(dirname "$0")" && pwd)

if ! grep -Eq '^[[:space:]]*access_log[[:space:]]+/var/log/nginx/access\.log[[:space:]]+vhosts;' /etc/nginx/nginx.conf; then
  echo "nginx.conf doesn't log in the vhosts format yet. Do README step 1 first." >&2
  exit 1
fi

echo "== GoAccess"
command -v goaccess >/dev/null 2>&1 || { apt-get update -q && apt-get install -y -q goaccess; }
goaccess --version | head -n 1

echo "== goaccess user and folders"
id goaccess >/dev/null 2>&1 || adduser --system --group --no-create-home --home /var/lib/goaccess goaccess
usermod -aG adm goaccess
install -d -o goaccess -g goaccess -m 750 /var/lib/goaccess
install -d -o goaccess -g www-data -m 750 /var/www/stats
install -d -m 755 /etc/goaccess

echo "== config, update script, cron, logrotate hook"
install -m 644 "$HERE/goaccess/heidy.conf" /etc/goaccess/heidy.conf
install -m 755 "$HERE/bin/goaccess-update" /usr/local/bin/goaccess-update
install -m 644 "$HERE/cron/goaccess" /etc/cron.d/goaccess
install -d -m 755 /etc/logrotate.d/httpd-prerotate
install -m 755 "$HERE/logrotate/goaccess-prerotate" /etc/logrotate.d/httpd-prerotate/goaccess
if ! grep -q httpd-prerotate /etc/logrotate.d/nginx 2>/dev/null; then
  echo "WARNING: /etc/logrotate.d/nginx doesn't run httpd-prerotate; the last minutes before each rotation won't be counted." >&2
fi

echo "== first report"
runuser -u goaccess -- /usr/local/bin/goaccess-update
ls -l /var/www/stats/index.html

echo "== password for the report"
if [ ! -s /etc/nginx/stats.htpasswd ]; then
  printf 'User name for the stats page: '
  read -r STATS_USER
  [ -n "$STATS_USER" ] || { echo "No user name given." >&2; exit 1; }
  HASH=$(openssl passwd -apr1)   # prompts for the password twice
  printf '%s:%s\n' "$STATS_USER" "$HASH" > /etc/nginx/stats.htpasswd
else
  echo "/etc/nginx/stats.htpasswd exists; keeping it."
fi
chown root:www-data /etc/nginx/stats.htpasswd
chmod 640 /etc/nginx/stats.htpasswd

echo "== nginx site $STATS_HOST"
SITE=/etc/nginx/sites-available/$STATS_HOST
if [ -f "$SITE" ] && grep -q 'managed by Certbot' "$SITE"; then
  echo "$SITE already has certbot's TLS settings; leaving it as it is."
else
  sed "s/stats\.heidy\.tools/$STATS_HOST/g" "$HERE/nginx/stats.conf" > "$SITE"
fi
ln -sf "$SITE" "/etc/nginx/sites-enabled/$STATS_HOST"
nginx -t
systemctl reload nginx

echo
echo "Done. Next: sudo certbot --nginx -d $STATS_HOST"
echo "Then open https://$STATS_HOST (sign in only after certbot, so the password goes over HTTPS)."
